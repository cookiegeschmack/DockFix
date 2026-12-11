/*
 * UpdateFeature – „Was ist neu?“
 * ------------------------------------------------------------------------------------------
 * Zeigt nach einem Update automatisch, was seit der zuletzt gesehenen Version dazugekommen ist
 * (beim allerersten Start nur die aktuelle Version). Über WhatsNew.show(true) jederzeit aufrufbar,
 * z. B. aus den Einstellungen – dann die letzten 3 Versionen.
 *
 * Datenquelle: ein Array CHANGELOG (neueste Version oben), siehe changelog.example.js.
 * Ein Eintrag darf optional `en: { title, items }` enthalten – wird bei englischer Oberfläche genutzt.
 *
 * Einbindung:
 *   <script src="changelog.js"></script>   // definiert window.APP_CHANGELOG
 *   <script src="whatsnew.js"></script>
 *   WhatsNew.init({ changelog: window.APP_CHANGELOG, appName: 'MeineApp', icon: 'img/icon-128.png' });
 */
(function (global) {
  'use strict';

  const TEXTS = {
    de: {
      titleAuto: v => `Was ist neu in v${v}?`, titleManual: 'Was ist neu?',
      subManual: app => `Die letzten Neuerungen in ${app}`,
      subUpdated: app => `${app} wurde aktualisiert – das ist dazugekommen:`,
      subFirst: 'Willkommen! Das steckt in dieser Version:', ok: 'Alles klar'
    },
    en: {
      titleAuto: v => `What’s new in v${v}?`, titleManual: 'What’s new?',
      subManual: app => `The latest additions to ${app}`,
      subUpdated: app => `${app} was updated – here is what’s new:`,
      subFirst: 'Welcome! Here is what this version includes:', ok: 'Got it'
    }
  };

  let o = null;
  const esc = s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const cmp = (a, b) => (global.UpdateFeature ? global.UpdateFeature.compareSemver(a, b) : String(a).localeCompare(String(b), undefined, { numeric: true }));

  function currentVersion() {
    if (o.currentVersion) return typeof o.currentVersion === 'function' ? o.currentVersion() : o.currentVersion;
    if (global.UpdateFeature) return global.UpdateFeature.currentVersion();
    const meta = document.querySelector('meta[name="app-version"]');
    return (meta && meta.content) || '0.0.0';
  }

  function getLast() { try { return localStorage.getItem(o.storageKey) || ''; } catch (_) { return ''; } }
  function setLast(v) { try { localStorage.setItem(o.storageKey, v); } catch (_) {} }

  function ensureModal() {
    let m = document.getElementById('uf-whatsnew');
    if (m) return m;
    m = document.createElement('div');
    m.id = 'uf-whatsnew'; m.className = 'uf-modal'; m.hidden = true;
    m.innerHTML = '<div class="uf-backdrop" data-wn-close></div><div class="uf-card uf-whatsnew" role="dialog" aria-modal="true"></div>';
    m.addEventListener('click', e => { if (e.target.closest('[data-wn-close]')) m.hidden = true; });
    document.addEventListener('keydown', e => { if (e.key === 'Escape' && !m.hidden) m.hidden = true; });
    document.body.appendChild(m);
    return m;
  }

  /** @param {boolean} manual true = aus den Einstellungen (letzte 3 Versionen), false = automatisch nach Update */
  function show(manual) {
    const log = o.changelog || [];
    const cur = currentVersion();
    const last = getLast();
    let entries;
    if (manual) entries = log.slice(0, 3);
    else if (last) entries = log.filter(e => cmp(e.version, last) > 0 && cmp(e.version, cur) <= 0);
    else entries = log.filter(e => e.version === cur);
    if (!manual && last !== cur) setLast(cur);
    if (!entries.length) return false;

    const en = o.lang() === 'en';
    const T = TEXTS[en ? 'en' : 'de'];
    const pick = e => (en && e.en ? e.en : e);
    const fmtDate = d => {
      const p = String(d || '').split('-');
      return p.length !== 3 ? '' : en ? `${p[2]}/${p[1]}/${p[0]}` : `${p[2]}.${p[1]}.${p[0]}`;
    };
    const m = ensureModal();
    m.querySelector('.uf-card').innerHTML = `
      <div class="uf-wn-head">
        ${o.icon ? `<img src="${esc(o.icon)}" alt="">` : ''}
        <div>
          <h2>${esc(manual ? T.titleManual : T.titleAuto(entries[0].version))}</h2>
          <p class="uf-muted">${esc(manual ? T.subManual(o.appName) : last ? T.subUpdated(o.appName) : T.subFirst)}</p>
        </div>
      </div>
      <div class="uf-body uf-wn-body">
        ${entries.map(e => `
          <section class="uf-wn-entry">
            <div class="uf-wn-ver"><span class="uf-chip">v${esc(e.version)}</span> <strong>${esc(pick(e).title || '')}</strong> <span class="uf-muted uf-small">${esc(fmtDate(e.date))}</span></div>
            <ul>${(pick(e).items || []).map(i => `<li>${esc(i)}</li>`).join('')}</ul>
          </section>`).join('')}
      </div>
      <div class="uf-foot"><span class="uf-spacer"></span><button type="button" class="uf-btn uf-primary" data-wn-close>${esc(T.ok)}</button></div>`;
    m.hidden = false;
    return true;
  }

  function init(options) {
    o = Object.assign({
      changelog: global.APP_CHANGELOG || [],
      appName: 'App',
      icon: '',
      storageKey: 'uf_last_seen_version',
      autoShow: true,
      delayMs: 400,
      lang: () => ((navigator.language || 'de').toLowerCase().startsWith('de') ? 'de' : 'en'),
      currentVersion: null
    }, options || {});
    if (o.autoShow) {
      const go = () => setTimeout(() => show(false), o.delayMs);
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
    }
    return global.WhatsNew;
  }

  global.WhatsNew = { init, show, isOpen: () => { const m = document.getElementById('uf-whatsnew'); return !!(m && !m.hidden); } };
})(window);
