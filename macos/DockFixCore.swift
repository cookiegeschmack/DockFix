// DockFix – Kern: Monitore erkennen, Sparmodus, Watchdog, Protokoll.
//
//   1. Sparmodus: Sobald (standardmäßig) zwei externe Monitore dranhängen, werden
//      Bildwiederholrate und optional die Auflösung begrenzt. Das senkt die
//      Datenmenge, die durch das Dock muss.
//   2. Watchdog: Fällt einer von mehreren Monitoren weg, während das Dock noch
//      verbunden ist, baut DockFix das Signal jedes Monitors über einen kurzen
//      Moduswechsel neu auf. Die Bildschirme gehen dabei nicht aus, der Mac bleibt entsperrt.
//   3. Protokoll: Alle Ereignisse landen in ~/Library/Logs/DockFix.log.
//
// Wird sowohl von der Menüleisten-App (main.swift) als auch von den Terminal-Befehlen genutzt.

import AppKit
import CoreGraphics
import Foundation
import IOKit

// MARK: - Pfade und Protokoll

let home = FileManager.default.homeDirectoryForCurrentUser
let configURL = home.appendingPathComponent(".config/dockfix/config.json")
let logURL = home.appendingPathComponent("Library/Logs/DockFix.log")

let timestampFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f
}()

func log(_ message: String) {
    let line = "[\(timestampFormatter.string(from: Date()))] \(message)\n"
    let data = line.data(using: .utf8)!
    FileHandle.standardOutput.write(data)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: logURL)
    }
}

/// Die letzten Zeilen des Protokolls (für das Statusfenster).
func recentLogLines(_ count: Int) -> [String] {
    guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
    return Array(text.split(separator: "\n").suffix(count).map(String.init))
}

// MARK: - Konfiguration

struct Config: Codable {
    /// Höchste Bildwiederholrate für externe Monitore im Sparmodus.
    var maxRefreshHz: Double = 60
    /// Höchste Signal-Auflösung in Pixeln, z. B. "2560x1440". Leer = keine Grenze.
    var maxResolution: String? = ""
    /// Sparmodus erst ab so vielen externen Monitoren.
    var minExternalDisplays: Int = 2
    /// Bei einem Aussetzer automatisch neu verbinden (Signal neu aufbauen, Mac bleibt entsperrt).
    var autoRecover: Bool = true
    /// Mindestabstand zwischen zwei Reparaturversuchen in Sekunden.
    var recoverCooldownSeconds: Double = 45
    /// Nach so vielen erfolglosen Versuchen gibt der Watchdog auf.
    var maxRecoverAttempts: Int = 3
    /// Nach dem Zuklappen des Laptops die Bildschirme einmal neu verbinden.
    var resyncAfterLidClose: Bool = true
    /// Wartezeit nach dem Zuklappen, bis macOS die Monitore umgestellt hat.
    var lidResyncDelaySeconds: Double = 4
    /// Monitore (Kennungen), deren Signal nach dem Zuklappen komplett neu aufgebaut wird
    /// (kurz andere Hz-Zahl, dann zurück).
    var signalRebuildDisplays: [String] = []
    /// Als letzten Ausweg die Bildschirme kurz ausschalten. Das sperrt den Mac, wenn macOS nach dem
    /// Ausschalten des Bildschirms ein Passwort verlangt – deshalb standardmäßig aus.
    var allowDisplaySleep: Bool = false
    /// Abgeschaltete Monitore (Kennungen). DockFix schaltet sie auch nach dem Neu-Einstecken wieder ab.
    var disabledDisplays: [String] = []
    /// Nach Änderungen in DockFix so lange fragen, ob sie bleiben sollen; 0 = nicht fragen.
    var confirmSeconds: Double = 30
    /// Gesperrte Modi je Monitor (Kennung → Modus-Kennungen): Modi, bei denen der Monitor schwarz bleibt.
    var blockedModes: [String: [String]] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        maxRefreshHz = try c.decodeIfPresent(Double.self, forKey: .maxRefreshHz) ?? d.maxRefreshHz
        maxResolution = try c.decodeIfPresent(String.self, forKey: .maxResolution) ?? ""
        minExternalDisplays = try c.decodeIfPresent(Int.self, forKey: .minExternalDisplays) ?? d.minExternalDisplays
        autoRecover = try c.decodeIfPresent(Bool.self, forKey: .autoRecover) ?? d.autoRecover
        recoverCooldownSeconds = try c.decodeIfPresent(Double.self, forKey: .recoverCooldownSeconds) ?? d.recoverCooldownSeconds
        maxRecoverAttempts = try c.decodeIfPresent(Int.self, forKey: .maxRecoverAttempts) ?? d.maxRecoverAttempts
        resyncAfterLidClose = try c.decodeIfPresent(Bool.self, forKey: .resyncAfterLidClose) ?? d.resyncAfterLidClose
        lidResyncDelaySeconds = try c.decodeIfPresent(Double.self, forKey: .lidResyncDelaySeconds) ?? d.lidResyncDelaySeconds
        signalRebuildDisplays = try c.decodeIfPresent([String].self, forKey: .signalRebuildDisplays) ?? []
        allowDisplaySleep = try c.decodeIfPresent(Bool.self, forKey: .allowDisplaySleep) ?? d.allowDisplaySleep
        disabledDisplays = try c.decodeIfPresent([String].self, forKey: .disabledDisplays) ?? []
        confirmSeconds = try c.decodeIfPresent(Double.self, forKey: .confirmSeconds) ?? d.confirmSeconds
        blockedModes = try c.decodeIfPresent([String: [String]].self, forKey: .blockedModes) ?? [:]
    }

    /// maxResolution als (Breite, Höhe), falls gesetzt und lesbar.
    var maxPixels: (Int, Int)? {
        guard let s = maxResolution?.lowercased(), !s.isEmpty else { return nil }
        let parts = s.split(separator: "x").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    var summary: String {
        "max. \(Int(maxRefreshHz)) Hz, max. Auflösung \(maxPixels.map { "\($0.0)x\($0.1)" } ?? "unbegrenzt"), "
            + "Sparmodus ab \(minExternalDisplays) externen Monitoren, "
            + "Auto-Reparatur \(autoRecover ? "an" : "aus"), "
            + "neu verbinden nach Zuklappen \(resyncAfterLidClose ? "an" : "aus")"
            + (signalRebuildDisplays.isEmpty ? "" : ", Signal-Neuaufbau für \(signalRebuildDisplays.count) Monitor(e)")
            + (allowDisplaySleep ? ", Bildschirme ausschalten als letzter Ausweg" : "")
            + (disabledDisplays.isEmpty ? "" : ", \(disabledDisplays.count) Monitor(e) abgeschaltet")
    }
}

/// Gesperrte Modi der aktuellen Konfiguration; usableModes() lässt sie weg.
var blockedModeIDs: [String: [String]] = [:]

func loadConfig() -> Config {
    if let data = try? Data(contentsOf: configURL) {
        if let config = try? JSONDecoder().decode(Config.self, from: data) {
            blockedModeIDs = config.blockedModes
            return config
        }
        log("Konfiguration \(configURL.path) ist fehlerhaft, nutze Standardwerte.")
        return Config()
    }
    // Noch keine Datei: Standard anlegen, damit man sie bearbeiten kann.
    saveConfig(Config())
    return Config()
}

func saveConfig(_ config: Config) {
    blockedModeIDs = config.blockedModes
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(config) else { return }
    try? FileManager.default.createDirectory(
        at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: configURL)
}

// MARK: - Deckel (Zuklappen)

/// true = Deckel zu, false = offen, nil = kein Deckel (z. B. Mac mini) oder nicht lesbar.
func isLidClosed() -> Bool? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard let value = IORegistryEntryCreateCFProperty(
        service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    else { return nil }
    return (value as? NSNumber)?.boolValue
}

func lidText(_ closed: Bool?) -> String {
    switch closed {
    case true?: return "zu"
    case false?: return "offen"
    default: return "unbekannt"
    }
}

// MARK: - Monitore und Modi

func onlineDisplays() -> [CGDirectDisplayID] {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
    return Array(ids.prefix(Int(count)))
}

func externalDisplays() -> [CGDirectDisplayID] {
    onlineDisplays().filter { CGDisplayIsBuiltin($0) == 0 }
}

func displayName(_ id: CGDirectDisplayID) -> String {
    for screen in NSScreen.screens {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
            number.uint32Value == id
        {
            return screen.localizedName
        }
    }
    return String(format: "Monitor %04X:%04X", CGDisplayVendorNumber(id), CGDisplayModelNumber(id))
}

/// Alle Modi, die macOS für den Monitor anbietet – auch gesperrte.
func allModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
    let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
    let all = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
    return all.filter { $0.isUsableForDesktopGUI() }
}

/// Nutzbare Modi ohne die gesperrten. Sparmodus, Profile, Neuaufbau und Auswahllisten nutzen nur diese.
func usableModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
    let blocked = Set(blockedModeIDs[displayKey(id)] ?? [])
    return allModes(id).filter { !blocked.contains(modeID($0)) }
}

func isBlocked(_ id: CGDirectDisplayID, _ mode: CGDisplayMode) -> Bool {
    (blockedModeIDs[displayKey(id)] ?? []).contains(modeID(mode))
}

/// Ersatz für einen gesperrten Modus: Modus aus dem aktiven Profil, sonst dieselbe Auflösung mit der
/// nächstniedrigeren Hz-Zahl (oder der nächsthöheren), sonst der beste andere Modus.
func safeMode(for id: CGDirectDisplayID, instead current: CGDisplayMode) -> CGDisplayMode? {
    let modes = usableModes(id)
    if let profile = chooseProfile(loadProfiles(), connected: Set(externalsByKey().keys)),
        let entry = profile.displays.first(where: { $0.key == displayKey(id) }),
        let match = modes.first(where: { entry.matches($0) })
    {
        return match
    }
    let same = modes.filter {
        $0.width == current.width && $0.height == current.height
            && $0.pixelWidth == current.pixelWidth && $0.pixelHeight == current.pixelHeight
    }
    if let lower = same.filter({ $0.refreshRate < current.refreshRate }).max(by: { $0.refreshRate < $1.refreshRate }) {
        return lower
    }
    if let higher = same.min(by: { $0.refreshRate < $1.refreshRate }) { return higher }
    return modes.max { a, b in
        a.pixelWidth * a.pixelHeight != b.pixelWidth * b.pixelHeight
            ? a.pixelWidth * a.pixelHeight < b.pixelWidth * b.pixelHeight : a.refreshRate < b.refreshRate
    }
}

/// Grobe Datenrate des Bildsignals: 8 Bit RGB plus ca. 10 % Austastlücke.
func estimatedGbps(_ m: CGDisplayMode) -> Double {
    let hz = m.refreshRate > 0 ? m.refreshRate : 60
    return Double(m.pixelWidth * m.pixelHeight) * hz * 24 * 1.1 / 1e9
}

func hzText(_ m: CGDisplayMode) -> String {
    guard m.refreshRate > 0 else { return "? Hz" }
    let whole = m.refreshRate.rounded() == m.refreshRate
    return String(format: whole ? "%.0f Hz" : "%.2f Hz", m.refreshRate)
}

func describe(_ m: CGDisplayMode) -> String {
    var s = "\(m.width)x\(m.height) @ \(hzText(m))"
    if m.pixelWidth != m.width { s += " (HiDPI, Signal \(m.pixelWidth)x\(m.pixelHeight))" }
    return s + String(format: ", ca. %.1f Gbit/s", estimatedGbps(m))
}

func fits(_ m: CGDisplayMode, _ c: Config) -> Bool {
    if m.refreshRate > c.maxRefreshHz + 0.5 { return false }
    if let (w, h) = c.maxPixels, m.pixelWidth > w || m.pixelHeight > h { return false }
    return true
}

/// Bester Modus innerhalb der Grenzen. Bevorzugt dieselbe Ansichtsgröße wie bisher,
/// damit Fenster und Schrift gleich groß bleiben; dann möglichst scharf, dann möglichst viele Hz.
func bestMode(for id: CGDirectDisplayID, current: CGDisplayMode, config c: Config) -> CGDisplayMode? {
    let candidates = usableModes(id).filter { fits($0, c) }
    let sameLook = candidates.filter { $0.width == current.width && $0.height == current.height }
    let pool = sameLook.isEmpty ? candidates : sameLook
    return pool.max { a, b in
        let pa = a.pixelWidth * a.pixelHeight
        let pb = b.pixelWidth * b.pixelHeight
        if pa != pb { return pa < pb }
        if a.refreshRate != b.refreshRate { return a.refreshRate < b.refreshRate }
        return a.width * a.height < b.width * b.height
    }
}

/// Stellt den Modus ein. "permanently": macOS merkt sich die Einstellung für diesen Monitor,
/// beim nächsten Einstecken startet er gleich mit dem sparsamen Modus.
func setMode(_ id: CGDirectDisplayID, _ mode: CGDisplayMode, permanently: Bool = true) -> Bool {
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success else { return false }
    guard CGConfigureDisplayWithDisplayMode(config, id, mode, nil) == .success else {
        CGCancelDisplayConfiguration(config)
        return false
    }
    return CGCompleteDisplayConfiguration(config, permanently ? .permanently : .forSession) == .success
}

/// Setzt alle externen Monitore auf einen Modus innerhalb der Grenzen. Gibt die Zahl der Umstellungen zurück.
/// Monitore in `skipping` bleiben unberührt (sie werden von einem Profil gesteuert).
@discardableResult
func enforceLimits(_ c: Config, skipping: Set<CGDirectDisplayID> = []) -> Int {
    var changed = 0
    for id in externalDisplays() where !skipping.contains(id) {
        guard let current = CGDisplayCopyDisplayMode(id) else { continue }
        let name = displayName(id)
        if fits(current, c) { continue }
        guard let target = bestMode(for: id, current: current, config: c) else {
            log("Sparmodus: Für \(name) gibt es keinen Modus innerhalb der Grenzen.")
            continue
        }
        if target.ioDisplayModeID == current.ioDisplayModeID { continue }
        log("Sparmodus: \(name): \(describe(current)) → \(describe(target))")
        if setMode(id, target) {
            changed += 1
        } else {
            log("Sparmodus: Umschalten bei \(name) fehlgeschlagen.")
        }
    }
    return changed
}

func snapshot() -> String {
    let ids = externalDisplays()
    if ids.isEmpty { return "keine externen Monitore" }
    var total = 0.0
    let parts = ids.map { id -> String in
        guard let m = CGDisplayCopyDisplayMode(id) else { return "\(displayName(id)): ?" }
        total += estimatedGbps(m)
        return "\(displayName(id)): \(describe(m))"
    }
    return parts.joined(separator: " | ") + String(format: " | gesamt ca. %.1f Gbit/s", total)
}

/// Alle Monitore als einfache Werte (für das Statusfenster).
/// Mit `modesFor` bekommen externe Monitore zusätzlich ihre Modusliste (für die Auswahl).
func displayStates(modesFor config: Config? = nil) -> [[String: Any]] {
    onlineDisplays().compactMap { id in
        guard let m = CGDisplayCopyDisplayMode(id) else { return nil }
        let builtin = CGDisplayIsBuiltin(id) != 0
        var state: [String: Any] = [
            "name": displayName(id),
            "key": displayKey(id),
            "builtin": builtin,
            "label": modeLabel(m),
            "look": "\(m.width)×\(m.height)",
            "signal": "\(m.pixelWidth)×\(m.pixelHeight)",
            "hidpi": m.pixelWidth != m.width,
            "hz": hzText(m),
            "gbps": (estimatedGbps(m) * 10).rounded() / 10,
            "mode": modeID(m),
            "w": m.width, "h": m.height, "pw": m.pixelWidth, "ph": m.pixelHeight,
            "hzValue": (m.refreshRate * 100).rounded() / 100,
            "main": CGDisplayIsMain(id) != 0,
        ]
        if let config, !builtin {
            state["rebuild"] = config.signalRebuildDisplays.contains(displayKey(id))
            let blocked = Set(config.blockedModes[displayKey(id)] ?? [])
            state["blocked"] = allModes(id).filter { blocked.contains(modeID($0)) }
                .reduce(into: [String: String]()) { $0[modeID($1)] = modeLabel($1) }
                .map { ["id": $0.key, "label": $0.value] }
            state["modes"] = uniqueModes(id).map { mode -> [String: Any] in
                [
                    "id": modeID(mode), "label": modeLabel(mode), "overLimit": !fits(mode, config),
                    "w": mode.width, "h": mode.height, "pw": mode.pixelWidth, "ph": mode.pixelHeight,
                    "hz": (mode.refreshRate * 100).rounded() / 100,
                ]
            }
        }
        return state
    }
}

// MARK: - Profile (Auflösung und Hz pro Monitor merken)

let profilesURL = home.appendingPathComponent(".config/dockfix/profiles.json")

/// Kennung eines Monitors aus Hersteller-, Modell- und Seriennummer (EDID).
/// Bleibt gleich nach Aus- und Einstecken, Neustart oder Kabelwechsel.
func displayKey(_ id: CGDirectDisplayID) -> String {
    String(format: "%04X-%04X-%08X", CGDisplayVendorNumber(id), CGDisplayModelNumber(id), CGDisplaySerialNumber(id))
}

/// Eindeutige Bezeichnung eines Modus (für Auswahllisten).
func modeID(_ m: CGDisplayMode) -> String {
    "\(m.width)x\(m.height)|\(m.pixelWidth)x\(m.pixelHeight)|" + String(format: "%.2f", m.refreshRate)
}

func modeLabel(width: Int, height: Int, pixelWidth: Int, hz: Double) -> String {
    let hidpi = pixelWidth != width ? " HiDPI" : ""
    return "\(width) × \(height)\(hidpi) · \(hzLabel(hz))"
}

func modeLabel(_ m: CGDisplayMode) -> String {
    modeLabel(width: m.width, height: m.height, pixelWidth: m.pixelWidth, hz: m.refreshRate)
}

/// „144 Hz“ bzw. „59,94 Hz“ (deutsche Schreibweise für die Oberfläche).
func hzLabel(_ hz: Double) -> String {
    guard hz > 0 else { return "? Hz" }
    let rounded = (hz * 100).rounded() / 100
    if rounded == rounded.rounded() { return String(format: "%.0f Hz", rounded) }
    return String(format: "%.2f Hz", rounded).replacingOccurrences(of: ".", with: ",")
}

/// Nutzbare Modi ohne Doppelte, sortiert: große Ansicht zuerst, dann schärfer, dann mehr Hz.
func uniqueModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
    var seen = Set<String>()
    return usableModes(id)
        .sorted {
            if $0.width * $0.height != $1.width * $1.height { return $0.width * $0.height > $1.width * $1.height }
            if $0.pixelWidth != $1.pixelWidth { return $0.pixelWidth > $1.pixelWidth }
            return $0.refreshRate > $1.refreshRate
        }
        .filter { seen.insert(modeID($0)).inserted }
}

func findMode(_ id: CGDirectDisplayID, modeID wanted: String) -> CGDisplayMode? {
    usableModes(id).first { modeID($0) == wanted }
}

/// Externe Monitore nach Kennung.
func externalsByKey() -> [String: CGDirectDisplayID] {
    var map: [String: CGDirectDisplayID] = [:]
    for id in externalDisplays() where map[displayKey(id)] == nil { map[displayKey(id)] = id }
    return map
}

struct ProfileDisplay: Codable, Equatable {
    var key: String
    var name: String
    /// Ansicht („sieht aus wie“)
    var width: Int
    var height: Int
    /// Tatsächliches Signal
    var pixelWidth: Int
    var pixelHeight: Int
    var hz: Double
    /// Position in der Anordnung beim Speichern (Punkte). Fehlt bei älteren Profilen.
    var x: Int?
    var y: Int?
    /// Hauptbildschirm (Menüleiste und Dock)
    var main: Bool?

    init(id: CGDirectDisplayID, mode: CGDisplayMode) {
        key = displayKey(id)
        name = displayName(id)
        width = mode.width
        height = mode.height
        pixelWidth = mode.pixelWidth
        pixelHeight = mode.pixelHeight
        hz = (mode.refreshRate * 100).rounded() / 100
        let origin = CGDisplayBounds(id).origin
        x = Int(origin.x)
        y = Int(origin.y)
        main = CGDisplayIsMain(id) != 0
    }

    func sameSize(_ m: CGDisplayMode) -> Bool {
        m.width == width && m.height == height && m.pixelWidth == pixelWidth && m.pixelHeight == pixelHeight
    }

    func matches(_ m: CGDisplayMode) -> Bool { sameSize(m) && abs(m.refreshRate - hz) < 0.6 }

    var summary: String { "\(name): \(modeLabel(width: width, height: height, pixelWidth: pixelWidth, hz: hz))" }
}

struct Profile: Codable {
    var name: String
    /// Automatisch wiederherstellen, sobald alle Monitore des Profils verbunden sind.
    var auto: Bool
    var displays: [ProfileDisplay]
    /// Tonausgabe und Mikrofon; nil = unverändert lassen.
    var audioOutput: AudioChoice?
    var audioInput: AudioChoice?

    init(name: String, auto: Bool = true, displays: [ProfileDisplay]) {
        self.name = name
        self.auto = auto
        self.displays = displays
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? true
        displays = try c.decodeIfPresent([ProfileDisplay].self, forKey: .displays) ?? []
        audioOutput = try c.decodeIfPresent(AudioChoice.self, forKey: .audioOutput)
        audioInput = try c.decodeIfPresent(AudioChoice.self, forKey: .audioInput)
    }

    /// Sind alle Monitore dieses Profils verbunden?
    func covers(_ keys: Set<String>) -> Bool { !displays.isEmpty && displays.allSatisfy { keys.contains($0.key) } }
}

struct ProfileStore: Codable {
    /// Zuletzt gewähltes Profil (hat Vorrang, wenn mehrere passen)
    var active: String?
    var profiles: [Profile] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent(String.self, forKey: .active)
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
    }
}

func loadProfiles() -> ProfileStore {
    guard let data = try? Data(contentsOf: profilesURL) else { return ProfileStore() }
    if let store = try? JSONDecoder().decode(ProfileStore.self, from: data) { return store }
    log("Profil-Datei \(profilesURL.path) ist fehlerhaft und wird ignoriert.")
    return ProfileStore()
}

func saveProfiles(_ store: ProfileStore) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(store) else { return }
    try? FileManager.default.createDirectory(
        at: profilesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: profilesURL, options: .atomic)
}

/// Welches Profil gilt für die verbundenen Monitore? Nur Profile mit „automatisch“.
/// Das zuletzt gewählte hat Vorrang, sonst das mit den meisten Monitoren.
func chooseProfile(_ store: ProfileStore, connected keys: Set<String>) -> Profile? {
    let candidates = store.profiles.filter { $0.auto && $0.covers(keys) }
    if let name = store.active, let p = candidates.first(where: { $0.name == name }) { return p }
    return candidates.max { $0.displays.count < $1.displays.count }
}

/// Stellt einen Monitor auf den Modus aus dem Profil. Gibt true zurück, wenn umgestellt wurde.
/// Gibt es den Modus nicht (z. B. anderes Kabel), nimmt DockFix dieselbe Auflösung mit der nächstniedrigeren Hz-Zahl.
@discardableResult
func applyProfileEntry(_ entry: ProfileDisplay, to id: CGDirectDisplayID, profileName: String) -> Bool {
    guard let current = CGDisplayCopyDisplayMode(id) else { return false }
    if entry.matches(current) { return false }
    let sameSize = usableModes(id).filter { entry.sameSize($0) }
    let exact = sameSize.filter { entry.matches($0) }
        .min { abs($0.refreshRate - entry.hz) < abs($1.refreshRate - entry.hz) }
    let fallback = sameSize.filter { $0.refreshRate <= entry.hz + 0.6 }.max { $0.refreshRate < $1.refreshRate }
    guard let target = exact ?? fallback else {
        log("Profil „\(profileName)“: \(entry.summary) bietet der Monitor gerade nicht an.")
        return false
    }
    if modeID(target) == modeID(current) { return false }
    if exact == nil { log("Profil „\(profileName)“: \(entry.summary) gerade nicht möglich, nehme \(modeLabel(target)).") }
    log("Profil „\(profileName)“: \(displayName(id)): \(describe(current)) → \(describe(target))")
    if setMode(id, target) { return true }
    log("Profil „\(profileName)“: Umschalten bei \(displayName(id)) fehlgeschlagen.")
    return false
}

/// Profil und Sparmodus anwenden: Monitore im passenden Profil bekommen ihren gespeicherten Modus,
/// alle übrigen begrenzt der Sparmodus (ab der eingestellten Anzahl externer Monitore).
@discardableResult
func applyProfileAndLimits(_ config: Config) -> (profile: Profile?, changed: Int) {
    let externals = externalDisplays()
    let byKey = externalsByKey()
    // Abgeschaltete Monitore zählen fürs Profil mit, sonst passt es nicht mehr.
    let profile = chooseProfile(loadProfiles(), connected: Set(byKey.keys).union(switchedOff.keys))
    var covered = Set<CGDirectDisplayID>()
    var changed = 0
    if let profile {
        for entry in profile.displays {
            guard let id = byKey[entry.key] else { continue }
            covered.insert(id)
            if applyProfileEntry(entry, to: id, profileName: profile.name) { changed += 1 }
        }
    }
    if externals.count >= config.minExternalDisplays {
        changed += enforceLimits(config, skipping: covered)
    }
    if let profile {
        // Erst nach den Modi: Neue Auflösungen ändern die Größe der Bildschirme.
        if applyProfileLayout(profile) { changed += 1 }
        if applyProfileAudio(profile) { changed += 1 }
    }
    return (profile, changed)
}

// MARK: - Reparatur

func runTool(_ path: String, _ args: [String], wait: Bool) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    do {
        try p.run()
        if wait { p.waitUntilExit() }
    } catch {
        log("Konnte \(path) nicht starten: \(error.localizedDescription)")
    }
}

func displaysSleep() { runTool("/usr/bin/pmset", ["displaysleepnow"], wait: true) }
func displaysWake() { runTool("/usr/bin/caffeinate", ["-u", "-t", "2"], wait: false) }

/// Alle externen Monitore neu verbinden, ohne die Bildschirme auszuschalten: Jeder Monitor baut
/// sein Signal über einen kurzen Moduswechsel neu auf. Der Mac bleibt dabei entsperrt.
func reconnectDisplays(reason: String, then done: (() -> Void)? = nil) {
    let ids = externalDisplays()
    log("\(reason): Signal von \(ids.count) externen Monitor(en) neu aufbauen …")
    rebuildSignals(ids, then: done)
}

/// Bildschirme aus und nach 3 s wieder an (letzter Ausweg). Achtung: Verlangt macOS nach dem
/// Ausschalten des Bildschirms ein Passwort, ist der Mac danach gesperrt.
func repairDisplays(reason: String, then done: (() -> Void)? = nil) {
    log("\(reason): Bildschirme aus und wieder an (Mac wird ggf. gesperrt) …")
    displaysSleep()
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        displaysWake()
        done?()
    }
}

// MARK: - Monitore ab- und anschalten

/// Ein von DockFix abgeschalteter Monitor. macOS führt ihn dann nicht mehr als verbunden,
/// deshalb merkt sich DockFix Nummer und Name, um ihn wieder einzuschalten.
struct SwitchedOffDisplay {
    var id: CGDirectDisplayID
    var name: String
}

/// Gerade abgeschaltete Monitore (Kennung → Monitor), nur für diese Sitzung.
var switchedOff: [String: SwitchedOffDisplay] = [:]

private typealias ConfigureEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

/// macOS hat dafür keine öffentliche Schnittstelle. Die Funktion stammt aus CoreGraphics
/// (dieselbe, die auch andere Monitor-Tools nutzen) und wird zur Laufzeit gesucht.
private let configureDisplayEnabled: ConfigureEnabledFn? = {
    let sym = dlsym(dlopen(nil, RTLD_NOW), "CGSConfigureDisplayEnabled")
        ?? dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSConfigureDisplayEnabled")
    return sym.map { unsafeBitCast($0, to: ConfigureEnabledFn.self) }
}()

var canSwitchDisplays: Bool { configureDisplayEnabled != nil }

/// Schaltet einen Monitor für diese Sitzung ab oder an. Gibt true zurück, wenn macOS es angenommen hat.
func setDisplayEnabled(_ id: CGDirectDisplayID, _ on: Bool) -> Bool {
    guard let fn = configureDisplayEnabled else { return false }
    var cfg: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
    guard fn(cfg, id, on) == .success else { CGCancelDisplayConfiguration(cfg); return false }
    return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
}

/// Monitor abschalten. Mindestens ein anderer Bildschirm muss an bleiben.
@discardableResult
func switchOffDisplay(_ id: CGDirectDisplayID) -> Bool {
    let name = displayName(id)
    guard canSwitchDisplays else { log("Abschalten wird von diesem macOS nicht unterstützt."); return false }
    guard onlineDisplays().filter({ $0 != id }).contains(where: { CGDisplayIsActive($0) != 0 }) else {
        log("\(name) bleibt an: Es wäre sonst kein Bildschirm mehr aktiv.")
        return false
    }
    let key = displayKey(id)
    guard setDisplayEnabled(id, false) else { log("Abschalten von \(name) fehlgeschlagen."); return false }
    switchedOff[key] = SwitchedOffDisplay(id: id, name: name)
    log("\(name) abgeschaltet.")
    return true
}

/// Abgeschalteten Monitor wieder einschalten.
@discardableResult
func switchOnDisplay(key: String) -> Bool {
    guard let entry = switchedOff[key] else { return false }
    switchedOff[key] = nil
    if setDisplayEnabled(entry.id, true) {
        log("\(entry.name) wieder eingeschaltet.")
        return true
    }
    log("\(entry.name) ließ sich nicht einschalten – Monitor bzw. Dock einmal neu einstecken.")
    return false
}

/// Alle von DockFix abgeschalteten Monitore wieder einschalten (z. B. beim Beenden).
func switchOnAllDisplays() {
    for key in Array(switchedOff.keys) { switchOnDisplay(key: key) }
}

// MARK: - Signal neu aufbauen

/// Stellt einen Monitor kurz auf eine andere Hz-Zahl derselben Auflösung und wieder zurück.
/// Dabei muss der Monitor das Bildsignal komplett neu aufbauen. Das hilft, wenn er nach dem
/// Zuklappen „kein Signal“ zeigt, obwohl macOS ihn für verbunden hält.
func rebuildSignal(_ id: CGDirectDisplayID, then done: (() -> Void)? = nil) {
    guard let current = CGDisplayCopyDisplayMode(id) else { done?(); return }
    let name = displayName(id)
    let others = usableModes(id).filter {
        $0.width == current.width && $0.height == current.height
            && $0.pixelWidth == current.pixelWidth && $0.pixelHeight == current.pixelHeight
            && abs($0.refreshRate - current.refreshRate) > 0.5
    }
    // Lieber kurz weniger Hz (weniger Daten) als mehr
    let lower = others.filter { $0.refreshRate < current.refreshRate }.max { $0.refreshRate < $1.refreshRate }
    let higher = others.filter { $0.refreshRate > current.refreshRate }.min { $0.refreshRate < $1.refreshRate }
    // Keine zweite Hz-Zahl: kurz auf die nächstkleinere Auflösung mit ähnlicher Hz-Zahl ausweichen.
    let smaller = usableModes(id).filter {
        $0.pixelWidth * $0.pixelHeight < current.pixelWidth * current.pixelHeight
            && $0.refreshRate <= current.refreshRate + 0.5
    }.max {
        ($0.pixelWidth * $0.pixelHeight, $0.refreshRate) < ($1.pixelWidth * $1.pixelHeight, $1.refreshRate)
    }
    guard let temporary = lower ?? higher ?? smaller else {
        log("Signal neu aufbauen: \(name) bietet keinen zweiten passenden Modus an.")
        done?()
        return
    }
    let back = modeID(current)
    let what = temporary === smaller ? modeLabel(temporary) : hzLabel(temporary.refreshRate)
    log("Signal neu aufbauen: \(name) kurz auf \(what), dann zurück auf \(modeLabel(current)) …")
    guard setMode(id, temporary, permanently: false) else {
        log("Signal neu aufbauen: Umschalten bei \(name) fehlgeschlagen.")
        done?()
        return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        let original = findMode(id, modeID: back) ?? current
        if !setMode(id, original) { log("Signal neu aufbauen: Zurückstellen bei \(name) fehlgeschlagen.") }
        done?()
    }
}

/// Mehrere Monitore nacheinander neu aufbauen (nie gleichzeitig).
func rebuildSignals(_ ids: [CGDirectDisplayID], then done: (() -> Void)? = nil) {
    guard let first = ids.first else { done?(); return }
    rebuildSignal(first) { rebuildSignals(Array(ids.dropFirst()), then: done) }
}

// MARK: - Watchdog

final class Watcher {
    var config = Config()
    var lastIDs = Set<CGDirectDisplayID>()
    var names: [CGDirectDisplayID: String] = [:]
    var peakCount = 0
    var inDropout = false
    var attempts = 0
    var lastRecover = Date.distantPast
    var lastSnapshot = ""
    var pending: DispatchWorkItem?
    var lidResync: DispatchWorkItem?
    var lidClosed: Bool?
    /// Profil, das gerade für die verbundenen Monitore gilt
    var activeProfileName: String?
    var timer: Timer?
    /// Wird nach jeder Prüfung aufgerufen (Menüleiste und Statusfenster aktualisieren).
    var onChange: (() -> Void)?

    func start() {
        config = loadConfig()
        log("DockFix gestartet (\(config.summary)).")
        lidClosed = isLidClosed()
        if lidClosed != nil { log("Deckel: \(lidText(lidClosed))") }
        activeWatcher = self
        CGDisplayRegisterReconfigurationCallback(displayChanged, nil)

        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, String)] = [
            (NSWorkspace.willSleepNotification, "Mac geht in den Ruhezustand"),
            (NSWorkspace.didWakeNotification, "Mac ist aufgewacht"),
            (NSWorkspace.screensDidSleepNotification, "Bildschirme aus"),
            (NSWorkspace.screensDidWakeNotification, "Bildschirme an"),
        ]
        for (name, text) in events {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                log("Ereignis: \(text)")
                self?.schedule("Aufwachen/Schlafen")
            }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.evaluate(trigger: "Intervall")
        }
        schedule("Start")
    }

    /// Neue Einstellungen übernehmen und sofort anwenden.
    func updateConfig(_ newConfig: Config) {
        config = newConfig
        saveConfig(newConfig)
        log("Einstellungen geändert (\(newConfig.summary)).")
        schedule("Einstellungen")
    }

    /// Fasst mehrere schnell aufeinanderfolgende Ereignisse zu einer Prüfung zusammen.
    func schedule(_ trigger: String) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.evaluate(trigger: trigger) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// Hat macOS einen gesperrten Modus eingestellt (z. B. beim Zuklappen), sofort wegschalten.
    func escapeBlockedModes() {
        for id in externalDisplays() {
            guard let current = CGDisplayCopyDisplayMode(id), isBlocked(id, current) else { continue }
            guard let target = safeMode(for: id, instead: current) else { continue }
            log("\(displayName(id)) stand auf dem gesperrten Modus \(modeLabel(current)) – zurück auf \(modeLabel(target)).")
            if !setMode(id, target) { log("Umschalten bei \(displayName(id)) fehlgeschlagen.") }
        }
    }

    /// Neu aufgetauchte Monitore, die abgeschaltet sein sollen (z. B. nach dem Neu-Einstecken oder beim Start),
    /// wieder abschalten. Gibt true zurück, wenn einer abgeschaltet wurde.
    func enforceSwitchedOff(among ids: Set<CGDirectDisplayID>) -> Bool {
        var any = false
        for id in ids where config.disabledDisplays.contains(displayKey(id)) {
            log("\(displayName(id)) ist als abgeschaltet gespeichert.")
            if switchOffDisplay(id) { any = true }
        }
        return any
    }

    func evaluate(trigger: String) {
        escapeBlockedModes()
        var ids = Set(externalDisplays())
        if enforceSwitchedOff(among: ids.subtracting(lastIDs)) { ids = Set(externalDisplays()) }
        // Selbst abgeschaltete Monitore fehlen absichtlich – das ist kein Aussetzer.
        let offCount = switchedOff.values.filter { !ids.contains($0.id) }.count
        let total = ids.count + offCount
        let added = ids.subtracting(lastIDs)
        let removed = lastIDs.subtracting(ids)
        for id in added { names[id] = displayName(id) }
        let changed = !added.isEmpty || !removed.isEmpty

        if changed {
            let offIDs = Set(switchedOff.values.map(\.id))
            for id in removed where !offIDs.contains(id) { log("− getrennt: \(names[id] ?? "Monitor \(id)")") }
            for id in added { log("+ verbunden: \(names[id] ?? "Monitor \(id)")") }
            log("Externe Monitore jetzt: \(ids.count)")
        }
        lastIDs = ids

        // Zu- oder Aufklappen erkennen. Beim Zuklappen stellt macOS alle Monitore neu ein;
        // Monitore hinter HDMI-Wandlern finden danach oft kein Signal mehr.
        let lid = isLidClosed()
        var lidChanged = false
        if let lid, let previous = lidClosed, lid != previous {
            lidChanged = true
            log(lid ? "Deckel zugeklappt (\(ids.count) externe Monitore)" : "Deckel aufgeklappt")
            if lid { scheduleLidResync() } else { lidResync?.cancel() }
        }
        lidClosed = lid

        if ids.isEmpty {
            // Dock abgezogen: kein Aussetzer, alles zurücksetzen.
            if peakCount > 0 && offCount == 0 { log("Keine externen Monitore mehr (Dock vermutlich getrennt).") }
            peakCount = 0
            inDropout = false
            attempts = 0
            activeProfileName = nil
        } else if total >= peakCount {
            if inDropout { log("Wiederhergestellt: alle \(ids.count) Monitore sind wieder da.") }
            peakCount = total
            inDropout = false
            attempts = 0
        } else {
            // Weniger Monitore als vorher, Dock aber noch dran: das ist der Aussetzer.
            if !inDropout {
                inDropout = true
                log("AUSSETZER: \(ids.count) von \(peakCount) externen Monitoren aktiv (Auslöser: \(trigger)).")
                if !lastSnapshot.isEmpty { log("Zustand davor: \(lastSnapshot)") }
            }
            tryRecover(current: total)
        }

        // Profil bzw. Sparmodus anwenden – nach allem, wobei macOS die Monitore neu einstellt.
        // Nicht bei bloßen Modus-Änderungen: Was du gerade selbst einstellst, wird nicht sofort zurückgedreht.
        let applyTriggers: Set<String> = [
            "Start", "Einstellungen", "Profil", "Aufwachen/Schlafen", "nach Zuklappen", "nach Reparatur",
        ]
        if changed || lidChanged || applyTriggers.contains(trigger) {
            if !ids.isEmpty && !inDropout { applyDesiredModes() }
            // Nur einen vollständigen Zustand als "davor" merken, nicht den kaputten.
            if !inDropout {
                lastSnapshot = snapshot()
                if !ids.isEmpty && changed { log("Zustand: \(lastSnapshot)") }
            }
        }
        onChange?()
    }

    func applyDesiredModes() {
        let name = applyProfileAndLimits(config).profile?.name
        if name != activeProfileName {
            if let name {
                log("Profil „\(name)“ ist aktiv.")
            } else if activeProfileName != nil {
                log("Kein Profil passt zu den verbundenen Monitoren – es gilt nur der Sparmodus.")
            }
            activeProfileName = name
        }
    }

    /// Nach Änderungen an den Profilen sofort anwenden.
    func reapply() {
        if !inDropout && !externalDisplays().isEmpty { applyDesiredModes() }
        onChange?()
    }

    /// Einige Sekunden nach dem Zuklappen einmal neu verbinden, damit sich alle Monitore neu abstimmen.
    /// Hilft auch, wenn ein Monitor „kein Signal“ zeigt, für macOS aber noch verbunden ist.
    func scheduleLidResync() {
        let rebuildKeys = Set(config.signalRebuildDisplays)
        guard config.resyncAfterLidClose || !rebuildKeys.isEmpty else { return }
        lidResync?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.lidClosed == true else { return }
            guard !externalDisplays().isEmpty else { return }  // ohne externe Monitore schläft der Mac ohnehin
            // Hat der Watchdog gerade erst repariert, nicht noch einmal.
            guard Date().timeIntervalSince(self.lastRecover) > 15 else { return }
            self.lastRecover = Date()
            if self.config.resyncAfterLidClose {
                reconnectDisplays(reason: "Nach dem Zuklappen neu verbinden") { [weak self] in
                    self?.schedule("nach Zuklappen")
                }
            } else {
                let ids = externalsByKey().filter { rebuildKeys.contains($0.key) }.map(\.value)
                log("Nach dem Zuklappen: Signal der markierten Monitore neu aufbauen …")
                rebuildSignals(ids) { [weak self] in self?.schedule("nach Zuklappen") }
            }
        }
        lidResync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + config.lidResyncDelaySeconds, execute: work)
    }

    func tryRecover(current: Int) {
        guard config.autoRecover else { return }
        guard Date().timeIntervalSince(lastRecover) >= config.recoverCooldownSeconds else { return }
        if attempts >= config.maxRecoverAttempts {
            log("Gebe nach \(attempts) Versuchen auf und akzeptiere \(current) Monitor(e). "
                + "Monitor oder Dock neu einstecken setzt das zurück.")
            peakCount = current
            inDropout = false
            attempts = 0
            return
        }
        attempts += 1
        lastRecover = Date()
        let reason = "Reparaturversuch \(attempts)/\(config.maxRecoverAttempts)"
        let done: () -> Void = { [weak self] in self?.schedule("nach Reparatur") }
        // Bildschirme ausschalten sperrt den Mac – nur beim letzten Versuch und nur, wenn erlaubt.
        if config.allowDisplaySleep && attempts == config.maxRecoverAttempts {
            repairDisplays(reason: reason, then: done)
        } else {
            reconnectDisplays(reason: reason, then: done)
        }
    }
}

weak var activeWatcher: Watcher?

let displayChanged: CGDisplayReconfigurationCallBack = { _, flags, _ in
    if flags.contains(.beginConfigurationFlag) { return }
    activeWatcher?.schedule("Monitor-Ereignis")
}

// MARK: - Terminal-Befehle

func cmdList(showModes: Bool) {
    _ = loadConfig()
    let ids = onlineDisplays()
    if ids.isEmpty {
        print("Keine Monitore gefunden.")
        return
    }
    for (index, id) in ids.enumerated() {
        let kind = CGDisplayIsBuiltin(id) != 0 ? "intern" : "extern"
        print("[\(index)] \(displayName(id)) (\(kind))")
        guard let current = CGDisplayCopyDisplayMode(id) else { continue }
        print("    aktuell: \(describe(current))")
        guard showModes else { continue }
        var seen = Set<String>()
        let modes = usableModes(id).sorted {
            if $0.width * $0.height != $1.width * $1.height { return $0.width * $0.height > $1.width * $1.height }
            if $0.pixelWidth != $1.pixelWidth { return $0.pixelWidth > $1.pixelWidth }
            return $0.refreshRate > $1.refreshRate
        }
        for m in modes {
            let line = describe(m)
            if !seen.insert(line).inserted { continue }
            let mark = m.ioDisplayModeID == current.ioDisplayModeID ? "*" : " "
            print("    \(mark) \(line)")
        }
    }
    print("\nExtern: \(snapshot())")
    if let lid = isLidClosed() { print("Deckel: \(lidText(lid))") }
    let store = loadProfiles()
    if !store.profiles.isEmpty {
        let active = chooseProfile(store, connected: Set(externalsByKey().keys))?.name
        print("Profile: " + store.profiles.map { $0.name + ($0.name == active ? " (aktiv)" : "") }.joined(separator: ", "))
    }
    if !showModes { print("Alle Modi anzeigen: dockfix list --modes") }
}

func cmdApply() {
    let config = loadConfig()
    print("Grenzen: \(config.summary)")
    let result = applyProfileAndLimits(config)
    if let p = result.profile { print("Profil: \(p.name)") }
    print(result.changed == 0 ? "Alle externen Monitore sind schon richtig eingestellt." : "\(result.changed) Monitor(e) umgestellt.")
    print("Extern: \(snapshot())")
}

/// dockfix set <Nr> <BreitexHöhe> [Hz] – Breite x Höhe wie in den Systemeinstellungen ("sieht aus wie").
func cmdSet(_ args: [String]) -> Int32 {
    _ = loadConfig()
    let ids = onlineDisplays()
    guard args.count >= 2, let index = Int(args[0]), ids.indices.contains(index) else {
        print("Aufruf: dockfix set <Nr> <BreitexHöhe> [Hz]   (Nr aus 'dockfix list')")
        return 1
    }
    let size = args[1].lowercased().split(separator: "x").compactMap { Int($0) }
    guard size.count == 2 else {
        print("Auflösung bitte als BreitexHöhe angeben, z. B. 2560x1440.")
        return 1
    }
    let hz = args.count >= 3 ? Double(args[2]) : nil
    let id = ids[index]
    let matches = usableModes(id).filter { m in
        m.width == size[0] && m.height == size[1] && (hz == nil || abs(m.refreshRate - hz!) < 0.6)
    }
    guard let mode = matches.max(by: {
        $0.pixelWidth != $1.pixelWidth ? $0.pixelWidth < $1.pixelWidth : $0.refreshRate < $1.refreshRate
    }) else {
        print("Diesen Modus bietet \(displayName(id)) nicht an. Verfügbare Modi: dockfix list --modes")
        return 1
    }
    if setMode(id, mode) {
        log("Manuell: \(displayName(id)) → \(describe(mode))")
        return 0
    }
    print("Umschalten fehlgeschlagen.")
    return 1
}

func cmdRepair(sleep: Bool) {
    _ = loadConfig()  // gesperrte Modi kennen
    if sleep {
        log("Manuelle Reparatur: Bildschirme aus und wieder an …")
        displaysSleep()
        Thread.sleep(forTimeInterval: 3)
        runTool("/usr/bin/caffeinate", ["-u", "-t", "2"], wait: true)
        Thread.sleep(forTimeInterval: 3)
    } else {
        var finished = false
        reconnectDisplays(reason: "Manuelle Reparatur") { finished = true }
        while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        Thread.sleep(forTimeInterval: 1)
    }
    log("Nach Reparatur: \(snapshot())")
}

func printHelp() {
    print(
        """
        DockFix – zwei Monitore am Thunderbolt-Dock stabil halten

        Normalerweise läuft DockFix als App in der Menüleiste. Zusätzlich gibt es diese Befehle:

          dockfix list [--modes]       Monitore und aktuelle Modi anzeigen (mit --modes: alle Modi)
          dockfix apply                Sparmodus jetzt auf alle externen Monitore anwenden
          dockfix set <Nr> <BxH> [Hz]  Einen Monitor gezielt einstellen, z. B. dockfix set 1 2560x1440 60
          dockfix repair               Signal aller externen Monitore neu aufbauen (Mac bleibt entsperrt)
          dockfix repair --sleep       Bildschirme aus- und wieder einschalten (sperrt ggf. den Mac)
          dockfix watch                Watchdog ohne Menüleiste im Terminal laufen lassen

        Konfiguration: \(configURL.path)
        Protokoll:     \(logURL.path)
        """)
}

/// Führt einen Terminal-Befehl aus. Gibt nil zurück, wenn kein bekannter Befehl übergeben wurde
/// (dann startet die Menüleisten-App).
func runCommandLine(_ arguments: [String]) -> Int32? {
    guard let command = arguments.first else { return nil }
    switch command {
    case "list":
        cmdList(showModes: arguments.contains("--modes"))
    case "apply":
        cmdApply()
    case "set":
        return cmdSet(Array(arguments.dropFirst()))
    case "repair":
        cmdRepair(sleep: arguments.contains("--sleep"))
    case "watch":
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let watcher = Watcher()
        watcher.start()
        app.run()
    case "help", "--help", "-h":
        printHelp()
    default:
        return nil
    }
    return 0
}
