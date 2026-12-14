/*
 * DockFix – Statusfenster.
 * Zeigt Monitore (mit Auswahl von Auflösung und Hz), Profile, Sparmodus-Einstellungen und das Protokoll. Daten kommen von der Mac-App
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
  let lastDisplays = '', lastProfiles = '';
  const pendingDelete = new Set();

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

    // Tabelle nur neu aufbauen, wenn sich etwas geändert hat – sonst klappt eine offene Auswahl zu.
    const displaysSig = JSON.stringify([s.displays || [], s.switchedOff || []]);
    if (displaysSig !== lastDisplays) {
      lastDisplays = displaysSig;
      renderDisplays(s.displays || [], s.switchedOff || [], s.canSwitch !== false);
    }
    const over = (s.displays || []).some(d => !d.builtin && (d.modes || []).some(m => m.id === d.mode && m.overLimit));
    $('mode-hint').textContent = over && !s.activeProfile
      ? '⚠︎ Ein Monitor läuft über der Sparmodus-Grenze. Ohne Profil setzt DockFix ihn beim nächsten Ereignis (z. B. Zuklappen) wieder zurück – speichere die Einstellung als Profil, damit sie bleibt.'
      : '';

    const profilesSig = JSON.stringify(s.profiles || []);
    if (profilesSig !== lastProfiles) {
      lastProfiles = profilesSig;
      renderProfiles(s.profiles || []);
    }
    $('sparmodus-profile-hint').textContent = s.activeProfile
      ? `Profil „${s.activeProfile}“ ist aktiv – der Sparmodus gilt nur für Monitore, die nicht im Profil sind.` : '';

    const total = (s.displays || []).filter(d => !d.builtin).reduce((a, d) => a + d.gbps, 0);
    $('total-gbps').textContent = total > 0 ? `${fmt(total)} Gbit/s` : '–';

    const c = s.config || {};
    setSelect('maxRefreshHz', Math.round(c.maxRefreshHz || 60));
    setSelect('maxResolution', c.maxResolution || '');
    setSelect('minExternalDisplays', c.minExternalDisplays || 2);
    form.elements.autoRecover.checked = !!c.autoRecover;
    form.elements.resyncAfterLidClose.checked = c.resyncAfterLidClose !== false;
    form.elements.allowDisplaySleep.checked = !!c.allowDisplaySleep;
    $('login-item').checked = s.loginItem === 'enabled';
    $('login-hint').textContent = s.loginItem === 'requiresApproval'
      ? '– bitte unter Systemeinstellungen → Allgemein → Anmeldeobjekte erlauben' : '';

    const log = $('log');
    const atBottom = log.scrollHeight - log.scrollTop - log.clientHeight < 20;
    log.innerHTML = (s.log || []).map(line => {
      const cls = /AUSSETZER|fehlgeschlagen|Gebe .* auf/.test(line) ? 'bad' : /Wiederhergestellt|Sparmodus:|Profil „/.test(line) ? 'good' : /Deckel/.test(line) ? 'lid' : '';
      return cls ? `<span class="${cls}">${esc(line)}</span>` : esc(line);
    }).join('\n') || 'Noch keine Einträge.';
    if (atBottom) log.scrollTop = log.scrollHeight;
    rendering = false;
  }

  /** An/Aus-Schalter für einen externen Monitor. */
  function powerSwitch(d, on) {
    return `<label class="switch" title="${on ? 'Monitor abschalten' : 'Monitor einschalten'}">
      <input type="checkbox" data-power="${esc(d.key)}"${on ? ' checked' : ''} aria-label="${esc(d.name)} an/aus">
      <span class="slider"></span></label>`;
  }

  function renderDisplays(displays, switchedOff, canSwitch) {
    const rows = displays.map(d => {
      let setting = esc(d.label);
      if (!d.builtin && d.modes && d.modes.length) {
        const options = d.modes.map(m =>
          `<option value="${esc(m.id)}"${m.id === d.mode ? ' selected' : ''}>${esc(m.label)}${m.overLimit ? ' ⚠︎' : ''}</option>`).join('');
        setting = `<select class="mode-select" data-key="${esc(d.key)}" aria-label="Auflösung und Hz für ${esc(d.name)}">${options}</select>
          <div class="rebuild">
            <label class="check small"><input type="checkbox" data-rebuild-key="${esc(d.key)}"${d.rebuild ? ' checked' : ''}> Nach dem Zuklappen Signal neu aufbauen</label>
            <button class="link" type="button" data-rebuild-now="${esc(d.key)}" title="Kurz andere Hz-Zahl, dann zurück – hilft bei „kein Signal“">jetzt</button>
          </div>
          <div class="rebuild">
            <button class="link" type="button" data-block="${esc(d.key)}" title="Sperrt den aktuellen Modus und schaltet zurück">Bleibt schwarz? Modus sperren</button>
            ${(d.blocked || []).length ? `<span class="hint blocked">Gesperrt: ${d.blocked.map(b =>
              `${esc(b.label)} <button class="link" type="button" data-unblock="${esc(d.key)}" data-mode="${esc(b.id)}">entsperren</button>`).join(', ')}</span>` : ''}
          </div>`;
      }
      return `<tr class="${d.builtin ? 'muted' : ''}">
        <td><div class="name-cell">${!d.builtin && canSwitch ? powerSwitch(d, true) : ''}<span>${esc(d.name)}</span>${d.builtin ? '<span class="tag">intern</span>' : ''}</div></td>
        <td>${setting}</td>
        <td class="num">${fmt(d.gbps)} Gbit/s</td>
      </tr>`;
    }).join('') + switchedOff.map(d => `<tr class="off">
        <td><div class="name-cell">${powerSwitch(d, false)}<span>${esc(d.name)}</span></div></td>
        <td class="hint-cell">Abgeschaltet – mit dem Schalter wieder einschalten</td>
        <td class="num">–</td>
      </tr>`).join('');
    $('display-rows').innerHTML = rows || '<tr class="muted"><td colspan="3">Keine Monitore gefunden.</td></tr>';
  }

  function renderProfiles(profiles) {
    if (!profiles.length) {
      $('profiles').innerHTML = '<p class="hint empty">Noch kein Profil. Stelle Auflösung und Hz oben ein und speichere sie unten als Profil.</p>';
      return;
    }
    $('profiles').innerHTML = profiles.map(p => `
      <div class="profile${p.active ? ' active' : ''}">
        <div class="profile-main">
          <strong>${esc(p.name)}</strong>${p.active ? '<span class="tag on">aktiv</span>' : ''}${p.available ? '' : '<span class="tag">Monitore nicht verbunden</span>'}
          <div class="hint">${(p.summary || []).map(esc).join(' · ')}</div>
        </div>
        <label class="check small"><input type="checkbox" data-profile-auto="${esc(p.name)}"${p.auto ? ' checked' : ''}> automatisch</label>
        <div class="actions">
          <button class="btn" data-profile="applyProfile" data-name="${esc(p.name)}"${p.available ? '' : ' disabled'}>Anwenden</button>
          <button class="btn" data-profile="saveProfile" data-name="${esc(p.name)}" title="Mit der aktuellen Einstellung überschreiben">Aktualisieren</button>
          <button class="btn danger" data-profile="deleteProfile" data-name="${esc(p.name)}">Löschen</button>
        </div>
      </div>`).join('');
  }

  // Auflösung/Hz direkt im Fenster ändern
  $('display-rows').addEventListener('change', e => {
    const sel = e.target.closest('.mode-select');
    if (sel) send('setMode', { key: sel.dataset.key, mode: sel.value });
    const power = e.target.closest('[data-power]');
    if (power) {
      // Neu zeichnen, sobald die App antwortet – auch wenn sie das Abschalten ablehnt (letzter Bildschirm).
      lastDisplays = '';
      send(power.checked ? 'switchOn' : 'switchOff', { key: power.dataset.power });
    }
    const box = e.target.closest('[data-rebuild-key]');
    if (box) send('setRebuild', { key: box.dataset.rebuildKey, enabled: box.checked });
  });
  $('display-rows').addEventListener('click', e => {
    const btn = e.target.closest('[data-rebuild-now]');
    if (btn) send('rebuildNow', { key: btn.dataset.rebuildNow });
    const block = e.target.closest('[data-block]');
    if (block) send('blockMode', { key: block.dataset.block });
    const unblock = e.target.closest('[data-unblock]');
    if (unblock) send('unblockMode', { key: unblock.dataset.unblock, mode: unblock.dataset.mode });
  });

  // Profile
  $('new-profile').addEventListener('submit', e => {
    e.preventDefault();
    const input = e.target.elements.name;
    const name = input.value.trim();
    if (!name) { input.focus(); input.classList.add('invalid'); return; }
    input.classList.remove('invalid');
    send('saveProfile', { name });
    input.value = '';
  });
  $('new-profile').elements.name.addEventListener('input', e => e.target.classList.remove('invalid'));

  $('profiles').addEventListener('change', e => {
    const box = e.target.closest('[data-profile-auto]');
    if (box) send('profileAuto', { name: box.dataset.profileAuto, enabled: box.checked });
  });

  $('profiles').addEventListener('click', e => {
    const btn = e.target.closest('[data-profile]');
    if (!btn || btn.disabled) return;
    const name = btn.dataset.name;
    if (btn.dataset.profile === 'deleteProfile' && !pendingDelete.has(name)) {
      // Zweimal klicken zum Löschen (JavaScript-Dialoge gibt es im App-Fenster nicht)
      pendingDelete.add(name);
      btn.textContent = 'Wirklich löschen?';
      setTimeout(() => { pendingDelete.delete(name); if (btn.isConnected) btn.textContent = 'Löschen'; }, 3000);
      return;
    }
    pendingDelete.delete(name);
    send(btn.dataset.profile, { name });
  });

  form.addEventListener('change', e => {
    if (rendering) return;
    if (e.target.id === 'login-item') { send('loginItem', { enabled: e.target.checked }); return; }
    send('saveConfig', {
      maxRefreshHz: Number(form.elements.maxRefreshHz.value),
      maxResolution: form.elements.maxResolution.value,
      minExternalDisplays: Number(form.elements.minExternalDisplays.value),
      autoRecover: form.elements.autoRecover.checked,
      resyncAfterLidClose: form.elements.resyncAfterLidClose.checked,
      allowDisplaySleep: form.elements.allowDisplaySleep.checked
    });
  });

  document.addEventListener('click', e => {
    const btn = e.target.closest('[data-action]');
    if (btn) send(btn.dataset.action);
  });

  // Info: „Was macht DockFix?“
  const info = $('info');
  function showInfo() { info.hidden = false; }
  function hideInfo() { info.hidden = true; }
  $('info-open').addEventListener('click', showInfo);
  info.addEventListener('click', e => { if (e.target.closest('[data-info-close]')) hideInfo(); });
  $('info-whatsnew').addEventListener('click', () => { hideInfo(); WhatsNew.show(true); });
  document.addEventListener('keydown', e => { if (e.key === 'Escape' && !info.hidden) hideInfo(); });

  global.DockFixUI = { render, showInfo };

  // ---------- UpdateFeature ----------
  WhatsNew.init({ appName: 'DockFix', icon: 'img/icon-128.png', changelog: global.APP_CHANGELOG, storageKey: 'dockfix_whatsnew_seen' });
  UpdateFeature.init({
    repo: 'cookiegeschmack/DockFix',
    appName: 'DockFix',
    dataNoun: { de: 'Deine Einstellungen', en: 'Your settings' },
    pillContainer: '#topbar',
    statusTarget: '#update-status',
    storagePrefix: 'dockfix',
    lang: () => 'de',
    isModalOpen: () => WhatsNew.isOpen() || !$('info').hidden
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
