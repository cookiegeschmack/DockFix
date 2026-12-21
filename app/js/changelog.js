/*
 * Änderungsprotokoll für „Was ist neu?“ – neueste Version oben.
 * scripts/publish_release.sh legt einen fehlenden Eintrag automatisch aus der Release-Beschreibung an
 * und erzeugt aus `title` + `items` die GitHub-Release-Notizen.
 * WICHTIG: Die Markierung @@CHANGELOG_START@@ nicht entfernen (dort fügt das Skript neue Einträge ein).
 */
window.APP_CHANGELOG = [
  // @@CHANGELOG_START@@
  {
    version: '1.5.0',
    date: '2026-12-21',
    title: 'Anordnung, Ton & Sicherheitsfrage',
    items: [
      '🧩 Anordnung: Alle Bildschirme erscheinen als Kacheln. Zum Verschieben einfach ziehen – sie rasten am Nachbarn ein. „Als Hauptbildschirm“ (oder Doppelklick) legt fest, wo Menüleiste und Dock sind.',
      '💾 Profile merken sich jetzt auch Anordnung und Hauptbildschirm.',
      '🔊 Ton je Profil: Tonausgabe und Mikrofon lassen sich pro Profil wählen. „Unverändert“ fasst den Ton nicht an.',
      '🎨 Neues Design: Seitenleiste wie in den Systemeinstellungen. Unter „Monitore“ klickst du einen Bildschirm in der Anordnung an und stellst ihn darunter ein – Auflösung als Kacheln, Hz mit einem Klick, An/Aus-Schalter direkt daneben.',
      '⏱️ Sicherheitsfrage: Nach jeder Änderung in DockFix (Profil, Auflösung, Hz, Anordnung) hast du 30 Sekunden für „Behalten“. Ohne Antwort stellt DockFix den Zustand davor wieder her – auch wenn ein Monitor schwarz bleibt.'
    ]
  },
  {
    version: '1.4.0',
    date: '2026-12-14',
    title: 'Monitore abschalten & Neu verbinden ohne Sperren',
    items: [
      '🔓 „Neu verbinden“ sperrt den Mac nicht mehr: DockFix baut das Signal jedes Monitors über einen kurzen Moduswechsel neu auf, statt die Bildschirme auszuschalten. Das gilt auch für den Watchdog und das Neu-Verbinden nach dem Zuklappen.',
      '🖥️ Monitore abschalten: Brauchst du nur einen Bildschirm, schaltest du die anderen mit dem An/Aus-Schalter im Fenster (oder im Menü) ab und später wieder ein. DockFix merkt sich das, auch nach dem Neu-Einstecken.',
      'ℹ️ Neuer Info-Button oben rechts: „Was macht DockFix?“ erklärt in wenigen Sätzen, was die App alles für dich tut.',
      '⚙️ Wer das alte Verhalten will, kann „Als letzten Ausweg Bildschirme ausschalten“ einschalten.'
    ]
  },
  {
    version: '1.3.0',
    date: '2026-12-11',
    title: 'Signal neu aufbauen & Modi sperren',
    items: [
      '🚫 Modi sperren: Bleibt ein Monitor bei einer Hz-Zahl schwarz (z. B. 100 Hz), sperrst du sie mit einem Klick. DockFix nutzt sie nie wieder und schaltet sofort weg, falls macOS sie von sich aus einstellt – etwa beim Zuklappen.',
      '📡 Neu pro Monitor: „Nach dem Zuklappen Signal neu aufbauen“. DockFix stellt den Monitor kurz auf eine andere Hz-Zahl und wieder zurück – das zwingt ihn, das Bild komplett neu zu empfangen.',
      '🖱️ „Signal jetzt neu aufbauen“ im Menü und im Fenster, falls ein Monitor schwarz bleibt.'
    ]
  },
  {
    version: '1.2.0',
    date: '2026-12-11',
    title: 'Profile & neues Logo',
    items: [
      '💾 Profile: DockFix merkt sich Auflösung und Hz deiner Monitore und stellt sie nach dem Einstecken, Zuklappen und Aufwachen automatisch wieder her.',
      '🖥️ Auflösung und Hz direkt im DockFix-Fenster wählen – oder die Hz-Zahl gleich in der Menüleiste.',
      '🎨 DockFix hat ein eigenes App-Symbol.'
    ]
  },
  {
    version: '1.1.0',
    date: '2026-12-11',
    title: 'Zuklappen ohne Aussetzer',
    items: [
      '💻 DockFix erkennt, wenn du den Laptop zuklappst, und verbindet die Bildschirme danach automatisch einmal neu. Das hilft Monitoren hinter HDMI-Adaptern, die nach dem Zuklappen kein Signal mehr finden.',
      '📋 Zu- und Aufklappen steht jetzt im Protokoll, die Menüleiste zeigt „zugeklappt“ an.',
      '⚙️ Neue Einstellung: „Nach dem Zuklappen automatisch neu verbinden“ (Standard: an).'
    ]
  },
  {
    version: '1.0.0',
    date: '2026-12-11',
    title: 'Erste Version',
    items: [
      '🖥️ Sparmodus: Bei zwei externen Monitoren am Dock wird die Bildwiederholrate auf 60 Hz begrenzt, damit das Dock nicht überlastet.',
      '🩺 Watchdog: Fällt ein Monitor aus, verbindet DockFix die Bildschirme automatisch neu.',
      '📋 Protokoll: Jeder Aussetzer wird mit Uhrzeit und Datenrate festgehalten.',
      '🔄 Updates: Neue Versionen werden automatisch gefunden und mit einem Klick installiert.'
    ]
  }
];
