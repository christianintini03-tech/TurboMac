import Foundation

struct CleanCategory: Identifiable {
    enum Kind { case files, trash }
    let id: String
    let title: String
    let icon: String
    let what: String
    let benefit: String
    let risk: Risk
    let defaultOn: Bool
    var note: String? = nil
    var kind: Kind = .files
    /// Restituisce l'elenco degli elementi da spostare nel Cestino.
    var collect: () -> [String] = { [] }
}

struct CleanScan {
    var size: Int64 = 0
    var count = 0
    var items: [String] = []
    var readable = true
    var note: String?
}

enum Cleaner {
    static let home = Files.home
    static let lib = Files.home + "/Library"

    /// Cartelle di ~/Library/Caches da non toccare (Apple, iCloud, browser e Homebrew hanno categorie proprie).
    static let excludedCaches: [String] = ["CloudKit", "GeoServices", "FamilyCircle", "PassKit", "SharedImageCache", "Homebrew",
                                           "Google", "Mozilla", "Firefox", "BraveSoftware", "Microsoft Edge", "com.microsoft.edgemac",
                                           "it.christian.turbomac", "TurboMac"]

    static let browserCaches: [(String, String)] = [
        ("Safari", lib + "/Caches/com.apple.Safari"),
        ("Chrome", lib + "/Caches/Google/Chrome"),
        ("Edge", lib + "/Caches/Microsoft Edge"),
        ("Firefox", lib + "/Caches/Firefox/Profiles"),
        ("Brave", lib + "/Caches/BraveSoftware/Brave-Browser"),
    ]

    static func olderThan(_ days: Double, _ p: String) -> Bool {
        guard let m = Files.modified(p) else { return false }
        return m < Date().addingTimeInterval(-days * 86400)
    }

    static func allFiles(in dir: String) -> [String] {
        var out: [String] = []
        guard let e = FileManager.default.enumerator(atPath: dir) else { return [] }
        while let rel = e.nextObject() as? String {
            let p = dir + "/" + rel
            if !Files.isDir(p) { out.append(p) }
        }
        return out
    }

    static var brewCache: String? = {
        guard let brew = Shell.which("brew") else { return nil }
        let r = Shell.run(brew, ["--cache"], timeout: 30)
        let p = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.code == 0 && Files.isDir(p) ? p : nil
    }()

    static func categories() -> [CleanCategory] {
        var list: [CleanCategory] = []

        list.append(CleanCategory(id: "cache", title: "Cache delle app", icon: "square.stack.3d.up",
            what: "Svuota le cache delle app di terze parti in ~/Library/Caches. Le cache di macOS, di iCloud e dei browser restano.",
            benefit: "Recuperi spazio: le app ricreano da sole quello che serve (la prima apertura può essere un po' più lenta).",
            risk: .sicuro, defaultOn: true, collect: {
                Files.children(lib + "/Caches").filter { p in
                    let n = (p as NSString).lastPathComponent
                    return !n.hasPrefix("com.apple.") && !n.hasPrefix(".") && !excludedCaches.contains(n) && Files.isDir(p)
                }.flatMap { Files.children($0) }
            }))

        list.append(CleanCategory(id: "logs", title: "Log delle app", icon: "doc.plaintext",
            what: "Sposta nel Cestino i file di log in ~/Library/Logs (i rapporti di crash hanno una voce a parte).",
            benefit: "Sono registri tecnici che servono solo agli sviluppatori: occupano spazio senza utilità.",
            risk: .sicuro, defaultOn: true, collect: {
                Files.children(lib + "/Logs").filter { !["DiagnosticReports", "CrashReporter"].contains(($0 as NSString).lastPathComponent) }
                    .flatMap { Files.isDir($0) ? allFiles(in: $0) : [$0] }
            }))

        let browsers = browserCaches.filter { Files.isDir($0.1) }
        if !browsers.isEmpty {
            list.append(CleanCategory(id: "browser", title: "Cache dei browser", icon: "globe",
                what: "Svuota la cache di " + browsers.map(\.0).joined(separator: ", ") + ": immagini e pagine salvate per caricare più in fretta i siti già visti.",
                benefit: "Recuperi spazio e risolvi siti che si vedono male. Password, cronologia e accessi ai siti NON vengono toccati.",
                risk: .moderato, defaultOn: false, note: "Chiudi i browser prima di pulire.", collect: {
                    browsers.flatMap { b -> [String] in
                        if b.0 == "Firefox" { return Files.children(b.1).map { $0 + "/cache2" }.filter(Files.isDir).flatMap { Files.children($0) } }
                        return Files.children(b.1)
                    }
                }))
        }

        let derived = lib + "/Developer/Xcode/DerivedData"
        let simCaches = lib + "/Developer/CoreSimulator/Caches"
        if Files.isDir(derived) || Files.isDir(simCaches) {
            list.append(CleanCategory(id: "xcode", title: "Xcode: DerivedData e cache dei simulatori", icon: "hammer",
                what: "Sposta nel Cestino i file di compilazione intermedi di Xcode (DerivedData) e le cache dei simulatori.",
                benefit: "Spesso sono diversi GB; Xcode li ricrea alla prossima compilazione.",
                risk: .sicuro, defaultOn: true, collect: { Files.children(derived) + Files.children(simCaches) }))
        }
        let archives = lib + "/Developer/Xcode/Archives"
        let deviceSupport = lib + "/Developer/Xcode/iOS DeviceSupport"
        if Files.isDir(archives) || Files.isDir(deviceSupport) {
            list.append(CleanCategory(id: "xcodeold", title: "Xcode: archivi e supporto dispositivi vecchi", icon: "archivebox",
                what: "Archivi di app più vecchi di 90 giorni e file di supporto per versioni di iOS non più usate da 90 giorni.",
                benefit: "Recuperi molto spazio se sviluppi app da tempo.",
                risk: .avanzato, defaultOn: false, note: "Gli archivi servono per inviare di nuovo una versione o leggere i suoi crash: scegli solo se non ti servono.",
                collect: {
                    Files.children(archives).flatMap { Files.children($0) }.filter { olderThan(90, $0) }
                        + Files.children(deviceSupport).filter { olderThan(90, $0) }
                }))
        }

        if let bc = brewCache {
            list.append(CleanCategory(id: "brew", title: "Cache di Homebrew", icon: "mug",
                what: "Sposta nel Cestino i pacchetti scaricati da Homebrew e già installati (cartella \(Files.tilde(bc))).",
                benefit: "Homebrew li riscarica solo se servono di nuovo.",
                risk: .sicuro, defaultOn: true, collect: { Files.children(bc) }))
        }

        list.append(CleanCategory(id: "partial", title: "Download interrotti", icon: "arrow.down.circle",
            what: "File .crdownload, .part, .download e .opdownload nella cartella Download fermi da più di un giorno.",
            benefit: "Sono download mai completati: non si aprono e occupano spazio.",
            risk: .sicuro, defaultOn: true, collect: {
                Files.children(home + "/Downloads").filter { p in
                    ["crdownload", "part", "partial", "download", "opdownload"].contains((p as NSString).pathExtension.lowercased()) && olderThan(1, p)
                }
            }))

        list.append(CleanCategory(id: "crash", title: "Rapporti di crash vecchi", icon: "doc.badge.clock",
            what: "Rapporti di crash e blocco più vecchi di 30 giorni in ~/Library/Logs/DiagnosticReports.",
            benefit: "Non servono più: la Diagnosi usa solo quelli recenti.",
            risk: .sicuro, defaultOn: true, collect: {
                let d = lib + "/Logs/DiagnosticReports"
                return (Files.children(d) + Files.children(d + "/Retired")).filter { !Files.isDir($0) && olderThan(30, $0) }
            }))

        list.append(CleanCategory(id: "trash", title: "Cestino", icon: "trash",
            what: "Svuota il Cestino, compresi i file spostati lì da TurboMac.",
            benefit: "Lo spazio dei file nel Cestino si libera davvero solo quando lo svuoti.",
            risk: .moderato, defaultOn: false, note: "Attenzione: dopo lo svuotamento i file non si possono più recuperare.", kind: .trash))
        return list
    }

    static func scan(_ c: CleanCategory) -> CleanScan {
        if c.kind == .trash { return scanTrash() }
        let items = c.collect()
        var s = CleanScan()
        s.items = items
        s.count = items.count
        s.size = items.reduce(0) { $0 + Files.sizeOf($1) }
        return s
    }

    static func scanTrash() -> CleanScan {
        let t = home + "/.Trash"
        var s = CleanScan()
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: t) else {
            s.readable = false
            s.note = "Dimensione non leggibile: macOS protegge il Cestino. Per vederla concedi a TurboMac «Accesso completo al disco» (Impostazioni di Sistema › Privacy e sicurezza). Lo svuotamento funziona comunque, tramite il Finder."
            return s
        }
        s.items = items.filter { $0 != ".DS_Store" }.map { t + "/" + $0 }
        s.count = s.items.count
        s.size = s.items.reduce(0) { $0 + Files.sizeOf($1) }
        return s
    }

    static func clean(_ c: CleanCategory, _ s: CleanScan, log: (String) -> Void) async -> (ok: Int, failed: Int, bytes: Int64) {
        if c.kind == .trash {
            let r = await Shell.runAsync("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"], timeout: 600)
            if r.code == 0 {
                log("Cestino svuotato" + (s.readable ? " (\(Fmt.bytes(s.size)))." : "."))
                return (1, 0, s.size)
            }
            log("Cestino non svuotato: " + r.out.trimmingCharacters(in: .whitespacesAndNewlines) + " (consenti a TurboMac di controllare il Finder in Impostazioni di Sistema › Privacy e sicurezza › Automazione).")
            return (0, 1, 0)
        }
        var ok = 0, failed = 0
        var bytes: Int64 = 0
        for p in s.items {
            let size = Files.sizeOf(p)
            do { try Files.trash(p); ok += 1; bytes += size } catch { failed += 1 }
        }
        log("\(c.title): \(Fmt.plural(ok, "elemento", "elementi")) nel Cestino (\(Fmt.bytes(bytes)))" + (failed > 0 ? ", \(failed) in uso o protetti, lasciati al loro posto." : "."))
        return (ok, failed, bytes)
    }

    /// Stima per la Home: categorie preselezionate, esclusa la cartella Download (evita la richiesta di permesso all'avvio).
    static func estimateJunk() -> Int64 {
        categories().filter { $0.defaultOn && $0.id != "partial" && $0.kind == .files }.reduce(0) { $0 + scan($1).size }
    }
}
