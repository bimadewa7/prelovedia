/**
 * Pure SVG Charts for Prelovedia Mini ERP Dashboards
 * Zero external CDN dependencies (CSP-compliant, Light & Dark theme aware).
 */

const ErpCharts = {
  formatCompactRupiah(val) {
    const num = Number(val) || 0;
    const abs = Math.abs(num);
    const sign = num < 0 ? '-' : '';
    const trimZero = (s) => s.replace(/\.0$/, '').replace('.', ',');

    if (abs >= 1e9) return `${sign}${trimZero((abs / 1e9).toFixed(1))} M`;
    if (abs >= 1e6) return `${sign}${trimZero((abs / 1e6).toFixed(1))} jt`;
    if (abs >= 1e3) {
      const rb = abs >= 10000 ? Math.round(abs / 1e3).toString() : trimZero((abs / 1e3).toFixed(1));
      return `${sign}${rb} rb`;
    }
    return `${sign}${Math.round(abs)}`;
  },

  _niceMax(rawMax) {
    if (!rawMax || rawMax <= 0) return 3;
    const targetStep = rawMax / 3;
    const mag = Math.pow(10, Math.floor(Math.log10(targetStep)));
    const norm = targetStep / mag;
    let niceNorm = 10;
    if (norm <= 1) niceNorm = 1;
    else if (norm <= 2) niceNorm = 2;
    else if (norm <= 2.5) niceNorm = 2.5;
    else if (norm <= 5) niceNorm = 5;
    return niceNorm * mag * 3;
  },

  aggregateByTime(entries, extractor) {
    const active = [];
    (entries || []).forEach((entry) => {
      if (entry.status && entry.status !== 'posted') return;
      const dateStr = String(entry.entry_date || '').slice(0, 10);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) return;
      const res = extractor(entry) || {};
      const a = Math.max(0, Number(res.a) || 0);
      const b = Math.max(0, Number(res.b) || 0);
      if (a > 0 || b > 0) {
        active.push({ dateStr, monthKey: dateStr.slice(0, 7), a, b });
      }
    });

    if (active.length === 0) {
      return { modeLabel: 'Per Tanggal', buckets: [] };
    }

    const monthsShort = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    const distinctMonths = new Set(active.map((x) => x.monthKey));
    const useMonthly = distinctMonths.size > 1;

    const map = new Map();
    active.forEach((item) => {
      const key = useMonthly ? item.monthKey : item.dateStr;
      const cur = map.get(key) || { key, a: 0, b: 0 };
      cur.a += item.a;
      cur.b += item.b;
      map.set(key, cur);
    });

    const sortedKeys = Array.from(map.keys()).sort();
    const slicedKeys = useMonthly ? sortedKeys.slice(-6) : sortedKeys.slice(-7);

    const buckets = slicedKeys.map((key) => {
      const item = map.get(key);
      let label = key;
      if (useMonthly) {
        const [y, m] = key.split('-');
        label = `${monthsShort[parseInt(m, 10) - 1] || m} ${y.slice(-2)}`;
      } else {
        const [, m, d] = key.split('-');
        label = `${parseInt(d, 10)} ${monthsShort[parseInt(m, 10) - 1] || m}`;
      }
      return { key, label, a: item.a, b: item.b };
    });

    return {
      modeLabel: useMonthly ? 'Per Bulan' : 'Per Tanggal',
      buckets
    };
  },

  renderGroupedBarChart({ buckets, seriesA, seriesB, emptyText }) {
    if (!buckets || buckets.length === 0) {
      return `
        <div class="erp-chart-empty">
          <div style="font-size:13px; color:var(--color-muted);">${App.escapeHtml(emptyText || 'Belum ada data tren pada periode ini.')}</div>
        </div>
      `;
    }

    const W = 560;
    const H = 220;
    const padL = 66;
    const padR = 16;
    const padT = 16;
    const padB = 34;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;

    const rawMax = buckets.reduce((m, bk) => Math.max(m, bk.a || 0, bk.b || 0), 0);
    const yMax = this._niceMax(rawMax);
    const baseLineY = padT + plotH;

    let gridSvg = '';
    for (let i = 0; i <= 3; i++) {
      const val = (yMax / 3) * i;
      const y = (padT + plotH * (1 - i / 3)).toFixed(1);
      const yLabel = i === 0 ? 'Rp 0' : `Rp ${this.formatCompactRupiah(val)}`;
      gridSvg += `
        <line x1="${padL}" y1="${y}" x2="${W - padR}" y2="${y}" class="erp-chart-gridline" ${i > 0 ? 'stroke-dasharray="4 4"' : ''} />
        <text x="${padL - 8}" y="${y}" text-anchor="end" dominant-baseline="middle" class="erp-chart-axis-text">${App.escapeHtml(yLabel)}</text>
      `;
    }

    const slotW = plotW / buckets.length;
    const barW = Math.min(24, Math.max(10, Math.floor(slotW * 0.26)));
    const barGap = Math.max(4, Math.round(barW * 0.24));
    const pairW = barW * 2 + barGap;

    let barsSvg = '';
    buckets.forEach((bk, idx) => {
      const cx = padL + slotW * (idx + 0.5);
      const xA = cx - pairW / 2;
      const xB = xA + barW + barGap;

      const calcBar = (val) => {
        if (!val || val <= 0) return { h: 0, y: baseLineY };
        const h = Math.max(4, (val / yMax) * plotH);
        return { h, y: baseLineY - h };
      };

      const gA = calcBar(bk.a);
      const gB = calcBar(bk.b);

      if (gA.h > 0) {
        barsSvg += `
          <rect x="${xA.toFixed(1)}" y="${gA.y.toFixed(1)}" width="${barW}" height="${gA.h.toFixed(1)}" rx="4" fill="${App.escapeHtml(seriesA.color)}" class="erp-chart-bar">
            <title>${App.escapeHtml(`${bk.label} • ${seriesA.label}: ${App.formatRupiah(bk.a)}`)}</title>
          </rect>
        `;
      }
      if (gB.h > 0) {
        barsSvg += `
          <rect x="${xB.toFixed(1)}" y="${gB.y.toFixed(1)}" width="${barW}" height="${gB.h.toFixed(1)}" rx="4" fill="${App.escapeHtml(seriesB.color)}" class="erp-chart-bar">
            <title>${App.escapeHtml(`${bk.label} • ${seriesB.label}: ${App.formatRupiah(bk.b)}`)}</title>
          </rect>
        `;
      }

      barsSvg += `
        <text x="${cx.toFixed(1)}" y="${H - 12}" text-anchor="middle" class="erp-chart-axis-text">${App.escapeHtml(bk.label)}</text>
      `;
    });

    const ariaLabel = `${seriesA.label} dan ${seriesB.label} (${buckets.length} titik waktu)`;

    return `
      <div class="erp-chart-legend">
        <span class="erp-chart-legend-item">
          <span class="erp-chart-dot" style="background:${App.escapeHtml(seriesA.color)};"></span>
          <span>${App.escapeHtml(seriesA.label)}</span>
        </span>
        <span class="erp-chart-legend-item">
          <span class="erp-chart-dot" style="background:${App.escapeHtml(seriesB.color)};"></span>
          <span>${App.escapeHtml(seriesB.label)}</span>
        </span>
      </div>
      <svg viewBox="0 0 ${W} ${H}" class="erp-svg-chart" role="img" aria-label="${App.escapeHtml(ariaLabel)}">
        ${gridSvg}
        ${barsSvg}
      </svg>
    `;
  },

  renderDonutChart({ centerLabel, centerValue, segments, emptyText }) {
    const valid = (segments || []).filter((s) => (Number(s.amount) || 0) > 0);
    const total = valid.reduce((sum, s) => sum + (Number(s.amount) || 0), 0);

    if (total <= 0) {
      return `
        <div class="erp-chart-empty">
          <svg viewBox="0 0 120 120" width="96" height="96" aria-hidden="true" style="margin-bottom:8px;">
            <circle cx="60" cy="60" r="42" fill="none" stroke-width="14" class="erp-donut-empty-ring" />
          </svg>
          <div style="font-size:13px; color:var(--color-muted);">${App.escapeHtml(emptyText || 'Belum ada saldo pada periode ini.')}</div>
        </div>
      `;
    }

    const r = 64;
    const cx = 90;
    const cy = 90;
    const C = 2 * Math.PI * r;
    const singleSeg = valid.length === 1;
    let offset = 0;

    const circlesSvg = valid.map((seg) => {
      const amt = Number(seg.amount) || 0;
      const frac = amt / total;
      const rawLen = frac * C;
      const drawLen = singleSeg ? C : Math.max(2, rawLen - 2);
      const pct = Math.round(frac * 100);
      const segSvg = `
        <circle
          cx="${cx}" cy="${cy}" r="${r}"
          fill="none"
          stroke="${App.escapeHtml(seg.color)}"
          stroke-width="22"
          stroke-dasharray="${drawLen.toFixed(2)} ${C.toFixed(2)}"
          stroke-dashoffset="${(-offset).toFixed(2)}"
          transform="rotate(-90 ${cx} ${cy})"
          class="erp-chart-bar"
        >
          <title>${App.escapeHtml(`${seg.label}: ${App.formatRupiah(amt)} (${pct}%)`)}</title>
        </circle>
      `;
      offset += rawLen;
      return segSvg;
    }).join('');

    const legendHtml = valid.map((seg) => {
      const amt = Number(seg.amount) || 0;
      const pct = Math.round((amt / total) * 100);
      return `
        <div class="erp-donut-row">
          <div class="erp-donut-row-label">
            <span class="erp-chart-dot" style="background:${App.escapeHtml(seg.color)};"></span>
            <span>${App.escapeHtml(seg.label)}</span>
          </div>
          <div class="erp-donut-row-val">
            <strong>${App.formatRupiah(amt)}</strong>
            <span class="erp-donut-pct">${pct}%</span>
          </div>
        </div>
      `;
    }).join('');

    return `
      <div class="erp-donut-wrap">
        <svg viewBox="0 0 180 180" class="erp-donut-svg" role="img" aria-label="${App.escapeHtml(`${centerLabel || 'Komposisi'}: ${centerValue || ''}`)}">
          <circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke-width="22" class="erp-donut-empty-ring" />
          ${circlesSvg}
          <text x="${cx}" y="${cy - 8}" text-anchor="middle" class="erp-donut-center-label">${App.escapeHtml(centerLabel || '')}</text>
          <text x="${cx}" y="${cy + 13}" text-anchor="middle" class="erp-donut-center-val">${App.escapeHtml(centerValue || '')}</text>
        </svg>
        <div class="erp-donut-legend">
          ${legendHtml}
        </div>
      </div>
    `;
  }
};

window.ErpCharts = ErpCharts;
