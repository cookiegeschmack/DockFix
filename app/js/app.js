/*
 * DockFix – Statusfenster.
 * Zeigt Monitore, Sparmodus-Einstellungen und das Protokoll. Daten kommen von der Mac-App
 * (DockFixUI.render), Aktionen gehen über window.webkit.messageHandlers.dockfix zurück.
 */
(function (global) {
  'use strict';

  const native = global.webkit && global.webkit.messageHandlers && global.webkit.messageHandlers.dockfix;
  const send = (action, data) => { if (native) native.postMessage(Object.assign({ action }, data || {})); };
  const $ = id => document.getElementById(id);
  const esc = s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const fmt = n => (Math.round(n * 10) / 10).toLocaleString('de-DE', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  const form = $('settings');
  let rendering = false;

  function setSelect(name, value) {
    const el = form.elements[name];
    const v = String(value);
    if (![...el.options].some(o => o.value === v)) el.add(new Option(v, v));   // eigener Wert aus der Datei
    el.value = v;
  }

  function render(s) {
    rendering = true;
    $('status-line').textContent = s.statusLine || '';
    $('dropout-banner').hidden = !s.inDropout;

    const rows = (s.displays || []).map(d => `
      <tr class="${d.builtin ? 'muted' : ''}">
        <td>${esc(d.name)}${d.builtin ? '<span class="tag">intern</span>' : ''}</td>
        <td>${esc(d.look)}</td>
        <td>${esc(d.signal)}${d.hidpi ? '<span class="tag">HiDPI</span>' : ''}</td>
        <td>${esc(d.hz)}</td>
        <td class="num">${fmt(d.gbps)} Gbit/s</td>
      </tr>`).join('');
    $('display-rows').innerHTML = rows || '<tr class="muted"><td colspan="5">Keine Monitore gefunden.</td></tr>';
    const total = (s.displays || []).filter(d => !d.builtin).reduce((a, d) => a + d.gbps, 0);
    $('total-gbps').textContent = total > 0 ? `${fmt(total)} Gbit/s` : '–';

    const c = s.config || {};
    setSelect('maxRefreshHz', Math.round(c.maxRefreshHz || 60));
    setSelect('maxResolution', c.maxResolution || '');
    setSelect('minExternalDisplays', c.minExternalDisplays || 2);
    form.elements.autoRecover.checked = !!c.autoRecover;
    form.elements.resyncAfterLidClose.checked = c.resyncAfterLidClose !== false;
    $('login-item').checked = s.loginItem === 'enabled';
    $('login-hint').textContent = s.loginItem === 'requiresApproval'
      ? '– bitte unter Systemeinstellungen → Allgemein → Anmeldeobjekte erlauben' : '';

    const log = $('log');
    const atBottom = log.scrollHeight - log.scrollTop - log.clientHeight < 20;
    log.innerHTML = (s.log || []).map(line => {
      const cls = /AUSSETZER|fehlgeschlagen|Gebe .* auf/.test(line) ? 'bad' : /Wiederhergestellt|Sparmodus:/.test(line) ? 'good' : /Deckel/.test(line) ? 'lid' : '';
      return cls ? `<span class="${cls}">${esc(line)}</span>` : esc(line);
    }).join('\n') || 'Noch keine Einträge.';
    if (atBottom) log.scrollTop = log.scrollHeight;
    rendering = false;
  }

  form.addEventListener('change', e => {
    if (rendering) return;
    if (e.target.id === 'login-item') { send('loginItem', { enabled: e.target.checked }); return; }
    send('saveConfig', {
      maxRefreshHz: Number(form.elements.maxRefreshHz.value),
      maxResolution: form.elements.maxResolution.value,
      minExternalDisplays: Number(form.elements.minExternalDisplays.value),
      autoRecover: form.elements.autoRecover.checked,
      resyncAfterLidClose: form.elements.resyncAfterLidClose.checked
    });
  });

  document.addEventListener('click', e => {
    const btn = e.target.closest('[data-action]');
    if (btn) send(btn.dataset.action);
  });

  global.DockFixUI = { render };

  // ---------- UpdateFeature ----------
  WhatsNew.init({ appName: 'DockFix', changelog: global.APP_CHANGELOG, storageKey: 'dockfix_whatsnew_seen' });
  UpdateFeature.init({
    repo: 'cookiegeschmack/DockFix',
    appName: 'DockFix',
    dataNoun: { de: 'Deine Einstellungen', en: 'Your settings' },
    pillContainer: '#topbar',
    statusTarget: '#update-status',
    storagePrefix: 'dockfix',
    lang: () => 'de',
    isModalOpen: () => WhatsNew.isOpen()
  });

  // Die App läuft meist ohne sichtbares Fenster. Ergebnisse der Update-Suche deshalb auch an die
  // Mac-App melden: Menüpunkt „Update installieren“, beim ersten Mal pro Version Fenster zeigen.
  const originalResult = UpdateFeature.onCheckResult;
  UpdateFeature.onCheckResult = function (res) {
    originalResult(res);
    if (!res || !res.ok) return;
    if (res.updateAvailable) {
      let skipped = '';
      try { skipped = localStorage.getItem('dockfix_skipped_version') || ''; } catch (_) {}
      send('updateAvailable', { version: res.latestVersion, announce: !res.manual && skipped !== res.latestVersion });
    } else {
      send('upToDate');
    }
  };

  // Nach einem Update zeigt „Was ist neu?“ sich selbst – dann auch das Fenster öffnen.
  setTimeout(() => { if (WhatsNew.isOpen()) send('showWindow'); }, 900);

  send('state');
})(window);
