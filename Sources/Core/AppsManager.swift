import Foundation
import AppKit
import CoreServices

struct InstalledApp: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let version: String
    let bundleId: String
    let fromAppStore: Bool
    var size: Int64?
    var lastUsed: Date?
    var isApple: Bool { bundleId.hasPrefix("com.apple.") }
    var source: String { fromAppStore ? "App Store" : (isApple ? "Apple" : "Sito del produttore") }
}

enum AppsManager {
    static var roots: [String] { ["/Applications", Files.home + "/Applications"] }

    static func list() -> [InstalledApp] {
        var out: [InstalledApp] = []
        var seen = Set<String>()
        func scan(_ dir: String, depth: Int) {
            for p in Files.children(dir).sorted() {
                if p.hasSuffix(".app") {
                    guard !seen.contains(p) else { continue }
                    seen.insert(p)
                    if let a = read(p) { out.append(a) }
                } else if depth < 2, Files.isDir(p), !(p as NSString).lastPathComponent.hasPrefix(".") {
                    scan(p, depth: depth + 1)     // es. /Applications/Utilities, /Applications/Microsoft Office
                }
            }
        }
        for r in roots where Files.isDir(r) { scan(r, depth: 1) }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func read(_ path: String) -> InstalledApp? {
        guard let b = Bundle(path: path) else { return nil }
        let info = b.infoDictionary ?? [:]
        let loc = b.localizedInfoDictionary ?? [:]
        let name = (loc["CFBundleDisplayName"] as? String) ?? (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String) ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
        let mas = Files.exists(path + "/Contents/_MASReceipt/receipt")
        return InstalledApp(path: path, name: name.count > 2 ? name : fileName, version: version,
                            bundleId: b.bundleIdentifier ?? "", fromAppStore: mas, size: nil, lastUsed: lastUsed(path))
    }

    static func lastUsed(_ path: String) -> Date? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    static func isRunning(_ a: InstalledApp) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == a.path || (!a.bundleId.isEmpty && $0.bundleIdentifier == a.bundleId) }
    }

    /// File residui dell'app nella Libreria dell'utente.
    static func leftovers(_ a: InstalledApp) -> [String] {
        let lib = Files.home + "/Library"
        let fileName = ((a.path as NSString).lastPathComponent as NSString).deletingPathExtension
        var c: [String] = []
        let ids = a.bundleId.isEmpty ? [] : [a.bundleId]
        let names = Array(Set([a.name, fileName])).filter { $0.count >= 3 }
        for id in ids {
            c += [lib + "/Application Support/" + id, lib + "/Caches/" + id, lib + "/Preferences/" + id + ".plist",
                  lib + "/Saved Application State/" + id + ".savedState", lib + "/HTTPStorages/" + id,
                  lib + "/WebKit/" + id, lib + "/Containers/" + id, lib + "/Logs/" + id, lib + "/Cookies/" + id + ".binarycookies"]
            c += Files.children(lib + "/Preferences/ByHost").filter { ($0 as NSString).lastPathComponent.hasPrefix(id + ".") }
            c += Files.children(lib + "/LaunchAgents").filter { ($0 as NSString).lastPathComponent.hasPrefix(id) }
        }
        for n in names {
            c += [lib + "/Application Support/" + n, lib + "/Caches/" + n, lib + "/Logs/" + n]
        }
        return Array(Set(c.filter { Files.exists($0) })).sorted()
    }

    /// Sposta l'app nel Cestino; se serve l'amministratore passa dal Finder (che chiede la password).
    static func trash(_ a: InstalledApp) async -> (ok: Bool, message: String) {
        do {
            try Files.trash(a.path)
            return (true, "")
        } catch {
            let script = "tell application \"Finder\" to delete (POSIX file \"\(a.path.replacingOccurrences(of: "\"", with: "\\\""))\" as alias)"
            let r = await Shell.runAsync("/usr/bin/osascript", ["-e", script], timeout: 300)
            if r.code == 0 && !Files.exists(a.path) { return (true, "") }
            return (false, r.out.isEmpty ? error.localizedDescription : r.out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

// MARK: - «Devi formattare il Mac? Salva l'elenco dei programmi»

enum ReinstallBackup {
    static let brewfile = "Brewfile"
    static let script = "Reinstalla-programmi.command"

    struct Result { let folder: String; let apps: Int; let brewEntries: Int; let brewNote: String?; let appCopied: Bool }

    static func h(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Cartelle consigliate: i dischi esterni montati (chiavette USB).
    static func externalVolumes() -> [String] {
        Files.children("/Volumes").filter { p in
            let v = try? URL(fileURLWithPath: p).resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsReadOnlyKey, .volumeIsRootFileSystemKey])
            return v?.volumeIsInternal == false && v?.volumeIsReadOnly != true && v?.volumeIsRootFileSystem != true
        }
    }

    static func create(parent: String, log: @escaping (String) -> Void) async throws -> Result {
        let stamp = Fmt.date(Date(), "yyyy-MM-dd HH.mm")
        let folder = parent + "/TurboMac - Programmi installati " + stamp
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        log("Cartella: \(folder)")

        log("Lettura delle app installate…")
        let apps = await Task.detached { AppsManager.list() }.value
        log("Trovate \(apps.count) app.")

        // Homebrew: Brewfile con formule, cask e (se c'è mas) le app dell'App Store.
        var brewEntries = 0
        var brewNote: String?
        var caskApps = Set<String>()
        if let brew = Shell.which("brew") {
            log("Creazione del Brewfile con «brew bundle dump»… può richiedere un minuto.")
            let r = await Shell.runAsync(brew, ["bundle", "dump", "--force", "--file=\(folder)/\(brewfile)"], timeout: 600)
            if r.code == 0, let text = try? String(contentsOfFile: folder + "/" + brewfile, encoding: .utf8) {
                brewEntries = text.split(separator: "\n").filter { l in ["brew ", "cask ", "mas ", "tap "].contains { l.hasPrefix($0) } }.count
                log("Brewfile creato: \(brewEntries) voci.")
                if Shell.which("mas") == nil {
                    log("«mas» non è installato: le app dell'App Store non sono nel Brewfile (sono comunque nell'elenco HTML).")
                }
            } else {
                brewNote = "brew bundle dump non è riuscito: " + r.out.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)
                log(brewNote!)
            }
            let info = await Shell.runAsync(brew, ["info", "--cask", "--installed", "--json=v2"], timeout: 300)
            if let j = try? JSONSerialization.jsonObject(with: Data(info.out.utf8)) as? [String: Any],
               let casks = j["casks"] as? [[String: Any]] {
                for c in casks {
                    for art in c["artifacts"] as? [[String: Any]] ?? [] {
                        for v in art["app"] as? [Any] ?? [] { if let s = v as? String { caskApps.insert(s) } }
                    }
                }
            }
        } else {
            brewNote = "Homebrew non è installato su questo Mac: la reinstallazione automatica non è disponibile. Usa l'elenco qui sotto per reinstallare le app a mano."
            log("Homebrew non è installato: creo solo l'elenco HTML e CSV.")
        }

        log("Scrittura dell'elenco HTML e CSV…")
        let html = buildHTML(apps: apps, caskApps: caskApps, brewEntries: brewEntries, brewNote: brewNote)
        try html.write(toFile: folder + "/Programmi-installati.html", atomically: true, encoding: .utf8)
        var csv = "Programma;Versione;Origine;Identificativo;Percorso\r\n"
        for a in apps {
            let origin = caskApps.contains((a.path as NSString).lastPathComponent) ? "Homebrew (cask)" : a.source
            csv += [a.name, a.version, origin, a.bundleId, a.path].map(csvField).joined(separator: ";") + "\r\n"
        }
        var data = Data([0xEF, 0xBB, 0xBF])        // UTF-8 con BOM: Excel lo apre con gli accenti giusti
        data.append(csv.data(using: .utf8)!)
        try data.write(to: URL(fileURLWithPath: folder + "/Programmi-installati.csv"))

        if brewEntries > 0 {
            let path = folder + "/" + script
            try commandScript().write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            log("Script \(script) creato (si avvia con doppio clic).")
        }
        try readme(hasBrew: brewEntries > 0).write(toFile: folder + "/LEGGIMI.txt", atomically: true, encoding: .utf8)

        log("Copia di TurboMac.app…")
        let me = Bundle.main.bundlePath
        var copied = false
        if me.hasSuffix(".app") {
            let r = await Shell.runAsync("/usr/bin/ditto", [me, folder + "/TurboMac.app"], timeout: 300)
            copied = r.code == 0
        }
        log(copied ? "TurboMac.app copiata." : "TurboMac.app non copiata.")
        return Result(folder: folder, apps: apps.count, brewEntries: brewEntries, brewNote: brewNote, appCopied: copied)
    }

    static func csvField(_ s: String) -> String {
        s.contains(where: { $0 == ";" || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    static func buildHTML(apps: [InstalledApp], caskApps: Set<String>, brewEntries: Int, brewNote: String?) -> String {
        var s = """
        <!doctype html><html lang="it"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Programmi installati</title><style>
        :root{--bg:#f6f7fb;--card:#fff;--text:#1b2230;--sub:#5d6878;--line:#e3e7ef;--acc:#4C8DFF;--ok:#12a36d}
        @media (prefers-color-scheme:dark){:root{--bg:#0e1217;--card:#1a222d;--text:#e8ecf2;--sub:#93a0b4;--line:#2a3545;--acc:#6aa0ff;--ok:#34d399}}
        body{margin:0;background:var(--bg);color:var(--text);font:14px/1.5 -apple-system,system-ui,sans-serif}main{max-width:980px;margin:0 auto;padding:28px 16px 60px}
        h1{font-size:26px;margin:0 0 4px}h2{font-size:18px;margin:28px 0 10px}.sub{color:var(--sub)}.card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px 18px;margin:12px 0}
        table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--line);border-radius:12px;overflow:hidden}th,td{text-align:left;padding:8px 12px;border-bottom:1px solid var(--line);vertical-align:top}th{font-size:12px;color:var(--sub);text-transform:uppercase;letter-spacing:.04em}
        tr:last-child td{border-bottom:0}a{color:var(--acc)}code{font:13px ui-monospace,Menlo,monospace}.pill{display:inline-block;font-size:11px;padding:1px 8px;border-radius:99px;border:1px solid var(--line);color:var(--sub)}
        .ok{color:var(--ok);font-weight:600}ol li{margin:4px 0}td.n{width:28px;color:var(--sub)}@media print{a{color:inherit;text-decoration:none}}
        </style></head><body><main>
        <h1>Programmi installati</h1>
        <div class="sub">Mac «\(h(SystemInfo.hostName))» • \(h(SystemInfo.osName)) • creato con TurboMac il \(Fmt.date(Date(), "dd/MM/yyyy")) alle \(Fmt.date(Date(), "HH:mm"))</div>
        <div class="card"><b>Come usare questo elenco dopo la formattazione</b><ol>
        """
        if brewEntries > 0 {
            s += "<li>Fai doppio clic su <code>\(script)</code> (in questa cartella): installa Homebrew se manca e reinstalla da solo <span class=\"ok\">\(brewEntries) voci</span> del <code>Brewfile</code>, nell'ultima versione.</li>"
            s += "<li>Se macOS dice che lo script non si può aprire perché scaricato da Internet: clic destro sullo script › Apri › Apri.</li>"
            s += "<li>Poi scorri «Tutte le app» qui sotto e installa a mano quelle che mancano (il link «Cerca» apre una ricerca web per scaricarle).</li>"
        } else {
            s += "<li>Scorri «Tutte le app» qui sotto e reinstalla quelle che ti servono: il link «Cerca» apre una ricerca web; quelle con origine «App Store» si riscaricano da App Store › Acquistati.</li>"
        }
        s += "<li>Ricorda licenze e numeri di serie (Office, Adobe, programmi tecnici): annotali prima di formattare.</li></ol></div>"
        if let n = brewNote, brewEntries == 0 {
            s += "<div class=\"card\"><b>Reinstallazione automatica non disponibile.</b> <span class=\"sub\">\(h(n))</span></div>"
        }
        s += "<h2>Tutte le app (\(apps.count))</h2><table><tr><th></th><th>App</th><th>Versione</th><th>Origine</th><th></th></tr>"
        for (i, a) in apps.enumerated() {
            let origin = caskApps.contains((a.path as NSString).lastPathComponent) ? "Homebrew (cask)" : a.source
            var c = URLComponents(string: "https://www.bing.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: a.name + " Mac download")]
            s += "<tr><td class=\"n\">\(i + 1)</td><td><b>\(h(a.name))</b><br><span class=\"sub\">\(h(a.bundleId))</span></td><td>\(h(a.version))</td><td><span class=\"pill\">\(h(origin))</span></td><td><a href=\"\(h(c.url?.absoluteString ?? ""))\">Cerca</a></td></tr>"
        }
        s += "</table><p class=\"sub\" style=\"margin-top:28px\">Elenco completo anche in <code>Programmi-installati.csv</code> (si apre con Numbers o Excel).</p></main></body></html>"
        return s
    }

    static func commandScript() -> String {
        """
        #!/bin/bash
        # Reinstallazione dei programmi salvati con TurboMac
        cd "$(dirname "$0")"
        clear
        echo
        echo "  Reinstallazione automatica dei programmi salvati con TurboMac"
        echo "  -------------------------------------------------------------"
        echo "  Vengono installate le ultime versioni. Alcune app possono chiedere"
        echo "  la password del Mac."
        echo
        if ! command -v brew >/dev/null 2>&1; then
          for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$p" ] && eval "$("$p" shellenv)"; done
        fi
        if ! command -v brew >/dev/null 2>&1; then
          echo "  Homebrew non c'e': lo installo ora dal sito ufficiale (brew.sh)."
          echo
          /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
          for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$p" ] && eval "$("$p" shellenv)"; done
        fi
        if ! command -v brew >/dev/null 2>&1; then
          echo "  Homebrew non e' disponibile: installazione interrotta."
          read -n 1 -s -r -p "  Premi un tasto per chiudere."
          exit 1
        fi
        brew bundle install --file="$(dirname "$0")/Brewfile"
        echo
        echo "  Finito. Apri Programmi-installati.html per le app da installare a mano."
        read -n 1 -s -r -p "  Premi un tasto per chiudere."
        """ + "\n"
    }

    static func readme(hasBrew: Bool) -> String {
        var s = "PROGRAMMI INSTALLATI - creato con TurboMac il \(Fmt.date(Date(), "dd/MM/yyyy HH:mm"))\n\n"
        s += "PRIMA DI FORMATTARE: copia questa cartella su una chiavetta USB o su iCloud Drive.\n"
        s += "La formattazione cancella il disco, compresa questa cartella se si trova sul Mac.\n\n"
        s += "DOPO LA FORMATTAZIONE:\n"
        if hasBrew {
            s += "1. Doppio clic su \(script): installa Homebrew se manca e reinstalla i programmi del Brewfile.\n"
            s += "   Se macOS lo blocca: clic destro sullo script > Apri > Apri.\n"
            s += "2. Apri Programmi-installati.html e installa a mano quelli che mancano.\n"
        } else {
            s += "1. Apri Programmi-installati.html e reinstalla i programmi che ti servono.\n"
            s += "   Le app con origine «App Store» si riscaricano da App Store > Acquistati.\n"
            s += "   (Reinstallazione automatica non disponibile: Homebrew non era installato.)\n"
        }
        s += "\nTurboMac.app e' inclusa: trascinala in Applicazioni. Funziona sui Mac con chip Apple e Intel (macOS 13 o successivo).\n"
        return s
    }
}
