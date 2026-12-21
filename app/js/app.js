/*
 * DockFix – Statusfenster.
 * Die Mac-App schickt ihren Zustand per DockFixUI.render(state); Aktionen gehen über
 * window.webkit.messageHandlers.dockfix zurück (siehe main.swift, userContentController).
 */
(function (global) {
  'use strict';

  const native = global.webkit && global.webkit.messageHandlers && global.webkit.messageHandlers.dockfix;
  const send = (action, data) => { if (native) native.postMessage(Object.assign({ action }, data || {})); };
  const $ = id => document.getElementById(id);
  const esc = s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const fmt = n => (Math.round(n * 10) / 10).toLocaleString('de-DE', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  const hzText = hz => `${Number.isInteger(hz) ? hz : hz.toLocaleString('de-DE', { maximumFractionDigits: 2 })} Hz`;
  const store = {
    get: k => { try { return localStorage.getItem('dockfix_' + k); } catch (_) { return null; } },
    set: (k, v) => { try { localStorage.setItem('dockfix_' + k, v); } catch (_) {} }
  };

  let state = {};
  let rendering = false;
  let dragging = false;
  let selectedKey = store.get('selected');
  let moreOpen = false;
  let logFilter = 'all';
  const sig = {};
  const pendingDelete = new Set();
  const changed = (name, value) => { const v = JSON.stringify(value); if (sig[name] === v) return false; sig[name] = v; return true; };

  // ── Seiten ───────────────────────────────────────────────
  const titles = { monitors: 'Monitore', profiles: 'Profile', settings: 'Einstellungen', log: 'Protokoll' };
  let page = titles[store.get('page')] ? store.get('page') : 'monitors';

  function showPage(p) {
    page = p;
    store.set('page', p);
    document.querySelectorAll('.page').forEach(el => { el.hidden = el.id !== 'page-' + p; });
    document.querySelectorAll('.nav-item[data-page]').forEach(el => el.classList.toggle('active', el.dataset.page === p));
    $('page-title').textContent = titles[p];
    if (p === 'monitors') renderLayout();
    if (p === 'log') { const log = $('log'); log.scrollTop = log.scrollHeight; }
  }
  document.querySelectorAll('.nav-item[data-page]').forEach(el => el.addEventListener('click', () => showPage(el.dataset.page)));
  document.addEventListener('keydown', e => {
    if (!e.metaKey || e.altKey || e.ctrlKey) return;
    const p = ['monitors', 'profiles', 'settings', 'log'][Number(e.key) - 1];
    if (p) { e.preventDefault(); showPage(p); }
  });
  document.querySelector('.content').addEventListener('scroll', e => {
    $('topbar').classList.toggle('scrolled', e.target.scrollTop > 4);
  });

  // ── Kurze Rückmeldung unten ──────────────────────────────
  let toastTimer;
  function toast(text) {
    const t = $('toast');
    t.textContent = text;
    t.hidden = false;
    t.style.animation = 'none'; void t.offsetWidth; t.style.animation = '';
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { t.hidden = true; }, 2600);
  }

  // ── Zustand anzeigen ─────────────────────────────────────
  function render(s) {
    rendering = true;
    state = s;
    $('status-line').textContent = s.statusLine || '';
    $('dropout-banner').hidden = !s.inDropout;
    const externals = (s.displays || []).filter(d => !d.builtin);
    const brand = $('brand-status');
    brand.className = 'brand-status' + (s.inDropout ? ' bad' : externals.length ? '' : ' idle');
    $('brand-status-text').textContent = s.inDropout ? 'Aussetzer – repariere …'
      : externals.length ? (externals.length === 1 ? '1 Monitor aktiv' : `${externals.length} Monitore aktiv`) : 'Kein Dock verbunden';
    $('nav-profile').textContent = s.activeProfile || '';

    if (changed('layout', s.layout) && !dragging) renderLayout();
    if (changed('detail', [selectedKey, s.layout, s.displays, s.activeProfile, s.canSwitch])) renderDetail();
    if (changed('off', s.switchedOff)) renderSwitchedOff();
    const total = externals.reduce((a, d) => a + d.gbps, 0);
    $('total-line').textContent = total > 0 ? `Alle externen Monitore zusammen: ca. ${fmt(total)} Gbit/s durchs Dock` : '';

    if (changed('profiles', [s.profiles, s.audio && s.audio.outputs, s.audio && s.audio.inputs])) renderProfiles();
    renderSettings(s);
    if (changed('log', s.log)) renderLog();
    rendering = false;
  }

  // ── Monitore: Anordnung ──────────────────────────────────
  let view = null;  // { scale, minX, minY, offX, offY }
  const layout = () => state.layout || [];

  function ensureSelection() {
    const l = layout();
    if (l.some(d => d.key === selectedKey)) return;
    const pick = l.find(d => !d.builtin && d.main) || l.find(d => !d.builtin) || l[0];
    selectedKey = pick ? pick.key : null;
  }

  function select(key) {
    if (key === selectedKey) return;
    selectedKey = key;
    store.set('selected', key);
    document.querySelectorAll('.screen-tile').forEach(t => t.classList.toggle('selected', t.dataset.key === key));
    sig.detail = null;
    renderDetail();
  }

  function renderLayout() {
    const box = $('arrangement');
    const l = layout();
    ensureSelection();
    if (!l.length) { box.innerHTML = '<p class="empty">Keine Bildschirme gefunden.</p>'; view = null; return; }
    if (page !== 'monitors' || !box.clientWidth) return;  // unsichtbar: beim Öffnen der Seite zeichnen
    const W = box.clientWidth, H = box.clientHeight, pad = 18;
    const minX = Math.min(...l.map(d => d.x)), minY = Math.min(...l.map(d => d.y));
    const maxX = Math.max(...l.map(d => d.x + d.w)), maxY = Math.max(...l.map(d => d.y + d.h));
    // Platz lassen, damit man Kacheln auch neben die anderen ziehen kann
    const scale = Math.min((W - 2 * pad) / ((maxX - minX) * 1.35), (H - 2 * pad - 16) / ((maxY - minY) * 1.25));
    const offX = (W - (maxX - minX) * scale) / 2, offY = (H - 16 - (maxY - minY) * scale) / 2;
    view = { scale, minX, minY, offX, offY };
    box.innerHTML = l.map(d => `
      <div class="screen-tile${d.main ? ' main' : ''}${d.key === selectedKey ? ' selected' : ''}" data-key="${esc(d.key)}"
           style="left:${offX + (d.x - minX) * scale + 1}px; top:${offY + (d.y - minY) * scale + 1}px; width:${d.w * scale - 2}px; height:${d.h * scale - 2}px"
           title="${esc(d.name)} – ${esc(d.label)}${d.main ? ' · Hauptbildschirm' : ''}">
        <span class="tile-name">${d.main ? '★ ' : ''}${esc(d.builtin ? 'MacBook' : d.name)}</span>
        <span class="tile-size">${esc(d.label)}</span>
      </div>`).join('');
  }

  /** Bildschirm an andere anlegen: nächste Position, an der er an einem anderen anliegt und nichts überlappt. */
  function snap(d, px, py) {
    const others = layout().filter(o => o.key !== d.key);
    const tol = 14 / view.scale;  // Kanten in der Nähe bündig ausrichten
    const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
    const align = (v, starts) => { for (const s of starts) if (Math.abs(v - s) < tol) return s; return v; };
    const overlaps = (x, y) => others.some(o => x < o.x + o.w && x + d.w > o.x && y < o.y + o.h && y + d.h > o.y);
    const candidates = [];
    for (const o of others) {
      const vy = align(clamp(py, o.y - d.h + 1, o.y + o.h - 1), [o.y, o.y + o.h - d.h, o.y + (o.h - d.h) / 2]);
      const vx = align(clamp(px, o.x - d.w + 1, o.x + o.w - 1), [o.x, o.x + o.w - d.w, o.x + (o.w - d.w) / 2]);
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
    if (!tile || !view || e.button !== 0) return;
    const d = layout().find(x => x.key === tile.dataset.key);
    if (!d) return;
    select(d.key);
    if (layout().length < 2) return;
    const start = { x: e.clientX, y: e.clientY, left: tile.offsetLeft, top: tile.offsetTop };
    let moved = false;
    try { tile.setPointerCapture(e.pointerId); } catch (_) {}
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
      tile.classList.remove('dragging');
      if (!moved) return;
      const px = d.x + (ev.clientX - start.x) / view.scale, py = d.y + (ev.clientY - start.y) / view.scale;
      const target = snap(d, px, py);
      if (target && (target[0] !== d.x || target[1] !== d.y)) {
        // Vorschau an der eingerasteten Stelle, bis die App die echte Anordnung meldet
        tile.style.left = view.offX + (target[0] - view.minX) * view.scale + 1 + 'px';
        tile.style.top = view.offY + (target[1] - view.minY) * view.scale + 1 + 'px';
        sig.layout = null;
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
    if (tile) makeMain(tile.dataset.key);
  });
  global.addEventListener('resize', () => { if (!dragging) renderLayout(); });

  function makeMain(key) {
    const d = layout().find(x => x.key === key);
    if (!d || d.main) return;
    send('makeMain', { key });
  }

  function renderSwitchedOff() {
    const off = state.switchedOff || [];
    const box = $('switched-off');
    box.hidden = !off.length;
    box.innerHTML = off.map(d => `<span class="off-chip">⏻ ${esc(d.name)} ist aus
      <button class="btn small" type="button" data-switch-on="${esc(d.key)}">Einschalten</button></span>`).join('');
  }
  $('switched-off').addEventListener('click', e => {
    const b = e.target.closest('[data-switch-on]');
    if (b) { send('switchOn', { key: b.dataset.switchOn }); toast('Monitor wird eingeschaltet …'); }
  });

  // ── Monitore: Details des ausgewählten Bildschirms ───────
  function renderDetail() {
    const box = $('display-detail');
    ensureSelection();
    const l = layout().find(d => d.key === selectedKey);
    if (!l) { box.innerHTML = ''; return; }
    const d = (state.displays || []).find(x => x.key === selectedKey) || {};
    const canSwitch = state.canSwitch !== false && !l.builtin;
    const inProfile = (state.profiles || []).some(p => p.active && (p.displays || []).some(x => x.name === l.name));

    const head = `
      <div class="detail-head">
        <div class="detail-icon${l.builtin ? ' builtin' : ''}"></div>
        <div class="detail-name">
          <strong>${esc(l.builtin ? 'MacBook-Bildschirm' : l.name)}</strong>
          <div class="badges">
            ${l.main ? '<span class="badge main">★ Hauptbildschirm</span>' : ''}
            ${inProfile ? `<span class="badge good">Profil „${esc(state.activeProfile)}“</span>` : ''}
            ${l.builtin ? '<span class="badge">eingebaut</span>' : ''}
          </div>
        </div>
        ${l.main ? '' : `<button class="btn" type="button" data-main="${esc(l.key)}">Als Hauptbildschirm</button>`}
        ${canSwitch ? `<label class="power" title="Monitor ab- oder einschalten">An
          <span class="switch"><input type="checkbox" data-power="${esc(l.key)}" checked><span class="slider"></span></span></label>` : ''}
      </div>`;

    if (l.builtin || !(d.modes || []).length) {
      box.innerHTML = `<div class="group">${head}
        <div class="row"><span class="row-text"><span>Auflösung</span><small>Den MacBook-Bildschirm stellst du in den Systemeinstellungen ein.</small></span><span class="muted">${esc(l.label)}</span></div>
      </div>`;
      return;
    }

    // Auflösungen (Ansichtsgröße + Signal) und die Hz-Zahlen der aktuellen Auflösung
    const sizeKey = m => `${m.w}x${m.h}|${m.pw}x${m.ph}`;
    const sizes = [];
    for (const m of d.modes) if (!sizes.some(s => s.key === sizeKey(m))) sizes.push({ key: sizeKey(m), w: m.w, h: m.h, pw: m.pw, ph: m.ph });
    const currentSize = `${d.w}x${d.h}|${d.pw}x${d.ph}`;
    const rates = d.modes.filter(m => sizeKey(m) === currentSize).sort((a, b) => b.hz - a.hz);
    const current = d.modes.find(m => m.id === d.mode);
    const over = current && current.overLimit && !state.activeProfile;
    const pct = Math.min(100, (d.gbps / 25.92) * 100);

    box.innerHTML = `<div class="group">${head}
      <div class="row stack">
        <span class="row-text"><span>Auflösung</span><small>Groß = mehr Platz, kleiner = größere Schrift.</small></span>
        <div class="res-grid">${sizes.map(s => `
          <button type="button" class="res-option${s.key === currentSize ? ' on' : ''}" data-size="${esc(s.key)}">
            <strong>${s.w} × ${s.h}</strong>
            <span>${s.pw !== s.w ? `HiDPI · Signal ${s.pw} × ${s.ph}` : 'Standard'}</span>
          </button>`).join('')}
        </div>
      </div>
      <div class="row stack">
        <span class="row-text"><span>Bildwiederholrate</span><small>Mehr Hz wirkt flüssiger, braucht aber mehr Daten. ⚠︎ = über der Sparmodus-Grenze.</small></span>
        <div class="segmented" role="radiogroup" aria-label="Bildwiederholrate">${rates.map(m =>
          `<button type="button" role="radio" aria-checked="${m.id === d.mode}" class="${m.id === d.mode ? 'on' : ''}${m.overLimit ? ' over' : ''}" data-mode="${esc(m.id)}">${hzText(m.hz)}</button>`).join('')}
        </div>
      </div>
      <div class="row">
        <span class="row-text"><span>Datenmenge</span></span>
        <div class="rate" style="max-width:320px"><div class="meter${pct > 66 ? ' high' : ''}"><span style="width:${pct}%"></span></div><b>ca. ${fmt(d.gbps)} Gbit/s</b></div>
      </div>
      ${over ? '<p class="hint-warn">⚠︎ Dieser Modus liegt über der Sparmodus-Grenze. Ohne Profil setzt DockFix ihn beim nächsten Ereignis (z. B. Zuklappen) zurück – speichere die Einstellung unter „Profile“, damit sie bleibt.</p>' : ''}
      <details class="more"${moreOpen ? ' open' : ''}>
        <summary>Bei Problemen mit diesem Monitor</summary>
        <label class="row">
          <span class="row-text"><span>Nach dem Zuklappen Signal neu aufbauen</span><small>Kurz andere Hz-Zahl, dann zurück – hilft bei „kein Signal“.</small></span>
          <span class="switch"><input type="checkbox" data-rebuild-key="${esc(d.key)}"${d.rebuild ? ' checked' : ''}><span class="slider"></span></span>
        </label>
        <div class="row">
          <span class="row-text"><span>Signal jetzt neu aufbauen</span><small>Wenn der Monitor gerade schwarz ist oder „kein Signal“ zeigt.</small></span>
          <button class="btn" type="button" data-rebuild-now="${esc(d.key)}">Jetzt neu aufbauen</button>
        </div>
        <div class="row">
          <span class="row-text"><span>Bleibt bei ${current ? esc(hzText(current.hz)) : 'diesem Modus'} schwarz?</span>
            <small>DockFix sperrt den Modus, schaltet zurück und nutzt ihn nie wieder.</small>
            ${(d.blocked || []).length ? `<span class="chips" style="margin-top:6px">${d.blocked.map(b =>
              `<span class="chip">🚫 ${esc(b.label)}<button type="button" title="Entsperren" aria-label="${esc(b.label)} entsperren" data-unblock="${esc(d.key)}" data-mode="${esc(b.id)}">✕</button></span>`).join('')}</span>` : ''}
          </span>
          <button class="btn" type="button" data-block="${esc(d.key)}">Modus sperren</button>
        </div>
      </details>
    </div>`;
  }

  const detail = $('display-detail');
  detail.addEventListener('toggle', e => { if (e.target.matches('details.more')) moreOpen = e.target.open; }, true);
  detail.addEventListener('click', e => {
    const t = e.target;
    const d = (state.displays || []).find(x => x.key === selectedKey);
    const size = t.closest('[data-size]');
    if (size && d) {
      // Neue Auflösung: möglichst dieselbe Hz-Zahl behalten, sonst die nächstkleinere, sonst die höchste
      const [w, h, pw, ph] = size.dataset.size.split(/[x|]/).map(Number);
      const options = d.modes.filter(m => m.w === w && m.h === h && m.pw === pw && m.ph === ph).sort((a, b) => b.hz - a.hz);
      const pick = options.find(m => Math.abs(m.hz - d.hzValue) < 0.6) || options.find(m => m.hz < d.hzValue) || options[0];
      if (pick && pick.id !== d.mode) send('setMode', { key: d.key, mode: pick.id });
      return;
    }
    const unblock = t.closest('[data-unblock]');
    if (unblock) { send('unblockMode', { key: unblock.dataset.unblock, mode: unblock.dataset.mode }); toast('Modus entsperrt'); return; }
    const mode = t.closest('[data-mode]');
    if (mode && d) { if (mode.dataset.mode !== d.mode) send('setMode', { key: d.key, mode: mode.dataset.mode }); return; }
    const main = t.closest('[data-main]');
    if (main) { makeMain(main.dataset.main); return; }
    const now = t.closest('[data-rebuild-now]');
    if (now) { send('rebuildNow', { key: now.dataset.rebuildNow }); toast('Signal wird neu aufgebaut …'); return; }
    const block = t.closest('[data-block]');
    if (block) { send('blockMode', { key: block.dataset.block }); toast('Modus gesperrt – DockFix schaltet zurück.'); }
  });
  detail.addEventListener('change', e => {
    const power = e.target.closest('[data-power]');
    if (power && !power.checked) {
      sig.detail = null;  // neu zeichnen, auch wenn die App ablehnt (letzter Bildschirm)
      send('switchOff', { key: power.dataset.power });
      toast('Monitor wird abgeschaltet …');
    }
    const box = e.target.closest('[data-rebuild-key]');
    if (box) {
      send('setRebuild', { key: box.dataset.rebuildKey, enabled: box.checked });
      toast(box.checked ? 'Wird nach dem Zuklappen neu aufgebaut' : 'Kein Neuaufbau nach dem Zuklappen');
    }
  });

  // ── Profile ──────────────────────────────────────────────
  function audioSelect(p, input) {
    const audio = state.audio || { outputs: [], inputs: [] };
    const chosen = input ? p.audioInput : p.audioOutput;
    const list = (input ? audio.inputs : audio.outputs) || [];
    let options = '<option value="">unverändert</option>' + list.map(d =>
      `<option value="${esc(d.uid)}"${chosen && chosen.uid === d.uid ? ' selected' : ''}>${esc(d.name)}</option>`).join('');
    if (chosen && !list.some(d => d.uid === chosen.uid)) {
      options += `<option value="${esc(chosen.uid)}" selected>${esc(chosen.name)} (nicht verbunden)</option>`;
    }
    return `<label class="audio-pick">${input ? '🎙️ Mikrofon' : '🔊 Ton'}
      <select data-audio-profile="${esc(p.name)}" data-input="${input ? '1' : ''}">${options}</select></label>`;
  }

  function renderProfiles() {
    const profiles = state.profiles || [];
    if (!profiles.length) {
      $('profiles').innerHTML = `<div class="empty-state"><strong>Noch kein Profil</strong>
        Stell deine Monitore unter „Monitore“ ein und speichere die Einstellung unten als Profil.</div>`;
      return;
    }
    $('profiles').innerHTML = profiles.map(p => `
      <article class="profile${p.active ? ' active' : ''}">
        <div class="profile-head">
          <div class="profile-title">
            <strong>${esc(p.name)}</strong>
            <div class="badges">
              ${p.active ? '<span class="badge good">✓ aktiv</span>' : ''}
              ${p.available ? '' : '<span class="badge">Monitore nicht verbunden</span>'}
            </div>
          </div>
          ${p.active ? '' : `<button class="btn primary" type="button" data-profile="applyProfile" data-name="${esc(p.name)}"${p.available ? '' : ' disabled'}>Anwenden</button>`}
        </div>
        <div class="profile-body">
          <div class="mini-screens">${(p.displays || []).map(d =>
            `<span class="mini-screen">${d.main ? '<span class="star" title="Hauptbildschirm">★</span>' : '🖥️'}<b>${esc(d.name)}</b>${esc(d.label)}</span>`).join('')}
          </div>
          <div class="profile-audio">${audioSelect(p, false)}${audioSelect(p, true)}</div>
        </div>
        <div class="profile-foot">
          <label class="auto-toggle" title="Automatisch anwenden, sobald alle Monitore des Profils verbunden sind">
            <span class="switch"><input type="checkbox" data-profile-auto="${esc(p.name)}"${p.auto ? ' checked' : ''}><span class="slider"></span></span>
            Automatisch wiederherstellen
          </label>
          <span class="spacer"></span>
          <button class="btn small" type="button" data-profile="saveProfile" data-name="${esc(p.name)}" title="Mit der aktuellen Einstellung überschreiben">Aktuelle Einstellung übernehmen</button>
          <button class="btn small danger${pendingDelete.has(p.name) ? ' confirm' : ''}" type="button" data-profile="deleteProfile" data-name="${esc(p.name)}">${pendingDelete.has(p.name) ? 'Wirklich löschen?' : 'Löschen'}</button>
        </div>
      </article>`).join('');
  }

  $('profiles').addEventListener('change', e => {
    const pick = e.target.closest('[data-audio-profile]');
    if (pick) {
      send('profileAudio', { name: pick.dataset.audioProfile, input: !!pick.dataset.input, uid: pick.value });
      toast(`${pick.dataset.input ? 'Mikrofon' : 'Ton'}: ${pick.value ? pick.options[pick.selectedIndex].text : 'unverändert'}`);
    }
    const box = e.target.closest('[data-profile-auto]');
    if (box) send('profileAuto', { name: box.dataset.profileAuto, enabled: box.checked });
  });
  $('profiles').addEventListener('click', e => {
    const btn = e.target.closest('[data-profile]');
    if (!btn || btn.disabled) return;
    const name = btn.dataset.name;
    const action = btn.dataset.profile;
    if (action === 'deleteProfile' && !pendingDelete.has(name)) {
      // Zweimal klicken zum Löschen (JavaScript-Dialoge gibt es im App-Fenster nicht)
      pendingDelete.add(name);
      btn.textContent = 'Wirklich löschen?';
      btn.classList.add('confirm');
      setTimeout(() => {
        pendingDelete.delete(name);
        if (btn.isConnected) { btn.textContent = 'Löschen'; btn.classList.remove('confirm'); }
      }, 3000);
      return;
    }
    pendingDelete.delete(name);
    send(action, { name });
    toast(action === 'deleteProfile' ? `Profil „${name}“ gelöscht`
      : action === 'saveProfile' ? `Profil „${name}“ aktualisiert` : `Profil „${name}“ wird angewendet …`);
  });
  $('new-profile').addEventListener('submit', e => {
    e.preventDefault();
    const input = e.target.elements.name;
    const name = input.value.trim();
    if (!name) { input.focus(); input.classList.add('invalid'); return; }
    input.classList.remove('invalid');
    send('saveProfile', { name });
    input.value = '';
    toast(`Profil „${name}“ gespeichert`);
  });

  // ── Einstellungen ────────────────────────────────────────
  const form = $('settings');
  function setSelect(name, value) {
    const el = form.elements[name];
    if (!el || document.activeElement === el) return;
    const v = String(value);
    if (![...el.options].some(o => o.value === v)) el.add(new Option(v.replace('x', ' × ') || 'keine Grenze', v));
    el.value = v;
  }
  function renderSettings(s) {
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
      ? 'Bitte unter Systemeinstellungen → Allgemein → Anmeldeobjekte erlauben.' : 'DockFix startet mit deinem Mac.';
    $('sparmodus-profile-hint').textContent = s.activeProfile ? `Gerade aktiv: Profil „${s.activeProfile}“.` : '';
  }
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
    toast('Gespeichert');
  });

  // ── Protokoll ────────────────────────────────────────────
  const logClass = line => /AUSSETZER|fehlgeschlagen|Gebe .* auf|nicht bestätigt/.test(line) ? 'bad'
    : /Wiederhergestellt|Profil „|behalten/.test(line) ? 'good' : /Deckel|Zuklappen/.test(line) ? 'lid' : '';
  const logMatches = (line, cls) => logFilter === 'all' || (logFilter === 'bad' && cls === 'bad')
    || (logFilter === 'lid' && cls === 'lid') || (logFilter === 'profile' && /Profil/.test(line));
  function renderLog() {
    const log = $('log');
    const atBottom = log.scrollHeight - log.scrollTop - log.clientHeight < 30;
    const lines = (state.log || []).map(line => [line, logClass(line)]).filter(([line, cls]) => logMatches(line, cls));
    log.innerHTML = lines.map(([line, cls]) => cls ? `<span class="${cls}">${esc(line)}</span>` : esc(line)).join('\n')
      || (logFilter === 'all' ? 'Noch keine Einträge.' : 'Keine passenden Einträge.');
    if (atBottom) log.scrollTop = log.scrollHeight;
  }
  $('log-filter').addEventListener('click', e => {
    const b = e.target.closest('[data-filter]');
    if (!b) return;
    logFilter = b.dataset.filter;
    $('log-filter').querySelectorAll('button').forEach(x => x.classList.toggle('on', x === b));
    renderLog();
  });

  // ── Allgemeine Knöpfe ────────────────────────────────────
  document.addEventListener('click', e => {
    const btn = e.target.closest('[data-action]');
    if (!btn) return;
    send(btn.dataset.action);
    if (btn.dataset.action === 'repair') toast('Monitore werden neu verbunden …');
  });

  // ── Info: „Was macht DockFix?“ ───────────────────────────
  const info = $('info');
  function showInfo() { info.hidden = false; }
  function hideInfo() { info.hidden = true; }
  $('info-open').addEventListener('click', showInfo);
  info.addEventListener('click', e => { if (e.target.closest('[data-info-close]')) hideInfo(); });
  $('info-whatsnew').addEventListener('click', () => { hideInfo(); WhatsNew.show(true); });
  document.addEventListener('keydown', e => { if (e.key === 'Escape' && !info.hidden) hideInfo(); });

  global.DockFixUI = { render, showInfo, showPage };
  showPage(page);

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
