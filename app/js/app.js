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
  let lastDisplays = '', lastProfiles = '', lastLayout = '';
  let selectedKey = null, dragging = false, audio = { outputs: [], inputs: [] };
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

    const layoutSig = JSON.stringify(s.layout || []);
    if (layoutSig !== lastLayout && !dragging) {
      lastLayout = layoutSig;
      layout = s.layout || [];
      renderLayout();
    }

    audio = s.audio || audio;
    const profilesSig = JSON.stringify([s.profiles || [], audio.outputs, audio.inputs]);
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
    form.elements.confirmChanges.checked = c.confirmSeconds !== 0;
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
          <div class="profile-audio">
            ${audioSelect(p, false)}
            ${audioSelect(p, true)}
          </div>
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

  /** Auswahl für Tonausgabe bzw. Mikrofon eines Profils. */
  function audioSelect(p, input) {
    const chosen = input ? p.audioInput : p.audioOutput;
    const list = input ? audio.inputs : audio.outputs;
    let options = `<option value="">unverändert</option>` + list.map(d =>
      `<option value="${esc(d.uid)}"${chosen && chosen.uid === d.uid ? ' selected' : ''}>${esc(d.name)}</option>`).join('');
    if (chosen && !list.some(d => d.uid === chosen.uid)) {
      options += `<option value="${esc(chosen.uid)}" selected>${esc(chosen.name)} (nicht verbunden)</option>`;
    }
    return `<label class="audio-pick">${input ? '🎙️ Mikrofon' : '🔊 Ton'}
      <select data-audio-profile="${esc(p.name)}" data-input="${input ? '1' : ''}">${options}</select></label>`;
  }

  $('profiles').addEventListener('change', e => {
    const pick = e.target.closest('[data-audio-profile]');
    if (pick) send('profileAudio', { name: pick.dataset.audioProfile, input: !!pick.dataset.input, uid: pick.value });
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
      allowDisplaySleep: form.elements.allowDisplaySleep.checked,
      confirmSeconds: form.elements.confirmChanges.checked ? 30 : 0
    });
  });

  document.addEventListener('click', e => {
    const btn = e.target.closest('[data-action]');
    if (btn) send(btn.dataset.action);
  });

  // ── Anordnung: Bildschirme als Kacheln, verschiebbar ──────────────────────
  let layout = [];
  let view = null;  // { scale, minX, minY, offX, offY }

  function renderLayout() {
    const box = $('arrangement');
    if (!layout.length) { box.innerHTML = '<p class="hint empty">Keine Bildschirme gefunden.</p>'; updateMainButton(); return; }
    const W = box.clientWidth || 600, H = 240, pad = 12;
    const minX = Math.min(...layout.map(d => d.x)), minY = Math.min(...layout.map(d => d.y));
    const maxX = Math.max(...layout.map(d => d.x + d.w)), maxY = Math.max(...layout.map(d => d.y + d.h));
    // Platz lassen, damit man Kacheln auch an den Rand ziehen kann
    const scale = Math.min((W - 2 * pad) / ((maxX - minX) * 1.3), (H - 2 * pad) / ((maxY - minY) * 1.12));
    const offX = (W - (maxX - minX) * scale) / 2, offY = (H - (maxY - minY) * scale) / 2;
    view = { scale, minX, minY, offX, offY };
    box.style.height = H + 'px';
    if (!layout.some(d => d.key === selectedKey)) selectedKey = null;
    box.innerHTML = layout.map(d => `
      <div class="screen-tile${d.main ? ' main' : ''}${d.key === selectedKey ? ' selected' : ''}" data-key="${esc(d.key)}"
           style="left:${offX + (d.x - minX) * scale + 1}px; top:${offY + (d.y - minY) * scale + 1}px; width:${d.w * scale - 2}px; height:${d.h * scale - 2}px"
           title="${esc(d.name)} – ${esc(d.label)}${d.main ? ' (Hauptbildschirm)' : ''}">
        <span class="tile-name">${d.main ? '★ ' : ''}${esc(d.builtin ? 'MacBook' : d.name)}</span>
        <span class="tile-size">${esc(d.label)}</span>
      </div>`).join('');
    updateMainButton();
  }

  function updateMainButton() {
    const d = layout.find(x => x.key === selectedKey);
    $('make-main').disabled = !d || d.main;
  }

  /** Bildschirm an andere anlegen: nächste Position, an der er an einem anderen anliegt und nichts überlappt. */
  function snap(d, px, py) {
    const others = layout.filter(o => o.key !== d.key);
    const tol = 12 / view.scale;  // Kanten in der Nähe bündig ausrichten
    const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
    const align = (v, starts) => { for (const s of starts) if (Math.abs(v - s) < tol) return s; return v; };
    const overlaps = (x, y) => others.some(o => x < o.x + o.w && x + d.w > o.x && y < o.y + o.h && y + d.h > o.y);
    const candidates = [];
    for (const o of others) {
      const vy = align(clamp(py, o.y - d.h + 1, o.y + o.h - 1), [o.y, o.y + o.h - d.h]);
      const vx = align(clamp(px, o.x - d.w + 1, o.x + o.w - 1), [o.x, o.x + o.w - d.w]);
      candidates.push([o.x + o.w, vy], [o.x - d.w, vy], [vx, o.y + o.h], [vx, o.y - d.h]);
    }
    let best = null, bestDist = Infinity;
    for (const [x, y] of candidates) {
      if (overlaps(x, y)) continue;
      const dist = Math.hypot(x - px, y - py);
      if (dist < bestDist) { best = [x, y]; bestDist = dist; }
    }
    return best ? best.map(Math.round) : null;
  }

  $('arrangement').addEventListener('pointerdown', e => {
    const tile = e.target.closest('.screen-tile');
    if (!tile || !view) return;
    const d = layout.find(x => x.key === tile.dataset.key);
    if (!d) return;
    selectedKey = d.key;
    document.querySelectorAll('.screen-tile').forEach(t => t.classList.toggle('selected', t === tile));
    updateMainButton();
    if (layout.length < 2) return;
    const start = { x: e.clientX, y: e.clientY, left: tile.offsetLeft, top: tile.offsetTop };
    let moved = false;
    tile.setPointerCapture(e.pointerId);
    dragging = true;
    const move = ev => {
      const dx = ev.clientX - start.x, dy = ev.clientY - start.y;
      if (!moved && Math.hypot(dx, dy) < 4) return;
      moved = true;
      tile.classList.add('dragging');
      tile.style.left = start.left + dx + 'px';
      tile.style.top = start.top + dy + 'px';
    };
    const up = ev => {
      tile.removeEventListener('pointermove', move);
      tile.removeEventListener('pointerup', up);
      tile.removeEventListener('pointercancel', up);
      dragging = false;
      if (!moved) return;
      const px = d.x + (ev.clientX - start.x) / view.scale, py = d.y + (ev.clientY - start.y) / view.scale;
      const target = snap(d, px, py);
      if (target && (target[0] !== d.x || target[1] !== d.y)) {
        // Vorschau an der eingerasteten Stelle, bis die App die echte Anordnung meldet
        tile.style.left = view.offX + (target[0] - view.minX) * view.scale + 'px';
        tile.style.top = view.offY + (target[1] - view.minY) * view.scale + 'px';
        lastLayout = '';
        send('moveDisplay', { key: d.key, x: target[0], y: target[1] });
      } else {
        renderLayout();
      }
    };
    tile.addEventListener('pointermove', move);
    tile.addEventListener('pointerup', up);
    tile.addEventListener('pointercancel', up);
  });
  $('arrangement').addEventListener('dblclick', e => {
    const tile = e.target.closest('.screen-tile');
    if (tile) send('makeMain', { key: tile.dataset.key });
  });
  $('make-main').addEventListener('click', () => { if (selectedKey) send('makeMain', { key: selectedKey }); });
  window.addEventListener('resize', () => { if (!dragging) renderLayout(); });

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
