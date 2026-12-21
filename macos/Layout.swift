// DockFix – Anordnung der Bildschirme und Hauptbildschirm.
//
// macOS legt alle Bildschirme in ein gemeinsames Koordinatensystem (in Punkten). Der Hauptbildschirm
// (der mit der Menüleiste) liegt immer bei (0, 0). Wer einen anderen Bildschirm zum Hauptbildschirm
// macht, verschiebt also alle Bildschirme so, dass dieser bei (0, 0) landet.

import CoreGraphics
import Foundation

/// Aktive Bildschirme, die ein eigenes Bild zeigen (ohne gespiegelte Kopien), auch der eingebaute.
func arrangedDisplays() -> [CGDirectDisplayID] {
    onlineDisplays().filter { CGDisplayIsActive($0) != 0 && CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
}

/// Alle aktiven Bildschirme nach Kennung.
func arrangedByKey() -> [String: CGDirectDisplayID] {
    var map: [String: CGDirectDisplayID] = [:]
    for id in arrangedDisplays() where map[displayKey(id)] == nil { map[displayKey(id)] = id }
    return map
}

func displayOrigin(_ id: CGDirectDisplayID) -> CGPoint { CGDisplayBounds(id).origin }

/// Mehrere Bildschirme auf einmal verschieben. Gibt true zurück, wenn macOS es angenommen hat.
@discardableResult
func setDisplayOrigins(_ origins: [CGDirectDisplayID: CGPoint]) -> Bool {
    guard !origins.isEmpty else { return true }
    var cfg: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
    for (id, p) in origins {
        guard CGConfigureDisplayOrigin(cfg, id, Int32(p.x.rounded()), Int32(p.y.rounded())) == .success else {
            CGCancelDisplayConfiguration(cfg)
            return false
        }
    }
    return CGCompleteDisplayConfiguration(cfg, .permanently) == .success
}

/// Einen Bildschirm an eine neue Stelle setzen (die Oberfläche sorgt dafür, dass er anliegt).
@discardableResult
func moveDisplay(_ id: CGDirectDisplayID, to point: CGPoint) -> Bool {
    let ok: Bool
    if CGDisplayIsMain(id) != 0 {
        // Der Hauptbildschirm bleibt bei (0, 0): stattdessen alle anderen in die Gegenrichtung schieben.
        let delta = CGPoint(x: point.x - displayOrigin(id).x, y: point.y - displayOrigin(id).y)
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for other in arrangedDisplays() where other != id {
            let o = displayOrigin(other)
            origins[other] = CGPoint(x: o.x - delta.x, y: o.y - delta.y)
        }
        ok = setDisplayOrigins(origins)
    } else {
        ok = setDisplayOrigins([id: point])
    }
    log(ok ? "Anordnung: \(displayName(id)) verschoben." : "Anordnung: Verschieben von \(displayName(id)) fehlgeschlagen.")
    return ok
}

/// Bildschirm zum Hauptbildschirm machen (bekommt Menüleiste und Dock).
@discardableResult
func makeMainDisplay(_ id: CGDirectDisplayID) -> Bool {
    guard CGDisplayIsMain(id) == 0 else { return true }
    let shift = displayOrigin(id)
    var origins: [CGDirectDisplayID: CGPoint] = [:]
    for d in arrangedDisplays() {
        let o = displayOrigin(d)
        origins[d] = CGPoint(x: o.x - shift.x, y: o.y - shift.y)
    }
    let ok = setDisplayOrigins(origins)
    log(ok ? "Hauptbildschirm: \(displayName(id))" : "Hauptbildschirm konnte nicht geändert werden.")
    return ok
}

/// Anordnung und Hauptbildschirm aus einem Profil herstellen. Gibt true zurück, wenn etwas verschoben wurde.
/// Gespeichert sind die Positionen zum Zeitpunkt des Speicherns; verglichen wird nur die Lage der
/// Profil-Monitore zueinander. Andere Bildschirme (z. B. der eingebaute) rückt macOS selbst zurecht.
@discardableResult
func applyProfileLayout(_ profile: Profile) -> Bool {
    let byKey = arrangedByKey()
    let placed = profile.displays.filter { $0.x != nil && $0.y != nil && byKey[$0.key] != nil }
    var changed = false

    if placed.count >= 2, let ref = placed.first, let refID = byKey[ref.key] {
        let refNow = displayOrigin(refID)
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for entry in placed.dropFirst() {
            guard let id = byKey[entry.key], let x = entry.x, let y = entry.y else { continue }
            let want = CGPoint(x: refNow.x + CGFloat(x - ref.x!), y: refNow.y + CGFloat(y - ref.y!))
            if displayOrigin(id) != want { origins[id] = want }
        }
        if !origins.isEmpty {
            if setDisplayOrigins(origins) {
                log("Profil „\(profile.name)“: Anordnung wiederhergestellt.")
                changed = true
            } else {
                log("Profil „\(profile.name)“: Anordnung konnte nicht hergestellt werden.")
            }
        }
    }

    if let mainEntry = profile.displays.first(where: { $0.main == true }), let id = byKey[mainEntry.key],
        CGDisplayIsMain(id) == 0
    {
        log("Profil „\(profile.name)“: \(displayName(id)) wird wieder Hauptbildschirm.")
        if makeMainDisplay(id) { changed = true }
    }
    return changed
}

/// Positionen für die Oberfläche (in Punkten, globales Koordinatensystem von macOS).
func layoutStates() -> [[String: Any]] {
    arrangedDisplays().map { id in
        let b = CGDisplayBounds(id)
        let mode = CGDisplayCopyDisplayMode(id)
        return [
            "key": displayKey(id),
            "name": displayName(id),
            "builtin": CGDisplayIsBuiltin(id) != 0,
            "main": CGDisplayIsMain(id) != 0,
            "x": Int(b.origin.x), "y": Int(b.origin.y),
            "w": Int(b.width), "h": Int(b.height),
            "label": mode.map { "\($0.width) × \($0.height)" } ?? "",
        ]
    }
}
