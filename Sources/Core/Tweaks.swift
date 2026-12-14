import Foundation

struct PrefWrite: Codable, Hashable {
    let domain: String
    let key: String
    let type: String      // bool, float, int, string
    let value: String
}

struct Tweak: Identifiable {
    let id: String
    let category: String
    let title: String
    let what: String
    let benefit: String
    let risk: Risk
    let recommended: Bool
    let writes: [PrefWrite]
    let restart: [String]          // processi da riavviare (Dock, Finder, SystemUIServer)
    var note = ""
    var prepare: (() -> Void)? = nil
}

struct SavedPref: Codable { let write: PrefWrite; let previous: String? }

enum TweakCatalog {
    static let originalsFile = "impostazioni-originali.json"
    static let screenshots = Files.home + "/Pictures/Screenshot"

    static let all: [Tweak] = [
        Tweak(id: "dock_fast", category: "Dock e finestre", title: "Dock più reattivo",
              what: "Toglie il ritardo prima che il Dock nascosto ricompaia e rende più rapida la sua animazione.",
              benefit: "Il Dock appare subito quando porti il puntatore in basso. Vale quando «Nascondi automaticamente il Dock» è attivo.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.dock", key: "autohide-delay", type: "float", value: "0"),
                       PrefWrite(domain: "com.apple.dock", key: "autohide-time-modifier", type: "float", value: "0.4")],
              restart: ["Dock"]),
        Tweak(id: "dock_autohide", category: "Dock e finestre", title: "Nascondi automaticamente il Dock",
              what: "Il Dock si nasconde e ricompare quando porti il puntatore sul bordo dello schermo.",
              benefit: "Più spazio per le finestre, utile soprattutto sui portatili.",
              risk: .moderato, recommended: false,
              writes: [PrefWrite(domain: "com.apple.dock", key: "autohide", type: "bool", value: "1")], restart: ["Dock"]),
        Tweak(id: "mission_fast", category: "Dock e finestre", title: "Mission Control più veloce",
              what: "Accorcia l'animazione di Mission Control (la vista di tutte le finestre).",
              benefit: "Passare da una finestra all'altra sembra più immediato.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.dock", key: "expose-animation-duration", type: "float", value: "0.15")], restart: ["Dock"]),
        Tweak(id: "dock_recents", category: "Dock e finestre", title: "Niente app recenti nel Dock",
              what: "Nasconde la sezione del Dock con le app usate di recente che non hai fissato.",
              benefit: "Dock più ordinato, con solo le app che hai scelto tu.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.dock", key: "show-recents", type: "bool", value: "0")], restart: ["Dock"]),
        Tweak(id: "transparency", category: "Dock e finestre", title: "Riduci la trasparenza",
              what: "Sostituisce gli effetti di trasparenza di menu, barre laterali e Dock con colori pieni.",
              benefit: "Testo più leggibile e meno lavoro per la scheda grafica, utile sui Mac meno recenti.",
              risk: .sicuro, recommended: false,
              writes: [PrefWrite(domain: "com.apple.universalaccess", key: "reduceTransparency", type: "bool", value: "1")], restart: [],
              note: "Se non si attiva, usa Impostazioni di Sistema › Accessibilità › Schermo › Riduci trasparenza."),

        Tweak(id: "finder_ext", category: "Finder", title: "Mostra sempre le estensioni dei file",
              what: "Il Finder mostra la parte finale del nome (.pdf, .jpg, .dmg…).",
              benefit: "Capisci subito che tipo di file è e riconosci gli allegati sospetti (es. «fattura.pdf.app»).",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "NSGlobalDomain", key: "AppleShowAllExtensions", type: "bool", value: "1")], restart: ["Finder"]),
        Tweak(id: "finder_bars", category: "Finder", title: "Barra del percorso e barra di stato nel Finder",
              what: "Mostra in fondo alle finestre del Finder il percorso della cartella e lo spazio libero.",
              benefit: "Sai sempre dove ti trovi e quanto spazio resta sul disco.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.finder", key: "ShowPathbar", type: "bool", value: "1"),
                       PrefWrite(domain: "com.apple.finder", key: "ShowStatusBar", type: "bool", value: "1")], restart: ["Finder"]),
        Tweak(id: "folders_first", category: "Finder", title: "Cartelle sempre in cima",
              what: "Nelle finestre del Finder ordinate per nome le cartelle stanno prima dei file.",
              benefit: "Trovi le cartelle più in fretta, come su Windows.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.finder", key: "_FXSortFoldersFirst", type: "bool", value: "1")], restart: ["Finder"]),
        Tweak(id: "ext_warning", category: "Finder", title: "Niente avviso quando cambi estensione",
              what: "Toglie la domanda di conferma quando rinomini un file cambiandone l'estensione.",
              benefit: "Meno finestre da chiudere se rinomini spesso i file.",
              risk: .moderato, recommended: false,
              writes: [PrefWrite(domain: "com.apple.finder", key: "FXEnableExtensionChangeWarning", type: "bool", value: "0")], restart: ["Finder"]),
        Tweak(id: "ds_store", category: "Finder", title: "Niente file .DS_Store su dischi di rete e USB",
              what: "Il Finder smette di creare i file nascosti .DS_Store nelle cartelle di rete e sulle chiavette.",
              benefit: "Cartelle condivise e chiavette restano pulite (su Windows quei file si vedono) e la rete è più veloce.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.desktopservices", key: "DSDontWriteNetworkStores", type: "bool", value: "1"),
                       PrefWrite(domain: "com.apple.desktopservices", key: "DSDontWriteUSBStores", type: "bool", value: "1")], restart: [],
              note: "Diventa effettivo dal prossimo accesso."),
        Tweak(id: "save_expanded", category: "Finder", title: "Finestra «Salva» sempre espansa",
              what: "Le finestre per salvare i file si aprono già nella versione completa, con le cartelle.",
              benefit: "Scegli subito dove salvare, senza dover cliccare sulla freccia.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "NSGlobalDomain", key: "NSNavPanelExpandedStateForSaveMode", type: "bool", value: "1"),
                       PrefWrite(domain: "NSGlobalDomain", key: "NSNavPanelExpandedStateForSaveMode2", type: "bool", value: "1")], restart: []),

        Tweak(id: "screenshots", category: "Screenshot", title: "Screenshot in una cartella dedicata",
              what: "Gli screenshot vanno nella cartella Immagini › Screenshot invece che sulla Scrivania.",
              benefit: "La Scrivania resta in ordine e trovi tutte le catture in un posto solo.",
              risk: .sicuro, recommended: true,
              writes: [PrefWrite(domain: "com.apple.screencapture", key: "location", type: "string", value: Files.home + "/Pictures/Screenshot")],
              restart: ["SystemUIServer"],
              prepare: { try? FileManager.default.createDirectory(atPath: Files.home + "/Pictures/Screenshot", withIntermediateDirectories: true) }),
        Tweak(id: "screenshot_shadow", category: "Screenshot", title: "Screenshot delle finestre senza ombra",
              what: "Le catture di una singola finestra non hanno più il bordo d'ombra intorno.",
              benefit: "Immagini più piccole e più pulite da incollare nei documenti.",
              risk: .sicuro, recommended: false,
              writes: [PrefWrite(domain: "com.apple.screencapture", key: "disable-shadow", type: "bool", value: "1")], restart: ["SystemUIServer"]),
    ]

    // MARK: lettura e scrittura con «defaults»

    static func read(_ w: PrefWrite) -> String? {
        let r = Shell.run("/usr/bin/defaults", ["read", w.domain, w.key], timeout: 10)
        guard r.code == 0 else { return nil }
        return r.out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matches(_ current: String?, _ w: PrefWrite) -> Bool {
        guard let c = current else { return false }
        switch w.type {
        case "float", "int": return abs((Double(c) ?? .nan) - (Double(w.value) ?? 0)) < 0.0001
        case "bool": return (c == "1" || c.lowercased() == "true") == (w.value == "1")
        default: return (c as NSString).standardizingPath == (w.value as NSString).standardizingPath
        }
    }

    static func isOn(_ t: Tweak) -> Bool { t.writes.allSatisfy { matches(read($0), $0) } }

    static func write(_ w: PrefWrite, value: String) -> Bool {
        let typeArg = "-" + w.type
        let v = w.type == "bool" ? (value == "1" || value.lowercased() == "true" ? "true" : "false") : value
        return Shell.run("/usr/bin/defaults", ["write", w.domain, w.key, typeArg, v], timeout: 10).code == 0
    }

    static func restart(_ procs: [String]) {
        for p in procs { Shell.run("/usr/bin/killall", [p], timeout: 10) }
    }

    static func loadOriginals() -> [String: [SavedPref]] { DataDir.readJSON(originalsFile, as: [String: [SavedPref]].self) ?? [:] }

    /// Applica salvando prima i valori attuali, per poter ripristinare esattamente.
    static func apply(_ t: Tweak) -> (ok: Bool, message: String) {
        var originals = loadOriginals()
        if originals[t.id] == nil { originals[t.id] = t.writes.map { SavedPref(write: $0, previous: read($0)) } }
        DataDir.writeJSON(originalsFile, originals)
        t.prepare?()
        for w in t.writes where !write(w, value: w.value) {
            return (false, "Impossibile modificare \(w.domain) \(w.key)." + (t.note.isEmpty ? "" : " " + t.note))
        }
        restart(t.restart)
        guard isOn(t) else { return (false, "macOS non ha accettato la modifica." + (t.note.isEmpty ? "" : " " + t.note)) }
        return (true, "")
    }

    /// Ripristina i valori che c'erano prima (o quelli di macOS se non c'erano).
    static func revert(_ t: Tweak) -> (ok: Bool, message: String) {
        var originals = loadOriginals()
        let saved = originals[t.id] ?? t.writes.map { SavedPref(write: $0, previous: nil) }
        var ok = true
        for s in saved {
            if let prev = s.previous {
                ok = write(s.write, value: prev) && ok
            } else {
                Shell.run("/usr/bin/defaults", ["delete", s.write.domain, s.write.key], timeout: 10)
            }
        }
        originals[t.id] = nil
        DataDir.writeJSON(originalsFile, originals)
        restart(t.restart)
        return (ok, ok ? "" : "Alcuni valori non sono stati ripristinati.")
    }

    static func todoCount() -> Int { all.filter { $0.recommended && !isOn($0) }.count }
}
