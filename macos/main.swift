// DockFix – Menüleisten-App.
//
// Läuft unsichtbar in der Menüleiste (kein Dock-Symbol), startet beim Anmelden und enthält:
//   • den Watchdog aus DockFixCore.swift
//   • ein Statusfenster (WKWebView, app/index.html) mit Monitoren, Einstellungen und Protokoll
//   • das UpdateFeature (Updates über GitHub Releases, „Was ist neu?“) – Stellen mit „// UF:“ markiert
//
// Mit Argumenten aufgerufen (z. B. „DockFix list“) arbeitet dieselbe Datei als Terminal-Befehl.

import Cocoa
import ServiceManagement
import WebKit

let githubRepo = "cookiegeschmack/DockFix"

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, NSMenuDelegate, NSWindowDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    var statusItem: NSStatusItem!
    let watcher = Watcher()
    var availableUpdate: String?
    var updateTimer: Timer?

    // UF: 1) Updater anlegen
    let updater = UpdateManager(config: {
        var c = UpdateConfig(appName: "DockFix", githubRepo: githubRepo)
        c.envPrefix = "DOCKFIX"  // Testschalter: DOCKFIX_NO_GH=1, DOCKFIX_TEST_HANG=1
        c.language = { "de" }
        return c
    }())

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildStatusItem()
        buildWindow()
        setUpLoginItemOnFirstLaunch()

        watcher.onChange = { [weak self] in self?.refresh() }
        watcher.start()

        // UF: 5) Ergebnis des letzten Updates auswerten, ggf. „In Programme verschieben“
        updater.runLaunchChecks()

        // Ein verstecktes Fenster kann vom System gedrosselt werden – deshalb zusätzlich nativ anstoßen.
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in
            self?.webView.evaluateJavaScript("window.UpdateFeature && UpdateFeature.check({ manual: false })")
        }
    }

    // MARK: Fenster mit Web-Oberfläche

    func buildWindow() {
        let controller = WKUserContentController()
        // UF: 2) Nachrichten-Namen registrieren
        for name in UpdateManager.messageNames { controller.add(self, name: name) }
        controller.add(self, name: "dockfix")
        // UF: 3) Version & „nativ“-Kennung vor dem Laden bereitstellen
        controller.addUserScript(
            WKUserScript(source: updater.bootstrapJS(), injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: config)

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "DockFix"
        window.minSize = NSSize(width: 560, height: 480)
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("DockFixMain")

        // UF: 4) WebView & Fenster bekannt machen
        updater.webView = webView
        updater.window = window

        if let dir = Bundle.main.resourceURL?.appendingPathComponent("app", isDirectory: true) {
            webView.loadFileURL(dir.appendingPathComponent("index.html"), allowingReadAccessTo: dir)
        }
    }

    @objc func showWindow() {
        NSApp.setActivationPolicy(.regular)  // solange das Fenster offen ist: im Dock und per ⌘-Tab erreichbar
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pushState()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Menüleiste

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
    }

    func updateStatusIcon() {
        let symbol = watcher.inDropout ? "exclamationmark.triangle" : "display.2"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "DockFix")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "DockFix – \(statusLine())"
    }

    func statusLine() -> String {
        let externals = displayStates().filter { !($0["builtin"] as? Bool ?? false) }
        if watcher.inDropout { return "Aussetzer – Reparatur läuft" }
        if externals.isEmpty { return "Keine externen Monitore" }
        let total = externals.reduce(0.0) { $0 + ($1["gbps"] as? Double ?? 0) }
        let count = externals.count == 1 ? "1 externer Monitor" : "\(externals.count) externe Monitore"
        let lid = watcher.lidClosed == true ? " · zugeklappt" : ""
        return String(format: "%@ · ca. %.1f Gbit/s%@", count, total, lid)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: statusLine(), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(item("Status & Einstellungen …", #selector(showWindow), ","))
        menu.addItem(item("Bildschirme neu verbinden", #selector(repairNow), "r"))
        menu.addItem(item("Sparmodus jetzt anwenden", #selector(applyNow), ""))
        menu.addItem(item("Protokoll öffnen", #selector(openLog), "l"))
        menu.addItem(.separator())
        if let v = availableUpdate {
            menu.addItem(item("Update auf v\(v) installieren …", #selector(showUpdate), ""))
        } else {
            menu.addItem(item("Nach Updates suchen …", #selector(checkForUpdates), ""))
        }
        let login = item("Beim Anmelden starten", #selector(toggleLoginItem), "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        let about = NSMenuItem(title: "DockFix v\(appVersion)", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        menu.addItem(item("DockFix beenden", #selector(NSApplication.terminate(_:)), "q"))
    }

    func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return i
    }

    /// Ein Hauptmenü wird gebraucht, damit ⌘C/⌘V/⌘Q im Fenster funktionieren.
    func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Nach Updates suchen …", action: #selector(checkForUpdates), keyEquivalent: "u")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "DockFix beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Bearbeiten")
        edit.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    // MARK: Aktionen

    @objc func repairNow() {
        repairDisplays(reason: "Manuelle Reparatur") { [weak self] in self?.watcher.schedule("nach Reparatur") }
    }

    @objc func applyNow() {
        let n = enforceLimits(watcher.config)
        log(n == 0 ? "Sparmodus: alle externen Monitore liegen schon innerhalb der Grenzen." : "Sparmodus: \(n) Monitor(e) umgestellt.")
        watcher.schedule("Sparmodus")
    }

    @objc func openLog() {
        if !FileManager.default.fileExists(atPath: logURL.path) { log("Protokoll angelegt.") }
        NSWorkspace.shared.open(logURL)
    }

    // UF: 8) „Nach Updates suchen …“
    @objc func checkForUpdates() {
        showWindow()
        updater.triggerManualCheck()
    }

    @objc func showUpdate() {
        showWindow()
        webView.evaluateJavaScript("UpdateFeature.openModal()")
    }

    @objc func toggleLoginItem() {
        setLoginItem(SMAppService.mainApp.status != .enabled)
    }

    func setLoginItem(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            log("Beim Anmelden starten: \(enabled ? "an" : "aus")")
        } catch {
            log("Anmeldeobjekt konnte nicht geändert werden: \(error.localizedDescription)")
            if enabled { SMAppService.openSystemSettingsLoginItems() }
        }
        pushState()
    }

    /// Beim allerersten Start automatisch als Anmeldeobjekt eintragen (danach entscheidet der Nutzer).
    func setUpLoginItemOnFirstLaunch() {
        let key = "didSetUpLoginItem"
        // Testversionen aus dem Projektordner nicht eintragen, nur die installierte App.
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        if SMAppService.mainApp.status != .enabled { setLoginItem(true) }
    }

    // MARK: Zustand an die Web-Oberfläche

    func refresh() {
        updateStatusIcon()
        if window.isVisible { pushState() }
    }

    func pushState() {
        let c = watcher.config
        let loginStatus: String
        switch SMAppService.mainApp.status {
        case .enabled: loginStatus = "enabled"
        case .requiresApproval: loginStatus = "requiresApproval"
        default: loginStatus = "disabled"
        }
        let state: [String: Any] = [
            "displays": displayStates(),
            "statusLine": statusLine(),
            "inDropout": watcher.inDropout,
            "attempts": watcher.attempts,
            "config": [
                "maxRefreshHz": c.maxRefreshHz,
                "maxResolution": c.maxResolution ?? "",
                "minExternalDisplays": c.minExternalDisplays,
                "autoRecover": c.autoRecover,
                "resyncAfterLidClose": c.resyncAfterLidClose,
            ],
            "lidClosed": watcher.lidClosed as Any,
            "loginItem": loginStatus,
            "log": recentLogLines(60),
            "logPath": logURL.path,
            "configPath": configURL.path,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: state),
            let json = String(data: data, encoding: .utf8)
        else { return }
        webView.evaluateJavaScript("window.DockFixUI && DockFixUI.render(\(json))")
    }

    // MARK: Nachrichten aus der Web-Oberfläche

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // UF: 6) Nachrichten an den Updater weiterreichen
        if updater.handle(message) { return }
        guard message.name == "dockfix", let body = message.body as? [String: Any],
            let action = body["action"] as? String
        else { return }

        switch action {
        case "state":
            pushState()
        case "repair":
            repairNow()
        case "apply":
            applyNow()
        case "openLog":
            openLog()
        case "openConfig":
            NSWorkspace.shared.activateFileViewerSelecting([configURL])
        case "loginItem":
            setLoginItem(body["enabled"] as? Bool ?? true)
        case "saveConfig":
            var c = watcher.config
            if let hz = body["maxRefreshHz"] as? Double { c.maxRefreshHz = hz }
            if let res = body["maxResolution"] as? String { c.maxResolution = res.replacingOccurrences(of: "×", with: "x") }
            if let n = body["minExternalDisplays"] as? Int { c.minExternalDisplays = max(1, n) }
            if let a = body["autoRecover"] as? Bool { c.autoRecover = a }
            if let r = body["resyncAfterLidClose"] as? Bool { c.resyncAfterLidClose = r }
            watcher.updateConfig(c)
        case "updateAvailable":
            // Neue Version gefunden: Menü anpassen; beim ersten Mal pro Version das Fenster zeigen.
            guard let v = body["version"] as? String else { return }
            let isNew = availableUpdate != v
            availableUpdate = v
            if isNew && (body["announce"] as? Bool ?? false) { showWindow() }
        case "upToDate":
            availableUpdate = nil
        case "showWindow":
            showWindow()
        default:
            break
        }
    }

    // UF: 7) Beim Update-Neustart nicht blockieren
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Doppelklick auf die App, während sie schon läuft: Fenster zeigen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }
}

// MARK: - Start

// Für uninstall.sh: Anmeldeobjekt austragen, ohne die App zu starten.
if CommandLine.arguments.dropFirst().first == "--unregister-login-item" {
    try? SMAppService.mainApp.unregister()
    exit(0)
}

if let exitCode = runCommandLine(Array(CommandLine.arguments.dropFirst())) {
    exit(exitCode)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
