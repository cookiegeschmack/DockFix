/*
 * UpdateFeature – Web-Teil (läuft in der WKWebView der Mac-App und im normalen Browser)
 * ------------------------------------------------------------------------------------------
 * Ursprung: EasyKitchen – verallgemeinert, ohne Abhängigkeiten.
 *
 *  • Automatische Update-Prüfung: beim Start, wenn Internet zurückkommt, beim Zurückkehren ins
 *    Fenster und alle 10 Minuten während die App läuft
 *  • Hinweis oben („Update verfügbar“ mit pulsierender LED), Versions-Chip wird durchgestrichen
 *  • Update-Dialog: Release-Notizen, „Jetzt aktualisieren & neu starten“, „Version überspringen“, „Später“
 *  • Fortschrittsbalken (Meldungen kommen aus der Mac-App), Ersatzwege bei Fehlern
 *  • Browser/Windows: lädt die neueste Datei direkt herunter (nie über die GitHub-Seite)
 *
 * Einbindung:
 *   <link rel="stylesheet" href="updatefeature.css">
 *   <script src="updatefeature.js"></script>
 *   UpdateFeature.init({ repo: 'owner/MeineApp', appName: 'MeineApp', pillContainer: '#topbar' });
 *
 * Bridge zur Mac-App (siehe macos/UpdateManager.swift):
 *   JS → nativ:  nativeCheckUpdate, nativePerformUpdate, nativeInstallLocalDMG, nativeOpenURL
 *   nativ → JS:  UpdateFeature.onCheckResult(res), UpdateFeature.onProgress(p), UpdateFeature.toast(text)
 */
(function (global) {
  'use strict';

  const TEXTS = {
    de: {
      pill: v => `Update auf v${v} verfügbar`,
      pillTitle: 'Neue Version verfügbar – klicken zum Aktualisieren',
      chipTitleOk: v => `v${v} – aktuellste Version installiert (klicken, um erneut zu prüfen)`,
      chipTitle: 'Installierte Version – klicken, um nach Updates zu suchen',
      checking: 'Prüfe auf eine neue Version…',
      statusNew: v => `Neue Version v${v} verfügbar.`,
      statusOk: v => `Du hast die aktuellste Version (v${v}).`,
      statusOffline: 'Keine Internetverbindung – die Update-Prüfung erfolgt automatisch, sobald du online bist.',
      statusError: app => `Update-Server gerade nicht erreichbar (z. B. offline) – ${app} versucht es automatisch erneut.`,
      upToDate: (app, v) => `${app} ist auf dem neuesten Stand (v${v}) ✓`,
      quietNew: v => `✨ Update v${v} ist verfügbar – oben auf den Hinweis klicken`,
      title: 'Neues Update verfügbar',
      intro: (v, cur, data) => `Version <strong>v${v}</strong> ist da (installiert: v${cur}). ${data} bleiben beim Update vollständig erhalten.`,
      notesDefault: data => `Verbesserungen und Fehlerbehebungen. ${data} bleiben beim Update vollständig erhalten.`,
      skip: 'Version überspringen', later: 'Später',
      updateNow: 'Jetzt aktualisieren & neu starten', download: 'Neue Version herunterladen',
      pickLocal: f => `Bereits heruntergeladene ${f} auswählen`,
      failTitle: app => `${app} aktualisieren`,
      failText: 'Die Update-Prüfung hat gerade nicht geklappt – meist ist kurz keine Internetverbindung da. Du kannst es erneut versuchen oder die neueste Version direkt laden:',
      recheck: '↻ Erneut nach Updates suchen', directLatest: '⤓ Neueste Version direkt herunterladen',
      thenInstall: f => `Danach: heruntergeladene ${f} installieren`, close: 'Schließen',
      direct: '⤓ Direkt herunterladen', installDownloaded: 'Heruntergeladene DMG installieren',
      starting: 'Starte Update…', startDownload: 'Starte Download…', updating: 'Aktualisiere…',
      installing: 'Installiere & starte neu…', loading: 'Lade Update…', failed: 'Update fehlgeschlagen.', retry: 'Erneut versuchen',
      skipped: v => `Version v${v} wird übersprungen`, downloadStarted: 'Download gestartet – danach „Heruntergeladene DMG installieren“'
    },
    en: {
      pill: v => `Update to v${v} available`,
      pillTitle: 'New version available – click to update',
      chipTitleOk: v => `v${v} – latest version installed (click to check again)`,
      chipTitle: 'Installed version – click to check for updates',
      checking: 'Checking for a new version…',
      statusNew: v => `New version v${v} available.`,
      statusOk: v => `You have the latest version (v${v}).`,
      statusOffline: 'No internet connection – updates are checked automatically as soon as you are online.',
      statusError: app => `Update server not reachable right now (e.g. offline) – ${app} will retry automatically.`,
      upToDate: (app, v) => `${app} is up to date (v${v}) ✓`,
      quietNew: v => `✨ Update v${v} is available – click the notice at the top`,
      title: 'New update available',
      intro: (v, cur, data) => `Version <strong>v${v}</strong> is here (installed: v${cur}). ${data} are fully kept during the update.`,
      notesDefault: data => `Improvements and bug fixes. ${data} are fully kept during the update.`,
      skip: 'Skip version', later: 'Later',
      updateNow: 'Update & restart now', download: 'Download new version',
      pickLocal: f => `Choose an already downloaded ${f}`,
      failTitle: app => `Update ${app}`,
      failText: 'The update check didn’t work just now – usually the internet connection was briefly gone. You can try again or download the latest version directly:',
      recheck: '↻ Check for updates again', directLatest: '⤓ Download latest version directly',
      thenInstall: f => `Then: install the downloaded ${f}`, close: 'Close',
      direct: '⤓ Download directly', installDownloaded: 'Install downloaded DMG',
      starting: 'Starting update…', startDownload: 'Starting download…', updating: 'Updating…',
      installing: 'Installing & restarting…', loading: 'Downloading update…', failed: 'Update failed.', retry: 'Try again',
      skipped: v => `Version v${v} will be skipped`, downloadStarted: 'Download started – then use “Install downloaded DMG”'
    }
  };

  const DEFAULTS = {
    repo: '',                       // 'owner/repo' (Pflicht)
    appName: 'App',                 // Name der App / der DMG-Datei
    assetName: null,                // Standard: `${appName}.dmg`
    dataNoun: { de: 'Deine Daten', en: 'Your data' },   // „Deine Rezepte“, „Your notes“ …
    pillContainer: 'body',          // wohin der Hinweis „Update verfügbar“ eingefügt wird
    versionChip: true,              // Versions-Chip neben dem Hinweis anzeigen
    versionTargets: [],             // weitere Elemente, deren Text auf „vX.Y.Z“ gesetzt wird
    statusTarget: null,             // Element für Statustext (z. B. in den Einstellungen)
    storagePrefix: 'uf',            // localStorage-Präfix
    lang: () => ((navigator.language || 'de').toLowerCase().startsWith('de') ? 'de' : 'en'),
    liveIntervalMs: 10 * 60 * 1000, // während die App läuft
    focusIntervalMs: 5 * 60 * 1000, // beim Zurückkehren ins Fenster
    retryMs: 5 * 60 * 1000,         // nach Fehler
    startDelayMs: 1200,
    isModalOpen: null,              // Funktion → true, wenn gerade ein anderer Dialog offen ist
    toast: null                     // eigene Toast-Funktion (sonst eingebaute)
  };

  let o = null;
  let lastInfo = null;
  const auto = { lastCheck: 0, lastOk: false, pending: false, retryTimer: null, started: false, reason: '' };

  const native = name => global.webkit && global.webkit.messageHandlers && global.webkit.messageHandlers[name];
  const t = () => TEXTS[o.lang() === 'en' ? 'en' : 'de'];
  const data = () => (o.dataNoun[o.lang() === 'en' ? 'en' : 'de']);
  const key = k => `${o.storagePrefix}_${k}`;
  const ls = { get: k => { try { return localStorage.getItem(key(k)) || ''; } catch (_) { return ''; } },
               set: (k, v) => { try { localStorage.setItem(key(k), v); } catch (_) {} } };
  const esc = s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const $ = id => document.getElementById(id);
  const releasePage = () => `https://github.com/${o.repo}/releases/latest`;
  const directAsset = () => `https://github.com/${o.repo}/releases/latest/download/${o.assetName || o.appName + '.dmg'}`;

  // ---------- Version ----------
  function currentVersion() {
    const meta = document.querySelector('meta[name="app-version"]');
    return String(global.__UF_VERSION__ || (meta && meta.content) || '0.0.0').replace(/^[vV]+/, '');
  }

  function compareSemver(a, b) {
    const pa = String(a || '').replace(/^[vV]+/, '').split('-')[0].split('.').map(n => parseInt(n, 10) || 0);
    const pb = String(b || '').replace(/^[vV]+/, '').split('-')[0].split('.').map(n => parseInt(n, 10) || 0);
    for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
      const x = pa[i] || 0, y = pb[i] || 0;
      if (x !== y) return x > y ? 1 : -1;
    }
    return 0;
  }

  // ---------- kleine eigene UI ----------
  function toast(msg) {
    if (o && typeof o.toast === 'function') { o.toast(msg); return; }
    let el = $('uf-toast');
    if (!el) { el = document.createElement('div'); el.id = 'uf-toast'; el.className = 'uf-toast'; document.body.appendChild(el); }
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toast.timer);
    toast.timer = setTimeout(() => el.classList.remove('show'), 2600);
  }

  function setStatus(text) {
    const el = o.statusTarget && document.querySelector(o.statusTarget);
    if (el) el.textContent = text;
  }

  function syncVersionLabels(v) {
    v = v || currentVersion();
    const chip = $('uf-version');
    if (chip) chip.textContent = 'v' + v;
    (o.versionTargets || []).forEach(sel => document.querySelectorAll(sel).forEach(el => { el.textContent = 'v' + v; }));
  }

  function buildChrome() {
    const host = document.querySelector(o.pillContainer) || document.body;
    if (!$('uf-pill')) {
      if (o.versionChip) {
        const chip = document.createElement('button');
        chip.type = 'button'; chip.id = 'uf-version'; chip.className = 'uf-version-chip';
        chip.title = t().chipTitle;
        chip.addEventListener('click', () => (lastInfo && lastInfo.ok && lastInfo.updateAvailable ? openModal(lastInfo) : check({ manual: true })));
        host.appendChild(chip);
      }
      const pill = document.createElement('button');
      pill.type = 'button'; pill.id = 'uf-pill'; pill.className = 'uf-pill'; pill.hidden = true;
      pill.title = t().pillTitle;
      pill.innerHTML = '<span class="uf-dot"></span><span id="uf-pill-label"></span>';
      pill.addEventListener('click', () => (lastInfo ? openModal(lastInfo) : check({ manual: true })));
      host.appendChild(pill);
    }
    if (!$('uf-modal')) {
      const m = document.createElement('div');
      m.id = 'uf-modal'; m.className = 'uf-modal'; m.hidden = true;
      m.innerHTML = '<div class="uf-backdrop" data-uf-close></div><div class="uf-card" id="uf-card" role="dialog" aria-modal="true"></div>';
      m.addEventListener('click', e => { if (e.target.closest('[data-uf-close]')) closeModal(); });
      document.addEventListener('keydown', e => { if (e.key === 'Escape' && !m.hidden) closeModal(); });
      document.body.appendChild(m);
    }
    syncVersionLabels();
  }

  function closeModal() { const m = $('uf-modal'); if (m) m.hidden = true; }
  function modalOpen() { const m = $('uf-modal'); return (m && !m.hidden) || (typeof o.isModalOpen === 'function' && o.isModalOpen()); }

  function openExternal(url) {
    const h = native('nativeOpenURL');
    if (h) h.postMessage(url); else global.open(url, '_blank', 'noopener');
  }

  // ---------- Prüfen ----------
  function check(opts) {
    opts = opts || {};
    const manual = !!opts.manual;
    auto.lastCheck = Date.now();
    auto.pending = true;
    if (manual) setStatus(t().checking);
    const token = ls.get('github_token');
    const h = native('nativeCheckUpdate');
    if (h) { h.postMessage({ manual, token, simulatedCurrentVersion: opts.simulatedCurrentVersion || '' }); return; }

    // Browser: GitHub-API direkt (öffentliches Repo oder Token)
    const local = opts.simulatedCurrentVersion || currentVersion();
    const headers = { Accept: 'application/vnd.github+json' };
    if (token) headers.Authorization = `Bearer ${token}`;
    fetch(`https://api.github.com/repos/${o.repo}/releases/latest`, { headers })
      .then(r => (r.ok ? r.json() : Promise.reject(r.status)))
      .then(j => {
        const tag = j.tag_name || '';
        const latest = tag.replace(/^[vV]+/, '');
        const asset = (j.assets || []).find(a => /\.dmg$/i.test(a.name || ''));
        onCheckResult({
          ok: true, manual, updateAvailable: compareSemver(latest, local) > 0, currentVersion: local, latestVersion: latest,
          tagName: tag, releaseName: j.name || tag, releaseNotes: j.body || '', htmlUrl: j.html_url || releasePage(),
          assetBrowserUrl: asset ? asset.browser_download_url : directAsset()
        });
      })
      .catch(status => onCheckResult({ ok: false, manual, authRequired: [401, 403, 404].includes(status), currentVersion: local }));
  }

  function onCheckResult(res) {
    if (!res || !o) return;
    lastInfo = res;
    auto.pending = false;
    auto.lastOk = !!res.ok;
    if (!res.ok && !res.manual) scheduleRetry();
    const cur = res.currentVersion || currentVersion();
    syncVersionLabels(cur);
    const pill = $('uf-pill'), chip = $('uf-version');

    if (res.ok && res.updateAvailable) {
      const skipped = ls.get('skipped_version');
      setStatus(t().statusNew(res.latestVersion));
      if (pill && (res.manual || skipped !== res.latestVersion)) {
        $('uf-pill-label').textContent = t().pill(res.latestVersion);
        pill.hidden = false;
        if (chip) chip.classList.add('outdated');
      }
      if (res.manual) openModal(res);
      else if (auto.reason === 'start') announceOnce(res, skipped);   // Start: Dialog einmal pro Version
      else announceQuietly(res, skipped);                            // während der Nutzung: nur Hinweis + Toast
    } else if (res.ok) {
      if (pill) pill.hidden = true;
      if (chip) { chip.classList.remove('outdated'); chip.title = t().chipTitleOk(cur); }
      setStatus(t().statusOk(cur));
      if (res.manual) toast(t().upToDate(o.appName, cur));
    } else {
      setStatus(t().statusError(o.appName));
      if (res.manual) openModal(res);
    }
  }

  function announceOnce(res, skipped) {
    if (skipped === res.latestVersion || ls.get('notified_version') === res.latestVersion) return;
    const show = () => {
      if (modalOpen()) { setTimeout(show, 1500); return; }   // nicht über „Was ist neu“ o. Ä. legen
      ls.set('notified_version', res.latestVersion);
      openModal(res);
    };
    show();
  }

  function announceQuietly(res, skipped) {
    if (skipped === res.latestVersion || ls.get('notified_version') === res.latestVersion) return;
    ls.set('notified_version', res.latestVersion);
    toast(t().quietNew(res.latestVersion));
  }

  // ---------- Automatik ----------
  const online = () => navigator.onLine !== false;

  function autoCheck(reason) {
    if (auto.pending && Date.now() - auto.lastCheck < 30000) return;
    if (!online()) return;
    clearTimeout(auto.retryTimer);
    auto.reason = reason;
    check({ manual: false });
  }

  function scheduleRetry() {
    clearTimeout(auto.retryTimer);
    auto.retryTimer = setTimeout(() => autoCheck('retry'), o.retryMs);
  }

  function startAutoCheck() {
    if (auto.started) return;
    auto.started = true;
    setTimeout(() => { if (online()) autoCheck('start'); else setStatus(t().statusOffline); }, o.startDelayMs);
    global.addEventListener('online', () => { if (!auto.lastOk || Date.now() - auto.lastCheck > o.focusIntervalMs) autoCheck('online'); });
    document.addEventListener('visibilitychange', () => { if (!document.hidden && Date.now() - auto.lastCheck > o.focusIntervalMs) autoCheck('focus'); });
    global.addEventListener('focus', () => { if (Date.now() - auto.lastCheck > o.focusIntervalMs) autoCheck('focus'); });
    setInterval(() => { if (Date.now() - auto.lastCheck >= o.liveIntervalMs - 1000) autoCheck('interval'); }, 60 * 1000);
  }

  // ---------- Fortschritt (von der Mac-App) ----------
  function onProgress(p) {
    if (!p) return;
    const wrap = $('uf-progress'), fill = $('uf-fill'), txt = $('uf-text'), pct = $('uf-pct'), btn = $('uf-start');
    if (wrap) wrap.hidden = false;
    if (p.stage === 'error') {
      if (txt) { txt.textContent = '⚠︎ ' + (p.message || t().failed); txt.classList.add('error'); }
      if (btn) { btn.disabled = false; btn.textContent = t().retry; }
      const fb = $('uf-fallback'); if (fb) fb.hidden = false;
      return;
    }
    const v = Math.max(0, Math.min(100, Number(p.percent || 0)));
    if (fill) fill.style.width = v + '%';
    if (pct) pct.textContent = v + ' %';
    if (txt) { txt.classList.remove('error'); txt.textContent = p.message || t().updating; }
    if (btn) { btn.disabled = true; btn.textContent = v >= 85 ? t().installing : t().loading; }
  }

  function installLocal(useDownloads) {
    const h = native('nativeInstallLocalDMG');
    if (h) h.postMessage({ useDownloads: !!useDownloads }); else openExternal(directAsset());
  }

  // ---------- Dialog ----------
  function openModal(info) {
    info = info || lastInfo || { ok: false, currentVersion: currentVersion() };
    const T = t(), card = $('uf-card');
    const cur = info.currentVersion || currentVersion(), latest = info.latestVersion || '';
    const isNative = !!native('nativePerformUpdate');
    const file = o.assetName || o.appName + '.dmg';
    const notes = (info.releaseNotes || '').trim() || T.notesDefault(data());
    const progress = `
      <div class="uf-progress" id="uf-progress" hidden>
        <div class="uf-progress-row"><span id="uf-text">${esc(T.startDownload)}</span><span id="uf-pct">0 %</span></div>
        <div class="uf-bar"><div class="uf-fill" id="uf-fill"></div></div>
      </div>
      <div class="uf-fallback" id="uf-fallback" hidden>
        <button type="button" class="uf-btn" data-uf="direct">${esc(T.direct)}</button>
        ${isNative ? `<button type="button" class="uf-btn" data-uf="downloads">${esc(T.installDownloaded)}</button>` : ''}
      </div>`;

    if (info.ok && info.updateAvailable) {
      card.innerHTML = `
        <div class="uf-head"><h2>${esc(T.title)}</h2><button type="button" class="uf-x" data-uf-close aria-label="${esc(T.close)}">✕</button></div>
        <div class="uf-body">
          <p>${T.intro(esc(latest), esc(cur), esc(data()))}</p>
          <div class="uf-notes">${esc(notes)}</div>
          ${progress}
        </div>
        <div class="uf-foot">
          <button type="button" class="uf-btn uf-ghost" data-uf="skip">${esc(T.skip)}</button>
          <span class="uf-spacer"></span>
          <button type="button" class="uf-btn uf-ghost" data-uf-close>${esc(T.later)}</button>
          <button type="button" class="uf-btn uf-primary" id="uf-start">${esc(isNative ? T.updateNow : T.download)}</button>
        </div>
        ${isNative ? `<div class="uf-subfoot"><button type="button" class="uf-link" data-uf="local">${esc(T.pickLocal(file))}</button></div>` : ''}`;
    } else {
      card.innerHTML = `
        <div class="uf-head"><h2>${esc(T.failTitle(o.appName))}</h2><button type="button" class="uf-x" data-uf-close aria-label="${esc(T.close)}">✕</button></div>
        <div class="uf-body">
          <p>${esc(T.failText)}</p>
          ${progress}
          <div class="uf-stack">
            <button type="button" class="uf-btn uf-primary" data-uf="recheck">${esc(T.recheck)}</button>
            <button type="button" class="uf-btn" data-uf="direct">${esc(T.directLatest)}</button>
            ${isNative ? `<button type="button" class="uf-btn" data-uf="downloads">${esc(T.thenInstall(file))}</button>` : ''}
          </div>
        </div>
        <div class="uf-foot"><span class="uf-spacer"></span><button type="button" class="uf-btn uf-ghost" data-uf-close>${esc(T.close)}</button></div>`;
    }

    const start = $('uf-start');
    if (start) start.addEventListener('click', () => {
      const h = native('nativePerformUpdate');
      if (h) {
        onProgress({ stage: 'downloading', percent: 5, message: T.starting });
        h.postMessage({ tagName: info.tagName || '', assetApiUrl: info.assetApiUrl || '', assetBrowserUrl: info.assetBrowserUrl || '', token: ls.get('github_token') });
      } else {
        openExternal(info.assetBrowserUrl || directAsset());
      }
    });
    card.querySelectorAll('[data-uf]').forEach(b => b.addEventListener('click', () => {
      const a = b.dataset.uf;
      if (a === 'skip') { ls.set('skipped_version', latest); $('uf-pill').hidden = true; toast(T.skipped(latest)); closeModal(); }
      else if (a === 'local') installLocal(false);
      else if (a === 'downloads') installLocal(true);
      else if (a === 'direct') { openExternal(info.assetBrowserUrl || directAsset()); toast(T.downloadStarted); }
      else if (a === 'recheck') { closeModal(); check({ manual: true }); }
    }));
    $('uf-modal').hidden = false;
  }

  // ---------- Start ----------
  function init(options) {
    o = Object.assign({}, DEFAULTS, options || {});
    if (!o.repo) throw new Error('UpdateFeature.init: „repo“ fehlt (owner/repo)');
    const go = () => { buildChrome(); if (o.autoCheck !== false) startAutoCheck(); };
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
    return global.UpdateFeature;
  }

  global.UpdateFeature = {
    init, check, onCheckResult, onProgress, openModal, toast, currentVersion, compareSemver, syncVersionLabels,
    /** Für Tests: Ergebnis so simulieren, als wäre die installierte Version älter */
    simulate: v => check({ manual: true, simulatedCurrentVersion: v || '0.0.1' })
  };
})(window);
