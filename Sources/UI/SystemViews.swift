import SwiftUI
import AppKit

// MARK: - Aggiornamenti di macOS (softwareupdate)

struct MacUpdate: Identifiable, Hashable {
    var id: String { label }
    let label: String
    let title: String
    let version: String
    let size: String
    let restart: Bool
    let recommended: Bool
}

enum MacUpdates {
    static func parse(_ out: String) -> [MacUpdate] {
        var list: [MacUpdate] = []
        let lines = out.components(separatedBy: "\n")
        for (i, l) in lines.enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("* Label:") else { continue }
            let label = t.replacingOccurrences(of: "* Label:", with: "").trimmingCharacters(in: .whitespaces)
            let info = i + 1 < lines.count ? lines[i + 1] : ""
            func field(_ name: String) -> String {
                guard let r = info.range(of: name + ": ") else { return "" }
                return String(info[r.upperBound...].prefix { $0 != "," })
            }
            var size = field("Size")
            if size.hasSuffix("KiB"), let kb = Double(size.dropLast(3)) { size = Fmt.bytes(Int64(kb * 1024)) }
            list.append(MacUpdate(label: label, title: field("Title").isEmpty ? label : field("Title"), version: field("Version"), size: size,
                                  restart: field("Action").contains("restart"), recommended: field("Recommended") == "YES"))
        }
        return list
    }

    /// nil = controllo non riuscito (es. niente Internet).
    static func check() async -> [MacUpdate]? {
        let r = await Shell.runAsync("/usr/sbin/softwareupdate", ["-l"], timeout: 240)
        if r.out.contains("No new software available") { return [] }
        let l = parse(r.out)
        return l.isEmpty && r.code != 0 ? nil : l
    }
}

@MainActor
final class UpdatesModel: ObservableObject {
    static let shared = UpdatesModel()
    @Published var specs: HardwareSpecs?
    @Published var showSerial = false
    @Published var mac: [MacUpdate]?
    @Published var macChecking = false
    @Published var macError = false
    @Published var selected = Set<String>()
    @Published var brew: [String]?
    @Published var mas: [String]?
    @Published var appsChecking = false
    let output = OutputModel()

    func appear() {
        if specs == nil { Task { specs = await Task.detached { SystemInfo.loadSpecs() }.value } }
        if mac == nil && !macChecking { checkMac() }
        if brew == nil && mas == nil && !appsChecking { checkApps() }
    }

    func checkMac() {
        macChecking = true
        macError = false
        Task {
            let l = await MacUpdates.check()
            mac = l ?? []
            macError = l == nil
            selected = Set((l ?? []).filter(\.recommended).map(\.label))
            macChecking = false
        }
    }

    func checkApps() {
        appsChecking = true
        Task {
            if let b = Shell.which("brew") {
                let r = await Shell.runAsync(b, ["outdated", "--verbose"], timeout: 300)
                brew = r.out.split(separator: "\n").map(String.init).filter { !$0.isEmpty && !$0.hasPrefix("Warning") }
            }
            if let m = Shell.which("mas") {
                let r = await Shell.runAsync(m, ["outdated"], timeout: 120)
                mas = r.out.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            }
            appsChecking = false
        }
    }

    func installMac() {
        let chosen = (mac ?? []).filter { selected.contains($0.label) }
        guard !chosen.isEmpty else { return }
        let restart = chosen.contains { $0.restart }
        guard Dialog.confirm("Installa aggiornamenti di macOS",
            "Verranno scaricati e installati:\n\n" + chosen.map { "• \($0.title) (\($0.size))" }.joined(separator: "\n")
            + "\n\nServe la password di amministratore." + (restart ? "\n\nAlla fine bisognerà RIAVVIARE il Mac: salva i documenti aperti. TurboMac non riavvia da solo." : "")
            + "\n\nSe macOS non permette l'installazione da qui (succede sui Mac con chip Apple per gli aggiornamenti grandi), usa «Apri Aggiornamento Software».",
            ok: "Installa") else { return }
        output.run("Installazione aggiornamenti di macOS") { log in
            let labels = chosen.map { Shell.quote($0.label) }.joined(separator: " ")
            log("Download e installazione in corso: può richiedere molto tempo…")
            let r = await Shell.admin("/usr/sbin/softwareupdate -i \(labels) --agree-to-license 2>&1")
            for l in r.out.split(separator: "\r").flatMap({ $0.split(separator: "\n") }) { log(String(l)) }
            HistoryLog.add("Aggiornamenti", (r.ok ? "Installati: " : "Installazione non riuscita: ") + chosen.map(\.title).joined(separator: ", "))
            if !r.ok { log("Installazione non riuscita: prova da Impostazioni di Sistema › Generali › Aggiornamento Software.") }
            else if restart { log("Fatto. Riavvia il Mac per completare l'aggiornamento.") }
            await MainActor.run { UpdatesModel.shared.checkMac() }
        }
    }

    func upgradeBrew() {
        guard let b = Shell.which("brew"), let list = brew, !list.isEmpty else { return }
        guard Dialog.confirm("Aggiorna con Homebrew", "Verranno aggiornati \(Fmt.plural(list.count, "pacchetto", "pacchetti")) con «brew upgrade». Le app aperte potrebbero dover essere riavviate.", ok: "Aggiorna") else { return }
        output.run("Aggiornamento con Homebrew") { log in
            let code = await Shell.stream(b, ["upgrade"], log: log)
            HistoryLog.add("Aggiornamenti", "brew upgrade " + (code == 0 ? "completato" : "con errori"))
            await MainActor.run { UpdatesModel.shared.checkApps() }
        }
    }
}

struct UpdatesView: View {
    @ObservedObject var m = UpdatesModel.shared

    var body: some View {
        Page(title: "Aggiornamenti", subtitle: "macOS e app aggiornati correggono problemi di sicurezza, crash e rallentamenti. Su Mac i driver arrivano insieme a macOS.", output: m.output) {
            Card {
                Text("Il tuo Mac").font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                if let s = m.specs {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        GridRow { Sub("Modello"); Text("\(s.modelName) (\(s.modelId))").foregroundColor(T.text) }
                        GridRow { Sub("Chip"); Text(s.chip).foregroundColor(T.text) }
                        GridRow { Sub("Memoria"); Text(s.ramText).foregroundColor(T.text) }
                        GridRow { Sub("macOS"); Text("\(SystemInfo.osName) (build \(SystemInfo.osBuild))").foregroundColor(T.text) }
                        GridRow {
                            Sub("Numero di serie")
                            HStack {
                                Text(m.showSerial ? (s.serial.isEmpty ? "non disponibile" : s.serial) : "••••••••••").foregroundColor(T.text).textSelection(.enabled)
                                Button(m.showSerial ? "Nascondi" : "Mostra") { m.showSerial.toggle() }.secondary()
                            }
                        }
                    }
                    .font(.system(size: 13))
                } else {
                    ProgressView().controlSize(.small)
                }
            }

            SectionTitle(text: "Aggiornamenti di macOS")
            Card {
                if m.macChecking {
                    HStack { ProgressView().controlSize(.small); Sub("Ricerca degli aggiornamenti presso Apple… (serve Internet, può richiedere un minuto)") }
                } else if m.macError {
                    Sub("Controllo non riuscito: verifica la connessione a Internet.", color: T.warn)
                } else if let l = m.mac, l.isEmpty {
                    HStack { Image(systemName: "checkmark.seal.fill").foregroundColor(T.ok); Text("macOS è aggiornato.").foregroundColor(T.text) }
                } else if let l = m.mac {
                    ForEach(l) { u in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(get: { m.selected.contains(u.label) },
                                                     set: { v in if v { m.selected.insert(u.label) } else { m.selected.remove(u.label) } }))
                                .toggleStyle(.checkbox).labelsHidden()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(u.title).font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                                Text([u.version.isEmpty ? nil : "Versione \(u.version)", u.size.isEmpty ? nil : u.size,
                                      u.restart ? "richiede il riavvio" : nil].compactMap { $0 }.joined(separator: "  •  "))
                                    .font(.system(size: 11.5)).foregroundColor(u.restart ? T.warn : T.sub)
                            }
                            Spacer()
                            if u.recommended { Badge(text: "Consigliato", color: T.accent) }
                        }
                    }
                    HStack {
                        Button("Installa selezionati") { m.installMac() }.primary().disabled(m.selected.isEmpty || m.output.running)
                        Sub("Richiede la password di amministratore; avvisa prima del riavvio.", size: 12)
                    }
                }
                HStack {
                    Button("Controlla di nuovo") { m.checkMac() }.secondary().disabled(m.macChecking)
                    Button("Apri Aggiornamento Software") { openURL("x-apple.systempreferences:com.apple.Software-Update-Settings.extension") }.secondary()
                }
            }

            SectionTitle(text: "Aggiornamenti delle app")
            Card {
                if m.appsChecking { HStack { ProgressView().controlSize(.small); Sub("Controllo in corso…") } }
                if let b = m.brew {
                    Text("Homebrew").font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                    if b.isEmpty { Sub("Tutti i pacchetti di Homebrew sono aggiornati.", color: T.ok) }
                    else {
                        Text(b.prefix(30).map { "• " + $0 }.joined(separator: "\n")).font(T.mono).foregroundColor(T.sub)
                        Button("Aggiorna tutto con Homebrew") { m.upgradeBrew() }.primary().disabled(m.output.running)
                    }
                }
                if let a = m.mas {
                    Text("App Store (mas)").font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                    Sub(a.isEmpty ? "Tutte le app dell'App Store sono aggiornate." : a.map { "• " + $0 }.joined(separator: "\n"))
                }
                if m.brew == nil && m.mas == nil && !m.appsChecking {
                    Sub("Homebrew e «mas» non sono installati: gli aggiornamenti delle app si controllano dall'App Store e dentro ciascuna app (menu dell'app › Verifica aggiornamenti).")
                }
                Button("Apri App Store › Aggiornamenti") { openURL("macappstore://showUpdatesPage") }.secondary()
            }

            SectionTitle(text: "Firmware e driver")
            Card {
                Explain(what: "sui Mac il firmware (il software interno del chip e delle periferiche) e i driver arrivano insieme agli aggiornamenti di macOS: non vanno scaricati a parte.",
                        benefit: "tenendo aggiornato macOS sono aggiornati anche firmware e driver. Per stampanti, webcam e mouse di altre marche usa l'app del produttore (es. Logi Options+).",
                        whatLabel: "Come funziona: ", benefitLabel: "Quindi: ")
            }
        }
        .onAppear { m.appear() }
    }
}

// MARK: - Pagine di azioni (Protezione, Rete, Strumenti)

enum ActionsKind { case repair, network, tools }

struct ActionItem: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let what: String
    let benefit: String
    var button = "Esegui"
    var risk: Risk = .sicuro
    var confirm: String? = nil
    var quick = false          // apre qualcosa: niente pannello di output
    let run: (_ log: @escaping (String) -> Void) async throws -> Void
}

struct StatusRow: Identifiable {
    let id = UUID()
    let title: String
    let value: String
    let ok: Bool?
    let detail: String
}

enum ActionCatalog {
    static func adminStep(_ cmd: String, _ log: (String) -> Void) async throws {
        let r = await Shell.admin(cmd)
        if !r.out.isEmpty { r.out.split(separator: "\n").forEach { log(String($0)) } }
        if !r.ok { throw NSError(domain: "TurboMac", code: 1, userInfo: [NSLocalizedDescriptionKey: r.out.isEmpty ? "comando non riuscito" : r.out]) }
    }

    static func activeService() -> (device: String, service: String)? {
        let dev = Shell.sh("route -n get default 2>/dev/null | awk '/interface:/{print $2}'").out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dev.isEmpty else { return nil }
        let order = Shell.run("/usr/sbin/networksetup", ["-listnetworkserviceorder"]).out.components(separatedBy: "\n")
        for (i, l) in order.enumerated() where l.contains("Device: \(dev))") && i > 0 {
            let name = order[i - 1].replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
            return (dev, name.trimmingCharacters(in: .whitespaces))
        }
        return (dev, "")
    }

    static func setDNS(_ servers: [String], label: String, _ log: @escaping (String) -> Void) async throws {
        guard let a = activeService(), !a.service.isEmpty else { throw NSError(domain: "TurboMac", code: 2, userInfo: [NSLocalizedDescriptionKey: "Nessuna connessione attiva trovata."]) }
        let before = Shell.run("/usr/sbin/networksetup", ["-getdnsservers", a.service]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        log("Connessione attiva: \(a.service) (\(a.device)). DNS attuali: \(before.replacingOccurrences(of: "\n", with: ", "))")
        try await adminStep("/usr/sbin/networksetup -setdnsservers \(Shell.quote(a.service)) \(servers.isEmpty ? "empty" : servers.joined(separator: " ")); dscacheutil -flushcache; killall -HUP mDNSResponder", log)
        let after = Shell.run("/usr/sbin/networksetup", ["-getdnsservers", a.service]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        log("DNS ora: " + after.replacingOccurrences(of: "\n", with: ", "))
        HistoryLog.add("Rete", "DNS impostati su \(label) per \(a.service)")
    }

    static func repair() -> [ActionItem] {
        [
            ActionItem(icon: "clock.arrow.circlepath", title: "Esegui un backup Time Machine adesso",
                       what: "Avvia subito un backup sul disco di Time Machine («tmutil startbackup»), senza aspettare quello automatico.",
                       benefit: "Utile prima di aggiornare macOS, installare programmi importanti o usare le azioni avanzate.",
                       button: "Avvia backup",
                       confirm: "Il backup partirà in sottofondo sul disco di Time Machine (deve essere collegato). Puoi continuare a usare il Mac.") { log in
                let s = TimeMachine.status()
                guard s.configured else {
                    log("Time Machine non è configurato: apri le impostazioni di Time Machine e scegli un disco esterno per i backup.")
                    return
                }
                let r = await Shell.runAsync("/usr/bin/tmutil", ["startbackup", "--auto"], timeout: 60)
                if r.code == 0 {
                    log("Backup avviato su: " + s.destinations.joined(separator: ", ") + ". Prosegue in sottofondo; l'avanzamento si vede nella barra dei menu di Time Machine.")
                    HistoryLog.add("Protezione e riparazione", "Avviato un backup Time Machine")
                } else {
                    log("Il backup non è partito: " + r.out.trimmingCharacters(in: .whitespacesAndNewlines) + " (il disco di Time Machine è collegato?)")
                }
            },
            ActionItem(icon: "externaldrive.badge.timemachine", title: "Impostazioni di Time Machine", what: "Apre le impostazioni di Time Machine per scegliere il disco dei backup.",
                       benefit: "Basta un disco esterno USB: Time Machine fa da solo un backup ogni ora.", button: "Apri", quick: true) { _ in
                openURL("x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")
            },
            ActionItem(icon: "internaldrive", title: "Verifica il disco di avvio",
                       what: "Controlla la struttura del disco di avvio con «diskutil verifyVolume», senza modificare nulla.",
                       benefit: "Scopre in anticipo errori del disco che causano blocchi, file corrotti e rallentamenti. Richiede qualche minuto.",
                       button: "Verifica") { log in
                let code = await Shell.stream("/usr/sbin/diskutil", ["verifyVolume", "/"], log: log)
                log(code == 0 ? "Il disco risulta in buono stato." : "Sono stati trovati problemi: apri Utility Disco e usa «S.O.S.».")
                HistoryLog.add("Protezione e riparazione", "Verifica del disco: " + (code == 0 ? "nessun problema" : "problemi trovati"))
            },
            ActionItem(icon: "arrow.clockwise", title: "Riavvia il Dock e il Finder",
                       what: "Chiude e riapre il Dock e il Finder.",
                       benefit: "Sblocca Dock, Scrivania o finestre del Finder che non rispondono, senza riavviare il Mac.",
                       button: "Riavvia") { log in
                Shell.run("/usr/bin/killall", ["Dock"]); Shell.run("/usr/bin/killall", ["Finder"])
                log("Dock e Finder riavviati.")
                HistoryLog.add("Protezione e riparazione", "Riavviati Dock e Finder")
            },
            ActionItem(icon: "magnifyingglass", title: "Ricostruisci l'indice di Spotlight",
                       what: "Cancella e ricrea l'indice di ricerca di Spotlight per il disco di avvio («mdutil -E /»).",
                       benefit: "Risolve ricerche che non trovano file esistenti o risultati sbagliati. Nelle ore successive il Mac lavorerà di più per ricostruire l'indice.",
                       button: "Ricostruisci", risk: .moderato,
                       confirm: "Spotlight ricostruirà l'indice da zero: per qualche ora la ricerca sarà incompleta e il Mac un po' più occupato. Serve la password di amministratore.") { log in
                try await adminStep("/usr/bin/mdutil -E /", log)
                log("Ricostruzione avviata: prosegue in sottofondo.")
                HistoryLog.add("Protezione e riparazione", "Avviata la ricostruzione dell'indice di Spotlight")
            },
            ActionItem(icon: "network", title: "Svuota la cache DNS",
                       what: "Cancella l'elenco degli indirizzi dei siti memorizzato dal Mac.",
                       benefit: "Risolve siti che non si aprono o che portano a un indirizzo vecchio.",
                       button: "Svuota", confirm: "Serve la password di amministratore.") { log in
                try await adminStep("dscacheutil -flushcache; killall -HUP mDNSResponder", log)
                log("Cache DNS svuotata.")
                HistoryLog.add("Protezione e riparazione", "Cache DNS svuotata")
            },
            ActionItem(icon: "lock.shield", title: "Impostazioni di sicurezza", what: "Apre Privacy e sicurezza nelle Impostazioni di Sistema (FileVault, firewall, app consentite).",
                       benefit: "Da lì attivi FileVault e il firewall se sono spenti.", button: "Apri", quick: true) { _ in
                openURL("x-apple.systempreferences:com.apple.preference.security")
            },
            ActionItem(icon: "stethoscope", title: "Utility Disco (S.O.S.)", what: "Apre Utility Disco per riparare il disco con «S.O.S.».",
                       benefit: "Ripara gli errori trovati dalla verifica.", button: "Apri", quick: true) { _ in
                openApp("/System/Applications/Utilities/Disk Utility.app")
            },
        ]
    }

    static func network() -> [ActionItem] {
        [
            ActionItem(icon: "dot.radiowaves.left.and.right", title: "Test della connessione",
                       what: "Invia 4 pacchetti di prova (ping) ai server di Cloudflare e prova a risolvere il nome di un sito (DNS).",
                       benefit: "Capisci subito se il problema è la connessione (tempi alti o pacchetti persi), i DNS o il sito.",
                       button: "Avvia test") { log in
                log("Ping verso 1.1.1.1…")
                let c = await Shell.stream("/sbin/ping", ["-c", "4", "1.1.1.1"], log: log)
                log(c == 0 ? "✓ Internet raggiungibile." : "✗ Nessuna risposta: la connessione a Internet non funziona.")
                log("Risoluzione DNS di apple.com…")
                let d = await Shell.runAsync("/usr/bin/dscacheutil", ["-q", "host", "-a", "name", "apple.com"], timeout: 20)
                log(d.out.contains("ip_address") ? "✓ I DNS funzionano." : "✗ I DNS non rispondono: prova «Usa i DNS Cloudflare».")
            },
            ActionItem(icon: "number", title: "Mostra l'indirizzo IP",
                       what: "Mostra l'indirizzo del Mac nella rete di casa e quello pubblico con cui esci su Internet (letto da Cloudflare).",
                       benefit: "Utile per configurare stampanti, router o assistenza remota.", button: "Mostra") { log in
                if let a = activeService() {
                    let ip = Shell.run("/usr/sbin/ipconfig", ["getifaddr", a.device]).out.trimmingCharacters(in: .whitespacesAndNewlines)
                    let gw = Shell.sh("route -n get default 2>/dev/null | awk '/gateway:/{print $2}'").out.trimmingCharacters(in: .whitespacesAndNewlines)
                    log("Connessione: \(a.service) (\(a.device))")
                    log("IP locale: \(ip.isEmpty ? "non assegnato" : ip)")
                    log("Router: \(gw)")
                } else { log("Nessuna connessione attiva.") }
                let r = await Shell.runAsync("/usr/bin/curl", ["-s", "--max-time", "8", "https://1.1.1.1/cdn-cgi/trace"], timeout: 15)
                let pub = r.out.split(separator: "\n").first { $0.hasPrefix("ip=") }.map { String($0.dropFirst(3)) }
                log("IP pubblico: \(pub ?? "non disponibile (Internet non raggiungibile)")")
            },
            ActionItem(icon: "arrow.triangle.2.circlepath", title: "Rinnova l'indirizzo (DHCP)",
                       what: "Chiede al router un nuovo indirizzo per la connessione attiva.",
                       benefit: "Risolve «connesso ma senza Internet» dopo un cambio di rete o un riavvio del router.",
                       button: "Rinnova", confirm: "La connessione si interromperà per qualche secondo. Serve la password di amministratore.") { log in
                guard let a = activeService() else { log("Nessuna connessione attiva."); return }
                try await adminStep("/usr/sbin/ipconfig set \(a.device) DHCP", log)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                log("Nuovo IP: " + Shell.run("/usr/sbin/ipconfig", ["getifaddr", a.device]).out)
                HistoryLog.add("Rete", "Rinnovato l'indirizzo DHCP di \(a.device)")
            },
            ActionItem(icon: "trash", title: "Svuota la cache DNS",
                       what: "Cancella l'elenco degli indirizzi dei siti memorizzato dal Mac.",
                       benefit: "Risolve siti che non si aprono o che portano a un indirizzo vecchio dopo un cambio di server.",
                       button: "Svuota", confirm: "Serve la password di amministratore.") { log in
                try await adminStep("dscacheutil -flushcache; killall -HUP mDNSResponder", log)
                log("Cache DNS svuotata.")
                HistoryLog.add("Rete", "Cache DNS svuotata")
            },
            ActionItem(icon: "bolt.horizontal", title: "Usa i DNS Cloudflare (1.1.1.1)",
                       what: "Imposta sulla connessione attiva i server DNS di Cloudflare al posto di quelli del provider.",
                       benefit: "Spesso i siti iniziano a caricarsi più in fretta e la risoluzione dei nomi è più affidabile e riservata.",
                       button: "Imposta", risk: .moderato, confirm: "I DNS della connessione attiva diventeranno 1.1.1.1 e 1.0.0.1. Si torna indietro con «Ripristina i DNS automatici». Serve la password di amministratore.") { log in
                try await setDNS(["1.1.1.1", "1.0.0.1"], label: "Cloudflare", log)
            },
            ActionItem(icon: "g.circle", title: "Usa i DNS Google (8.8.8.8)",
                       what: "Imposta sulla connessione attiva i server DNS di Google.",
                       benefit: "Alternativa affidabile se quelli del provider sono lenti.",
                       button: "Imposta", risk: .moderato, confirm: "I DNS della connessione attiva diventeranno 8.8.8.8 e 8.8.4.4. Si torna indietro con «Ripristina i DNS automatici». Serve la password di amministratore.") { log in
                try await setDNS(["8.8.8.8", "8.8.4.4"], label: "Google", log)
            },
            ActionItem(icon: "arrow.uturn.backward", title: "Ripristina i DNS automatici",
                       what: "Rimette i DNS forniti automaticamente dal router o dal provider.",
                       benefit: "Annulla le due voci precedenti.", button: "Ripristina",
                       confirm: "I DNS torneranno automatici. Serve la password di amministratore.") { log in
                try await setDNS([], label: "automatici", log)
            },
        ]
    }

    static func tools() -> [ActionItem] {
        let u = "/System/Applications/Utilities/"
        return [
            ActionItem(icon: "waveform.path.ecg", title: "Monitoraggio Attività", what: "Mostra in dettaglio processore, memoria, energia, disco e rete.", benefit: "Per capire chi rallenta il Mac.", button: "Apri", quick: true) { _ in openApp(u + "Activity Monitor.app") },
            ActionItem(icon: "internaldrive", title: "Utility Disco", what: "Gestione e riparazione dei dischi (S.O.S., inizializza, partizioni).", benefit: "Per riparare un disco o preparare una chiavetta.", button: "Apri", quick: true) { _ in openApp(u + "Disk Utility.app") },
            ActionItem(icon: "doc.text.magnifyingglass", title: "Console", what: "Mostra i messaggi di sistema e i rapporti di crash originali.", benefit: "Per indagini approfondite sui problemi.", button: "Apri", quick: true) { _ in openApp(u + "Console.app") },
            ActionItem(icon: "info.circle", title: "Informazioni di sistema", what: "Elenco completo di hardware, software e periferiche collegate.", benefit: "Per sapere esattamente cosa c'è nel Mac.", button: "Apri", quick: true) { _ in openApp(u + "System Information.app") },
            ActionItem(icon: "terminal", title: "Terminale", what: "La riga di comando di macOS.", benefit: "Per utenti esperti.", button: "Apri", quick: true) { _ in openApp(u + "Terminal.app") },
            ActionItem(icon: "externaldrive", title: "Impostazioni › Generali › Spazio", what: "La gestione dello spazio di macOS con i suoi consigli.", benefit: "Ottimizza iCloud, svuota il Cestino in automatico, rimuove i film già visti.", button: "Apri", quick: true) { _ in openURL("x-apple.systempreferences:com.apple.settings.Storage") },
            ActionItem(icon: "person.badge.key", title: "Accesso Portachiavi", what: "Password e certificati salvati sul Mac.", benefit: "Per ritrovare una password del Wi-Fi o di un sito.", button: "Apri", quick: true) { _ in
                openApp(Files.exists("/System/Applications/Passwords.app") ? "/System/Applications/Passwords.app" : u + "Keychain Access.app")
            },
        ]
    }

    static func securityStatus() -> [StatusRow] {
        var rows: [StatusRow] = []
        let gk = Shell.run("/usr/sbin/spctl", ["--status"]).out
        rows.append(StatusRow(title: "Gatekeeper", value: gk.contains("enabled") ? "Attivo" : "Disattivato", ok: gk.contains("enabled"),
                              detail: "Blocca le app non firmate o scaricate da fonti sconosciute."))
        let xp = "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist"
        let xv = (NSDictionary(contentsOfFile: xp)?["CFBundleShortVersionString"] as? String)
        rows.append(StatusRow(title: "XProtect (antivirus di macOS)", value: xv.map { "Attivo, versione \($0)" } ?? "Non leggibile", ok: xv != nil,
                              detail: "Riconosce i malware noti; si aggiorna da solo in sottofondo."))
        let fv = Shell.run("/usr/bin/fdesetup", ["status"]).out
        rows.append(StatusRow(title: "FileVault (cifratura del disco)", value: fv.contains("On") ? "Attivo" : (fv.contains("Off") ? "Disattivato" : "Non leggibile"),
                              ok: fv.contains("On") ? true : (fv.contains("Off") ? false : nil),
                              detail: "Se perdi o ti rubano il Mac, nessuno può leggere i tuoi file senza password."))
        let fw = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).out
        let fwOn = fw.contains("enabled") || fw.contains("abilitato") || fw.contains("State = 1") || fw.contains("State = 2")
        rows.append(StatusRow(title: "Firewall", value: fwOn ? "Attivo" : "Disattivato", ok: fwOn,
                              detail: "Blocca le connessioni in entrata non autorizzate; consigliato sulle reti pubbliche."))
        let sip = Shell.run("/usr/bin/csrutil", ["status"]).out
        rows.append(StatusRow(title: "Protezione dell'integrità del sistema (SIP)", value: sip.contains("enabled") ? "Attiva" : "Disattivata", ok: sip.contains("enabled"),
                              detail: "Impedisce a qualunque programma di modificare i file di macOS. Solo lettura: si cambia solo dalla modalità di recupero."))
        let tm = TimeMachine.status()
        let tmValue: String
        if !tm.configured { tmValue = "Non configurato" }
        else if let l = tm.latest { tmValue = "Ultimo backup " + Fmt.date(l, "dd/MM/yyyy HH:mm") + (tm.running ? " (in corso)" : "") }
        else { tmValue = tm.running ? "Backup in corso" : "Configurato" }
        rows.append(StatusRow(title: "Time Machine (backup)", value: tmValue,
                              ok: tm.configured ? ((tm.daysSinceLatest ?? 0) <= 7) : false,
                              detail: tm.configured ? "Disco: " + tm.destinations.joined(separator: ", ") + ". Il backup è la tua rete di sicurezza contro guasti, furti ed errori."
                                                    : "Senza backup un guasto del disco o un furto fanno perdere documenti e foto. Basta un disco esterno USB."))
        return rows
    }
}

@MainActor
final class ActionsModel: ObservableObject {
    @Published var status: [StatusRow] = []
    @Published var loadingStatus = false
    let output = OutputModel()
    static let repair = ActionsModel()
    static let network = ActionsModel()
    static let tools = ActionsModel()

    func loadStatus() {
        loadingStatus = true
        Task {
            status = await Task.detached { ActionCatalog.securityStatus() }.value
            loadingStatus = false
        }
    }

    func run(_ a: ActionItem, page: String) {
        if let c = a.confirm, !Dialog.confirm(a.title, c, ok: a.button) { return }
        if a.quick {
            Task { try? await a.run { _ in } }
            return
        }
        output.run(a.title) { log in try await a.run(log) }
    }
}

struct ActionsPage: View {
    let kind: ActionsKind

    var model: ActionsModel {
        switch kind {
        case .repair: return .repair
        case .network: return .network
        case .tools: return .tools
        }
    }

    var body: some View { ActionsContent(kind: kind, m: model) }
}

struct ActionsContent: View {
    let kind: ActionsKind
    @ObservedObject var m: ActionsModel

    var info: (String, String, [ActionItem]) {
        switch kind {
        case .repair: return ("Protezione e riparazione", "Controlla le protezioni di macOS e ripara quando qualcosa non funziona. Ogni azione usa gli strumenti ufficiali di Apple.", ActionCatalog.repair())
        case .network: return ("Rete", "Diagnostica e ripara la connessione a Internet. Le azioni sono ordinate dalla più leggera alla più drastica.", ActionCatalog.network())
        case .tools: return ("Strumenti", "Scorciatoie agli strumenti di macOS più utili per manutenzione e diagnostica.", ActionCatalog.tools())
        }
    }

    var body: some View {
        let (title, subtitle, items) = info
        Page(title: title, subtitle: subtitle, output: m.output) {
            if kind == .repair {
                SectionTitle(text: "Protezioni di macOS")
                Card(padding: 6) {
                    if m.loadingStatus && m.status.isEmpty { HStack { ProgressView().controlSize(.small); Sub("Lettura…") }.padding(10) }
                    ForEach(Array(m.status.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Rectangle().fill(T.line).frame(height: 1) }
                        HStack(spacing: 12) {
                            Image(systemName: s.ok == true ? "checkmark.shield.fill" : (s.ok == false ? "exclamationmark.shield.fill" : "questionmark.circle"))
                                .font(.system(size: 18)).foregroundColor(s.ok == true ? T.ok : (s.ok == false ? T.warn : T.sub)).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.title).font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                                Sub(s.detail, size: 12)
                            }
                            Spacer()
                            Text(s.value).font(.system(size: 12.5, weight: .semibold)).foregroundColor(s.ok == true ? T.ok : (s.ok == false ? T.warn : T.sub))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                    }
                }
                SectionTitle(text: "Azioni")
            }
            ForEach(items) { a in
                Card {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: a.icon).font(.system(size: 18)).foregroundColor(T.accent).frame(width: 26)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(a.title).font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                                if !a.quick { RiskBadge(risk: a.risk) }
                            }
                            Explain(what: a.what, benefit: a.benefit)
                        }
                        Spacer()
                        if a.quick {
                            Button(a.button) { m.run(a, page: title) }.secondary()
                        } else {
                            Button(a.button) { m.run(a, page: title) }.primary().disabled(m.output.running)
                        }
                    }
                }
            }
        }
        .onAppear { if kind == .repair { m.loadStatus() } }
    }
}
