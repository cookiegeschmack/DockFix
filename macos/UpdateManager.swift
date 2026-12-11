// UpdateFeature – nativer Teil (macOS, Swift/Cocoa + WKWebView)
// ------------------------------------------------------------------------------------------
// Ursprung: EasyKitchen (cookiegeschmack/EasyKitchen) – verallgemeinert für beliebige Apps.
//
// Aufgaben:
//   • Neuestes GitHub-Release prüfen (öffentlich ohne Konto; privat über gh CLI / Token)
//   • DMG herunterladen (URLSession mit Fortschritt; Ersatzweg gh CLI)
//   • Neue Version SICHER einsetzen: daneben kopieren → Version prüfen → tauschen → genau 1× neu starten
//   • Ergebnis in update-status.json festhalten und beim nächsten Start auswerten (keine Update-Schleife)
//   • Vorabprüfung, ob macOS das Ersetzen erlaubt (Schreibrechte, „App-Verwaltung“)
//   • Selbsthilfe: manuelle Installation (aufgehobene DMG), alte Kopie erkannt, In „Programme“ verschieben
//
// Einbindung: siehe docs/02-integration.md. Kurzfassung:
//   let updater = UpdateManager(config: UpdateConfig(appName: "MeineApp", githubRepo: "owner/MeineApp", ...))
//   updater.webView = webView; updater.window = window
//   controller.add(self, name:) für jeden Namen in UpdateManager.messageNames
//   userContentController(...): if updater.handle(message) { return }
//   Bootstrap-Script: updater.bootstrapJS() voranstellen
//   applicationDidFinishLaunching: updater.runLaunchChecks()
//   applicationShouldTerminate: if updater.isTerminatingForUpdate { return .terminateNow }

import Cocoa
import WebKit
import UniformTypeIdentifiers

struct UpdateConfig {
    /// Name der App = Name der .app und der DMG-Datei im Release („MeineApp“ → MeineApp.app / MeineApp.dmg)
    var appName: String
    /// GitHub-Repository „owner/repo“, dessen „Latest Release“ geprüft wird
    var githubRepo: String
    /// Ordner für update-status.json und eine aufgehobene Update-DMG (z. B. ~/Library/Application Support/<App>)
    var supportDirectory: URL
    /// Name des JS-Objekts, das Ergebnisse empfängt: window.<jsBridge>.onCheckResult / onProgress
    var jsBridge: String = "UpdateFeature"
    /// Präfix für Testschalter per Umgebungsvariable: <PREFIX>_NO_GH=1, <PREFIX>_TEST_HANG=1
    var envPrefix: String = "UPDATEFEATURE"
    /// Wo die App normalerweise liegt
    var standardInstallPath: String? = nil
    /// Beim Start aus DMG/Downloads anbieten, die App in „Programme“ zu verschieben
    var offerMoveToApplications: Bool = true
    /// Sprache der Hinweise: "de" oder "en" (kann sich zur Laufzeit ändern)
    var language: () -> String = { (Locale.preferredLanguages.first ?? "de").lowercased().hasPrefix("de") ? "de" : "en" }

    init(appName: String, githubRepo: String, supportDirectory: URL? = nil) {
        self.appName = appName
        self.githubRepo = githubRepo
        if let dir = supportDirectory {
            self.supportDirectory = dir
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.supportDirectory = base.appendingPathComponent(appName, isDirectory: true)
        }
    }
}

final class UpdateManager: NSObject, URLSessionDownloadDelegate {

    /// Diese Nachrichten-Namen muss der WKUserContentController registrieren.
    static let messageNames = ["nativeCheckUpdate", "nativePerformUpdate", "nativeInstallLocalDMG", "nativeOpenURL"]

    let cfg: UpdateConfig
    weak var webView: WKWebView?
    weak var window: NSWindow?

    /// Wird vor dem Beenden für das Update aufgerufen (Daten sichern o. Ä.). `done()` aufrufen, wenn fertig.
    /// Standard: löst in der Web-App „pagehide“ aus und wartet kurz.
    var prepareForQuit: ((_ done: @escaping () -> Void) -> Void)?

    private(set) var isTerminatingForUpdate = false
    private var pendingUpdateTag: String?
    private var activeDownloadTask: URLSessionDownloadTask?

    init(config: UpdateConfig) {
        self.cfg = config
        super.init()
        try? FileManager.default.createDirectory(at: cfg.supportDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Hilfen

    private var appName: String { cfg.appName }
    private func L(_ de: String, _ en: String) -> String { cfg.language() == "en" ? en : de }
    private func env(_ key: String) -> String? { ProcessInfo.processInfo.environment["\(cfg.envPrefix)_\(key)"] }

    var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }
    var releasesLatestURL: String { "https://github.com/\(cfg.githubRepo)/releases/latest" }
    var dmgLatestURL: String { "https://github.com/\(cfg.githubRepo)/releases/latest/download/\(appName).dmg" }
    var updateStatusURL: URL { cfg.supportDirectory.appendingPathComponent("update-status.json") }
    var keptUpdateDMG: URL { cfg.supportDirectory.appendingPathComponent("\(appName)-Update.dmg") }
    var standardAppPath: String { cfg.standardInstallPath ?? "/Applications/\(appName).app" }

    /// JS, das der Seite vor dem Laden bekannt gibt: nativ, installierte Version.
    func bootstrapJS() -> String {
        "window.__UF_NATIVE__ = true; window.__UF_VERSION__ = \(jsString(currentAppVersion));"
    }

    func jsString(_ s: String) -> String {
        if let d = try? JSONSerialization.data(withJSONObject: [s]), let a = String(data: d, encoding: .utf8) {
            return String(a.dropFirst().dropLast())
        }
        return "\"\""
    }

    func appVersion(atPath path: String) -> String? {
        NSDictionary(contentsOfFile: (path as NSString).appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    func normalizeVersion(_ v: String) -> [Int] {
        let cleaned = v.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]+", with: "", options: .regularExpression)
        let core = cleaned.split(separator: "-").first.map(String.init) ?? cleaned
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// 1 = a neuer, -1 = b neuer, 0 = gleich
    func compareVersions(_ a: String, _ b: String) -> Int {
        let va = normalizeVersion(a), vb = normalizeVersion(b)
        for i in 0..<max(va.count, vb.count) {
            let na = i < va.count ? va[i] : 0, nb = i < vb.count ? vb[i] : 0
            if na != nb { return na > nb ? 1 : -1 }
        }
        return 0
    }

    private func send(_ fn: String, _ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        let b = "window.\(cfg.jsBridge)"
        let js = "\(b) && \(b).\(fn) && \(b).\(fn)(\(json))"
        DispatchQueue.main.async { [weak self] in self?.webView?.evaluateJavaScript(js) }
    }

    func progress(_ stage: String, _ percent: Int, _ message: String) {
        send("onProgress", ["stage": stage, "percent": percent, "message": message])
    }

    private func toast(_ text: String) {
        let t = jsString(text)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.webView?.evaluateJavaScript("window.\(self.cfg.jsBridge) && window.\(self.cfg.jsBridge).toast && window.\(self.cfg.jsBridge).toast(\(t))")
        }
    }

    /// Menüpunkt „Nach Updates suchen…“
    func triggerManualCheck() {
        webView?.evaluateJavaScript("window.\(cfg.jsBridge) && window.\(cfg.jsBridge).check({ manual: true })")
    }

    // MARK: - Nachrichten aus der Web-App

    /// Gibt true zurück, wenn die Nachricht vom Update-Feature verarbeitet wurde.
    @discardableResult
    func handle(_ message: WKScriptMessage) -> Bool {
        switch message.name {
        case "nativeCheckUpdate":
            let d = message.body as? [String: Any] ?? [:]
            checkForUpdates(manual: (d["manual"] as? Bool) ?? false,
                            customToken: d["token"] as? String,
                            simulatedCurrentVersion: d["simulatedCurrentVersion"] as? String)
        case "nativePerformUpdate":
            performRemoteUpdate(dict: message.body as? [String: Any] ?? [:])
        case "nativeInstallLocalDMG":
            promptOrInstallLocalDMG(dict: message.body as? [String: Any] ?? [:])
        case "nativeOpenURL":
            if let s = message.body as? String, let url = URL(string: s) { NSWorkspace.shared.open(url) }
        default:
            return false
        }
        return true
    }

    // MARK: - Prozesse & GitHub-Zugang

    func findGHBinary() -> String? {
        if env("NO_GH") == "1" { return nil }     // Testschalter: Mac ohne GitHub-CLI simulieren
        let home = NSHomeDirectory()
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh", "\(home)/.local/bin/gh", "\(home)/bin/gh"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func runProcess(_ launchPath: String, args: [String], timeout: TimeInterval = 20) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        e["GH_PROMPT_DISABLED"] = "1"
        e["NO_COLOR"] = "1"
        proc.environment = e
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe(), errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter(); DispatchQueue.global().async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter(); DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        do { try proc.run() } catch { return (-1, "", error.localizedDescription) }
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        if sem.wait(timeout: .now() + timeout) == .timedOut { proc.terminate(); return (-2, "", "timeout \(Int(timeout))s") }
        _ = group.wait(timeout: .now() + 2)
        return (proc.terminationStatus,
                (String(data: outData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func resolveGitHubToken(customToken: String?) -> (token: String?, source: String) {
        if let c = customToken?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { return (c, "token") }
        if let gh = findGHBinary() {
            let r = runProcess(gh, args: ["auth", "token"])
            if r.exitCode == 0 && !r.stdout.isEmpty { return (r.stdout, "gh") }
        }
        return (nil, "none")
    }

    func downloadsDMGInfo() -> (exists: Bool, path: String) {
        let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard let dmg = dl?.appendingPathComponent("\(appName).dmg"), FileManager.default.fileExists(atPath: dmg.path) else { return (false, "") }
        return (true, dmg.path)
    }

    // MARK: - 1) Update-Prüfung

    func checkForUpdates(manual: Bool, customToken: String?, simulatedCurrentVersion: String?) {
        let localVer = (simulatedCurrentVersion?.isEmpty == false) ? simulatedCurrentVersion! : currentAppVersion
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let dl = self.downloadsDMGInfo()
            var releaseData: Data?
            var status = 0
            var authSource = "none"
            let custom = customToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            // a) private Repos: direkt über gh api (nutzt die Anmeldung des Entwicklers)
            if custom.isEmpty, let gh = self.findGHBinary() {
                let r = self.runProcess(gh, args: ["api", "repos/\(self.cfg.githubRepo)/releases/latest"], timeout: 10)
                if r.exitCode == 0, let d = r.stdout.data(using: .utf8), !d.isEmpty { releaseData = d; status = 200; authSource = "gh" }
            }
            // b) öffentliche Repos (oder Token): GitHub-API
            if status != 200 || releaseData == nil {
                let auth = self.resolveGitHubToken(customToken: customToken)
                authSource = auth.source
                if let url = URL(string: "https://api.github.com/repos/\(self.cfg.githubRepo)/releases/latest") {
                    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
                    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                    req.setValue("\(self.appName)-Updater/\(localVer)", forHTTPHeaderField: "User-Agent")
                    if let t = auth.token, !t.isEmpty { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
                    let sem = DispatchSemaphore(value: 0)
                    URLSession.shared.dataTask(with: req) { data, resp, _ in
                        if let http = resp as? HTTPURLResponse { status = http.statusCode }
                        releaseData = data
                        sem.signal()
                    }.resume()
                    _ = sem.wait(timeout: .now() + 11)
                }
            }

            guard status == 200, let data = releaseData,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                self.send("onCheckResult", [
                    "ok": false, "manual": manual, "authSource": authSource,
                    "authRequired": [0, 401, 403, 404].contains(status), "statusCode": status,
                    "currentVersion": localVer, "hasDownloadsDMG": dl.exists, "downloadsDMGPath": dl.path,
                    "releasePageUrl": self.releasesLatestURL
                ])
                return
            }
            let remote = tag.replacingOccurrences(of: "^[vV]+", with: "", options: .regularExpression)
            var assetApiUrl = "", assetBrowserUrl = self.dmgLatestURL
            if let assets = json["assets"] as? [[String: Any]],
               let dmg = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }) {
                assetApiUrl = (dmg["url"] as? String) ?? ""
                assetBrowserUrl = (dmg["browser_download_url"] as? String) ?? assetBrowserUrl
            }
            self.send("onCheckResult", [
                "ok": true, "manual": manual, "authSource": authSource,
                "updateAvailable": self.compareVersions(remote, localVer) > 0,
                "currentVersion": localVer, "latestVersion": remote, "tagName": tag,
                "releaseName": (json["name"] as? String) ?? tag, "releaseNotes": (json["body"] as? String) ?? "",
                "htmlUrl": (json["html_url"] as? String) ?? self.releasesLatestURL,
                "assetApiUrl": assetApiUrl, "assetBrowserUrl": assetBrowserUrl,
                "hasDownloadsDMG": dl.exists, "downloadsDMGPath": dl.path
            ])
        }
    }

    // MARK: - 2) Download

    func downloadViaGH(tagName: String, percent: Int) -> Bool {
        guard let gh = findGHBinary() else { return false }
        progress("downloading", percent, L("Lade neue \(appName).dmg über GitHub CLI (gh) herunter…", "Downloading new \(appName).dmg via GitHub CLI (gh)…"))
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("uf_gh_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        var args = ["release", "download"]
        if !tagName.isEmpty { args.append(tagName) }
        args += ["--repo", cfg.githubRepo, "--pattern", "*.dmg", "--dir", tmp.path, "--clobber"]
        let r = runProcess(gh, args: args, timeout: 60)
        let dmg = tmp.appendingPathComponent("\(appName).dmg")
        guard r.exitCode == 0, FileManager.default.fileExists(atPath: dmg.path) else { return false }
        progress("downloading", 82, L("Download abgeschlossen ✓ Bereite Installation vor…", "Download complete ✓ Preparing installation…"))
        installFromDMGOrApp(sourceURL: dmg, deleteSourceAfter: true)
        return true
    }

    func performRemoteUpdate(dict: [String: Any]) {
        let customToken = dict["token"] as? String
        let assetApiUrl = (dict["assetApiUrl"] as? String) ?? ""
        let assetBrowserUrl = (dict["assetBrowserUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? dmgLatestURL
        let tag = (dict["tagName"] as? String) ?? ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let custom = customToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if custom.isEmpty && self.downloadViaGH(tagName: tag, percent: 35) { return }
            let auth = self.resolveGitHubToken(customToken: customToken)
            self.pendingUpdateTag = tag
            self.progress("downloading", 10, self.L("Verbinde mit GitHub Release & starte Download…", "Connecting to GitHub release & starting download…"))
            let target = (!assetApiUrl.isEmpty && auth.token != nil) ? assetApiUrl : assetBrowserUrl
            guard let url = URL(string: target) else { self.fallbackGHDownloadOrFail(tagName: tag, reason: "URL"); return }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            req.setValue("\(self.appName)-Updater/\(self.currentAppVersion)", forHTTPHeaderField: "User-Agent")
            if target == assetApiUrl && !assetApiUrl.isEmpty { req.setValue("application/octet-stream", forHTTPHeaderField: "Accept") }
            if let t = auth.token, !t.isEmpty { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            let task = session.downloadTask(with: req)
            self.activeDownloadTask = task
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let loaded = Double(totalBytesWritten) / 1_048_576
        let total = totalBytesExpectedToWrite > 0 ? Double(totalBytesExpectedToWrite) / 1_048_576 : 3
        let pct = totalBytesExpectedToWrite > 0 ? Int(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 82) : 45
        progress("downloading", max(5, min(82, pct)),
                 String(format: L("Lade \(appName).dmg herunter (%.1f / %.1f MB)…", "Downloading \(appName).dmg (%.1f / %.1f MB)…"), loaded, total))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode >= 400 {
            fallbackGHDownloadOrFail(tagName: pendingUpdateTag ?? "", reason: "HTTP \(http.statusCode)")
            return
        }
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(appName)-Update-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.moveItem(at: location, to: tmp)
            installFromDMGOrApp(sourceURL: tmp, deleteSourceAfter: true)
        } catch {
            fallbackGHDownloadOrFail(tagName: pendingUpdateTag ?? "", reason: error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error { fallbackGHDownloadOrFail(tagName: pendingUpdateTag ?? "", reason: error.localizedDescription) }
    }

    func fallbackGHDownloadOrFail(tagName: String, reason: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if self.downloadViaGH(tagName: tagName, percent: 50) { return }
            self.progress("error", 0, self.L("Automatischer Download nicht möglich (\(reason)). Nutze „Direkt herunterladen“ und danach „Heruntergeladene DMG installieren“.",
                                             "Automatic download not possible (\(reason)). Use “Download directly” and then “Install downloaded DMG”."))
        }
    }

    func promptOrInstallLocalDMG(dict: [String: Any]) {
        if (dict["useDownloads"] as? Bool) == true {
            let dl = downloadsDMGInfo()
            if dl.exists { installFromDMGOrApp(sourceURL: URL(fileURLWithPath: dl.path), deleteSourceAfter: false); return }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let panel = NSOpenPanel()
            panel.title = self.L("Heruntergeladene \(self.appName).dmg (oder .app) zum Aktualisieren wählen", "Choose the downloaded \(self.appName).dmg (or .app) to update")
            panel.prompt = self.L("Installieren & neu starten", "Install & Restart")
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            var types: [UTType] = [.diskImage, .applicationBundle]
            if let t = UTType(filenameExtension: "dmg") { types.append(t) }
            panel.allowedContentTypes = types
            let done: (NSApplication.ModalResponse) -> Void = { resp in
                guard resp == .OK, let url = panel.url else { return }
                self.installFromDMGOrApp(sourceURL: url, deleteSourceAfter: false)
            }
            if let w = self.window { panel.beginSheetModal(for: w, completionHandler: done) } else { done(panel.runModal()) }
        }
    }

    // MARK: - 3) Installation (sicherer Austausch)

    func installFromDMGOrApp(sourceURL: URL, deleteSourceAfter: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var mountPoint = "", sourceAppPath = ""
            if sourceURL.pathExtension.lowercased() == "app" {
                sourceAppPath = sourceURL.path
            } else {
                self.progress("mounting", 86, self.L("Öffne Disk-Image im Hintergrund…", "Opening disk image in the background…"))
                mountPoint = (NSTemporaryDirectory() as NSString).appendingPathComponent("uf_mnt_\(UUID().uuidString)")
                try? FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
                let a = self.runProcess("/usr/bin/hdiutil", args: ["attach", sourceURL.path, "-mountpoint", mountPoint, "-nobrowse", "-readonly", "-noautoopen", "-quiet"])
                if a.exitCode != 0 {
                    self.progress("error", 0, self.L("Disk-Image konnte nicht geöffnet werden: ", "The disk image could not be opened: ") + a.stderr)
                    return
                }
                let candidate = (mountPoint as NSString).appendingPathComponent("\(self.appName).app")
                if FileManager.default.fileExists(atPath: candidate) { sourceAppPath = candidate }
                else if let items = try? FileManager.default.contentsOfDirectory(atPath: mountPoint),
                        let first = items.first(where: { $0.lowercased().hasSuffix(".app") }) {
                    sourceAppPath = (mountPoint as NSString).appendingPathComponent(first)
                }
            }
            guard !sourceAppPath.isEmpty, FileManager.default.fileExists(atPath: sourceAppPath) else {
                if !mountPoint.isEmpty { _ = self.runProcess("/usr/bin/hdiutil", args: ["detach", mountPoint, "-force", "-quiet"]) }
                self.progress("error", 0, self.L("Keine gültige \(self.appName).app im Update-Paket gefunden.", "No valid \(self.appName).app found in the update package."))
                return
            }
            self.progress("installing", 96, self.L("Aktualisiere \(self.appName).app & starte neu…", "Updating \(self.appName).app & restarting…"))

            // Aus DMG oder App Translocation gestartet → in den Programme-Ordner installieren
            let current = Bundle.main.bundleURL.path
            let temporary = current.hasPrefix("/Volumes/") || current.contains("/AppTranslocation/")
            let dest = temporary ? self.standardAppPath : current
            let pid = ProcessInfo.processInfo.processIdentifier
            let scriptPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("uf_update_\(pid).sh")
            let cleanupSource = deleteSourceAfter ? "rm -rf \"\(sourceURL.path)\"" : ""
            let detach = mountPoint.isEmpty ? "" : "/usr/bin/hdiutil detach \"\(mountPoint)\" -force -quiet || true\nrmdir \"\(mountPoint)\" 2>/dev/null || true"
            let newVersion = self.appVersion(atPath: sourceAppPath) ?? ""

            // Vorab: darf die App überhaupt ersetzt werden? Sonst NICHT beenden (verhindert Update-Schleife)
            let check = self.canReplaceApp(at: dest)
            if !check.ok {
                self.keepDMGForManualInstall(sourceURL)
                if !mountPoint.isEmpty { _ = self.runProcess("/usr/bin/hdiutil", args: ["detach", mountPoint, "-force", "-quiet"]) }
                if deleteSourceAfter { try? FileManager.default.removeItem(at: sourceURL) }
                self.progress("error", 0, self.L("Automatische Installation nicht möglich – siehe Hinweisfenster.", "Automatic installation not possible – see the message window."))
                self.offerManualInstall(reason: check.reason)
                return
            }
            self.keepDMGForManualInstall(sourceURL)   // für den Notfall aufheben (wird nach Erfolg gelöscht)

            let parent = (dest as NSString).deletingLastPathComponent
            let bin = "\(dest)/Contents/MacOS/\(self.appName)"
            let script = """
            #!/bin/bash
            # UpdateFeature: alte App beenden → neue daneben einsetzen & prüfen → tauschen → genau EINMAL neu starten
            exec </dev/null >/dev/null 2>&1
            OLD=\(pid)
            DEST="\(dest)"
            BIN="\(bin)"
            for i in $(seq 1 80); do kill -0 "$OLD" 2>/dev/null || break; sleep 0.1; done
            if kill -0 "$OLD" 2>/dev/null; then kill -TERM "$OLD" 2>/dev/null; sleep 1.5; fi
            if kill -0 "$OLD" 2>/dev/null; then kill -KILL "$OLD" 2>/dev/null; sleep 0.5; fi
            /usr/bin/pkill -TERM -f "$BIN" 2>/dev/null; sleep 0.5
            /usr/bin/pkill -KILL -f "$BIN" 2>/dev/null

            NEWVER="\(newVersion)"
            STATUS="\(self.updateStatusURL.path)"
            TMP="\(parent)/.\(self.appName)-neu-$$.app"
            BAK="\(parent)/.\(self.appName)-alt-$$.app"
            ERRF="$(/usr/bin/mktemp -t uf_err)"
            clean() { tr -d '"\\\\\\r' | tr '\\n' ' ' | cut -c1-300; }
            status() { printf '{"expected":"%s","ok":%s,"dest":"%s","error":"%s","dmg":"%s"}' "$NEWVER" "$1" "$DEST" "$(printf '%s' "$2" | clean)" "\(self.keptUpdateDMG.path)" > "$STATUS"; }
            fail() {
              status false "$1 $(cat "$ERRF" 2>/dev/null)"
              rm -rf "$TMP" 2>/dev/null
              \(detach)
              /usr/bin/open "$DEST"
              rm -f "$ERRF" "\(scriptPath)"
              exit 0
            }
            rm -rf "$TMP" 2>/dev/null
            /usr/bin/ditto "\(sourceAppPath)" "$TMP" 2>"$ERRF" || fail "\(self.L("Die neue Version konnte nicht kopiert werden.", "The new version could not be copied."))"
            [ "$(/usr/bin/defaults read "$TMP/Contents/Info" CFBundleShortVersionString 2>/dev/null)" = "$NEWVER" ] || fail "\(self.L("Die neue Version ist unvollständig.", "The new version is incomplete."))"
            /usr/bin/xattr -cr "$TMP" 2>/dev/null || true
            if [ -e "$DEST" ]; then
              mv "$DEST" "$BAK" 2>"$ERRF" || fail "\(self.L("macOS hat das Ersetzen der alten Version blockiert.", "macOS blocked replacing the old version."))"
            fi
            if ! mv "$TMP" "$DEST" 2>"$ERRF"; then mv "$BAK" "$DEST" 2>/dev/null; fail "\(self.L("Die neue Version konnte nicht eingesetzt werden.", "The new version could not be installed."))"; fi
            rm -rf "$BAK" 2>/dev/null
            [ "$(/usr/bin/defaults read "$DEST/Contents/Info" CFBundleShortVersionString 2>/dev/null)" = "$NEWVER" ] || fail "\(self.L("Nach dem Ersetzen wurde eine falsche Version gefunden.", "A wrong version was found after replacing."))"
            touch "$DEST"
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" 2>/dev/null || true
            status true ""
            rm -f "$ERRF"
            \(detach)
            \(cleanupSource)
            /usr/bin/pgrep -f "$BIN" >/dev/null || /usr/bin/open "$DEST"
            sleep 3
            /usr/bin/pgrep -f "$BIN" >/dev/null || /usr/bin/open -n "$DEST"
            rm -f "\(scriptPath)"
            """
            do {
                try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)
                try self.launchDetached(scriptPath)
                self.quitForUpdate()
            } catch {
                self.progress("error", 0, self.L("Update-Installation fehlgeschlagen: ", "Update installation failed: ") + error.localizedDescription)
            }
        }
    }

    private func launchDetached(_ scriptPath: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [scriptPath]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// Daten sichern, dann sofort beenden. `_exit` überspringt Aufräum-Routinen, die sonst hängen können.
    func quitForUpdate() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { _exit(0) }
            self.isTerminatingForUpdate = true
            var done = false
            let finish = {
                if done { return }
                done = true
                if self.env("TEST_HANG") == "1" { return }   // Testschalter: hängende App simulieren
                _exit(0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: finish)   // Sicherheitsnetz
            if let prep = self.prepareForQuit {
                prep { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: finish) }
            } else {
                self.webView?.evaluateJavaScript("window.dispatchEvent(new Event('pagehide')); true") { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: finish)
                }
            }
        }
    }

    /// Prüft VOR dem Beenden, ob die App an ihrem Ziel ersetzt werden darf (Schreibrechte, macOS „App-Verwaltung“).
    func canReplaceApp(at dest: String) -> (ok: Bool, reason: String) {
        let fm = FileManager.default
        let parent = (dest as NSString).deletingLastPathComponent
        if !fm.isWritableFile(atPath: parent) {
            return (false, L("Für den Ordner „\(parent)“ fehlen die Schreibrechte (z. B. weil \(appName) von einem anderen Benutzer installiert wurde).",
                             "There is no write permission for the folder “\(parent)” (e.g. because \(appName) was installed by another user)."))
        }
        if fm.fileExists(atPath: dest) {
            let probe = (dest as NSString).appendingPathComponent("Contents/.uf-update-test")
            if !fm.createFile(atPath: probe, contents: Data()) {
                return (false, L("macOS erlaubt \(appName) nicht, sich selbst zu aktualisieren (Schutz „App-Verwaltung“).",
                                 "macOS does not allow \(appName) to update itself (“App Management” protection)."))
            }
            try? fm.removeItem(atPath: probe)
        }
        return (true, "")
    }

    func keepDMGForManualInstall(_ source: URL) {
        guard source.pathExtension.lowercased() == "dmg", source.path != keptUpdateDMG.path else { return }
        try? FileManager.default.removeItem(at: keptUpdateDMG)
        try? FileManager.default.copyItem(at: source, to: keptUpdateDMG)
    }

    // MARK: - 4) Beim Start: Ergebnis auswerten & Selbsthilfe

    /// Im applicationDidFinishLaunching aufrufen (kurz verzögert, wenn das Fenster steht).
    func runLaunchChecks() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.checkUpdateOutcome() }
    }

    var isTemporaryLocation: Bool {
        let p = Bundle.main.bundlePath
        let downloads = (FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "/nonexistent") + "/"
        return p.hasPrefix("/Volumes/") || p.contains("/AppTranslocation/") || p.hasPrefix(downloads)
    }

    func checkUpdateOutcome() {
        let fm = FileManager.default
        let current = currentAppVersion
        let here = Bundle.main.bundlePath
        if let data = try? Data(contentsOf: updateStatusURL),
           let st = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            try? fm.removeItem(at: updateStatusURL)
            let expected = (st["expected"] as? String) ?? ""
            let ok = (st["ok"] as? Bool) ?? false
            let dest = (st["dest"] as? String) ?? ""
            let err = (st["error"] as? String) ?? ""
            if !expected.isEmpty && compareVersions(current, expected) >= 0 {
                try? fm.removeItem(at: keptUpdateDMG)
                toast(L("Update auf v\(current) installiert ✓", "Updated to v\(current) ✓"))
                return
            }
            if ok, !dest.isEmpty, dest != here, let v = appVersion(atPath: dest), compareVersions(v, current) > 0 {
                offerOpenNewerCopy(path: dest, version: v); return
            }
            if !expected.isEmpty {
                offerManualInstall(reason: err.isEmpty ? L("Die neue Version v\(expected) konnte nicht eingesetzt werden.", "The new version v\(expected) could not be installed.") : err)
                return
            }
        }
        if here != standardAppPath, let v = appVersion(atPath: standardAppPath),
           compareVersions(v, current) > 0 || (isTemporaryLocation && compareVersions(v, current) == 0) {
            offerOpenNewerCopy(path: standardAppPath, version: v); return
        }
        if cfg.offerMoveToApplications && isTemporaryLocation && !UserDefaults.standard.bool(forKey: "uf.skipMoveToApplications") {
            offerMoveToApplications()
        }
    }

    func offerOpenNewerCopy(path: String, version: String) {
        let alert = NSAlert()
        alert.messageText = L("Neuere Version gefunden", "Newer version found")
        alert.informativeText = L("Du hast eine ältere Kopie von \(appName) (v\(currentAppVersion)) geöffnet:\n\(Bundle.main.bundlePath)\n\nDie aktuelle Version v\(version) liegt hier:\n\(path)\n\nTipp: Öffne \(appName) künftig aus dem Programme-Ordner und lösche die alte Kopie bzw. wirf die DMG aus.",
                                  "You opened an older copy of \(appName) (v\(currentAppVersion)):\n\(Bundle.main.bundlePath)\n\nThe current version v\(version) is here:\n\(path)\n\nTip: Open \(appName) from the Applications folder from now on and delete the old copy or eject the DMG.")
        alert.addButton(withTitle: L("Neue Version öffnen", "Open New Version"))
        alert.addButton(withTitle: L("Später", "Later"))
        if alert.runModal() == .alertFirstButtonReturn {
            let c = NSWorkspace.OpenConfiguration()
            c.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: c) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
    }

    func offerManualInstall(reason: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let hasDMG = FileManager.default.fileExists(atPath: self.keptUpdateDMG.path)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = self.L("Update konnte nicht automatisch installiert werden", "The update could not be installed automatically")
            alert.informativeText = reason + self.L(
                "\n\nSo klappt es:\n• Manuell installieren: Das Update-Fenster öffnet sich und \(self.appName) wird beendet. Ziehe dann „\(self.appName)“ auf „Applications“ und wähle „Ersetzen“.\n• Oder dauerhaft erlauben: Systemeinstellungen → Datenschutz & Sicherheit → App-Verwaltung → \(self.appName) einschalten.\n\nDeine Daten bleiben in jedem Fall erhalten.",
                "\n\nHow to fix it:\n• Install manually: the update window opens and \(self.appName) quits. Then drag “\(self.appName)” onto “Applications” and choose “Replace”.\n• Or allow it permanently: System Settings → Privacy & Security → App Management → turn on \(self.appName).\n\nYour data is kept in any case.")
            alert.addButton(withTitle: hasDMG ? self.L("Manuell installieren", "Install Manually") : self.L("Download-Seite öffnen", "Open Download Page"))
            alert.addButton(withTitle: self.L("Systemeinstellungen öffnen", "Open System Settings"))
            alert.addButton(withTitle: self.L("Abbrechen", "Cancel"))
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if hasDMG {
                    NSWorkspace.shared.open(self.keptUpdateDMG)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { NSApp.terminate(nil) }   // damit Finder ersetzen darf
                } else if let url = URL(string: self.releasesLatestURL) {
                    NSWorkspace.shared.open(url)
                }
            case .alertSecondButtonReturn:
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") { NSWorkspace.shared.open(url) }
            default: break
            }
        }
    }

    func offerMoveToApplications() {
        let alert = NSAlert()
        alert.messageText = L("In den Programme-Ordner verschieben?", "Move to Applications folder?")
        alert.informativeText = L("\(appName) läuft gerade direkt aus dem Installationsfenster (DMG) bzw. aus „Downloads“ – also wie von einem externen Laufwerk.\n\nDamit \(appName) wie ein normales Programm funktioniert (Launchpad, Spotlight, Updates), sollte es im Programme-Ordner liegen. Ein Klick genügt: \(appName) wird dorthin kopiert und neu gestartet.",
                                  "\(appName) is currently running directly from the installer window (DMG) or from “Downloads” – like from an external drive.\n\nTo work like a normal app (Launchpad, Spotlight, updates), \(appName) should be in the Applications folder. One click is enough: \(appName) is copied there and restarted.")
        alert.addButton(withTitle: L("In Programme verschieben", "Move to Applications"))
        alert.addButton(withTitle: L("Nicht jetzt", "Not Now"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L("Nicht mehr fragen", "Don’t ask again")
        let resp = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: "uf.skipMoveToApplications") }
        guard resp == .alertFirstButtonReturn else { return }

        let dest = standardAppPath
        let check = canReplaceApp(at: dest)
        if !check.ok {
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = L("Verschieben nicht möglich", "Moving not possible")
            a.informativeText = check.reason + L("\n\nZiehe \(appName) bitte selbst in den Programme-Ordner.", "\n\nPlease drag \(appName) into the Applications folder yourself.")
            a.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            return
        }
        let src = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        var volume = ""
        if src.hasPrefix("/Volumes/") {
            let c = src.split(separator: "/")
            if c.count >= 2 { volume = "/Volumes/" + c[1] }
        }
        let parent = (dest as NSString).deletingLastPathComponent
        let scriptPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("uf_move_\(pid).sh")
        let script = """
        #!/bin/bash
        exec </dev/null >/dev/null 2>&1
        for i in $(seq 1 80); do kill -0 \(pid) 2>/dev/null || break; sleep 0.1; done
        DEST="\(dest)"
        TMP="\(parent)/.\(appName)-neu-$$.app"
        BAK="\(parent)/.\(appName)-alt-$$.app"
        rm -rf "$TMP"
        if /usr/bin/ditto "\(src)" "$TMP"; then
          /usr/bin/xattr -cr "$TMP" 2>/dev/null || true
          if [ -e "$DEST" ]; then mv "$DEST" "$BAK" || { rm -rf "$TMP"; /usr/bin/open "\(src)"; exit 0; }; fi
          if mv "$TMP" "$DEST"; then rm -rf "$BAK"; else mv "$BAK" "$DEST" 2>/dev/null; fi
        fi
        rm -rf "$TMP" 2>/dev/null
        if [ -d "$DEST" ]; then
          /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" 2>/dev/null || true
          /usr/bin/open "$DEST"
          \(volume.isEmpty ? "" : "sleep 2; /usr/bin/hdiutil detach \"\(volume)\" -quiet || true")
        else
          /usr/bin/open "\(src)"
        fi
        rm -f "\(scriptPath)"
        """
        do {
            try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
            try launchDetached(scriptPath)
            quitForUpdate()
        } catch {
            let a = NSAlert()
            a.messageText = L("Verschieben fehlgeschlagen: ", "Moving failed: ") + error.localizedDescription
            a.runModal()
        }
    }
}
