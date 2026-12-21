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
    /// Modus vor der letzten Änderung in DockFix (je Monitor) – für „Modus sperren“
    var previousMode: [String: String] = [:]
    var updateTimer: Timer?
    /// „Neue Einstellung behalten?“ nach Änderungen in DockFix
    let confirm = ConfirmController()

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
        confirm.onFinish = { [weak self] _ in self?.watcher.reapply() }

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
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "DockFix"
        window.minSize = NSSize(width: 760, height: 520)
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("DockFixMain2")  // neues Layout: alte, kleinere Fenstergröße nicht übernehmen

        // UF: 4) WebView & Fenster bekannt machen
        updater.webView = webView
        updater.window = window

        if let dir = Bundle.main.resourceURL?.appendingPathComponent("app", isDirectory: true) {
            webView.loadFileURL(dir.appendingPathComponent("index.html"), allowingReadAccessTo: dir)
        }
    }

    /// Fenster auf der Seite „Monitore“ öffnen.
    @objc func showMonitors() {
        showWindow()
        webView.evaluateJavaScript("window.DockFixUI && DockFixUI.showPage('monitors')")
    }

    /// Fenster öffnen und die Erklärung „Was macht DockFix?“ zeigen.
    @objc func showInfo() {
        showWindow()
        webView.evaluateJavaScript("window.DockFixUI && DockFixUI.showInfo()")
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
            + (switchedOff.isEmpty ? "" : " · \(switchedOff.count) abgeschaltet")
            + (watcher.activeProfileName.map { " · Profil „\($0)“" } ?? "")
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
        menu.addItem(item("Profil & Sparmodus jetzt anwenden", #selector(applyNow), ""))
        menu.addItem(item("Protokoll öffnen", #selector(openLog), "l"))
        menu.addItem(item("Was macht DockFix?", #selector(showInfo), ""))
        menu.addItem(.separator())
        addMonitorMenus(to: menu)
        for (key, entry) in switchedOff.sorted(by: { $0.value.name < $1.value.name }) {
            let on = NSMenuItem(title: "\(entry.name) – aus (klicken zum Einschalten)", action: #selector(menuSwitchOn(_:)), keyEquivalent: "")
            on.target = self
            on.representedObject = key
            menu.addItem(on)
        }
        addProfileMenu(to: menu)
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
        reconnectDisplays(reason: "Manuelle Reparatur") { [weak self] in self?.watcher.schedule("nach Reparatur") }
    }

    @objc func applyNow() {
        let result = applyProfileAndLimits(watcher.config)
        log(result.changed == 0 ? "Alle externen Monitore sind schon richtig eingestellt." : "\(result.changed) Monitor(e) umgestellt.")
        watcher.reapply()
    }

    // MARK: Monitore & Profile

    /// Für jeden externen Monitor ein Untermenü mit den Hz-Zahlen der aktuellen Auflösung.
    func addMonitorMenus(to menu: NSMenu) {
        for id in externalDisplays() {
            guard let current = CGDisplayCopyDisplayMode(id) else { continue }
            let entry = NSMenuItem(title: "\(displayName(id)) – \(modeLabel(current))", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let rates = uniqueModes(id)
                .filter { $0.width == current.width && $0.height == current.height && $0.pixelWidth == current.pixelWidth }
                .sorted { $0.refreshRate > $1.refreshRate }
            for mode in rates {
                let i = NSMenuItem(title: hzLabel(mode.refreshRate), action: #selector(menuSetMode(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = [displayKey(id), modeID(mode)]
                i.state = modeID(mode) == modeID(current) ? .on : .off
                sub.addItem(i)
            }
            sub.addItem(.separator())
            let now = NSMenuItem(title: "Signal jetzt neu aufbauen", action: #selector(menuRebuildNow(_:)), keyEquivalent: "")
            now.target = self
            now.representedObject = displayKey(id)
            sub.addItem(now)
            let block = NSMenuItem(title: "Aktuellen Modus sperren (bleibt schwarz)", action: #selector(menuBlockMode(_:)), keyEquivalent: "")
            block.target = self
            block.representedObject = displayKey(id)
            sub.addItem(block)
            let auto = NSMenuItem(title: "Nach dem Zuklappen Signal neu aufbauen", action: #selector(menuToggleRebuild(_:)), keyEquivalent: "")
            auto.target = self
            auto.representedObject = displayKey(id)
            auto.state = watcher.config.signalRebuildDisplays.contains(displayKey(id)) ? .on : .off
            sub.addItem(auto)
            sub.addItem(.separator())
            // An/Aus wie ein Schalter: Haken = eingeschaltet, Klick schaltet ab.
            let power = NSMenuItem(title: "Eingeschaltet", action: canSwitchDisplays ? #selector(menuSwitchOff(_:)) : nil, keyEquivalent: "")
            power.target = self
            power.representedObject = displayKey(id)
            power.state = .on
            sub.addItem(power)
            sub.addItem(item("Auflösung ändern …", #selector(showMonitors), ""))
            entry.submenu = sub
            menu.addItem(entry)
        }
    }

    func addProfileMenu(to menu: NSMenu) {
        let store = loadProfiles()
        let keys = Set(externalsByKey().keys)
        let entry = NSMenuItem(title: "Profil: \(watcher.activeProfileName ?? "keins")", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for profile in store.profiles {
            let i = NSMenuItem(title: profile.name, action: #selector(menuApplyProfile(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = profile.name
            i.state = profile.name == watcher.activeProfileName ? .on : .off
            i.isEnabled = profile.covers(keys)
            i.toolTip = profile.displays.map(\.summary).joined(separator: "\n")
            sub.addItem(i)
        }
        if !store.profiles.isEmpty { sub.addItem(.separator()) }
        let save = item("Aktuelle Einstellung als Profil speichern …", #selector(menuSaveProfile), "")
        save.isEnabled = !keys.isEmpty
        sub.addItem(save)
        entry.submenu = sub
        menu.addItem(entry)
    }

    @objc func menuSetMode(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String], info.count == 2 else { return }
        setModeFromUser(key: info[0], modeID: info[1])
    }

    @objc func menuBlockMode(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { blockCurrentMode(key: key) }
    }

    /// Der aktuelle Modus bleibt schwarz: sperren und auf den vorherigen (oder einen sicheren) Modus zurück.
    func blockCurrentMode(key: String) {
        guard let id = externalsByKey()[key], let current = CGDisplayCopyDisplayMode(id) else { return }
        var c = watcher.config
        var list = c.blockedModes[key] ?? []
        if !list.contains(modeID(current)) { list.append(modeID(current)) }
        c.blockedModes[key] = list
        log("Gesperrt für \(displayName(id)): \(modeLabel(current))")
        watcher.updateConfig(c)
        let target = previousMode[key].flatMap { findMode(id, modeID: $0) } ?? safeMode(for: id, instead: current)
        if let target { setModeFromUser(key: key, modeID: modeID(target), ask: false) } else { refresh() }
    }

    func unblockMode(key: String, modeID wanted: String) {
        var c = watcher.config
        c.blockedModes[key]?.removeAll { $0 == wanted }
        if c.blockedModes[key]?.isEmpty == true { c.blockedModes[key] = nil }
        let name = externalsByKey()[key].map(displayName) ?? key
        log("Entsperrt für \(name): \(wanted)")
        watcher.updateConfig(c)
        refresh()
    }

    @objc func menuRebuildNow(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { rebuildNow(key: key) }
    }

    @objc func menuToggleRebuild(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        setRebuild(key: key, enabled: !watcher.config.signalRebuildDisplays.contains(key))
    }

    @objc func menuSwitchOff(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { switchOff(key: key) }
    }

    @objc func menuSwitchOn(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { switchOn(key: key) }
    }

    /// Monitor abschalten und das merken, damit er auch nach dem Neu-Einstecken aus bleibt.
    func switchOff(key: String) {
        guard let id = externalsByKey()[key] else { return }
        if switchOffDisplay(id) {
            var c = watcher.config
            if !c.disabledDisplays.contains(key) { c.disabledDisplays.append(key) }
            watcher.updateConfig(c)
        }
        refresh()
    }

    func switchOn(key: String) {
        var c = watcher.config
        c.disabledDisplays.removeAll { $0 == key }
        watcher.updateConfig(c)
        switchOnDisplay(key: key)
        refresh()
    }

    func rebuildNow(key: String) {
        guard let id = externalsByKey()[key] else { return }
        rebuildSignal(id) { [weak self] in self?.refresh() }
    }

    /// Signal-Neuaufbau nach dem Zuklappen für einen Monitor ein- oder ausschalten.
    func setRebuild(key: String, enabled: Bool) {
        var c = watcher.config
        c.signalRebuildDisplays.removeAll { $0 == key }
        if enabled { c.signalRebuildDisplays.append(key) }
        let name = externalsByKey()[key].map(displayName) ?? key
        log("Nach dem Zuklappen Signal neu aufbauen für \(name): \(enabled ? "an" : "aus")")
        watcher.updateConfig(c)
        refresh()
    }

    @objc func menuApplyProfile(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { applyProfile(named: name) }
    }

    @objc func menuSaveProfile() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Profil speichern"
        alert.informativeText = "Merkt sich Auflösung und Hz der verbundenen externen Monitore. "
            + "DockFix stellt sie danach automatisch wieder her – nach dem Einstecken, Zuklappen und Aufwachen."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Name, z. B. Schreibtisch"
        field.stringValue = watcher.activeProfileName ?? "Schreibtisch"
        alert.accessoryView = field
        alert.addButton(withTitle: "Speichern")
        alert.addButton(withTitle: "Abbrechen")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { saveProfile(named: field.stringValue) }
    }

    /// Modus, den du in DockFix wählst: einstellen und ins aktive Profil übernehmen, damit er bleibt.
    /// Danach fragt DockFix, ob er bleiben soll (nicht beim Zurückschalten nach „Modus sperren“).
    func setModeFromUser(key: String, modeID wanted: String, ask: Bool = true) {
        guard ask, let id = externalsByKey()[key], let mode = findMode(id, modeID: wanted) else {
            performSetMode(key: key, modeID: wanted)
            return
        }
        confirm.change("\(displayName(id)): \(modeLabel(mode))", seconds: watcher.config.confirmSeconds) {
            performSetMode(key: key, modeID: wanted)
        }
    }

    func performSetMode(key: String, modeID wanted: String) {
        guard let id = externalsByKey()[key], let mode = findMode(id, modeID: wanted) else {
            log("Dieser Modus ist gerade nicht verfügbar.")
            pushState()
            return
        }
        if let before = CGDisplayCopyDisplayMode(id), modeID(before) != wanted { previousMode[key] = modeID(before) }
        guard setMode(id, mode) else {
            log("Umschalten bei \(displayName(id)) fehlgeschlagen.")
            pushState()
            return
        }
        log("Manuell: \(displayName(id)) → \(describe(mode))")
        var store = loadProfiles()
        if let name = watcher.activeProfileName,
            let p = store.profiles.firstIndex(where: { $0.name == name }),
            let d = store.profiles[p].displays.firstIndex(where: { $0.key == key })
        {
            store.profiles[p].displays[d] = ProfileDisplay(id: id, mode: mode)
            saveProfiles(store)
            log("Profil „\(name)“ angepasst: \(store.profiles[p].displays[d].summary)")
        }
        refresh()
    }

    func saveProfile(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let entries = externalDisplays().compactMap { id in
            CGDisplayCopyDisplayMode(id).map { ProfileDisplay(id: id, mode: $0) }
        }
        guard !entries.isEmpty else {
            log("Profil „\(name)“ nicht gespeichert: Es sind keine externen Monitore verbunden.")
            pushState()
            return
        }
        var store = loadProfiles()
        if let i = store.profiles.firstIndex(where: { $0.name == name }) {
            store.profiles[i].displays = entries
            store.profiles[i].auto = true
        } else {
            store.profiles.append(Profile(name: name, displays: entries))
        }
        store.active = name
        saveProfiles(store)
        log("Profil „\(name)“ gespeichert: " + entries.map(\.summary).joined(separator: ", "))
        watcher.reapply()
    }

    /// „Anwenden“ heißt: dieses Profil ab jetzt verwenden (auch automatisch).
    func applyProfile(named name: String) {
        var store = loadProfiles()
        guard let i = store.profiles.firstIndex(where: { $0.name == name }) else { return }
        confirm.change("Profil „\(name)“ angewendet", seconds: watcher.config.confirmSeconds) {
            store.profiles[i].auto = true
            store.active = name
            saveProfiles(store)
            log("Profil „\(name)“ ausgewählt.")
            watcher.reapply()
        }
    }

    // MARK: Anordnung, Hauptbildschirm, Ton

    func moveFromUser(key: String, x: Double, y: Double) {
        guard let id = arrangedByKey()[key] else { return }
        confirm.change("Anordnung: \(displayName(id)) verschoben", seconds: watcher.config.confirmSeconds) {
            if moveDisplay(id, to: CGPoint(x: x, y: y)) { storeLayoutInActiveProfile() }
        }
        refresh()
    }

    func mainFromUser(key: String) {
        guard let id = arrangedByKey()[key] else { return }
        confirm.change("\(displayName(id)) ist jetzt Hauptbildschirm", seconds: watcher.config.confirmSeconds) {
            if makeMainDisplay(id) { storeLayoutInActiveProfile() }
        }
        refresh()
    }

    /// Anordnung und Hauptbildschirm, die du in DockFix änderst, ins aktive Profil übernehmen.
    func storeLayoutInActiveProfile() {
        guard let name = watcher.activeProfileName else { return }
        var store = loadProfiles()
        guard let p = store.profiles.firstIndex(where: { $0.name == name }) else { return }
        let byKey = arrangedByKey()
        for i in store.profiles[p].displays.indices {
            guard let id = byKey[store.profiles[p].displays[i].key] else { continue }
            let o = displayOrigin(id)
            store.profiles[p].displays[i].x = Int(o.x)
            store.profiles[p].displays[i].y = Int(o.y)
            store.profiles[p].displays[i].main = CGDisplayIsMain(id) != 0
        }
        saveProfiles(store)
        log("Profil „\(name)“: Anordnung übernommen.")
    }

    /// Tonausgabe oder Mikrofon eines Profils festlegen; leere UID = unverändert lassen.
    func setProfileAudio(named name: String, input: Bool, uid: String) {
        var store = loadProfiles()
        guard let i = store.profiles.firstIndex(where: { $0.name == name }) else { return }
        let device = audioDevices().first { $0.uid == uid }
        let old = input ? store.profiles[i].audioInput : store.profiles[i].audioOutput
        let choice = uid.isEmpty ? nil : AudioChoice(uid: uid, name: device?.name ?? old?.name ?? uid)
        if input { store.profiles[i].audioInput = choice } else { store.profiles[i].audioOutput = choice }
        saveProfiles(store)
        log("Profil „\(name)“: \(input ? "Mikrofon" : "Tonausgabe") → \(choice?.name ?? "unverändert")")
        if name == watcher.activeProfileName { applyProfileAudio(store.profiles[i]) }
        refresh()
    }

    func deleteProfile(named name: String) {
        var store = loadProfiles()
        store.profiles.removeAll { $0.name == name }
        if store.active == name { store.active = nil }
        saveProfiles(store)
        log("Profil „\(name)“ gelöscht.")
        watcher.reapply()
    }

    func setProfileAuto(named name: String, enabled: Bool) {
        var store = loadProfiles()
        guard let i = store.profiles.firstIndex(where: { $0.name == name }) else { return }
        store.profiles[i].auto = enabled
        if !enabled && store.active == name { store.active = nil }
        saveProfiles(store)
        log("Profil „\(name)“: automatisch wiederherstellen \(enabled ? "an" : "aus").")
        watcher.reapply()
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

    func profileStates() -> [[String: Any]] {
        let keys = Set(externalsByKey().keys)
        return loadProfiles().profiles.map { p in
            [
                "name": p.name,
                "auto": p.auto,
                "active": p.name == watcher.activeProfileName,
                "available": p.covers(keys),
                "summary": p.displays.map(\.summary),
                "displays": p.displays.map { d -> [String: Any] in
                    [
                        "name": d.name, "main": d.main ?? false,
                        "label": modeLabel(width: d.width, height: d.height, pixelWidth: d.pixelWidth, hz: d.hz),
                    ]
                },
                "audioOutput": p.audioOutput.map { ["uid": $0.uid, "name": $0.name] } as Any,
                "audioInput": p.audioInput.map { ["uid": $0.uid, "name": $0.name] } as Any,
            ]
        }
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
            "displays": displayStates(modesFor: c),
            "switchedOff": switchedOff.map { ["key": $0.key, "name": $0.value.name] },
            "canSwitch": canSwitchDisplays,
            "layout": layoutStates(),
            "audio": audioStates(),
            "profiles": profileStates(),
            "activeProfile": watcher.activeProfileName as Any,
            "statusLine": statusLine(),
            "inDropout": watcher.inDropout,
            "attempts": watcher.attempts,
            "config": [
                "maxRefreshHz": c.maxRefreshHz,
                "maxResolution": c.maxResolution ?? "",
                "minExternalDisplays": c.minExternalDisplays,
                "autoRecover": c.autoRecover,
                "resyncAfterLidClose": c.resyncAfterLidClose,
                "allowDisplaySleep": c.allowDisplaySleep,
                "confirmSeconds": c.confirmSeconds,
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
            if let s = body["allowDisplaySleep"] as? Bool { c.allowDisplaySleep = s }
            if let n = body["confirmSeconds"] as? Double { c.confirmSeconds = max(0, n) }
            watcher.updateConfig(c)
        case "updateAvailable":
            // Neue Version gefunden: Menü anpassen; beim ersten Mal pro Version das Fenster zeigen.
            guard let v = body["version"] as? String else { return }
            let isNew = availableUpdate != v
            availableUpdate = v
            if isNew && (body["announce"] as? Bool ?? false) { showWindow() }
        case "upToDate":
            availableUpdate = nil
        case "setMode":
            if let key = body["key"] as? String, let mode = body["mode"] as? String {
                setModeFromUser(key: key, modeID: mode)
            }
        case "setRebuild":
            if let key = body["key"] as? String { setRebuild(key: key, enabled: body["enabled"] as? Bool ?? false) }
        case "blockMode":
            if let key = body["key"] as? String { blockCurrentMode(key: key) }
        case "unblockMode":
            if let key = body["key"] as? String, let mode = body["mode"] as? String { unblockMode(key: key, modeID: mode) }
        case "switchOff":
            if let key = body["key"] as? String { switchOff(key: key) }
        case "switchOn":
            if let key = body["key"] as? String { switchOn(key: key) }
        case "moveDisplay":
            if let key = body["key"] as? String, let x = body["x"] as? Double, let y = body["y"] as? Double {
                moveFromUser(key: key, x: x, y: y)
            }
        case "makeMain":
            if let key = body["key"] as? String { mainFromUser(key: key) }
        case "profileAudio":
            if let name = body["name"] as? String {
                setProfileAudio(named: name, input: body["input"] as? Bool ?? false, uid: body["uid"] as? String ?? "")
            }
        case "rebuildNow":
            if let key = body["key"] as? String { rebuildNow(key: key) }
        case "saveProfile":
            saveProfile(named: body["name"] as? String ?? "")
        case "applyProfile":
            if let name = body["name"] as? String { applyProfile(named: name) }
        case "deleteProfile":
            if let name = body["name"] as? String { deleteProfile(named: name) }
        case "profileAuto":
            if let name = body["name"] as? String { setProfileAuto(named: name, enabled: body["enabled"] as? Bool ?? true) }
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

    /// Beim Beenden keinen Monitor dunkel zurücklassen. Beim nächsten Start schaltet DockFix
    /// gemerkte Monitore wieder ab.
    func applicationWillTerminate(_ notification: Notification) {
        switchOnAllDisplays()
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
