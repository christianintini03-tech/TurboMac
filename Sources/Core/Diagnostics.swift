import Foundation

enum DiagSeverity: Int, Comparable {
    case grave = 0, attenzione, info, innocuo
    static func < (a: DiagSeverity, b: DiagSeverity) -> Bool { a.rawValue < b.rawValue }
    var text: String {
        switch self {
        case .grave: return "Grave"
        case .attenzione: return "Da controllare"
        case .info: return "Informativo"
        case .innocuo: return "Innocuo"
        }
    }
    var tone: Tone {
        switch self {
        case .grave: return .danger
        case .attenzione: return .warn
        case .info: return .accent
        case .innocuo: return .ok
        }
    }
}

enum FixAction {
    case url(String), app(String), page(PageID), search(String), reveal(String), safeMode
}

struct DiagFix: Identifiable {
    let id = UUID()
    let title: String
    let action: FixAction
}

struct DiagFinding: Identifiable {
    var id: String { key }
    let key: String
    var severity: DiagSeverity
    var icon: String
    var title: String
    var meaning: String
    var cause: String
    var details: [String] = []
    var fixes: [DiagFix] = []
    var count = 0
    var first = Date.distantFuture
    var last = Date.distantPast
    var sample = ""
    var files: [String] = []

    var whenText: String {
        var s = Fmt.plural(count, "volta", "volte") + "  •  ultima " + Fmt.when(last)
        if count > 1 { s += "  •  prima " + Fmt.date(first, "dd/MM") }
        return s
    }
}

struct DiagReport {
    var findings: [DiagFinding] = []
    var scanned = 0
    var days = 7
    var logChecked = false
    var grave: Int { findings.filter { $0.severity == .grave }.count }
    var warn: Int { findings.filter { $0.severity == .attenzione }.count }
    var harmless: Int { findings.filter { $0.severity == .innocuo }.reduce(0) { $0 + $1.count } }
    var verdict: String {
        if grave > 0 { return grave == 1 ? "C'è un problema serio da risolvere" : "Ci sono \(grave) problemi seri da risolvere" }
        if warn > 0 { return "Nessun problema grave, ma " + (warn == 1 ? "c'è una cosa" : "ci sono \(warn) cose") + " da tenere d'occhio" }
        return "Il Mac è in salute: nessun problema rilevante"
    }
}

enum Diagnostics {
    static let userDir = Files.home + "/Library/Logs/DiagnosticReports"
    static let systemDir = "/Library/Logs/DiagnosticReports"
    static let dismissFile = "diagnosi-eliminati.json"

    // MARK: problemi eliminati («Elimina»: nascosti fino all'ultima occorrenza)

    struct Dismissed: Codable { var keys: [String: Date] = [:]; var resetDate: Date? }
    static func loadDismissed() -> Dismissed { DataDir.readJSON(dismissFile, as: Dismissed.self) ?? Dismissed() }
    static var dismissedCount: Int { loadDismissed().keys.count }
    static func dismiss(_ f: DiagFinding) {
        var d = loadDismissed()
        d.keys[f.key] = f.last
        DataDir.writeJSON(dismissFile, d)
    }
    static func restoreDismissed() {
        var d = loadDismissed()
        d.keys = [:]
        DataDir.writeJSON(dismissFile, d)
    }

    // MARK: lettura dei rapporti

    struct RawEvent {
        enum Kind { case crash, userFault, panic, hang, jetsam, stall, cpu, diskWrites, wakeups, shutdownCause, installFailed }
        let kind: Kind
        let subject: String
        let time: Date
        let path: String
        var detail = ""
        var exception = ""
        var bundleId = ""
        var appPath = ""
    }

    static let fileDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }()
    static let ipsDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return f
    }()

    static func dateFromName(_ name: String) -> Date? {
        guard let r = name.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        return fileDate.date(from: String(name[r]))
    }

    static func reportFiles() -> [String] {
        var out: [String] = []
        for base in [userDir, systemDir] {
            for p in Files.children(base) {
                if Files.isDir(p) {
                    let n = (p as NSString).lastPathComponent
                    if n == "Retired" || n == "DiagnosticReports" { out += Files.children(p).filter { !Files.isDir($0) } }
                } else { out.append(p) }
            }
        }
        return out
    }

    static func parse(_ path: String, since: Date) -> RawEvent? {
        let name = (path as NSString).lastPathComponent
        let lower = name.lowercased()
        let mod = Files.modified(path) ?? Date.distantPast
        let time = dateFromName(name) ?? mod
        guard time >= since else { return nil }

        if lower.hasSuffix(".shutdownstall") {
            return RawEvent(kind: .stall, subject: "Spegnimento", time: time, path: path)
        }
        if lower.hasSuffix(".panic") || lower.hasPrefix("kernel") && lower.contains("panic") {
            return RawEvent(kind: .panic, subject: "kernel", time: time, path: path, detail: firstLines(path, 4000))
        }
        if lower.hasSuffix(".hang") || lower.hasSuffix(".spin") {
            let cmd = field("Command", in: firstLines(path, 3000)) ?? appName(fromFile: name)
            return RawEvent(kind: .hang, subject: cmd, time: time, path: path)
        }
        if lower.hasSuffix(".crash") {
            let head = firstLines(path, 4000)
            let proc = field("Process", in: head).map { $0.components(separatedBy: " [").first ?? $0 } ?? appName(fromFile: name)
            return RawEvent(kind: .crash, subject: proc, time: time, path: path, exception: field("Exception Type", in: head) ?? "")
        }
        if lower.hasSuffix(".diag") {
            let head = firstLines(path, 2500)
            guard let ev = field("Event", in: head) else { return nil }
            let cmd = field("Command", in: head) ?? appName(fromFile: name)
            let kind: RawEvent.Kind
            switch ev {
            case "cpu usage": kind = .cpu
            case "disk writes": kind = .diskWrites
            case "wakeups": kind = .wakeups
            case "hang": kind = .hang
            default: return nil
            }
            return RawEvent(kind: kind, subject: cmd, time: time, path: path, detail: field(kind == .cpu ? "CPU" : "Writes", in: head) ?? "")
        }
        if lower.hasSuffix(".ips") {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            let firstLine = text.prefix { $0 != "\n" }
            guard let hdr = try? JSONSerialization.jsonObject(with: Data(firstLine.utf8)) as? [String: Any] else { return nil }
            let bug = "\(hdr["bug_type"] ?? "")"
            let t = (hdr["timestamp"] as? String).flatMap { ipsDate.date(from: $0) } ?? time
            guard t >= since else { return nil }
            let app = (hdr["app_name"] as? String) ?? (hdr["name"] as? String) ?? appName(fromFile: name)
            let body = (try? JSONSerialization.jsonObject(with: Data(text.dropFirst(firstLine.count).utf8))) as? [String: Any] ?? [:]
            switch bug {
            case "309", "109":
                if lower.hasPrefix("excuserfault") {
                    return RawEvent(kind: .userFault, subject: app, time: t, path: path)
                }
                var exc = ""
                if let e = body["exception"] as? [String: Any] {
                    exc = [e["type"] as? String, e["signal"] as? String].compactMap { $0 }.joined(separator: " / ")
                }
                if let term = body["termination"] as? [String: Any], let ind = term["indicator"] as? String, !ind.isEmpty {
                    exc += exc.isEmpty ? ind : " — " + ind
                }
                return RawEvent(kind: .crash, subject: app, time: t, path: path, exception: exc,
                                bundleId: (hdr["bundleID"] as? String) ?? "", appPath: (body["procPath"] as? String) ?? "")
            case "210":
                let ps = (body["panicString"] as? String) ?? (hdr["panicString"] as? String) ?? ""
                return RawEvent(kind: .panic, subject: "kernel", time: t, path: path, detail: String(ps.prefix(600)))
            case "298":
                return RawEvent(kind: .jetsam, subject: "memoria", time: t, path: path)
            case "288", "228":
                return RawEvent(kind: .hang, subject: app, time: t, path: path)
            default:
                return nil
            }
        }
        return nil
    }

    static func firstLines(_ path: String, _ bytes: Int) -> String {
        guard let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        return String(decoding: h.readData(ofLength: bytes), as: UTF8.self)
    }

    static func field(_ name: String, in text: String) -> String? {
        for line in text.split(separator: "\n") where line.hasPrefix(name + ":") {
            return line.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static func appName(fromFile name: String) -> String {
        var n = (name as NSString).deletingPathExtension
        if n.hasPrefix("ExcUserFault_") { n = String(n.dropFirst(13)) }
        if let r = n.range(of: #"[-_]\d{4}-\d{2}-\d{2}"#, options: .regularExpression) { n = String(n[..<r.lowerBound]) }
        return n
    }

    // MARK: registro di sistema (lento): cause degli spegnimenti

    static let shutdownCodes: [Int: (String, String, DiagSeverity)] = [
        5: ("spegnimento normale dal menu", "", .innocuo),
        3: ("spegnimento forzato tenendo premuto il tasto di accensione", "Il Mac era bloccato oppure è stato spento a forza.", .attenzione),
        0: ("mancanza improvvisa di corrente", "Batteria esaurita, alimentatore staccato o calo di tensione.", .attenzione),
        -3: ("temperatura troppo alta in più sensori", "Il Mac si è spento per proteggersi dal surriscaldamento: prese d'aria ostruite o polvere.", .grave),
        -14: ("sbalzo di corrente", "Problema dell'alimentatore o della presa elettrica.", .grave),
        -20: ("spegnimento richiesto dal chip di sicurezza", "Anomalia hardware rilevata dal chip T2/Apple.", .grave),
        -60: ("errore del disco di avvio", "Il file system del disco potrebbe essere danneggiato.", .grave),
        -61: ("sistema bloccato (watchdog)", "Un'app o un componente ha bloccato macOS, che si è riavviato da solo.", .grave),
        -62: ("sistema bloccato e riavviato (watchdog)", "Un'app o un componente ha bloccato macOS, che si è riavviato da solo.", .grave),
        -64: ("errore interno del sistema", "Problema hardware o di macOS.", .grave),
        -71: ("memoria RAM troppo calda", "Surriscaldamento.", .grave),
        -74: ("batteria troppo calda", "Surriscaldamento della batteria: fai controllare il Mac.", .grave),
        -75: ("problema di comunicazione con l'alimentatore", "Alimentatore o cavo difettoso o non originale.", .attenzione),
        -78: ("corrente anomala dall'alimentatore", "Alimentatore o cavo difettoso.", .attenzione),
        -79: ("corrente anomala dalla batteria", "Batteria da controllare.", .attenzione),
        -86: ("temperatura troppo alta vicino al processore", "Surriscaldamento.", .grave),
        -95: ("processore troppo caldo", "Surriscaldamento.", .grave),
        -100: ("alimentatore troppo caldo", "Surriscaldamento dell'alimentatore.", .grave),
        -102: ("sovratensione", "Problema elettrico.", .grave),
        -103: ("batteria scarica sotto il minimo", "La batteria si è esaurita del tutto: se succede spesso con carica residua, la batteria va controllata.", .attenzione),
        -112: ("errore di memoria", "Possibile problema della RAM o di macOS.", .grave),
        -127: ("spegnimento forzato dal controller di alimentazione", "Problema hardware o di alimentazione.", .grave),
        -128: ("causa non registrata", "Spesso dopo un blocco del sistema o un riavvio forzato.", .attenzione),
    ]

    static func shutdownEvents(days: Int) -> [RawEvent] {
        let r = Shell.run("/usr/bin/log", ["show", "--style", "compact", "--last", "\(days)d", "--predicate",
                                           "process == \"kernel\" AND eventMessage BEGINSWITH \"Previous shutdown cause\""], timeout: 400)
        var out: [RawEvent] = []
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        for line in r.out.split(separator: "\n") where line.contains("Previous shutdown cause") {
            guard let codeStr = line.components(separatedBy: "Previous shutdown cause:").last?.trimmingCharacters(in: .whitespaces),
                  let code = Int(codeStr) else { continue }
            let t = df.date(from: String(line.prefix(23))) ?? Date()
            out.append(RawEvent(kind: .shutdownCause, subject: "\(code)", time: t, path: "", detail: String(line)))
        }
        return out
    }

    static func installFailures(since: Date) -> [RawEvent] {
        guard let text = try? String(contentsOfFile: "/var/log/install.log", encoding: .utf8) else { return [] }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
        var out: [RawEvent] = []
        let rx = try! NSRegularExpression(pattern: "install(ation)? failed|failed to install|failed to download", options: .caseInsensitive)
        for line in text.split(separator: "\n") {
            let s = String(line)
            guard rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil,
                  let t = df.date(from: String(s.prefix(22)) + "00"), t >= since else { continue }
            out.append(RawEvent(kind: .installFailed, subject: "aggiornamento", time: t, path: "/var/log/install.log", detail: String(s.prefix(400))))
        }
        return out
    }

    // MARK: analisi

    static func analyze(days: Int, includeLog: Bool, progress: (String) -> Void) -> DiagReport {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        var report = DiagReport()
        report.days = days
        progress("Lettura dei rapporti di crash…")
        let files = reportFiles()
        report.scanned = files.count
        var events = files.compactMap { parse($0, since: since) }
        events += installFailures(since: since)
        if includeLog {
            progress("Lettura del registro di sistema (spegnimenti e riavvii)… può richiedere un minuto.")
            events += shutdownEvents(days: days)
            report.logChecked = true
        }
        let dismissed = loadDismissed()
        var acc: [String: DiagFinding] = [:]
        for e in events {
            if let reset = dismissed.resetDate, e.time <= reset { continue }
            let key = keyFor(e)
            if let hiddenUntil = dismissed.keys[key], e.time <= hiddenUntil { continue }
            guard var f = acc[key] ?? makeFinding(e, key: key) else { continue }
            f.count += 1
            f.first = min(f.first, e.time)
            if e.time > f.last {
                f.last = e.time
                if !e.path.isEmpty { f.sample = sampleText(e) }
            }
            if !e.path.isEmpty && f.files.count < 50 { f.files.append(e.path) }
            if e.kind == .crash && !e.exception.isEmpty && !f.details.contains("Errore: " + e.exception) && f.details.count < 6 {
                f.details.append("Errore: " + e.exception)
            }
            if [.cpu, .diskWrites, .wakeups, .userFault].contains(e.kind) && !f.details.contains(e.subject) && f.details.count < 12 {
                f.details.append(e.subject)
            }
            acc[key] = f
        }
        // Gravità che dipende da quante volte è successo.
        var list = Array(acc.values)
        for i in list.indices {
            if list[i].key.hasPrefix("crash|") && list[i].count >= 3 { list[i].severity = .grave }
            if list[i].key == "jetsam" && list[i].count >= 3 { list[i].severity = .attenzione }
            if list[i].key == "stall" && list[i].count >= 5 { list[i].severity = .attenzione }
            if list[i].key.hasPrefix("shutdown|") && list[i].severity == .attenzione && list[i].count >= 3 { list[i].severity = .grave }
        }
        report.findings = list.sorted { ($0.severity, -$0.count, $0.title) < ($1.severity, -$1.count, $1.title) }
        return report
    }

    static func keyFor(_ e: RawEvent) -> String {
        switch e.kind {
        case .crash: return "crash|" + e.subject
        case .hang: return "hang|" + e.subject
        case .userFault: return "userfault"
        case .panic: return "panic"
        case .jetsam: return "jetsam"
        case .stall: return "stall"
        case .cpu: return "cpu"
        case .diskWrites: return "diskwrites"
        case .wakeups: return "wakeups"
        case .shutdownCause: return "shutdown|" + e.subject
        case .installFailed: return "install"
        }
    }

    static func sampleText(_ e: RawEvent) -> String {
        var s = "File: " + e.path
        if !e.exception.isEmpty { s += "\nEccezione: " + e.exception }
        if !e.detail.isEmpty { s += "\n\n" + e.detail }
        else if !e.path.isEmpty { s += "\n\n" + firstLines(e.path, 1500) }
        return s
    }

    static func makeFinding(_ e: RawEvent, key: String) -> DiagFinding? {
        let activity = DiagFix(title: "Monitoraggio Attività", action: .app("/System/Applications/Utilities/Activity Monitor.app"))
        let console = DiagFix(title: "Apri Console", action: .app("/System/Applications/Utilities/Console.app"))
        switch e.kind {
        case .crash:
            let isSystem = e.appPath.hasPrefix("/System") || e.appPath.hasPrefix("/usr") || e.bundleId.hasPrefix("com.apple.")
            var cause = "Un errore interno dell'app (un bug), spesso risolto dagli aggiornamenti."
            let ex = e.exception.uppercased()
            if ex.contains("CODE SIGNATURE") || ex.contains("CODESIGNING") { cause = "La firma dell'app non è valida: l'app è danneggiata o è stata modificata. Reinstallala." }
            else if ex.contains("EXC_BAD_ACCESS") { cause = "L'app ha usato la memoria in modo sbagliato: è un bug dell'app o di un suo plug-in. Di solito si risolve aggiornandola." }
            else if ex.contains("SIGABRT") || ex.contains("EXC_CRASH") { cause = "L'app si è fermata da sola dopo un errore interno: aggiornarla o reinstallarla di solito risolve." }
            else if ex.contains("EXC_RESOURCE") { cause = "L'app ha superato i limiti di memoria o processore consentiti da macOS." }
            else if ex.contains("EXC_BREAKPOINT") || ex.contains("EXC_BAD_INSTRUCTION") { cause = "Un controllo interno dell'app è fallito: è un bug, spesso corretto negli aggiornamenti." }
            if isSystem { cause += " È un componente di macOS: se continua, aggiorna macOS." }
            var fixes: [DiagFix] = []
            if isSystem {
                fixes.append(DiagFix(title: "Aggiorna macOS", action: .page(.updates)))
            } else {
                fixes.append(DiagFix(title: "Aggiorna l'app", action: .url("macappstore://showUpdatesPage")))
                fixes.append(DiagFix(title: "Reinstalla", action: .page(.apps)))
            }
            fixes.append(DiagFix(title: "Cerca online", action: .search("\(e.subject) crash \(e.exception.components(separatedBy: " ").first ?? "") macOS")))
            if !e.path.isEmpty { fixes.append(DiagFix(title: "Mostra il rapporto", action: .reveal(e.path))) }
            return DiagFinding(key: key, severity: .attenzione, icon: "xmark.octagon", title: "«\(e.subject)» si è chiusa all'improvviso",
                               meaning: "L'app (o il servizio) si è interrotta da sola con un errore. Se capita una volta può essere un caso; se si ripete va sistemata.",
                               cause: cause, details: e.appPath.isEmpty ? [] : ["Percorso: " + e.appPath], fixes: fixes)
        case .hang:
            return DiagFinding(key: key, severity: .attenzione, icon: "hourglass", title: "«\(e.subject)» si è bloccata",
                               meaning: "L'app ha smesso di rispondere (la rotellina colorata) ed è stata chiusa o si è ripresa dopo un po'.",
                               cause: "L'app era occupata in un'operazione lunga, aspettava la rete o un disco lento, oppure ha un bug.",
                               fixes: [DiagFix(title: "Aggiorna l'app", action: .url("macappstore://showUpdatesPage")), activity,
                                       DiagFix(title: "Cerca online", action: .search("\(e.subject) si blocca Mac"))])
        case .panic:
            return DiagFinding(key: key, severity: .grave, icon: "exclamationmark.octagon.fill", title: "Kernel panic: il Mac si è riavviato da solo",
                               meaning: "macOS ha incontrato un errore che non poteva gestire e si è riavviato per proteggere i dati (lo schermo nero o il messaggio «Il computer è stato riavviato a causa di un problema»).",
                               cause: "Di solito un'estensione o un driver di terze parti (antivirus, VPN, periferiche USB), più raramente un difetto hardware (RAM, disco).",
                               details: e.detail.isEmpty ? [] : ["Messaggio: " + e.detail.prefix(200)],
                               fixes: [DiagFix(title: "Aggiorna macOS", action: .page(.updates)),
                                       DiagFix(title: "Avvia in modalità sicura", action: .safeMode),
                                       DiagFix(title: "Controlla il disco con Utility Disco", action: .app("/System/Applications/Utilities/Disk Utility.app")),
                                       DiagFix(title: "Controlla estensioni", action: .page(.extensions)),
                                       DiagFix(title: "Cerca online", action: .search("kernel panic Mac " + e.detail.prefix(60)))])
        case .jetsam:
            return DiagFinding(key: key, severity: .info, icon: "memorychip", title: "macOS ha chiuso app per mancanza di memoria",
                               meaning: "Quando la memoria RAM finisce, macOS chiude da solo alcune app in sottofondo per non bloccarsi.",
                               cause: "Troppe app o schede del browser aperte insieme, oppure un'app che consuma molta memoria.",
                               fixes: [DiagFix(title: "Vedi processi", action: .page(.processes)), activity])
        case .stall:
            return DiagFinding(key: key, severity: .info, icon: "power", title: "Spegnimento o riavvio rallentato",
                               meaning: "Durante lo spegnimento o il riavvio qualcosa non si è chiuso in tempo: macOS ha aspettato e poi l'ha chiuso a forza.",
                               cause: "Un'app o un servizio in sottofondo che non risponde alla richiesta di chiusura, spesso un programma in avvio automatico.",
                               fixes: [DiagFix(title: "Controlla l'avvio automatico", action: .page(.startup)), activity,
                                       DiagFix(title: "Mostra il rapporto", action: .reveal(e.path))])
        case .cpu:
            return DiagFinding(key: key, severity: .info, icon: "cpu", title: "App che hanno usato molto il processore",
                               meaning: "macOS ha notato programmi che per alcuni minuti hanno tenuto il processore molto occupato.",
                               cause: "Indicizzazione, sincronizzazioni o app che lavorano in sottofondo. Se il Mac scalda o la batteria dura poco, controlla queste app.",
                               fixes: [activity])
        case .diskWrites:
            return DiagFinding(key: key, severity: .innocuo, icon: "internaldrive", title: "App che hanno scritto molti dati sul disco",
                               meaning: "Segnalazioni automatiche di macOS su programmi che hanno scritto molti dati in poco tempo.",
                               cause: "È normale per cache, aggiornamenti e sincronizzazioni: puoi ignorarle.", fixes: [])
        case .wakeups:
            return DiagFinding(key: key, severity: .innocuo, icon: "bolt.horizontal", title: "App che risvegliano spesso il processore",
                               meaning: "Segnalazioni automatiche di macOS sul consumo energetico in sottofondo.",
                               cause: "Normale per molti programmi: puoi ignorarle.", fixes: [])
        case .userFault:
            return DiagFinding(key: key, severity: .innocuo, icon: "info.circle", title: "Anomalie interne segnalate dalle app",
                               meaning: "Rapporti diagnostici che le app inviano ad Apple senza chiudersi (file «ExcUserFault»).",
                               cause: "Non hanno effetti visibili: puoi ignorarli.", fixes: [console])
        case .shutdownCause:
            let code = Int(e.subject) ?? 0
            guard let info = shutdownCodes[code] else {
                return DiagFinding(key: key, severity: .attenzione, icon: "power", title: "Spegnimento anomalo (codice \(code))",
                                   meaning: "Il Mac si è spento o riavviato senza la procedura normale.",
                                   cause: "Codice non documentato da Apple.", fixes: [DiagFix(title: "Cerca online", action: .search("Previous shutdown cause \(code) Mac"))])
            }
            if info.2 == .innocuo { return nil }   // spegnimenti normali: non sono problemi
            return DiagFinding(key: key, severity: info.2, icon: "power", title: "Spegnimento anomalo: \(info.0)",
                               meaning: "Il Mac si è spento o riavviato senza la procedura normale (codice \(code) nel registro di sistema).",
                               cause: info.1,
                               fixes: [DiagFix(title: "Controlla il disco con Utility Disco", action: .app("/System/Applications/Utilities/Disk Utility.app")),
                                       DiagFix(title: "Avvia in modalità sicura", action: .safeMode),
                                       DiagFix(title: "Cerca online", action: .search("Previous shutdown cause \(code) Mac"))])
        case .installFailed:
            return DiagFinding(key: key, severity: .attenzione, icon: "arrow.down.circle", title: "Aggiornamento o installazione non riusciti",
                               meaning: "Il registro delle installazioni contiene un'installazione fallita.",
                               cause: "Connessione interrotta, spazio su disco insufficiente o pacchetto danneggiato.",
                               details: [String(e.detail.prefix(200))],
                               fixes: [DiagFix(title: "Aggiornamenti", action: .page(.updates)), DiagFix(title: "Archiviazione", action: .page(.storage))])
        }
    }

    /// Per la Home: conteggi veloci senza il registro di sistema.
    static func quickCounts(days: Int) -> (serious: Int, watch: Int) {
        let r = analyze(days: days, includeLog: false) { _ in }
        return (r.grave, r.warn)
    }

    // MARK: «Svuota i rapporti di crash…»

    static func clearReports(log: (String) -> Void) async -> Bool {
        let backupDir = DataDir.url.appendingPathComponent("rapporti-crash-backup").path
        try? FileManager.default.createDirectory(atPath: backupDir, withIntermediateDirectories: true)
        let zip = backupDir + "/rapporti-" + Fmt.date(Date(), "yyyy-MM-dd-HHmm") + ".zip"
        log("Copia di sicurezza in \(Files.tilde(zip))…")
        let r = await Shell.runAsync("/usr/bin/ditto", ["-c", "-k", "--keepParent", userDir, zip], timeout: 600)
        guard r.code == 0, Files.exists(zip) else {
            log("Copia di sicurezza non riuscita: nulla è stato toccato. " + r.out)
            return false
        }
        log("Copia di sicurezza creata (\(Fmt.bytes(Files.sizeOf(zip)))).")
        var items: [String] = []
        for p in Files.children(userDir) {
            if Files.isDir(p) { items += Files.children(p) } else { items.append(p) }
        }
        let t = Files.trashAll(items)
        log("Spostati nel Cestino \(t.ok) rapporti (\(Fmt.bytes(t.bytes)))" + (t.failed > 0 ? ", \(t.failed) non spostati." : "."))
        var d = loadDismissed()
        d.resetDate = Date()
        DataDir.writeJSON(dismissFile, d)
        log("I rapporti di sistema in /Library/Logs restano (li gestisce macOS), ma la diagnosi riparte da adesso.")
        return true
    }
}
