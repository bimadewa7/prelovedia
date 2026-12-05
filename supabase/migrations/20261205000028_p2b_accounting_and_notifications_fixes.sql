-- Tahap 2B: Accounting GL/KPI accuracy & duplicate notification fix
-- Applied to live Supabase project hwlbmjmuaoeygqaliros

CREATE OR REPLACE FUNCTION public.rpc_admin_accounting_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_code TEXT;
  v_raw_type TEXT;
  v_db_type TEXT;
  v_aid BIGINT;
  v_acc RECORD;
  v_accs_json JSONB;
  v_entries_json JSONB;
  v_lines JSONB;
  v_tot_deb NUMERIC(14,2) := 0;
  v_tot_crd NUMERIC(14,2) := 0;
  v_line JSONB;
  v_line_acc_ok BOOLEAN;
  v_jrn_id BIGINT;
  v_entry_num TEXT;
  v_overview_json JSONB;
  v_total_mut INT := 0;
  v_start_date TEXT;
  v_end_date TEXT;
  v_eff_end TEXT;
  v_is_deb_norm BOOLEAN;
  v_opening NUMERIC(14,2) := 0;
  v_period_deb NUMERIC(14,2) := 0;
  v_period_crd NUMERIC(14,2) := 0;
  v_running NUMERIC(14,2) := 0;
  v_gl_entries JSONB := '[]'::jsonb;
  v_row RECORD;
  v_tb_rows JSONB := '[]'::jsonb;
  v_grand_deb NUMERIC(14,2) := 0;
  v_grand_crd NUMERIC(14,2) := 0;
  v_bal_deb NUMERIC(14,2);
  v_bal_crd NUMERIC(14,2);
  v_net NUMERIC(14,2);
  v_revenues JSONB;
  v_expenses JSONB;
  v_tot_rev NUMERIC(14,2);
  v_tot_exp NUMERIC(14,2);
  v_net_income NUMERIC(14,2);
  v_assets JSONB;
  v_liabs JSONB;
  v_equities JSONB;
  v_tot_assets NUMERIC(14,2);
  v_tot_liab NUMERIC(14,2);
  v_tot_eq_base NUMERIC(14,2);
  v_ret_rev NUMERIC(14,2) := 0;
  v_ret_exp NUMERIC(14,2) := 0;
  v_curr_earnings NUMERIC(14,2) := 0;
  v_tot_equity NUMERIC(14,2) := 0;
  v_retained NUMERIC(14,2) := 0;
  v_prior_rev NUMERIC(14,2) := 0;
  v_prior_exp NUMERIC(14,2) := 0;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';

  IF v_uid IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses diblokir: Hanya administrator yang dapat mengakses Mini ERP Admin.';
  END IF;

  v_start_date := COALESCE(NULLIF(btrim(p_params->>'start_date'), ''), '');
  v_end_date := COALESCE(NULLIF(btrim(p_params->>'end_date'), ''), '');

  IF p_action = 'accounts' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', a.id,
      'code', a.code,
      'name', a.name,
      'account_type', CASE a.account_type
        WHEN 'asset' THEN 'aset'
        WHEN 'liability' THEN 'liabilitas'
        WHEN 'equity' THEN 'ekuitas'
        WHEN 'revenue' THEN 'pendapatan'
        WHEN 'expense' THEN 'beban'
        ELSE a.account_type
      END,
      'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
      'transaction_count', COALESCE((SELECT COUNT(*)::int FROM public.platform_journal_lines jl WHERE jl.account_id = a.id), 0)
    ) ORDER BY a.code ASC), '[]'::jsonb)
    INTO v_accs_json
    FROM public.platform_accounts a;

    RETURN jsonb_build_object('success', true, 'accounts', v_accs_json);
  END IF;

  IF p_action = 'save_account' THEN
    v_code := btrim(COALESCE(p_payload->>'code', ''));
    IF v_code = '' THEN
      RAISE EXCEPTION 'Kode akun tidak boleh kosong.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.platform_accounts WHERE code = v_code) THEN
      RAISE EXCEPTION 'Kode akun "%" sudah digunakan.', v_code;
    END IF;

    v_raw_type := lower(btrim(COALESCE(p_payload->>'account_type', 'expense')));
    v_db_type := CASE v_raw_type
      WHEN 'aset' THEN 'asset'
      WHEN 'asset' THEN 'asset'
      WHEN 'liabilitas' THEN 'liability'
      WHEN 'liability' THEN 'liability'
      WHEN 'ekuitas' THEN 'equity'
      WHEN 'equity' THEN 'equity'
      WHEN 'pendapatan' THEN 'revenue'
      WHEN 'revenue' THEN 'revenue'
      WHEN 'beban' THEN 'expense'
      WHEN 'expense' THEN 'expense'
      ELSE 'expense'
    END;

    INSERT INTO public.platform_accounts (code, name, account_type, is_active)
    VALUES (
      v_code,
      btrim(COALESCE(p_payload->>'name', 'Akun Baru')),
      v_db_type,
      true
    );

    RETURN jsonb_build_object('success', true, 'message', 'Akun platform "' || btrim(COALESCE(p_payload->>'name', '')) || '" berhasil ditambahkan.');
  END IF;

  IF p_action = 'toggle_account_status' THEN
    v_aid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    UPDATE public.platform_accounts SET is_active = NOT is_active WHERE id = v_aid;
    RETURN jsonb_build_object('success', true, 'message', 'Status akun berhasil diperbarui.');
  END IF;

  IF p_action = 'journal_entries' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', j.id,
      'entry_number', j.entry_number,
      'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
      'description', j.description,
      'source_type', COALESCE(j.source_type, 'manual'),
      'order_reference_number', j.reference_code,
      'created_by', j.created_by,
      'created_at', j.created_at,
      'total_amount', COALESCE((SELECT SUM(jl.debit)::float8 FROM public.platform_journal_lines jl WHERE jl.journal_entry_id = j.id), 0),
      'lines', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', jl.id,
          'journal_entry_id', jl.journal_entry_id,
          'account_id', jl.account_id,
          'debit', jl.debit::float8,
          'credit', jl.credit::float8,
          'code', COALESCE(a.code, ''),
          'account_name', COALESCE(a.name, ''),
          'account_type', CASE a.account_type
            WHEN 'asset' THEN 'aset'
            WHEN 'liability' THEN 'liabilitas'
            WHEN 'equity' THEN 'ekuitas'
            WHEN 'revenue' THEN 'pendapatan'
            WHEN 'expense' THEN 'beban'
            ELSE COALESCE(a.account_type, '')
          END
        ) ORDER BY jl.id ASC)
        FROM public.platform_journal_lines jl
        LEFT JOIN public.platform_accounts a ON a.id = jl.account_id
        WHERE jl.journal_entry_id = j.id
      ), '[]'::jsonb)
    ) ORDER BY j.entry_date DESC, j.id DESC), '[]'::jsonb)
    INTO v_entries_json
    FROM public.platform_journal_entries j
    WHERE (v_start_date = '' OR to_char(j.entry_date, 'YYYY-MM-DD') >= v_start_date)
      AND (v_end_date = '' OR to_char(j.entry_date, 'YYYY-MM-DD') <= v_end_date);

    RETURN jsonb_build_object(
      'success', true,
      'entries', v_entries_json,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'create_journal_entry' THEN
    v_lines := COALESCE(p_payload->'lines', '[]'::jsonb);
    IF jsonb_typeof(v_lines) <> 'array' OR jsonb_array_length(v_lines) < 2 THEN
      RAISE EXCEPTION 'Jurnal minimal memiliki 2 baris akun.';
    END IF;

    v_tot_deb := 0;
    v_tot_crd := 0;
    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      v_tot_deb := v_tot_deb + COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0);
      v_tot_crd := v_tot_crd + COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0);

      SELECT EXISTS (
        SELECT 1 FROM public.platform_accounts
        WHERE id = COALESCE(NULLIF(v_line->>'account_id', '')::bigint, 0)
      ) INTO v_line_acc_ok;
      IF NOT v_line_acc_ok THEN
        RAISE EXCEPTION 'Akun pada baris jurnal tidak ditemukan.';
      END IF;
    END LOOP;

    IF ABS(v_tot_deb - v_tot_crd) > 0.01 OR v_tot_deb <= 0 THEN
      RAISE EXCEPTION 'Debit dan kredit harus seimbang sebelum transaksi diposting. (Debit: Rp % | Kredit: Rp %)', v_tot_deb, v_tot_crd;
    END IF;

    INSERT INTO public.platform_journal_entries (
      entry_number, entry_date, description, source_type, reference_code, created_by
    )
    VALUES (
      'PLF-TMP-' || encode(extensions.gen_random_bytes(4), 'hex'),
      COALESCE(NULLIF(p_payload->>'entry_date', '')::date, CURRENT_DATE),
      COALESCE(NULLIF(p_payload->>'description', ''), 'Transaksi Jurnal Platform'),
      CASE WHEN NULLIF(p_payload->>'order_reference_number', '') IS NOT NULL THEN 'order_ref' ELSE 'manual' END,
      NULLIF(p_payload->>'order_reference_number', ''),
      v_uid
    )
    RETURNING id INTO v_jrn_id;

    v_entry_num := 'PLF-' || to_char(CURRENT_DATE, 'YYYYMM') || '-' || lpad(v_jrn_id::text, 3, '0');
    UPDATE public.platform_journal_entries SET entry_number = v_entry_num WHERE id = v_jrn_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      INSERT INTO public.platform_journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (
        v_jrn_id,
        (v_line->>'account_id')::bigint,
        COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0),
        COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0)
      );
    END LOOP;

    RETURN jsonb_build_object('success', true, 'message', 'Transaksi platform berhasil diposting (#' || v_entry_num || ').');
  END IF;

  IF p_action = 'general_ledger_overview'
     OR (p_action = 'general_ledger' AND COALESCE(p_params->>'overview', '') = '1') THEN
    SELECT COALESCE(jsonb_agg(sub.obj ORDER BY sub.code ASC), '[]'::jsonb),
           COALESCE(SUM(sub.mut_count), 0)::int
    INTO v_overview_json, v_total_mut
    FROM (
      SELECT
        a.code,
        COUNT(jl.id) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date))::int AS mut_count,
        jsonb_build_object(
          'id', a.id,
          'code', a.code,
          'name', a.name,
          'account_type', CASE a.account_type
            WHEN 'asset' THEN 'aset'
            WHEN 'liability' THEN 'liabilitas'
            WHEN 'equity' THEN 'ekuitas'
            WHEN 'revenue' THEN 'pendapatan'
            WHEN 'expense' THEN 'beban'
            ELSE a.account_type
          END,
          'total_debit', COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)), 0)::float8,
          'total_credit', COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)), 0)::float8,
          'mutation_count', COUNT(jl.id) FILTER (WHERE je.id IS NOT NULL AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date))::int,
          'ending_balance', CASE
            WHEN a.account_type IN ('asset', 'expense')
            THEN (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0))::float8
            ELSE (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0))::float8
          END
        ) AS obj
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      GROUP BY a.id, a.code, a.name, a.account_type
    ) sub;

    RETURN jsonb_build_object(
      'success', true,
      'accounts', v_overview_json,
      'total_mutations', v_total_mut
    );
  END IF;

  IF p_action = 'general_ledger' THEN
    v_aid := COALESCE(NULLIF(p_params->>'account_id', '')::bigint, 0);
    SELECT * INTO v_acc FROM public.platform_accounts WHERE id = v_aid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Akun tidak ditemukan.';
    END IF;

    v_is_deb_norm := v_acc.account_type IN ('asset', 'expense');
    v_opening := 0;

    IF v_start_date <> '' THEN
      SELECT
        CASE WHEN v_is_deb_norm
          THEN COALESCE(SUM(jl.debit), 0) - COALESCE(SUM(jl.credit), 0)
          ELSE COALESCE(SUM(jl.credit), 0) - COALESCE(SUM(jl.debit), 0)
        END
      INTO v_opening
      FROM public.platform_journal_lines jl
      JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;
    END IF;

    v_running := v_opening;
    v_period_deb := 0;
    v_period_crd := 0;
    v_gl_entries := '[]'::jsonb;

    FOR v_row IN
      SELECT je.id AS entry_id, je.entry_number, to_char(je.entry_date, 'YYYY-MM-DD') AS entry_date,
             je.description, je.reference_code, jl.debit, jl.credit
      FROM public.platform_journal_lines jl
      JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY je.entry_date ASC, je.id ASC, jl.id ASC
    LOOP
      v_period_deb := v_period_deb + v_row.debit;
      v_period_crd := v_period_crd + v_row.credit;
      IF v_is_deb_norm THEN
        v_running := v_running + (v_row.debit - v_row.credit);
      ELSE
        v_running := v_running + (v_row.credit - v_row.debit);
      END IF;

      v_gl_entries := v_gl_entries || jsonb_build_object(
        'entry_id', v_row.entry_id,
        'entry_number', v_row.entry_number,
        'entry_date', v_row.entry_date,
        'description', v_row.description,
        'order_reference_number', v_row.reference_code,
        'debit', v_row.debit::float8,
        'credit', v_row.credit::float8,
        'running_balance', v_running::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'account', jsonb_build_object(
        'id', v_acc.id, 'code', v_acc.code, 'name', v_acc.name,
        'account_type', CASE v_acc.account_type
          WHEN 'asset' THEN 'aset'
          WHEN 'liability' THEN 'liabilitas'
          WHEN 'equity' THEN 'ekuitas'
          WHEN 'revenue' THEN 'pendapatan'
          WHEN 'expense' THEN 'beban'
          ELSE v_acc.account_type
        END,
        'normal_balance', CASE WHEN v_is_deb_norm THEN 'Debit' ELSE 'Kredit' END
      ),
      'opening_balance', v_opening::float8,
      'period_debit', v_period_deb::float8,
      'period_credit', v_period_crd::float8,
      'ending_balance', v_running::float8,
      'entries', v_gl_entries
    );
  END IF;

  IF p_action = 'trial_balance' THEN
    v_tb_rows := '[]'::jsonb;
    v_grand_deb := 0;
    v_grand_crd := 0;

    FOR v_row IN
      SELECT a.id, a.code, a.name, a.account_type,
             COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS total_debit,
             COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS total_credit
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      GROUP BY a.id, a.code, a.name, a.account_type
      ORDER BY a.code ASC
    LOOP
      v_net := v_row.total_debit - v_row.total_credit;
      v_bal_deb := CASE WHEN v_net > 0 THEN v_net ELSE 0 END;
      v_bal_crd := CASE WHEN v_net < 0 THEN ABS(v_net) ELSE 0 END;
      v_grand_deb := v_grand_deb + v_bal_deb;
      v_grand_crd := v_grand_crd + v_bal_crd;

      v_tb_rows := v_tb_rows || jsonb_build_object(
        'id', v_row.id,
        'code', v_row.code,
        'name', v_row.name,
        'account_type', CASE v_row.account_type
          WHEN 'asset' THEN 'aset'
          WHEN 'liability' THEN 'liabilitas'
          WHEN 'equity' THEN 'ekuitas'
          WHEN 'revenue' THEN 'pendapatan'
          WHEN 'expense' THEN 'beban'
          ELSE v_row.account_type
        END,
        'total_debit', v_row.total_debit::float8,
        'total_credit', v_row.total_credit::float8,
        'balance_debit', v_bal_deb::float8,
        'balance_credit', v_bal_crd::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'rows', v_tb_rows,
      'total_debit', v_grand_deb::float8,
      'total_credit', v_grand_crd::float8,
      'is_balanced', ABS(v_grand_deb - v_grand_crd) < 0.01
    );
  END IF;

  IF p_action = 'income_statement' THEN
    WITH acc_sums AS (
      SELECT a.id, a.code, a.name, a.account_type,
             COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_deb,
             COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_crd
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.account_type IN ('revenue', 'expense')
      GROUP BY a.id, a.code, a.name, a.account_type
    )
    SELECT
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_crd - sum_deb)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'revenue'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'revenue'), 0),
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_deb - sum_crd)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'expense'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_deb - sum_crd) FROM acc_sums WHERE account_type = 'expense'), 0)
    INTO v_revenues, v_tot_rev, v_expenses, v_tot_exp;

    v_net_income := v_tot_rev - v_tot_exp;

    RETURN jsonb_build_object(
      'success', true,
      'revenues', v_revenues,
      'total_revenue', v_tot_rev::float8,
      'cogs', '[]'::jsonb,
      'total_cogs', 0,
      'gross_profit', v_tot_rev::float8,
      'expenses', v_expenses,
      'total_expense', v_tot_exp::float8,
      'net_income', v_net_income::float8
    );
  END IF;

  IF p_action = 'balance_sheet' THEN
    v_eff_end := v_end_date;

    WITH acc_sums AS (
      SELECT a.id, a.code, a.name, a.account_type,
             COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_deb,
             COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS sum_crd
      FROM public.platform_accounts a
      LEFT JOIN public.platform_journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
        AND (v_eff_end = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_eff_end)
      GROUP BY a.id, a.code, a.name, a.account_type
    )
    SELECT
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_deb - sum_crd)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'asset'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_deb - sum_crd) FROM acc_sums WHERE account_type = 'asset'), 0),
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_crd - sum_deb)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'liability'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'liability'), 0),
      COALESCE((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name, 'amount', (sum_crd - sum_deb)::float8) ORDER BY code) FROM acc_sums WHERE account_type = 'equity'), '[]'::jsonb),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'equity'), 0),
      COALESCE((SELECT SUM(sum_crd - sum_deb) FROM acc_sums WHERE account_type = 'revenue'), 0),
      COALESCE((SELECT SUM(sum_deb - sum_crd) FROM acc_sums WHERE account_type = 'expense'), 0)
    INTO v_assets, v_tot_assets, v_liabs, v_tot_liab, v_equities, v_tot_eq_base, v_ret_rev, v_ret_exp;

    IF v_start_date <> '' THEN
      SELECT
        COALESCE(SUM(CASE WHEN a.account_type = 'revenue' THEN jl.credit - jl.debit ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN a.account_type = 'expense' THEN jl.debit - jl.credit ELSE 0 END), 0)
      INTO v_prior_rev, v_prior_exp
      FROM public.platform_journal_lines jl
      JOIN public.platform_journal_entries je ON je.id = jl.journal_entry_id
      JOIN public.platform_accounts a ON a.id = jl.account_id
      WHERE to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date
        AND a.account_type IN ('revenue', 'expense');

      v_retained := v_prior_rev - v_prior_exp;
      v_curr_earnings := (v_ret_rev - v_ret_exp) - v_retained;
    ELSE
      v_retained := 0;
      v_curr_earnings := v_ret_rev - v_ret_exp;
    END IF;

    v_tot_equity := v_tot_eq_base + v_retained + v_curr_earnings;

    RETURN jsonb_build_object(
      'success', true,
      'assets', v_assets,
      'total_assets', v_tot_assets::float8,
      'liabilities', v_liabs,
      'total_liabilities', v_tot_liab::float8,
      'equities', v_equities,
      'current_earnings', v_curr_earnings::float8,
      'retained_earnings', v_retained::float8,
      'total_equity', v_tot_equity::float8,
      'total_liabilities_and_equity', (v_tot_liab + v_tot_equity)::float8,
      'is_balanced', ABS(v_tot_assets - (v_tot_liab + v_tot_equity)) < 0.01
    );
  END IF;

  RAISE EXCEPTION 'Aksi akuntansi admin tidak dikenal: %', p_action;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_admin_action(p_action text, p_token text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_role TEXT;
  v_buyers INT;
  v_vendors INT;
  v_prods INT;
  v_orders INT;
  v_gmv NUMERIC(14,2);
  v_comm NUMERIC(14,2);
  v_cfg RECORD;
  v_vendors_json JSONB;
  v_users_json JSONB;
  v_vid BIGINT;
  v_target_uid BIGINT;
  v_target_user RECORD;
  v_status TEXT;
  v_reason TEXT;
  v_new_pwd TEXT;
  v_auto_days INT;
  v_ret_days INT;
  v_img_url TEXT;
  v_wurl TEXT;
  v_wsec TEXT;
  v_tmode TEXT;
  v_tlimit INT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_role := v_session->>'role';

  IF v_session IS NULL OR v_role <> 'admin' THEN
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF p_action = 'overview' THEN
    SELECT COUNT(*)::int INTO v_buyers FROM public.users WHERE role = 'buyer' AND deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_vendors FROM public.vendors v JOIN public.users u ON u.id = v.owner_user_id WHERE u.deleted_at IS NULL;
    SELECT COUNT(*)::int INTO v_prods FROM public.products WHERE status = 'aktif' AND is_active = true;
    SELECT COUNT(*)::int INTO v_orders FROM public.orders;
    SELECT
      COALESCE(SUM(total) FILTER (WHERE payment_status = 'diterima' AND order_status NOT IN ('dibatalkan', 'retur')), 0),
      COALESCE(SUM(commission_amount) FILTER (WHERE order_status = 'selesai'), 0)
    INTO v_gmv, v_comm
    FROM public.orders;
    SELECT * INTO v_cfg FROM public.marketplace_config WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'kpi', jsonb_build_object(
        'total_buyers', v_buyers,
        'total_vendors', v_vendors,
        'active_products', v_prods,
        'total_orders', v_orders,
        'total_gmv', v_gmv::float8,
        'total_commission', v_comm::float8,
        'commission_rate', COALESCE(v_cfg.commission_value, 5.0)::float8,
        'auto_complete_days', COALESCE(v_cfg.auto_complete_days, 2),
        'return_window_days', COALESCE(v_cfg.return_window_days, 2),
        'login_showcase_image', COALESCE(v_cfg.login_showcase_image, 'mascot:rotate'),
        'trending_stores_mode', COALESCE(NULLIF(v_cfg.trending_stores_mode, ''), 'random'),
        'trending_stores_limit', COALESCE(v_cfg.trending_stores_limit, 4),
        'otp_webhook_configured', EXISTS(SELECT 1 FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url' AND btrim(value) <> ''),
        'otp_webhook_url', COALESCE((SELECT value FROM public.private_system_secrets WHERE key = 'gas_otp_webhook_url'), '')
      )
    );
  END IF;

  IF p_action = 'update_trending_stores_config' THEN
    v_tmode := lower(btrim(COALESCE(p_payload->>'trending_stores_mode', 'random')));
    IF v_tmode NOT IN ('manual', 'random') THEN
      v_tmode := 'random';
    END IF;
    v_tlimit := LEAST(12, GREATEST(1, COALESCE(NULLIF(p_payload->>'trending_stores_limit', '')::int, 4)));

    UPDATE public.marketplace_config
    SET
      trending_stores_mode = v_tmode,
      trending_stores_limit = v_tlimit,
      updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'trending_stores_mode', v_tmode,
      'trending_stores_limit', v_tlimit,
      'message', CASE
        WHEN v_tmode = 'manual' THEN 'Mode Toko Populer diatur ke Pilihan Manual Admin.'
        ELSE 'Mode Toko Populer diatur ke Acak Otomatis (Random) hingga ' || v_tlimit || ' toko.'
      END
    );
  END IF;

  IF p_action = 'update_vendor_trending' THEN
    v_vid := COALESCE(NULLIF(p_payload->>'vendor_id', '')::bigint, 0);
    IF v_vid <= 0 THEN
      RAISE EXCEPTION 'Toko tidak ditemukan.';
    END IF;

    UPDATE public.vendors
    SET
      is_featured = CASE WHEN p_payload ? 'is_featured' THEN COALESCE((p_payload->>'is_featured')::boolean, is_featured) ELSE is_featured END,
      featured_order = CASE WHEN p_payload ? 'featured_order' THEN GREATEST(0, COALESCE(NULLIF(p_payload->>'featured_order', '')::int, featured_order)) ELSE featured_order END,
      cover_image_url = CASE WHEN p_payload ? 'cover_image_url' THEN COALESCE(btrim(p_payload->>'cover_image_url'), '') ELSE cover_image_url END,
      updated_at = now()
    WHERE id = v_vid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Toko tidak ditemukan.';
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pengaturan banner & kurasi Toko Populer berhasil disimpan.'
    );
  END IF;

  IF p_action = 'update_otp_webhook' THEN
    v_wurl := btrim(COALESCE(p_payload->>'webhook_url', ''));
    v_wsec := btrim(COALESCE(p_payload->>'webhook_secret', ''));

    IF v_wurl <> '' AND v_wurl !~ '^https://script\.google\.com/macros/s/' THEN
      RAISE EXCEPTION 'URL Webhook harus berupa Web App Google Apps Script (https://script.google.com/macros/s/...).';
    END IF;

    INSERT INTO public.private_system_secrets (key, value, updated_at)
    VALUES ('gas_otp_webhook_url', v_wurl, now())
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();

    IF v_wsec <> '' THEN
      INSERT INTO public.private_system_secrets (key, value, updated_at)
      VALUES ('gas_otp_webhook_secret', v_wsec, now())
      ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'otp_webhook_configured', (v_wurl <> ''),
      'message', CASE
        WHEN v_wurl = '' THEN 'Pengiriman OTP Gmail dinonaktifkan. Mode Kode Pemulihan tetap aktif.'
        ELSE 'Webhook OTP Gmail (Google Apps Script) berhasil disimpan dan aktif.'
      END
    );
  END IF;

  IF p_action = 'vendors' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', v.id,
      'owner_user_id', v.owner_user_id,
      'store_name', v.store_name,
      'specialty', COALESCE(v.specialty, ''),
      'city', COALESCE(v.city, ''),
      'description', COALESCE(v.description, ''),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'cover_image_url', COALESCE(v.cover_image_url, ''),
      'is_featured', COALESCE(v.is_featured, false),
      'featured_order', COALESCE(v.featured_order, 0),
      'status', v.status::text,
      'created_at', v.created_at,
      'owner_name', COALESCE(u.name, ''),
      'owner_email', COALESCE(u.email, ''),
      'total_products', COALESCE((SELECT COUNT(*)::int FROM public.products p WHERE p.vendor_id = v.id AND p.is_active = true), 0),
      'total_orders', COALESCE((SELECT COUNT(*)::int FROM public.orders o WHERE o.vendor_id = v.id), 0)
    ) ORDER BY v.featured_order ASC, v.id ASC), '[]'::jsonb)
    INTO v_vendors_json
    FROM public.vendors v
    JOIN public.users u ON u.id = v.owner_user_id
    WHERE u.deleted_at IS NULL;

    RETURN jsonb_build_object('success', true, 'vendors', v_vendors_json);
  END IF;

  IF p_action = 'users' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', u.id,
      'name', u.name,
      'email', u.email,
      'phone', COALESCE(u.phone, ''),
      'role', u.role::text,
      'status', u.status::text,
      'city', COALESCE(u.city, ''),
      'ban_reason', COALESCE(u.ban_reason, ''),
      'vendor_id', v.id,
      'store_name', COALESCE(v.store_name, ''),
      'vendor_status', CASE WHEN v.id IS NOT NULL THEN v.status::text ELSE NULL END,
      'total_orders', CASE
        WHEN u.role = 'vendor' AND v.id IS NOT NULL THEN (SELECT COUNT(*)::int FROM public.orders o WHERE o.vendor_id = v.id)
        ELSE (SELECT COUNT(*)::int FROM public.orders o WHERE o.buyer_user_id = u.id)
      END,
      'created_at', u.created_at
    ) ORDER BY u.id ASC), '[]'::jsonb)
    INTO v_users_json
    FROM public.users u
    LEFT JOIN public.vendors v ON v.owner_user_id = u.id
    WHERE u.role <> 'admin' AND u.deleted_at IS NULL;

    RETURN jsonb_build_object('success', true, 'users', v_users_json);
  END IF;

  IF p_action = 'update_user_status' THEN
    v_target_uid := COALESCE(NULLIF(p_payload->>'user_id', '')::bigint, 0);
    v_status := lower(btrim(COALESCE(p_payload->>'status', '')));
    v_reason := NULLIF(btrim(COALESCE(p_payload->>'reason', '')), '');

    IF v_status NOT IN ('active', 'suspended') THEN
      RAISE EXCEPTION 'Status pengguna tidak valid.';
    END IF;

    SELECT * INTO v_target_user FROM public.users WHERE id = v_target_uid FOR UPDATE;
    IF NOT FOUND OR v_target_user.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'Akun pengguna tidak ditemukan.';
    END IF;
    IF v_target_user.role = 'admin' THEN
      RAISE EXCEPTION 'Akun administrator tidak dapat ditangguhkan.';
    END IF;

    UPDATE public.users
    SET
      status = v_status::public.user_status,
      ban_reason = CASE WHEN v_status = 'suspended' THEN COALESCE(v_reason, 'Ditangguhkan oleh administrator.') ELSE NULL END,
      updated_at = now()
    WHERE id = v_target_uid;

    IF v_status = 'suspended' THEN
      UPDATE public.user_sessions
      SET expires_at = now() - interval '1 second'
      WHERE user_id = v_target_uid;

      IF v_target_user.role = 'vendor' THEN
        UPDATE public.vendors
        SET status = 'ditangguhkan', updated_at = now()
        WHERE owner_user_id = v_target_uid;
      END IF;
    ELSE
      IF v_target_user.role = 'vendor' THEN
        UPDATE public.vendors
        SET status = 'aktif', updated_at = now()
        WHERE owner_user_id = v_target_uid AND status = 'ditangguhkan';
      END IF;
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE
        WHEN v_status = 'suspended' THEN 'Akun "' || v_target_user.name || '" berhasil ditangguhkan (ban) dan seluruh sesinya diputus.'
        ELSE 'Akun "' || v_target_user.name || '" berhasil diaktifkan kembali.'
      END
    );
  END IF;

  IF p_action = 'reset_user_password' THEN
    v_target_uid := COALESCE(NULLIF(p_payload->>'user_id', '')::bigint, 0);
    v_new_pwd := btrim(COALESCE(p_payload->>'new_password', ''));

    SELECT * INTO v_target_user FROM public.users WHERE id = v_target_uid FOR UPDATE;
    IF NOT FOUND OR v_target_user.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'Akun pengguna tidak ditemukan.';
    END IF;
    IF v_target_user.role = 'admin' THEN
      RAISE EXCEPTION 'Kata sandi akun administrator tidak dapat direset lewat menu ini.';
    END IF;
    IF length(v_new_pwd) < 6 THEN
      RAISE EXCEPTION 'Kata sandi baru minimal 6 karakter.';
    END IF;

    UPDATE public.users
    SET
      password_hash = extensions.crypt(v_new_pwd, extensions.gen_salt('bf')),
      updated_at = now()
    WHERE id = v_target_uid;

    UPDATE public.user_sessions
    SET expires_at = now() - interval '1 second'
    WHERE user_id = v_target_uid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kata sandi untuk "' || v_target_user.name || '" berhasil direset dan sesinya dicabut.'
    );
  END IF;

  IF p_action = 'update_vendor_status' THEN
    v_vid := COALESCE(NULLIF(p_payload->>'vendor_id', '')::bigint, 0);
    v_status := lower(btrim(COALESCE(p_payload->>'status', 'aktif')));
    UPDATE public.vendors
    SET status = v_status::public.vendor_status, updated_at = now()
    WHERE id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Status toko diubah menjadi ' || v_status || '.');
  END IF;

  IF p_action = 'update_commission' THEN
    UPDATE public.marketplace_config
    SET commission_value = COALESCE(NULLIF(p_payload->>'commission_value', '')::numeric, 5.0), updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object('success', true, 'message', 'Tarif komisi diubah menjadi ' || (p_payload->>'commission_value') || '%.');
  END IF;

  IF p_action = 'update_order_rules' THEN
    v_auto_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'auto_complete_days', '')::int, 2));
    v_ret_days := GREATEST(1, COALESCE(NULLIF(p_payload->>'return_window_days', '')::int, 2));
    UPDATE public.marketplace_config
    SET auto_complete_days = v_auto_days, return_window_days = v_ret_days, updated_at = now()
    WHERE id = 1;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Kebijakan pesanan berhasil disimpan: Otomatis selesai dalam ' || v_auto_days || ' hari, masa garansi retur ' || v_ret_days || ' hari.',
      'order_rules', jsonb_build_object(
        'auto_complete_days', v_auto_days,
        'return_window_days', v_ret_days
      )
    );
  END IF;

  IF p_action = 'update_login_image' THEN
    v_img_url := btrim(COALESCE(p_payload->>'login_showcase_image', ''));
    IF v_img_url = '' THEN
      RAISE EXCEPTION 'URL foto showcase tidak boleh kosong.';
    END IF;
    UPDATE public.marketplace_config
    SET login_showcase_image = v_img_url, updated_at = now()
    WHERE id = 1;
    RETURN jsonb_build_object(
      'success', true,
      'message', 'Foto showcase halaman login berhasil diperbarui.',
      'login_showcase_image', v_img_url
    );
  END IF;

  IF p_action = 'backup_export' THEN
    RETURN jsonb_build_object(
      'success', true,
      'exported_at', now(),
      'app', 'Prelovedia',
      'tables', jsonb_build_object(
        'marketplace_config', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.marketplace_config t), '[]'::jsonb),
        'users', COALESCE((SELECT jsonb_agg(to_jsonb(t) - 'password_hash' - 'recovery_code_hash' ORDER BY t.id) FROM public.users t), '[]'::jsonb),
        'vendors', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendors t), '[]'::jsonb),
        'vendor_payment_methods', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendor_payment_methods t), '[]'::jsonb),
        'products', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.products t), '[]'::jsonb),
        'product_images', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.product_images t), '[]'::jsonb),
        'orders', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.orders t), '[]'::jsonb),
        'order_items', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.order_items t), '[]'::jsonb),
        'payment_submissions', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.payment_submissions t), '[]'::jsonb),
        'stock_movements', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.stock_movements t), '[]'::jsonb),
        'reviews', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.reviews t), '[]'::jsonb),
        'banners', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.banners t), '[]'::jsonb),
        'vendor_withdrawals', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.vendor_withdrawals t), '[]'::jsonb),
        'platform_accounts', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_accounts t), '[]'::jsonb),
        'platform_journal_entries', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_entries t), '[]'::jsonb),
        'platform_journal_lines', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.platform_journal_lines t), '[]'::jsonb),
        'favorites', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.favorites t), '[]'::jsonb),
        'notifications', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM public.notifications t), '[]'::jsonb),
        'email_outbox', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id DESC) FROM (SELECT * FROM public.email_outbox ORDER BY id DESC LIMIT 500) t), '[]'::jsonb)
      ),
      'dr_note', 'Snapshot operasional & audit (tanpa pembukuan privat UMKM dan kredensial). Untuk DR penuh gunakan backup terenkripsi pg_dump.'
    );
  END IF;

  RAISE EXCEPTION 'Aksi admin tidak dikenal: %', p_action;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_orders_action(p_action text, p_token text DEFAULT NULL::text, p_params jsonb DEFAULT '{}'::jsonb, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vid BIGINT;
  v_auto_days INT;
  v_ret_days INT;
  v_comm_rate NUMERIC(6,2);
  v_oid BIGINT;
  v_order RECORD;
  v_prod RECORD;
  v_vendor_id BIGINT;
  v_subtotal NUMERIC(14,2) := 0;
  v_comm_amount NUMERIC(14,2);
  v_order_num TEXT;
  v_item RECORD;
  v_unit_price NUMERIC(14,2);
  v_unit_cost NUMERIC(14,2);
  v_line_total NUMERIC(14,2);
  v_var_elem JSONB;
  v_var_stock INT;
  v_var_found BOOLEAN;
  v_new_variants JSONB;
  v_item_list JSONB := '[]'::jsonb;
  v_vi JSONB;
  v_orders_json JSONB;
  v_detail_json JSONB;
  v_owner_uid BIGINT;
  v_new_status TEXT;
  v_decision TEXT;
  v_ret_req JSONB;
  v_sub RECORD;
  v_oi RECORD;
  v_pid BIGINT;
  v_rating INT;
  v_exists BOOLEAN;
  v_note_text TEXT;
  v_proof_val TEXT;
  v_vendor_status TEXT;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  SELECT
    COALESCE(auto_complete_days, 2),
    COALESCE(return_window_days, 2),
    COALESCE(commission_value, 5.0)
  INTO v_auto_days, v_ret_days, v_comm_rate
  FROM public.marketplace_config WHERE id = 1;

  v_auto_days := COALESCE(v_auto_days, 2);
  v_ret_days := COALESCE(v_ret_days, 2);
  v_comm_rate := COALESCE(v_comm_rate, 5.0);

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Silakan masuk terlebih dahulu.';
  END IF;

  IF p_action = 'orders:create' THEN
    PERFORM public.expire_unpaid_orders();
    IF v_uid IS NULL THEN
      RAISE EXCEPTION 'Harap login terlebih dahulu untuk membuat pesanan.';
    END IF;
    IF v_role = 'admin' THEN
      RAISE EXCEPTION 'Akun Administrator tidak dapat melakukan pemesanan.';
    END IF;
    IF jsonb_typeof(COALESCE(p_payload->'items', '[]'::jsonb)) <> 'array'
       OR jsonb_array_length(COALESCE(p_payload->'items', '[]'::jsonb)) = 0 THEN
      RAISE EXCEPTION 'Keranjang belanja kosong.';
    END IF;

    v_vendor_id := NULL;
    v_subtotal := 0;
    v_item_list := '[]'::jsonb;

    FOR v_item IN
      SELECT
        (elem->>'product_id')::bigint AS product_id,
        COALESCE(elem->>'selected_variant', '') AS selected_variant,
        MAX(NULLIF(elem->>'selected_variant_id', '')) AS selected_variant_id,
        SUM(GREATEST(1, COALESCE(NULLIF(elem->>'quantity', '')::int, 1)))::int AS quantity
      FROM jsonb_array_elements(COALESCE(p_payload->'items', '[]'::jsonb)) AS elem
      GROUP BY 1, 2
      ORDER BY 1, 2
    LOOP
      SELECT * INTO v_prod
      FROM public.products
      WHERE id = v_item.product_id AND is_active = true
      FOR UPDATE;

      IF NOT FOUND OR v_prod.status <> 'aktif' THEN
        RAISE EXCEPTION 'Produk tidak tersedia.';
      END IF;

      IF v_vid IS NOT NULL AND v_prod.vendor_id = v_vid THEN
        RAISE EXCEPTION 'Anda tidak dapat membeli produk dari toko Anda sendiri.';
      END IF;
      IF v_vendor_id IS NULL THEN
        v_vendor_id := v_prod.vendor_id;
      ELSIF v_vendor_id <> v_prod.vendor_id THEN
        RAISE EXCEPTION 'Pesanan hanya boleh dari satu toko yang sama.';
      END IF;

      v_unit_price := v_prod.price;
      v_unit_cost := COALESCE(v_prod.cost_price, 0);
      v_var_found := false;

      IF v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' AND jsonb_array_length(v_prod.variants) > 0 THEN
        IF v_item.selected_variant = '' THEN
          RAISE EXCEPTION 'Silakan pilih varian produk "%" terlebih dahulu.', v_prod.name;
        END IF;

        SELECT elem INTO v_var_elem
        FROM jsonb_array_elements(v_prod.variants) AS elem
        WHERE (elem->>'name') = v_item.selected_variant
           OR (v_item.selected_variant_id IS NOT NULL AND (elem->>'id') = v_item.selected_variant_id)
        LIMIT 1;

        IF NOT FOUND OR v_var_elem IS NULL THEN
          RAISE EXCEPTION 'Varian "%" tidak valid untuk produk "%".', v_item.selected_variant, v_prod.name;
        END IF;

        v_var_found := true;
        IF v_var_elem ? 'price' AND NULLIF(v_var_elem->>'price', '') IS NOT NULL THEN
          v_unit_price := (v_var_elem->>'price')::numeric;
        ELSE
          v_unit_price := v_prod.price + COALESCE(NULLIF(v_var_elem->>'price_diff', '')::numeric, 0);
        END IF;
        IF COALESCE(NULLIF(v_var_elem->>'cost_price', '')::numeric, 0) > 0 THEN
          v_unit_cost := (v_var_elem->>'cost_price')::numeric;
        END IF;
        v_var_stock := COALESCE(NULLIF(v_var_elem->>'stock', '')::int, v_prod.stock_quantity);
        IF v_var_stock < v_item.quantity THEN
          RAISE EXCEPTION 'Stok varian "%" tersisa %.', v_item.selected_variant, v_var_stock;
        END IF;
      END IF;

      IF v_prod.stock_quantity < v_item.quantity THEN
        RAISE EXCEPTION 'Stok "%" tersisa %.', v_prod.name, v_prod.stock_quantity;
      END IF;

      v_line_total := v_unit_price * v_item.quantity;
      v_subtotal := v_subtotal + v_line_total;

      v_item_list := v_item_list || jsonb_build_object(
        'product_id', v_prod.id,
        'product_name', v_prod.name,
        'unit_price', v_unit_price,
        'unit_cost', v_unit_cost,
        'selected_variant', v_item.selected_variant,
        'selected_variant_id', v_item.selected_variant_id,
        'quantity', v_item.quantity,
        'line_total', v_line_total
      );
    END LOOP;

    SELECT status::text INTO v_vendor_status FROM public.vendors WHERE id = v_vendor_id;
    IF NOT FOUND OR v_vendor_status <> 'aktif' THEN
      RAISE EXCEPTION 'Toko sedang tidak aktif atau ditangguhkan sehingga tidak dapat menerima pesanan.';
    END IF;

    v_comm_amount := ROUND(v_subtotal * (v_comm_rate / 100.0));
    v_oid := nextval(pg_get_serial_sequence('public.orders', 'id'));
    v_order_num := 'ORD-' || to_char(CURRENT_DATE, 'YYYYMMDD') || '-' || lpad(v_oid::text, 3, '0');

    INSERT INTO public.orders (
      id, order_number, buyer_user_id, vendor_id, recipient_name, recipient_phone,
      shipping_address, shipping_notes, subtotal, commission_rate_snapshot,
      commission_amount, total, order_status, payment_status
    )
    VALUES (
      v_oid,
      v_order_num,
      v_uid,
      v_vendor_id,
      COALESCE(NULLIF(btrim(p_payload->>'recipient_name'), ''), v_session->>'name'),
      COALESCE(NULLIF(btrim(p_payload->>'recipient_phone'), ''), v_session->>'phone'),
      COALESCE(NULLIF(btrim(p_payload->>'shipping_address'), ''), v_session->>'shipping_address', '-'),
      COALESCE(p_payload->>'shipping_notes', ''),
      v_subtotal,
      v_comm_rate,
      v_comm_amount,
      v_subtotal,
      'menunggu_pembayaran',
      'belum_dibayar'
    );

    FOR v_vi IN SELECT * FROM jsonb_array_elements(v_item_list)
    LOOP
      INSERT INTO public.order_items (
        order_id, product_id, product_name_snapshot, unit_price_snapshot,
        unit_cost_snapshot, variant_name_snapshot, quantity, line_total
      )
      VALUES (
        v_oid,
        (v_vi->>'product_id')::bigint,
        v_vi->>'product_name',
        (v_vi->>'unit_price')::numeric,
        COALESCE(NULLIF(v_vi->>'unit_cost', '')::numeric, 0),
        NULLIF(v_vi->>'selected_variant', ''),
        (v_vi->>'quantity')::int,
        (v_vi->>'line_total')::numeric
      );

      SELECT * INTO v_prod FROM public.products WHERE id = (v_vi->>'product_id')::bigint;
      v_new_variants := v_prod.variants;

      IF COALESCE(v_vi->>'selected_variant', '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
        SELECT COALESCE(jsonb_agg(
          CASE
            WHEN (elem->>'name') = (v_vi->>'selected_variant')
              OR (NULLIF(v_vi->>'selected_variant_id', '') IS NOT NULL AND (elem->>'id') = (v_vi->>'selected_variant_id'))
            THEN jsonb_set(
              elem,
              '{stock}',
              to_jsonb(GREATEST(0, COALESCE((elem->>'stock')::int, 0) - (v_vi->>'quantity')::int))
            )
            ELSE elem
          END
        ), '[]'::jsonb)
        INTO v_new_variants
        FROM jsonb_array_elements(v_prod.variants) AS elem;
      END IF;

      UPDATE public.products
      SET
        stock_quantity = stock_quantity - (v_vi->>'quantity')::int,
        variants = v_new_variants,
        updated_at = now()
      WHERE id = v_prod.id;

      INSERT INTO public.stock_movements (
        vendor_id, product_id, movement_type, quantity,
        reference_type, reference_id, reason, created_by
      )
      VALUES (
        v_vendor_id,
        v_prod.id,
        'penjualan',
        -((v_vi->>'quantity')::int),
        'order',
        v_oid,
        'Penjualan pesanan #' || v_order_num || CASE WHEN COALESCE(v_vi->>'selected_variant', '') <> '' THEN ' (' || (v_vi->>'selected_variant') || ')' ELSE '' END,
        v_uid
      );
    END LOOP;

    SELECT owner_user_id INTO v_owner_uid FROM public.vendors WHERE id = v_vendor_id;
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'order_new',
        'Pesanan Baru Dibuat',
        'Pesanan #' || v_order_num || ' dibuat oleh ' || COALESCE(NULLIF(p_payload->>'recipient_name', ''), v_session->>'name') || '.',
        'order',
        v_oid
      );
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pesanan berhasil dibuat. Silakan transfer sesuai instruksi.',
      'order_id', v_oid,
      'order_number', v_order_num
    );
  END IF;

  IF p_action = 'orders:list' THEN
    PERFORM public.expire_unpaid_orders();
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', o.id,
        'order_number', o.order_number,
        'buyer_user_id', o.buyer_user_id,
        'vendor_id', o.vendor_id,
        'recipient_name', o.recipient_name,
        'recipient_phone', o.recipient_phone,
        'shipping_address', o.shipping_address,
        'shipping_notes', COALESCE(o.shipping_notes, ''),
        'subtotal', o.subtotal::float8,
        'commission_rate_snapshot', o.commission_rate_snapshot::float8,
        'commission_amount', o.commission_amount::float8,
        'total', o.total::float8,
        'order_status', o.order_status::text,
        'payment_status', o.payment_status::text,
        'escrow_status', COALESCE(o.escrow_status, 'unpaid'),
        'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
        'previous_status', o.previous_status::text,
        'courier_name', o.courier_name,
        'tracking_number', o.tracking_number,
        'cancellation_reason', o.cancellation_reason,
        'rejection_reason', o.rejection_reason,
        'return_request', o.return_request,
        'auto_completed', o.auto_completed,
        'return_window_days', v_ret_days,
        'paid_at', o.paid_at,
        'shipped_at', o.shipped_at,
        'completed_at', o.completed_at,
        'created_at', o.created_at,
        'store_name', COALESCE(v.store_name, 'Toko'),
        'buyer_name', COALESCE(u.name, 'Pembeli'),
        'has_sale_journal', EXISTS (
          SELECT 1 FROM public.journal_entries j
          WHERE j.vendor_id = o.vendor_id
            AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
            AND j.status = 'posted'
            AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
            AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
        ),
        'linked_journals', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'id', j.id,
            'entry_number', j.entry_number,
            'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
            'description', j.description,
            'source_type', j.source_type::text
          ) ORDER BY j.id DESC)
          FROM public.journal_entries j
          WHERE j.vendor_id = o.vendor_id
            AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
            AND j.status = 'posted'
        ), '[]'::jsonb),
        'item_count', COALESCE((SELECT SUM(oi.quantity)::int FROM public.order_items oi WHERE oi.order_id = o.id), 0),
        'total_quantity', COALESCE((SELECT SUM(oi.quantity)::int FROM public.order_items oi WHERE oi.order_id = o.id), 0),
        'distinct_item_count', COALESCE((SELECT COUNT(*)::int FROM public.order_items oi WHERE oi.order_id = o.id), 0),
        'first_item_name', COALESCE((SELECT oi.product_name_snapshot FROM public.order_items oi WHERE oi.order_id = o.id ORDER BY oi.id ASC LIMIT 1), 'Barang'),
        'items', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'product_id', oi.product_id,
            'product_name', oi.product_name_snapshot,
            'variant_name_snapshot', oi.variant_name_snapshot,
            'quantity', oi.quantity,
            'unit_price', oi.unit_price_snapshot::float8,
            'line_total', oi.line_total::float8
          ) ORDER BY oi.id ASC)
          FROM public.order_items oi WHERE oi.order_id = o.id
        ), '[]'::jsonb)
      ) ORDER BY o.id DESC
    ), '[]'::jsonb)
    INTO v_orders_json
    FROM public.orders o
    LEFT JOIN public.vendors v ON v.id = o.vendor_id
    LEFT JOIN public.users u ON u.id = o.buyer_user_id
    WHERE (
         COALESCE(p_params->>'scope', '') = 'buyer'
         AND o.buyer_user_id = v_uid
       ) OR (
         COALESCE(p_params->>'scope', '') <> 'buyer'
         AND (
           (v_role = 'admin')
           OR (v_role = 'buyer' AND o.buyer_user_id = v_uid)
           OR (v_role = 'vendor' AND o.vendor_id = v_vid)
         )
       );

    RETURN jsonb_build_object('success', true, 'orders', v_orders_json);
  END IF;

  IF p_action = 'orders:detail' THEN
    v_oid := COALESCE(NULLIF(p_params->>'id', '')::bigint, NULLIF(p_payload->>'id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pesanan tidak ditemukan.';
    END IF;

    IF v_role = 'buyer' AND v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    ELSIF v_role = 'vendor' AND v_order.vendor_id <> v_vid AND v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;

    SELECT jsonb_build_object(
      'id', o.id,
      'order_number', o.order_number,
      'buyer_user_id', o.buyer_user_id,
      'vendor_id', o.vendor_id,
      'recipient_name', o.recipient_name,
      'recipient_phone', o.recipient_phone,
      'shipping_address', o.shipping_address,
      'shipping_notes', COALESCE(o.shipping_notes, ''),
      'subtotal', o.subtotal::float8,
      'commission_rate_snapshot', o.commission_rate_snapshot::float8,
      'commission_amount', o.commission_amount::float8,
      'total', o.total::float8,
      'order_status', o.order_status::text,
      'payment_status', o.payment_status::text,
      'escrow_status', COALESCE(o.escrow_status, 'unpaid'),
      'payment_reject_reason', COALESCE(o.payment_reject_reason, ''),
      'previous_status', o.previous_status::text,
      'courier_name', o.courier_name,
      'tracking_number', o.tracking_number,
      'cancellation_reason', o.cancellation_reason,
      'rejection_reason', o.rejection_reason,
      'return_request', o.return_request,
      'auto_completed', o.auto_completed,
      'return_window_days', v_ret_days,
      'paid_at', o.paid_at,
      'shipped_at', o.shipped_at,
      'completed_at', o.completed_at,
      'created_at', o.created_at,
      'store_name', COALESCE(v.store_name, 'Toko'),
      'whatsapp_number', COALESCE(v.whatsapp_number, ''),
      'buyer_name', COALESCE(u.name, 'Pembeli'),
      'buyer_email', COALESCE(u.email, ''),
      'net_vendor_amount', (o.subtotal - o.commission_amount)::float8,
      'has_sale_journal', EXISTS (
        SELECT 1 FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
          AND COALESCE(j.description, '') NOT ILIKE 'Pembalikan%'
          AND COALESCE(j.description, '') NOT ILIKE 'Pengakuan HPP%'
      ),
      'linked_journals', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', j.id,
          'entry_number', j.entry_number,
          'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
          'description', j.description,
          'source_type', j.source_type::text
        ) ORDER BY j.id DESC)
        FROM public.journal_entries j
        WHERE j.vendor_id = o.vendor_id
          AND upper(btrim(j.order_reference_number)) = upper(btrim(o.order_number))
          AND j.status = 'posted'
      ), '[]'::jsonb),
      'reviewed_product_ids', COALESCE((
        SELECT jsonb_agg(r.product_id)
        FROM public.reviews r
        WHERE r.order_id = o.id AND r.buyer_user_id = o.buyer_user_id
      ), '[]'::jsonb),
      'items', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', oi.id,
          'order_id', oi.order_id,
          'product_id', oi.product_id,
          'product_name_snapshot', oi.product_name_snapshot,
          'unit_price_snapshot', oi.unit_price_snapshot::float8,
          'variant_name_snapshot', oi.variant_name_snapshot,
          'quantity', oi.quantity,
          'line_total', oi.line_total::float8,
          'image_path', COALESCE((
            SELECT pi.image_path FROM public.product_images pi
            WHERE pi.product_id = oi.product_id AND pi.is_active = true
            ORDER BY pi.is_primary DESC, pi.sort_order ASC LIMIT 1
          ), 'assets/images/denim-jacket.svg')
        ) ORDER BY oi.id ASC)
        FROM public.order_items oi WHERE oi.order_id = o.id
      ), '[]'::jsonb),
      'payment_submissions', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', ps.id,
          'order_id', ps.order_id,
          'method_snapshot', ps.method_snapshot,
          'proof_path', ps.proof_path,
          'notes', ps.notes,
          'status', ps.status::text,
          'reviewed_by', ps.reviewed_by,
          'reviewed_at', ps.reviewed_at,
          'review_note', ps.review_note,
          'created_at', ps.created_at
        ) ORDER BY ps.id DESC)
        FROM public.payment_submissions ps WHERE ps.order_id = o.id
      ), '[]'::jsonb),
      'vendor_payment_methods', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', pm.id,
          'vendor_id', pm.vendor_id,
          'type', pm.type::text,
          'display_name', pm.display_name,
          'account_name', pm.account_name,
          'account_number', pm.account_number,
          'instructions', pm.instructions,
          'qr_image_path', pm.qr_image_path,
          'is_active', CASE WHEN pm.is_active THEN 1 ELSE 0 END
        ) ORDER BY pm.id ASC)
        FROM public.vendor_payment_methods pm WHERE pm.vendor_id = o.vendor_id AND pm.is_active = true
      ), '[]'::jsonb)
    )
    INTO v_detail_json
    FROM public.orders o
    LEFT JOIN public.vendors v ON v.id = o.vendor_id
    LEFT JOIN public.users u ON u.id = o.buyer_user_id
    WHERE o.id = v_oid;

    RETURN jsonb_build_object('success', true, 'order', v_detail_json);
  END IF;

  IF p_action = 'orders:mark_paid' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    IF v_role <> 'admin' THEN
      RAISE EXCEPTION 'Hanya Admin Escrow yang dapat memverifikasi pembayaran pesanan.';
    END IF;
    RETURN public.rpc_escrow_action(
      'admin_approve_payment',
      p_token,
      jsonb_build_object(
        'order_id', v_oid,
        'decision', 'approve',
        'note', COALESCE(NULLIF(btrim(p_payload->>'note'), ''), 'Disetujui Admin Escrow')
      )
    );
  END IF;

  IF p_action = 'orders:request_return' THEN
    IF v_role NOT IN ('buyer', 'vendor') THEN
      RAISE EXCEPTION 'Hanya pembeli yang dapat mengajukan retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.';
    END IF;

    IF v_order.order_status <> 'dikirim' THEN
      RAISE EXCEPTION 'Pengajuan retur hanya dapat dilakukan saat barang berstatus dikirim (sebelum pesanan dikonfirmasi selesai dan dana Escrow dilepas).';
    END IF;

    v_ret_req := jsonb_build_object(
      'requested_at', now(),
      'reason', COALESCE(NULLIF(p_payload->>'reason', ''), 'Barang rusak / tidak sesuai'),
      'notes', COALESCE(p_payload->>'notes', ''),
      'status', 'menunggu_persetujuan',
      'reviewed_at', NULL,
      'review_notes', NULL
    );

    UPDATE public.orders
    SET
      previous_status = v_order.order_status,
      order_status = 'mengajukan_retur',
      return_request = v_ret_req,
      updated_at = now()
    WHERE id = v_oid;

    RETURN jsonb_build_object(
      'success', true,
      'message', 'Pengajuan retur berhasil dikirim. Menunggu persetujuan dari penjual toko.'
    );
  END IF;

  IF p_action = 'orders:review_return' THEN
    IF v_role NOT IN ('vendor', 'admin') THEN
      RAISE EXCEPTION 'Hanya penjual toko atau Admin yang dapat menyetujui atau menolak retur.';
    END IF;
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_role = 'vendor' AND v_order.vendor_id <> v_vid THEN
      RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.';
    END IF;
    IF v_order.order_status <> 'mengajukan_retur' THEN
      RAISE EXCEPTION 'Pesanan ini tidak sedang dalam status pengajuan retur.';
    END IF;

    v_decision := lower(btrim(COALESCE(p_payload->>'decision', '')));
    v_ret_req := COALESCE(v_order.return_request, '{}'::jsonb) || jsonb_build_object(
      'reviewed_at', now(),
      'review_notes', COALESCE(NULLIF(p_payload->>'notes', ''), NULLIF(p_payload->>'note', ''), '')
    );

    IF v_decision IN ('disetujui', 'setuju', 'approve') THEN
      v_ret_req := v_ret_req || jsonb_build_object('status', 'disetujui');
      UPDATE public.orders
      SET order_status = 'retur', return_request = v_ret_req, updated_at = now()
      WHERE id = v_oid;

      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN (elem->>'name') = v_oi.variant_name_snapshot
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = stock_quantity + v_oi.quantity,
            variants = v_new_variants,
            updated_at = now()
          WHERE id = v_oi.product_id;
        END IF;

        INSERT INTO public.stock_movements (
          vendor_id, product_id, movement_type, quantity,
          reference_type, reference_id, reason, created_by
        )
        VALUES (
          v_order.vendor_id,
          v_oi.product_id,
          'retur',
          v_oi.quantity,
          'order',
          v_oid,
          'Pengembalian stok pesanan #' || v_order.order_number || ' (Retur disetujui)',
          v_uid
        );
      END LOOP;

      PERFORM public.auto_post_order_return_journal(v_oid, v_uid);

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Retur pesanan #' || v_order.order_number || ' disetujui. Stok dan jurnal akuntansi otomatis dipulihkan.'
      );
    ELSE
      v_new_status := COALESCE(v_order.previous_status::text, 'selesai');
      v_ret_req := v_ret_req || jsonb_build_object('status', 'ditolak');
      UPDATE public.orders
      SET order_status = v_new_status::public.order_status_type, return_request = v_ret_req, updated_at = now()
      WHERE id = v_oid;

      RETURN jsonb_build_object(
        'success', true,
        'message', 'Pengajuan retur ditolak. Status pesanan dikembalikan ke ' || v_new_status || '.'
      );
    END IF;
  END IF;

  IF p_action = 'orders:update_status' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    v_new_status := COALESCE(NULLIF(p_payload->>'order_status', ''), NULLIF(p_payload->>'status', ''), '');

    IF v_role = 'buyer' OR (v_role = 'vendor' AND v_order.buyer_user_id = v_uid AND v_order.vendor_id <> v_vid) THEN
      IF v_order.buyer_user_id <> v_uid THEN RAISE EXCEPTION 'Anda tidak memiliki akses ke pesanan ini.'; END IF;
      IF v_new_status = 'selesai' THEN
        IF v_order.order_status <> 'dikirim' THEN
          RAISE EXCEPTION 'Pesanan hanya bisa dikonfirmasi selesai setelah berstatus dikirim.';
        END IF;
      ELSIF v_new_status = 'dibatalkan' THEN
        IF v_order.order_status NOT IN ('menunggu_pembayaran', 'menunggu_konfirmasi') THEN
          RAISE EXCEPTION 'Pesanan yang sudah diproses atau dikirim tidak dapat dibatalkan.';
        END IF;
      ELSE
        RAISE EXCEPTION 'Aksi status ini tidak diizinkan untuk pembeli.';
      END IF;
    ELSIF v_role = 'vendor' THEN
      IF v_order.vendor_id <> v_vid THEN RAISE EXCEPTION 'Pesanan ini bukan milik toko Anda.'; END IF;
      IF v_new_status NOT IN ('dikirim', 'dibatalkan') THEN
        RAISE EXCEPTION 'Status tidak diizinkan untuk penjual secara langsung.';
      END IF;
      IF v_new_status = 'dikirim' THEN
        IF v_order.order_status <> 'diproses' THEN
          RAISE EXCEPTION 'Pesanan hanya dapat dikirim setelah pembayaran lunas (status diproses).';
        END IF;
        IF COALESCE(btrim(p_payload->>'courier_name'), '') = '' OR COALESCE(btrim(p_payload->>'tracking_number'), '') = '' THEN
          RAISE EXCEPTION 'Nama ekspedisi dan nomor resi wajib diisi saat mengirim barang.';
        END IF;
      ELSIF v_new_status = 'dibatalkan' AND v_order.order_status IN ('dikirim', 'selesai', 'retur', 'dibatalkan', 'mengajukan_retur') THEN
        RAISE EXCEPTION 'Pesanan yang sudah dikirim atau selesai tidak dapat dibatalkan.';
      END IF;
    ELSIF v_role = 'admin' THEN
      IF v_new_status = 'selesai' AND v_order.order_status <> 'dikirim' THEN
        RAISE EXCEPTION 'Admin hanya dapat menyelesaikan pesanan yang sedang berstatus dikirim.';
      END IF;
      IF v_new_status = 'dibatalkan' AND v_order.order_status IN ('dibatalkan', 'retur', 'selesai') THEN
        RAISE EXCEPTION 'Pesanan dengan status saat ini tidak dapat dibatalkan ulang.';
      END IF;
    ELSE
      RAISE EXCEPTION 'Akses ditolak.';
    END IF;

    UPDATE public.orders
    SET
      order_status = v_new_status::public.order_status_type,
      courier_name = COALESCE(NULLIF(p_payload->>'courier_name', ''), courier_name),
      tracking_number = COALESCE(NULLIF(p_payload->>'tracking_number', ''), tracking_number),
      shipped_at = CASE WHEN v_new_status = 'dikirim' THEN COALESCE(shipped_at, now()) ELSE shipped_at END,
      completed_at = CASE WHEN v_new_status = 'selesai' THEN COALESCE(completed_at, now()) ELSE completed_at END,
      auto_completed = CASE WHEN v_new_status = 'selesai' THEN false ELSE auto_completed END,
      payment_status = CASE WHEN v_new_status = 'dibatalkan' THEN 'dibatalkan'::public.payment_status_type ELSE payment_status END,
      cancellation_reason = CASE
        WHEN v_new_status = 'dibatalkan'
        THEN COALESCE(NULLIF(p_payload->>'reason', ''), 'Dibatalkan oleh ' || CASE WHEN v_role = 'buyer' THEN 'Pembeli' ELSE 'Penjual' END)
        ELSE cancellation_reason
      END,
      updated_at = now()
    WHERE id = v_oid;

    IF v_new_status = 'dibatalkan' AND v_order.order_status <> 'dibatalkan' THEN
      FOR v_oi IN SELECT * FROM public.order_items WHERE order_id = v_oid
      LOOP
        SELECT * INTO v_prod FROM public.products WHERE id = v_oi.product_id FOR UPDATE;
        IF FOUND THEN
          v_new_variants := v_prod.variants;
          IF COALESCE(v_oi.variant_name_snapshot, '') <> '' AND v_prod.has_variants = true AND jsonb_typeof(v_prod.variants) = 'array' THEN
            SELECT COALESCE(jsonb_agg(
              CASE
                WHEN (elem->>'name') = v_oi.variant_name_snapshot
                THEN jsonb_set(elem, '{stock}', to_jsonb(COALESCE((elem->>'stock')::int, 0) + v_oi.quantity))
                ELSE elem
              END
            ), '[]'::jsonb)
            INTO v_new_variants
            FROM jsonb_array_elements(v_prod.variants) AS elem;
          END IF;

          UPDATE public.products
          SET
            stock_quantity = stock_quantity + v_oi.quantity,
            variants = v_new_variants,
            updated_at = now()
          WHERE id = v_oi.product_id;
        END IF;

        INSERT INTO public.stock_movements (
          vendor_id, product_id, movement_type, quantity,
          reference_type, reference_id, reason, created_by
        )
        VALUES (
          v_order.vendor_id,
          v_oi.product_id,
          'pembatalan',
          v_oi.quantity,
          'order',
          v_oid,
          'Pemulihan stok pesanan #' || v_order.order_number || ' dibatalkan',
          v_uid
        );
      END LOOP;

      PERFORM public.auto_post_order_return_journal(v_oid, v_uid);
    END IF;

    RETURN jsonb_build_object(
      'success', true,
      'message', CASE
        WHEN v_role = 'admin' AND v_new_status = 'selesai' THEN 'Pesanan #' || v_order.order_number || ' berhasil diselesaikan oleh Admin.'
        ELSE 'Status pesanan berhasil diubah menjadi ' || v_new_status || '.'
      END
    );
  END IF;

  IF p_action = 'payments:submit_proof' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    SELECT * INTO v_order FROM public.orders WHERE id = v_oid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN
      RAISE EXCEPTION 'Anda tidak memiliki akses untuk mengunggah bukti bayar pesanan ini.';
    END IF;
    IF v_order.order_status <> 'menunggu_pembayaran' OR v_order.payment_status NOT IN ('belum_dibayar', 'ditolak') THEN
      RAISE EXCEPTION 'Bukti pembayaran tidak dapat diunggah pada status pesanan saat ini.';
    END IF;

    v_proof_val := NULLIF(btrim(COALESCE(p_payload->>'proof_path', '')), '');
    IF v_proof_val IS NOT NULL AND v_proof_val !~* '^(https?://[^\s"''<>]+|assets/[A-Za-z0-9._/\-]+|data:image/(png|jpeg|jpg|webp|gif);base64,[A-Za-z0-9+/=\s]+)$' THEN
      RAISE EXCEPTION 'URL atau format bukti pembayaran tidak valid.';
    END IF;

    INSERT INTO public.payment_submissions (
      order_id, method_snapshot, proof_path, notes, status
    )
    VALUES (
      v_oid,
      COALESCE(NULLIF(p_payload->>'method_snapshot', ''), 'Transfer Bank / QRIS'),
      v_proof_val,
      COALESCE(p_payload->>'notes', ''),
      'menunggu_verifikasi'
    );

    UPDATE public.orders
    SET order_status = 'menunggu_konfirmasi', payment_status = 'menunggu_verifikasi', escrow_status = 'waiting_approval', updated_at = now()
    WHERE id = v_oid;

    SELECT owner_user_id INTO v_owner_uid FROM public.vendors WHERE id = v_order.vendor_id;
    IF v_owner_uid IS NOT NULL THEN
      INSERT INTO public.notifications (user_id, type, title, body, target_type, target_id)
      VALUES (
        v_owner_uid,
        'payment_proof',
        'Bukti Pembayaran Diunggah Pembeli',
        'Pembeli mengunggah bukti transfer untuk pesanan #' || v_order.order_number || '. Menunggu verifikasi Admin Escrow Prelovedia.',
        'order',
        v_oid
      );
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Bukti pembayaran berhasil diunggah. Menunggu verifikasi Admin Escrow Prelovedia.');
  END IF;

  IF p_action = 'payments:review_payment' THEN
    RAISE EXCEPTION 'Verifikasi pembayaran kini dikelola terpusat oleh Admin Escrow Prelovedia.';
  END IF;

  IF p_action = 'reviews:create' THEN
    v_oid := COALESCE(NULLIF(p_payload->>'order_id', '')::bigint, 0);
    v_pid := COALESCE(NULLIF(p_payload->>'product_id', '')::bigint, 0);
    v_rating := LEAST(5, GREATEST(1, COALESCE(NULLIF(p_payload->>'rating', '')::int, 5)));

    SELECT * INTO v_order FROM public.orders WHERE id = v_oid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pesanan tidak ditemukan.'; END IF;
    IF v_order.buyer_user_id <> v_uid THEN RAISE EXCEPTION 'Anda tidak dapat mengulas pesanan ini.'; END IF;
    IF v_order.order_status <> 'selesai' THEN RAISE EXCEPTION 'Ulasan hanya dapat diberikan setelah pesanan selesai.'; END IF;

    IF NOT EXISTS (SELECT 1 FROM public.order_items WHERE order_id = v_oid AND product_id = v_pid) THEN
      RAISE EXCEPTION 'Produk ini tidak terdapat dalam pesanan tersebut.';
    END IF;

    SELECT EXISTS (
      SELECT 1 FROM public.reviews
      WHERE buyer_user_id = v_uid AND order_id = v_oid AND product_id = v_pid
    ) INTO v_exists;
    IF v_exists THEN
      RAISE EXCEPTION 'Anda sudah memberikan ulasan untuk barang ini pada pesanan ini.';
    END IF;

    INSERT INTO public.reviews (
      buyer_user_id, product_id, order_id, rating, comment, moderation_status
    )
    VALUES (
      v_uid, v_pid, v_oid, v_rating, COALESCE(p_payload->>'comment', ''), 'disetujui'
    );

    RETURN jsonb_build_object('success', true, 'message', 'Ulasan Anda berhasil disimpan.');
  END IF;

  RAISE EXCEPTION 'Aksi order tidak dikenal: %', p_action;
END;
$function$
;

NOTIFY pgrst, 'reload schema';
