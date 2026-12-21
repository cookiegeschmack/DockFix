// DockFix – „Einstellung behalten?“
//
// Nach einer Änderung in DockFix (Profil anwenden, Auflösung/Hz, Anordnung, Hauptbildschirm) fragt ein
// kleines Fenster, ob die neue Einstellung bleiben soll. Ohne Antwort stellt DockFix nach Ablauf der Zeit
// den Zustand davor wieder her – falls ein Monitor schwarz bleibt und man den Knopf gar nicht sieht.

import Cocoa

/// Zustand vor einer Änderung: Modi, Anordnung, Ton und Profile.
struct SettingsSnapshot {
    var modes: [String: String] = [:]
    var origins: [String: CGPoint] = [:]
    var audioOutput: String?
    var audioInput: String?
    var profiles = ProfileStore()

    static func capture() -> SettingsSnapshot {
        var s = SettingsSnapshot()
        for (key, id) in arrangedByKey() {
            if let m = CGDisplayCopyDisplayMode(id) { s.modes[key] = modeID(m) }
            s.origins[key] = displayOrigin(id)
        }
        s.audioOutput = defaultAudioUID(input: false)
        s.audioInput = defaultAudioUID(input: true)
        s.profiles = loadProfiles()
        return s
    }

    /// Gleiche Bildschirm- und Toneinstellung? (Profile zählen nicht – die ändern nichts Sichtbares.)
    func sameScreen(as other: SettingsSnapshot) -> Bool {
        modes == other.modes && origins == other.origins
            && audioOutput == other.audioOutput && audioInput == other.audioInput
    }

    /// Zurückstellen. Profile zuerst, damit DockFix danach nicht gleich wieder das neue Profil anwendet.
    func restore() {
        saveProfiles(profiles)
        let byKey = arrangedByKey()
        for (key, wanted) in modes {
            guard let id = byKey[key], let current = CGDisplayCopyDisplayMode(id), modeID(current) != wanted,
                let mode = findMode(id, modeID: wanted)
            else { continue }
            if !setMode(id, mode) { log("Zurücksetzen: \(displayName(id)) ließ sich nicht umstellen.") }
        }
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for (key, p) in self.origins {
            if let id = byKey[key], displayOrigin(id) != p { origins[id] = p }
        }
        if !setDisplayOrigins(origins) { log("Zurücksetzen: Anordnung ließ sich nicht wiederherstellen.") }
        if let uid = audioOutput, defaultAudioUID(input: false) != uid { setDefaultAudio(uid: uid, input: false) }
        if let uid = audioInput, defaultAudioUID(input: true) != uid { setDefaultAudio(uid: uid, input: true) }
    }
}

final class ConfirmController: NSObject {
    private var snapshot: SettingsSnapshot?
    private var deadline = Date()
    private var duration: Double = 30
    private var timer: Timer?
    private var panel: NSPanel?
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let remaining = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    /// Nach Behalten (false) oder Zurücksetzen (true), z. B. um Profil und Statusfenster zu aktualisieren.
    var onFinish: ((_ reverted: Bool) -> Void)?

    var isPending: Bool { snapshot != nil }

    /// Führt eine Änderung aus und fragt danach nach. `seconds` = 0 schaltet das Nachfragen ab.
    /// Läuft schon eine Frage, gilt weiter der Zustand vor der ersten Änderung.
    func change(_ what: String, seconds: Double, _ action: () -> Void) {
        guard seconds > 0 else { action(); return }
        let before = snapshot ?? SettingsSnapshot.capture()
        action()
        if snapshot == nil && before.sameScreen(as: SettingsSnapshot.capture()) { return }  // nichts geändert
        snapshot = before
        duration = seconds
        deadline = Date().addingTimeInterval(seconds)
        show(what)
    }

    @objc func keep() {
        guard snapshot != nil else { return }
        log("Neue Einstellung behalten.")
        close()
        onFinish?(false)
    }

    @objc func revert() {
        guard let s = snapshot else { return }
        log("Einstellung nicht bestätigt – stelle den Zustand davor wieder her.")
        close()
        s.restore()
        onFinish?(true)
    }

    private func close() {
        snapshot = nil
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
    }

    private func show(_ what: String) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        detail.stringValue = what
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        // Auf dem Bildschirm mit dem Mauszeiger – dort schaut man gerade hin.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func tick() {
        let left = max(0, deadline.timeIntervalSinceNow)
        progress.doubleValue = left / duration
        remaining.stringValue = "Ohne Bestätigung wird in \(Int(left.rounded(.up))) s zurückgesetzt."
        if left <= 0 { revert() }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 170),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "DockFix"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let heading = NSTextField(labelWithString: "Neue Einstellung behalten?")
        heading.font = .boldSystemFont(ofSize: 15)
        detail.textColor = .secondaryLabelColor
        detail.preferredMaxLayoutWidth = 380
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.style = .bar
        remaining.font = .systemFont(ofSize: 11)
        remaining.textColor = .secondaryLabelColor

        let revertButton = NSButton(title: "Zurücksetzen", target: self, action: #selector(revert))
        revertButton.keyEquivalent = "\u{1b}"
        let keepButton = NSButton(title: "Behalten", target: self, action: #selector(keep))
        keepButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), revertButton, keepButton])
        buttons.orientation = .horizontal

        let stack = NSStackView(views: [heading, detail, progress, remaining, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.setCustomSpacing(14, after: remaining)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = NSView()
        panel.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
            stack.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
        ])
        return panel
    }
}
