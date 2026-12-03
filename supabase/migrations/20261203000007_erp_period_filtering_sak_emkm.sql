-- =====================================================================
-- Prelovedia PostgreSQL Migration 007:
-- SAK EMKM Period Filtering (Daily / Monthly / Yearly / Custom) for ERP
-- =====================================================================

CREATE OR REPLACE FUNCTION public.rpc_accounting_action(
  p_action TEXT,
  p_token TEXT DEFAULT NULL,
  p_params JSONB DEFAULT '{}'::jsonb,
  p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_session JSONB;
  v_uid BIGINT;
  v_role TEXT;
  v_vid BIGINT;
  v_code TEXT;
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
  v_eff_start TEXT;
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
  v_cogs JSONB;
  v_expenses JSONB;
  v_tot_rev NUMERIC(14,2);
  v_tot_cogs NUMERIC(14,2);
  v_gross_profit NUMERIC(14,2);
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
  v_retained_earnings NUMERIC(14,2) := 0;
  v_curr_earnings NUMERIC(14,2) := 0;
  v_tot_equity NUMERIC(14,2) := 0;
BEGIN
  v_session := public.get_session_user(p_token);
  v_uid := NULLIF(v_session->>'id', '')::bigint;
  v_role := v_session->>'role';
  v_vid := NULLIF(v_session->>'vendor_id', '')::bigint;

  IF v_uid IS NULL OR v_role <> 'vendor' OR v_vid IS NULL THEN
    RAISE EXCEPTION 'Akses diblokir: Hanya penjual toko yang dapat mengakses pembukuan akuntansi ME.';
  END IF;

  v_start_date := COALESCE(NULLIF(btrim(p_params->>'start_date'), ''), '');
  v_end_date := COALESCE(NULLIF(btrim(p_params->>'end_date'), ''), '');

  IF p_action = 'accounts' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', a.id,
      'vendor_id', a.vendor_id,
      'code', a.code,
      'name', a.name,
      'account_type', a.account_type::text,
      'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
      'transaction_count', COALESCE((SELECT COUNT(*)::int FROM public.journal_lines jl WHERE jl.account_id = a.id), 0)
    ) ORDER BY a.code ASC), '[]'::jsonb)
    INTO v_accs_json
    FROM public.accounts a
    WHERE a.vendor_id = v_vid;

    RETURN jsonb_build_object('success', true, 'accounts', v_accs_json);
  END IF;

  IF p_action = 'save_account' THEN
    v_code := btrim(COALESCE(p_payload->>'code', ''));
    IF v_code = '' THEN
      RAISE EXCEPTION 'Kode akun tidak boleh kosong.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.accounts WHERE vendor_id = v_vid AND code = v_code) THEN
      RAISE EXCEPTION 'Kode akun "%" sudah digunakan.', v_code;
    END IF;

    INSERT INTO public.accounts (vendor_id, code, name, account_type, is_active)
    VALUES (
      v_vid,
      v_code,
      btrim(COALESCE(p_payload->>'name', 'Akun Baru')),
      (p_payload->>'account_type')::public.coa_type,
      true
    );

    RETURN jsonb_build_object('success', true, 'message', 'Akun baru "' || btrim(COALESCE(p_payload->>'name', '')) || '" berhasil ditambahkan.');
  END IF;

  IF p_action = 'toggle_account_status' THEN
    v_aid := COALESCE(NULLIF(p_payload->>'id', '')::bigint, 0);
    UPDATE public.accounts
    SET is_active = NOT is_active
    WHERE id = v_aid AND vendor_id = v_vid;
    RETURN jsonb_build_object('success', true, 'message', 'Status akun berhasil diperbarui.');
  END IF;

  IF p_action = 'journal_entries' THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', j.id,
      'vendor_id', j.vendor_id,
      'entry_number', j.entry_number,
      'entry_date', to_char(j.entry_date, 'YYYY-MM-DD'),
      'description', j.description,
      'source_type', j.source_type::text,
      'order_reference_number', j.order_reference_number,
      'status', j.status::text,
      'created_by', j.created_by,
      'created_at', j.created_at,
      'total_amount', COALESCE((SELECT SUM(jl.debit)::float8 FROM public.journal_lines jl WHERE jl.journal_entry_id = j.id), 0),
      'lines', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', jl.id,
          'journal_entry_id', jl.journal_entry_id,
          'account_id', jl.account_id,
          'debit', jl.debit::float8,
          'credit', jl.credit::float8,
          'code', COALESCE(a.code, ''),
          'account_name', COALESCE(a.name, ''),
          'account_type', COALESCE(a.account_type::text, '')
        ) ORDER BY jl.id ASC)
        FROM public.journal_lines jl
        LEFT JOIN public.accounts a ON a.id = jl.account_id
        WHERE jl.journal_entry_id = j.id
      ), '[]'::jsonb)
    ) ORDER BY j.entry_date DESC, j.id DESC), '[]'::jsonb)
    INTO v_entries_json
    FROM public.journal_entries j
    WHERE j.vendor_id = v_vid
      AND (v_start_date = '' OR to_char(j.entry_date, 'YYYY-MM-DD') >= v_start_date)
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
        SELECT 1 FROM public.accounts
        WHERE id = COALESCE(NULLIF(v_line->>'account_id', '')::bigint, 0) AND vendor_id = v_vid
      ) INTO v_line_acc_ok;
      IF NOT v_line_acc_ok THEN
        RAISE EXCEPTION 'Akun pada baris jurnal tidak ditemukan untuk toko Anda.';
      END IF;
    END LOOP;

    IF ABS(v_tot_deb - v_tot_crd) > 0.01 OR v_tot_deb <= 0 THEN
      RAISE EXCEPTION 'Debit dan kredit harus seimbang sebelum transaksi diposting. (Debit: Rp % | Kredit: Rp %)', v_tot_deb, v_tot_crd;
    END IF;

    INSERT INTO public.journal_entries (
      vendor_id, entry_number, entry_date, description, source_type,
      order_reference_number, status, created_by
    )
    VALUES (
      v_vid,
      'JRN-TMP-' || encode(extensions.gen_random_bytes(4), 'hex'),
      COALESCE(NULLIF(p_payload->>'entry_date', '')::date, CURRENT_DATE),
      COALESCE(NULLIF(p_payload->>'description', ''), 'Transaksi Jurnal Umum'),
      CASE WHEN NULLIF(p_payload->>'order_reference_number', '') IS NOT NULL THEN 'order_ref'::public.journal_source_type ELSE 'manual'::public.journal_source_type END,
      NULLIF(p_payload->>'order_reference_number', ''),
      'posted',
      v_uid
    )
    RETURNING id INTO v_jrn_id;

    v_entry_num := 'JRN-' || to_char(CURRENT_DATE, 'YYYYMM') || '-' || lpad(v_jrn_id::text, 3, '0');
    UPDATE public.journal_entries SET entry_number = v_entry_num WHERE id = v_jrn_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines)
    LOOP
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit, credit)
      VALUES (
        v_jrn_id,
        (v_line->>'account_id')::bigint,
        COALESCE(NULLIF(v_line->>'debit', '')::numeric, 0),
        COALESCE(NULLIF(v_line->>'credit', '')::numeric, 0)
      );
    END LOOP;

    RETURN jsonb_build_object('success', true, 'message', 'Transaksi berhasil diposting ke jurnal (#' || v_entry_num || ').');
  END IF;

  IF p_action = 'general_ledger_overview'
     OR (p_action = 'general_ledger' AND COALESCE(p_params->>'overview', '') = '1') THEN
    SELECT COALESCE(jsonb_agg(sub.obj ORDER BY sub.code ASC), '[]'::jsonb),
           COALESCE(SUM(sub.mut_count), 0)::int
    INTO v_overview_json, v_total_mut
    FROM (
      SELECT
        a.code,
        COALESCE(COUNT(je.id) FILTER (
          WHERE (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
            AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
        ), 0)::int AS mut_count,
        jsonb_build_object(
          'id', a.id,
          'code', a.code,
          'name', a.name,
          'account_type', a.account_type::text,
          'is_active', CASE WHEN a.is_active THEN 1 ELSE 0 END,
          'is_debit_normal', (a.account_type::text IN ('aset', 'beban', 'hpp')),
          'mutation_count', COALESCE(COUNT(je.id) FILTER (
            WHERE (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
              AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
          ), 0)::int,
          'total_debit', COALESCE(SUM(jl.debit) FILTER (
            WHERE je.id IS NOT NULL
              AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
              AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
          ), 0)::float8,
          'total_credit', COALESCE(SUM(jl.credit) FILTER (
            WHERE je.id IS NOT NULL
              AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
              AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
          ), 0)::float8,
          'closing_balance', (CASE
            WHEN a.account_type::text IN ('aset', 'beban', 'hpp')
            THEN COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
            ELSE COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
          END)::float8,
          'current_balance', (CASE
            WHEN a.account_type::text IN ('aset', 'beban', 'hpp')
            THEN COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
            ELSE COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
               - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)), 0)
          END)::float8
        ) AS obj
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id AND je.status = 'posted'
      WHERE a.vendor_id = v_vid AND a.is_active = true
      GROUP BY a.id
    ) AS sub;

    RETURN jsonb_build_object(
      'success', true,
      'overview', v_overview_json,
      'total_accounts', jsonb_array_length(v_overview_json),
      'total_mutations', v_total_mut,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'general_ledger' THEN
    v_aid := COALESCE(NULLIF(p_params->>'account_id', '')::bigint, 0);
    IF v_aid = 0 THEN
      SELECT id INTO v_aid FROM public.accounts WHERE vendor_id = v_vid AND is_active = true ORDER BY code ASC LIMIT 1;
    END IF;

    SELECT * INTO v_acc FROM public.accounts WHERE id = v_aid AND vendor_id = v_vid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Akun tidak ditemukan.';
    END IF;

    v_is_deb_norm := v_acc.account_type::text IN ('aset', 'beban', 'hpp');

    IF v_start_date <> '' THEN
      SELECT COALESCE(SUM(
        CASE WHEN v_is_deb_norm THEN (jl.debit - jl.credit) ELSE (jl.credit - jl.debit) END
      ), 0)
      INTO v_opening
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;
    END IF;

    v_running := v_opening;
    v_gl_entries := '[]'::jsonb;

    FOR v_row IN
      SELECT
        je.id,
        je.entry_number,
        to_char(je.entry_date, 'YYYY-MM-DD') AS entry_date_str,
        je.description,
        jl.debit::float8 AS debit,
        jl.credit::float8 AS credit
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_aid
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      ORDER BY je.entry_date ASC, je.id ASC
    LOOP
      v_period_deb := v_period_deb + v_row.debit;
      v_period_crd := v_period_crd + v_row.credit;
      IF v_is_deb_norm THEN
        v_running := v_running + (v_row.debit - v_row.credit);
      ELSE
        v_running := v_running + (v_row.credit - v_row.debit);
      END IF;

      v_gl_entries := v_gl_entries || jsonb_build_object(
        'id', v_row.id,
        'entry_number', v_row.entry_number,
        'entry_date', v_row.entry_date_str,
        'description', v_row.description,
        'debit', v_row.debit,
        'credit', v_row.credit,
        'running_balance', v_running::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'account', jsonb_build_object(
        'id', v_acc.id,
        'vendor_id', v_acc.vendor_id,
        'code', v_acc.code,
        'name', v_acc.name,
        'account_type', v_acc.account_type::text,
        'is_active', CASE WHEN v_acc.is_active THEN 1 ELSE 0 END
      ),
      'is_debit_normal', v_is_deb_norm,
      'opening_balance', v_opening::float8,
      'total_period_debit', v_period_deb::float8,
      'total_period_credit', v_period_crd::float8,
      'closing_balance', v_running::float8,
      'entries', v_gl_entries,
      'filter_start_date', v_start_date,
      'filter_end_date', v_end_date
    );
  END IF;

  IF p_action = 'trial_balance' THEN
    FOR v_row IN
      SELECT
        a.*,
        COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) AS deb_sum,
        COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) AS crd_sum
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid
      GROUP BY a.id
      ORDER BY a.code ASC
    LOOP
      v_is_deb_norm := v_row.account_type::text IN ('aset', 'beban', 'hpp');
      v_bal_deb := 0;
      v_bal_crd := 0;
      IF v_is_deb_norm THEN
        v_net := v_row.deb_sum - v_row.crd_sum;
        IF v_net >= 0 THEN v_bal_deb := v_net; ELSE v_bal_crd := ABS(v_net); END IF;
      ELSE
        v_net := v_row.crd_sum - v_row.deb_sum;
        IF v_net >= 0 THEN v_bal_crd := v_net; ELSE v_bal_deb := ABS(v_net); END IF;
      END IF;

      v_grand_deb := v_grand_deb + v_bal_deb;
      v_grand_crd := v_grand_crd + v_bal_crd;

      v_tb_rows := v_tb_rows || jsonb_build_object(
        'id', v_row.id,
        'vendor_id', v_row.vendor_id,
        'code', v_row.code,
        'name', v_row.name,
        'account_type', v_row.account_type::text,
        'is_active', CASE WHEN v_row.is_active THEN 1 ELSE 0 END,
        'balance_debit', v_bal_deb::float8,
        'balance_credit', v_bal_crd::float8
      );
    END LOOP;

    RETURN jsonb_build_object(
      'success', true,
      'as_of_date', CASE WHEN v_end_date <> '' THEN v_end_date ELSE to_char(CURRENT_DATE, 'YYYY-MM-DD') END,
      'is_balanced', ABS(v_grand_deb - v_grand_crd) < 0.01,
      'grand_debit', v_grand_deb::float8,
      'grand_credit', v_grand_crd::float8,
      'rows', v_tb_rows
    );
  END IF;

  IF p_action = 'income_statement' THEN
    SELECT
      COALESCE(NULLIF(v_start_date, ''), COALESCE(MIN(to_char(entry_date, 'YYYY-MM-DD')), to_char(CURRENT_DATE, 'YYYY-MM-01'))),
      COALESCE(NULLIF(v_end_date, ''), COALESCE(MAX(to_char(entry_date, 'YYYY-MM-DD')), to_char(CURRENT_DATE, 'YYYY-MM-DD')))
    INTO v_eff_start, v_eff_end
    FROM public.journal_entries
    WHERE vendor_id = v_vid AND status = 'posted';

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_revenues, v_tot_rev
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_cogs, v_tot_cogs
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'hpp'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_expenses, v_tot_exp
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'beban'
      GROUP BY a.id
    ) s;

    v_gross_profit := v_tot_rev - v_tot_cogs;
    v_net_income := v_gross_profit - v_tot_exp;

    RETURN jsonb_build_object(
      'success', true,
      'start_date', v_eff_start,
      'end_date', v_eff_end,
      'revenues', v_revenues,
      'total_revenue', v_tot_rev::float8,
      'cogs', v_cogs,
      'total_cogs', v_tot_cogs::float8,
      'gross_profit', v_gross_profit::float8,
      'expenses', v_expenses,
      'total_expense', v_tot_exp::float8,
      'net_income', v_net_income::float8
    );
  END IF;

  IF p_action = 'balance_sheet' THEN
    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_assets, v_tot_assets
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'aset'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_liabs, v_tot_liab
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'liabilitas'
      GROUP BY a.id
    ) s;

    SELECT
      COALESCE(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'amount', s.amt::float8) ORDER BY s.code ASC), '[]'::jsonb),
      COALESCE(SUM(s.amt), 0)
    INTO v_equities, v_tot_eq_base
    FROM (
      SELECT
        a.code,
        a.name,
        (COALESCE(SUM(jl.credit) FILTER (WHERE je.id IS NOT NULL), 0) - COALESCE(SUM(jl.debit) FILTER (WHERE je.id IS NOT NULL), 0)) AS amt
      FROM public.accounts a
      LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
      LEFT JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        AND je.status = 'posted'
        AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date)
      WHERE a.vendor_id = v_vid AND a.account_type = 'ekuitas'
      GROUP BY a.id
    ) s;

    -- Split earnings prior to start_date (retained_earnings) vs within [start_date, end_date]
    IF v_start_date <> '' THEN
      SELECT COALESCE(SUM(jl.credit - jl.debit), 0)
      INTO v_ret_rev
      FROM public.journal_lines jl
      JOIN public.accounts a ON a.id = jl.account_id
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan' AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;

      SELECT COALESCE(SUM(jl.debit - jl.credit), 0)
      INTO v_ret_exp
      FROM public.journal_lines jl
      JOIN public.accounts a ON a.id = jl.account_id
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      WHERE a.vendor_id = v_vid AND a.account_type IN ('beban', 'hpp') AND je.status = 'posted'
        AND to_char(je.entry_date, 'YYYY-MM-DD') < v_start_date;

      v_retained_earnings := v_ret_rev - v_ret_exp;
    END IF;

    SELECT COALESCE(SUM(jl.credit - jl.debit), 0)
    INTO v_tot_rev
    FROM public.journal_lines jl
    JOIN public.accounts a ON a.id = jl.account_id
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE a.vendor_id = v_vid AND a.account_type = 'pendapatan' AND je.status = 'posted'
      AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
      AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date);

    SELECT COALESCE(SUM(jl.debit - jl.credit), 0)
    INTO v_tot_exp
    FROM public.journal_lines jl
    JOIN public.accounts a ON a.id = jl.account_id
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE a.vendor_id = v_vid AND a.account_type IN ('beban', 'hpp') AND je.status = 'posted'
      AND (v_start_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') >= v_start_date)
      AND (v_end_date = '' OR to_char(je.entry_date, 'YYYY-MM-DD') <= v_end_date);

    v_curr_earnings := v_tot_rev - v_tot_exp;
    v_tot_equity := v_tot_eq_base + v_retained_earnings + v_curr_earnings;

    RETURN jsonb_build_object(
      'success', true,
      'as_of_date', CASE WHEN v_end_date <> '' THEN v_end_date ELSE to_char(CURRENT_DATE, 'YYYY-MM-DD') END,
      'assets', v_assets,
      'total_assets', v_tot_assets::float8,
      'liabilities', v_liabs,
      'total_liabilities', v_tot_liab::float8,
      'equities', v_equities,
      'total_equity_base', v_tot_eq_base::float8,
      'retained_earnings', v_retained_earnings::float8,
      'current_period_earnings', v_curr_earnings::float8,
      'total_equity', v_tot_equity::float8,
      'total_liab_equity', (v_tot_liab + v_tot_equity)::float8,
      'is_balanced', ABS(v_tot_assets - (v_tot_liab + v_tot_equity)) < 0.01
    );
  END IF;

  RAISE EXCEPTION 'Aksi akuntansi tidak dikenal: %', p_action;
END;
$$;

GRANT EXECUTE ON FUNCTION public.rpc_accounting_action(TEXT, TEXT, JSONB, JSONB) TO anon, authenticated;
