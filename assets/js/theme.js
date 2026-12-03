/**
 * Prelovedia Theme Engine (Light / Dark / System)
 * Prevents Samsung Internet aggressive Force Dark Mode by supporting native dark mode.
 */
(function (global) {
  'use strict';

  const STORAGE_KEY = 'prelovedia_theme';
  const mq = global.matchMedia ? global.matchMedia('(prefers-color-scheme: dark)') : null;

  function getSavedPreference() {
    try {
      const val = global.localStorage.getItem(STORAGE_KEY);
      if (val === 'dark' || val === 'light') return val;
    } catch (_) {}
    return 'system';
  }

  function resolveTheme(pref) {
    if (pref === 'dark' || pref === 'light') return pref;
    return mq && mq.matches ? 'dark' : 'light';
  }

  function applyTheme(pref) {
    const resolved = resolveTheme(pref);
    document.documentElement.setAttribute('data-theme', resolved);
    document.documentElement.style.colorScheme = resolved;
    updateToggleButtons(resolved);
    return resolved;
  }

  function getSunSvg() {
    return '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2"/><path d="M12 20v2"/><path d="m4.93 4.93 1.41 1.41"/><path d="m17.66 17.66 1.41 1.41"/><path d="M2 12h2"/><path d="M20 12h2"/><path d="m6.34 17.66-1.41 1.41"/><path d="m19.07 4.93-1.41 1.41"/></svg>';
  }

  function getMoonSvg() {
    return '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/></svg>';
  }

  function updateToggleButtons(resolved) {
    const btns = document.querySelectorAll('[data-theme-toggle]');
    btns.forEach((btn) => {
      const isDark = resolved === 'dark';
      btn.innerHTML = isDark ? getSunSvg() : getMoonSvg();
      btn.setAttribute('aria-label', isDark ? 'Ganti ke mode terang' : 'Ganti ke mode gelap');
      btn.setAttribute('title', isDark ? 'Mode Terang' : 'Mode Gelap');
    });
  }

  function toggleTheme() {
    const current = document.documentElement.getAttribute('data-theme') || resolveTheme(getSavedPreference());
    const next = current === 'dark' ? 'light' : 'dark';
    try {
      global.localStorage.setItem(STORAGE_KEY, next);
    } catch (_) {}
    applyTheme(next);
  }

  function mountFloatingToggleIfNeeded() {
    if (document.querySelector('[data-theme-toggle]')) {
      updateToggleButtons(document.documentElement.getAttribute('data-theme') || resolveTheme(getSavedPreference()));
      return;
    }
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.setAttribute('data-theme-toggle', 'true');
    btn.className = 'theme-fab-btn';
    btn.addEventListener('click', toggleTheme);
    document.body.appendChild(btn);
    updateToggleButtons(document.documentElement.getAttribute('data-theme') || resolveTheme(getSavedPreference()));
  }

  function init() {
    applyTheme(getSavedPreference());
    document.addEventListener('click', (e) => {
      const btn = e.target && e.target.closest ? e.target.closest('[data-theme-toggle]') : null;
      if (btn && !btn.classList.contains('theme-fab-btn')) {
        toggleTheme();
      }
    });
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', mountFloatingToggleIfNeeded);
    } else {
      mountFloatingToggleIfNeeded();
    }
    if (mq && typeof mq.addEventListener === 'function') {
      mq.addEventListener('change', () => {
        if (getSavedPreference() === 'system') applyTheme('system');
      });
    }
  }

  init();

  global.PrelovediaTheme = {
    toggle: toggleTheme,
    apply: applyTheme,
    getPreference: getSavedPreference
  };
})(window);
