import Foundation

struct StartupItem: Identifiable, Hashable {
    enum Kind: String, Codable { case loginItem, userAgent, systemAgent, systemDaemon }
    var id: String { kind.rawValue + "|" + label }
    let kind: Kind
    let label: String          // etichetta launchd o nome dell'elemento di login
    let name: String           // nome comprensibile
    let vendor: String
    let program: String
    let plistPath: String      // percorso attuale del plist (o dell'app per gli elementi di login)
    let trigger: String        // «All'accesso», «Sempre attivo», «Ogni ora»…
    var enabled: Bool
    var startsAtLogin: Bool

    var kindText: String {
        switch kind {
        case .loginItem: return "Elemento di login"
        case .userAgent: return "Servizio dell'utente"
        case .systemAgent: return "Servizio per tutti gli utenti"
        case .systemDaemon: return "Servizio di sistema"
        }
    }
    var needsAdmin: Bool { kind == .systemAgent || kind == .systemDaemon }
}

struct DisabledRecord: Codable {
    let kind: StartupItem.Kind
    let label: String
    let originalPath: String
    let disabledPath: String
    let date: Date
}

enum StartupScanner {
    static let uid = getuid()
    static let userAgents = Files.home + "/Library/LaunchAgents"
    static let userDisabledDir = DataDir.url.appendingPathComponent("avvio-disattivati").path
    static let systemDisabledDir = "/Library/Application Support/TurboMac/avvio-disattivati"
    static let registry = "avvio-disattivati.json"
    static let loginCache = "elementi-login.json"

    static func records() -> [DisabledRecord] { DataDir.readJSON(registry, as: [DisabledRecord].self) ?? [] }
    static func saveRecords(_ r: [DisabledRecord]) { DataDir.writeJSON(registry, r) }

    static let vendorsByPrefix: [(String, String)] = [
        ("com.google", "Google"), ("com.microsoft", "Microsoft"), ("com.adobe", "Adobe"), ("com.logi", "Logitech"),
        ("com.logitech", "Logitech"), ("us.zoom", "Zoom"), ("com.dropbox", "Dropbox"), ("com.spotify", "Spotify"),
        ("com.apple", "Apple"), ("com.docker", "Docker"), ("com.teamviewer", "TeamViewer"), ("com.oracle", "Oracle"),
        ("org.mozilla", "Mozilla"), ("com.brave", "Brave"), ("com.openai", "OpenAI"), ("com.anthropic", "Anthropic"),
        ("com.nordvpn", "NordVPN"), ("com.epson", "Epson"), ("com.hp", "HP"), ("com.canon", "Canon"), ("com.malwarebytes", "Malwarebytes"),
    ]

    static let friendly: [String: String] = [
        "com.google.keystone.agent": "Aggiornamento automatico di Google",
        "com.google.keystone.xpcservice": "Aggiornamento automatico di Google (servizio)",
        "com.google.GoogleUpdater.wake": "Aggiornamento automatico di Google",
        "com.microsoft.update.agent": "Microsoft AutoUpdate",
        "com.microsoft.autoupdate.helper": "Microsoft AutoUpdate (aiuto)",
        "com.microsoft.OneDriveStandaloneUpdater": "Aggiornamento di OneDrive",
        "com.microsoft.OneDriveStandaloneUpdaterDaemon": "Aggiornamento di OneDrive (servizio)",
        "com.microsoft.OneDriveUpdaterDaemon": "Aggiornamento di OneDrive (servizio)",
        "com.microsoft.SyncReporter": "Rapporti di sincronizzazione di OneDrive",
        "com.microsoft.office.licensingV3.helper": "Licenza di Microsoft Office",
        "com.logi.cp-dev-mgr": "Logi Options+",
        "com.logi.optionsplus.updater": "Aggiornamento di Logi Options+",
        "com.logitech.LogiRightSight.Agent": "Logitech RightSight (webcam)",
    ]

    /// Nome dell'app che contiene il programma, se c'è.
    static func appName(for program: String) -> String? {
        guard let r = program.range(of: ".app/") else { return nil }
        let appPath = String(program[..<r.lowerBound]) + ".app"
        return ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Produttore dalla firma digitale (Developer ID), altrimenti dall'etichetta.
    static func vendor(program: String, label: String) -> String {
        if !program.isEmpty, Files.exists(program) {
            let r = Shell.run("/usr/bin/codesign", ["-dv", "--verbose=2", program], timeout: 10)
            for line in r.out.split(separator: "\n") where line.hasPrefix("Authority=Developer ID Application: ") {
                var v = String(line.dropFirst("Authority=Developer ID Application: ".count))
                if let p = v.range(of: " (", options: .backwards) { v = String(v[..<p.lowerBound]) }
                return v
            }
            if r.out.contains("Authority=Apple Mac OS Application Signing") { return "App Store" }
            if r.out.contains("Authority=Software Signing") { return "Apple" }
        }
        for (p, v) in vendorsByPrefix where label.hasPrefix(p) { return v }
        let parts = label.split(separator: ".")
        return parts.count > 1 ? String(parts[1]).capitalized : "Sconosciuto"
    }

    static func parsePlist(_ path: String, kind: StartupItem.Kind, enabled: Bool) -> StartupItem? {
        guard let data = FileManager.default.contents(atPath: path),
              let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let label = d["Label"] as? String else { return nil }
        let program = (d["Program"] as? String) ?? ((d["ProgramArguments"] as? [String])?.first ?? "")
        let runAtLoad = d["RunAtLoad"] as? Bool ?? false
        let keepAlive = (d["KeepAlive"] as? Bool) == true || d["KeepAlive"] is [String: Any]
        var trigger = "Su richiesta"
        if keepAlive { trigger = "Sempre attivo" }
        else if runAtLoad { trigger = kind == .systemDaemon ? "All'avvio del Mac" : "All'accesso" }
        else if let i = d["StartInterval"] as? Int { trigger = i == 3600 ? "Ogni ora" : (i % 3600 == 0 ? "Ogni \(i / 3600) ore" : "Ogni \(i / 60) minuti") }
        else if d["StartCalendarInterval"] != nil { trigger = "A orari programmati" }
        let name = friendly[label] ?? appName(for: program) ?? label.split(separator: ".").suffix(2).joined(separator: " ")
        let disabledByPlist = d["Disabled"] as? Bool ?? false
        return StartupItem(kind: kind, label: label, name: name, vendor: vendor(program: program, label: label), program: program,
                           plistPath: path, trigger: trigger, enabled: enabled && !disabledByPlist,
                           startsAtLogin: runAtLoad || keepAlive || d["StartInterval"] != nil || d["StartCalendarInterval"] != nil)
    }

    static func plists(in dir: String) -> [String] { Files.children(dir).filter { $0.hasSuffix(".plist") } }

    static func launchItems() -> [StartupItem] {
        var out: [StartupItem] = []
        for p in plists(in: userAgents) { if let i = parsePlist(p, kind: .userAgent, enabled: true) { out.append(i) } }
        for p in plists(in: "/Library/LaunchAgents") { if let i = parsePlist(p, kind: .systemAgent, enabled: true) { out.append(i) } }
        for p in plists(in: "/Library/LaunchDaemons") { if let i = parsePlist(p, kind: .systemDaemon, enabled: true) { out.append(i) } }
        // Quelli disattivati da TurboMac (plist spostati, ripristinabili).
        for r in records() where r.kind != .loginItem {
            if let i = parsePlist(r.disabledPath, kind: r.kind, enabled: false) { out.append(i) }
        }
        return out.filter { !$0.label.hasPrefix("com.apple.") }
    }

    // MARK: elementi di login (tramite «Eventi di Sistema»)

    struct LoginEntry: Codable { let name: String; let path: String }

    static func loginItems() -> (items: [LoginEntry], error: String?) {
        let script = """
        tell application "System Events"
            set out to ""
            repeat with li in login items
                set out to out & (name of li) & tab & (path of li) & linefeed
            end repeat
            return out
        end tell
        """
        let r = Shell.run("/usr/bin/osascript", ["-e", script], timeout: 60)
        guard r.code == 0 else {
            return ([], r.out.contains("-1743") ? "TurboMac non ha il permesso di leggere gli elementi di login: consentilo in Impostazioni di Sistema › Privacy e sicurezza › Automazione."
                                               : "Elementi di login non leggibili: " + r.out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let items = r.out.split(separator: "\n").compactMap { line -> LoginEntry? in
            let p = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard p.count >= 2 else { return nil }
            return LoginEntry(name: String(p[0]), path: String(p[1]))
        }
        DataDir.writeJSON(loginCache, items)
        return (items, nil)
    }

    static func loginStartupItems(_ entries: [LoginEntry]) -> [StartupItem] {
        var out = entries.map { e in
            StartupItem(kind: .loginItem, label: e.name, name: e.name, vendor: vendor(program: e.path, label: AppsManager.read(e.path)?.bundleId ?? ""),
                        program: e.path, plistPath: e.path, trigger: "All'accesso", enabled: true, startsAtLogin: true)
        }
        for r in records() where r.kind == .loginItem && !entries.contains(where: { $0.name == r.label }) {
            out.append(StartupItem(kind: .loginItem, label: r.label, name: r.label, vendor: vendor(program: r.originalPath, label: ""),
                                   program: r.originalPath, plistPath: r.originalPath, trigger: "All'accesso", enabled: false, startsAtLogin: true))
        }
        return out
    }

    /// Per la Home: elementi attivi all'avvio (senza chiedere permessi: usa l'ultimo elenco di login letto).
    static func enabledCount() -> Int {
        let launch = launchItems().filter { $0.enabled && $0.startsAtLogin && $0.trigger != "Su richiesta" }.count
        let login = DataDir.readJSON(loginCache, as: [LoginEntry].self)?.count ?? 0
        return launch + login
    }

    // MARK: disattiva / riattiva

    static func disable(_ item: StartupItem) async -> (ok: Bool, message: String) {
        var recs = records()
        switch item.kind {
        case .loginItem:
            let script = "tell application \"System Events\" to delete login item \"\(item.label.replacingOccurrences(of: "\"", with: "\\\""))\""
            let r = await Shell.runAsync("/usr/bin/osascript", ["-e", script])
            guard r.code == 0 else { return (false, r.out) }
            recs.append(DisabledRecord(kind: .loginItem, label: item.label, originalPath: item.program, disabledPath: "", date: Date()))
        case .userAgent:
            try? FileManager.default.createDirectory(atPath: userDisabledDir, withIntermediateDirectories: true)
            let dest = FolderAnalyzer.uniquePath(userDisabledDir + "/" + (item.plistPath as NSString).lastPathComponent)
            _ = await Shell.runAsync("/bin/launchctl", ["bootout", "gui/\(uid)/\(item.label)"])
            do { try FileManager.default.moveItem(atPath: item.plistPath, toPath: dest) } catch { return (false, error.localizedDescription) }
            recs.append(DisabledRecord(kind: .userAgent, label: item.label, originalPath: item.plistPath, disabledPath: dest, date: Date()))
        case .systemAgent, .systemDaemon:
            let dest = systemDisabledDir + "/" + (item.plistPath as NSString).lastPathComponent
            let domain = item.kind == .systemDaemon ? "system/\(item.label)" : "gui/\(uid)/\(item.label)"
            let cmd = "mkdir -p \(Shell.quote(systemDisabledDir)); /bin/launchctl bootout \(domain) 2>/dev/null; mv \(Shell.quote(item.plistPath)) \(Shell.quote(dest))"
            let r = await Shell.admin(cmd)
            guard r.ok else { return (false, r.out) }
            recs.append(DisabledRecord(kind: item.kind, label: item.label, originalPath: item.plistPath, disabledPath: dest, date: Date()))
        }
        saveRecords(recs)
        return (true, "")
    }

    static func enable(_ item: StartupItem) async -> (ok: Bool, message: String) {
        var recs = records()
        guard let idx = recs.firstIndex(where: { $0.kind == item.kind && $0.label == item.label }) else { return (false, "Registro non trovato.") }
        let rec = recs[idx]
        switch rec.kind {
        case .loginItem:
            let script = "tell application \"System Events\" to make login item at end with properties {path:\"\(rec.originalPath.replacingOccurrences(of: "\"", with: "\\\""))\", hidden:false}"
            let r = await Shell.runAsync("/usr/bin/osascript", ["-e", script])
            guard r.code == 0 else { return (false, r.out) }
        case .userAgent:
            do { try FileManager.default.moveItem(atPath: rec.disabledPath, toPath: rec.originalPath) } catch { return (false, error.localizedDescription) }
            _ = await Shell.runAsync("/bin/launchctl", ["bootstrap", "gui/\(uid)", rec.originalPath])
        case .systemAgent, .systemDaemon:
            let boot = rec.kind == .systemDaemon ? "/bin/launchctl bootstrap system \(Shell.quote(rec.originalPath))" : ""
            let cmd = "mv \(Shell.quote(rec.disabledPath)) \(Shell.quote(rec.originalPath)); chown root:wheel \(Shell.quote(rec.originalPath)); \(boot)"
            let r = await Shell.admin(cmd)
            guard r.ok || Files.exists(rec.originalPath) else { return (false, r.out) }
            if rec.kind == .systemAgent { _ = await Shell.runAsync("/bin/launchctl", ["bootstrap", "gui/\(uid)", rec.originalPath]) }
        }
        recs.remove(at: idx)
        saveRecords(recs)
        return (true, "")
    }
}
