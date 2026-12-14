import SwiftUI
import AppKit

// MARK: - Processi

struct ProcInfo: Identifiable {
    var id: Int32 { pid }
    let pid: Int32
    let name: String
    let path: String
    let cpu: Double
    let memory: Int64
    let user: String
    let isApp: Bool
}

enum Processes {
    static let critical: Set<String> = ["kernel_task", "launchd", "WindowServer", "loginwindow", "logd", "syslogd", "configd",
                                        "mds", "mds_stores", "coreaudiod", "opendirectoryd", "securityd", "UserEventAgent", "TurboMac"]

    static func list() -> [ProcInfo] {
        let r = Shell.run("/bin/ps", ["-axo", "pid=,pcpu=,rss=,user=,comm="], timeout: 20)
        let apps = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [ProcInfo] = []
        for line in r.out.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]) else { continue }
            let path = String(parts[4])
            let app = apps[pid]
            out.append(ProcInfo(pid: pid, name: app?.localizedName ?? (path as NSString).lastPathComponent, path: path,
                                cpu: Double(parts[1].replacingOccurrences(of: ",", with: ".")) ?? 0,
                                memory: (Int64(parts[2]) ?? 0) * 1024, user: String(parts[3]),
                                isApp: app?.activationPolicy == .regular))
        }
        return out
    }
}

@MainActor
final class ProcessesModel: ObservableObject {
    static let shared = ProcessesModel()
    @Published var procs: [ProcInfo] = []
    @Published var search = ""
    @Published var sort = 0          // 0 CPU, 1 memoria, 2 nome
    @Published var showSystem = false
    @Published var status = ""
    private var timer: Timer?
    let me = NSUserName()

    func appear() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in Task { @MainActor in ProcessesModel.shared.refresh() } }
    }
    func disappear() { timer?.invalidate(); timer = nil }

    func refresh() {
        Task {
            procs = await Task.detached { Processes.list() }.value
        }
    }

    var visible: [ProcInfo] {
        var l = procs.filter { showSystem || $0.user == me }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { l = l.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.path.localizedCaseInsensitiveContains(q) } }
        switch sort {
        case 1: l.sort { $0.memory > $1.memory }
        case 2: l.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default: l.sort { $0.cpu > $1.cpu }
        }
        return Array(l.prefix(150))
    }

    func close(_ p: ProcInfo) {
        if Processes.critical.contains(p.name) || Processes.critical.contains((p.path as NSString).lastPathComponent) {
            Dialog.info("Processo di sistema", "«\(p.name)» è indispensabile per macOS: chiuderlo bloccherebbe il Mac o ti farebbe uscire dall'account.")
            return
        }
        if p.user != me {
            Dialog.info("Processo di un altro utente", "«\(p.name)» appartiene a «\(p.user)» (di solito macOS stesso): TurboMac non lo chiude.")
            return
        }
        guard Dialog.confirm("Chiudi «\(p.name)»",
                             "Il programma riceverà la richiesta di chiudersi normalmente. Se ha documenti non salvati potrebbe chiederti cosa fare." + (p.isApp ? "" : "\n\nÈ un processo in sottofondo: se serve, macOS potrebbe riavviarlo."),
                             ok: "Chiudi") else { return }
        if let app = NSRunningApplication(processIdentifier: p.pid) { app.terminate() } else { kill(p.pid, SIGTERM) }
        HistoryLog.add("Processi", "Chiesta la chiusura di \(p.name) (PID \(p.pid))")
        status = "Chiusura di «\(p.name)» richiesta…"
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard kill(p.pid, 0) == 0 else {
                status = "«\(p.name)» chiuso."
                refresh()
                return
            }
            if Dialog.confirm("«\(p.name)» non si è chiuso",
                              "Il programma non ha risposto. Vuoi forzarne la chiusura?\n\nAttenzione: i dati non salvati andranno persi.",
                              ok: "Forza la chiusura", destructive: true) {
                if let app = NSRunningApplication(processIdentifier: p.pid) { app.forceTerminate() } else { kill(p.pid, SIGKILL) }
                HistoryLog.add("Processi", "Chiusura forzata di \(p.name) (PID \(p.pid))")
                status = "«\(p.name)» chiuso a forza."
            }
            refresh()
        }
    }
}

struct ProcessesView: View {
    @ObservedObject var m = ProcessesModel.shared
    var body: some View {
        Page(title: "Processi", subtitle: "I programmi in esecuzione con il consumo di processore e memoria, aggiornati ogni 3 secondi.") {
            Card {
                Explain(what: "«Chiudi» chiede al programma di chiudersi normalmente; solo se non risponde ti viene proposta la chiusura forzata.",
                        benefit: "liberi memoria e processore occupati da programmi bloccati o che non usi.")
            }
            HStack(spacing: 10) {
                Picker("Ordina", selection: $m.sort) {
                    Text("CPU").tag(0); Text("Memoria").tag(1); Text("Nome").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
                Spacer()
                Toggle("Anche quelli di sistema", isOn: $m.showSystem).toggleStyle(.checkbox)
            }
            if !m.status.isEmpty { Sub(m.status) }
            Card(padding: 6) {
                HStack {
                    Text("Programma").frame(maxWidth: .infinity, alignment: .leading)
                    Text("CPU").frame(width: 70, alignment: .trailing)
                    Text("Memoria").frame(width: 90, alignment: .trailing)
                    Spacer().frame(width: 80)
                }
                .font(.system(size: 11, weight: .semibold)).foregroundColor(T.faint).padding(.horizontal, 10).padding(.vertical, 4)
                ForEach(m.visible) { p in
                    Rectangle().fill(T.line).frame(height: 1)
                    HStack(spacing: 10) {
                        if let app = NSRunningApplication(processIdentifier: p.pid), let icon = app.icon {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                        } else {
                            Image(systemName: "gearshape").foregroundColor(T.faint).frame(width: 20)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.name).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.text).lineLimit(1)
                            Text("PID \(p.pid)  •  \(p.user)").font(.system(size: 10.5)).foregroundColor(T.faint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Fmt.d1(p.cpu) + "%").font(.system(size: 12.5, weight: .semibold)).foregroundColor(p.cpu > 50 ? T.warn : T.text)
                            .frame(width: 70, alignment: .trailing)
                        Text(Fmt.bytes(p.memory)).font(.system(size: 12.5)).foregroundColor(p.memory > 1_000_000_000 ? T.warn : T.text)
                            .frame(width: 90, alignment: .trailing)
                        Button("Chiudi") { m.close(p) }.secondary(T.danger).frame(width: 80, alignment: .trailing)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                }
            }
        }
        .searchable(text: $m.search, placement: .toolbar, prompt: "Cerca un processo")
        .onAppear { m.appear() }
        .onDisappear { m.disappear() }
    }
}

// MARK: - Archiviazione

struct FolderUsage: Identifiable {
    var id: String { path }
    let name: String
    let path: String
    let icon: String
    var size: Int64?
    var partial = false
}

@MainActor
final class StorageModel: ObservableObject {
    static let shared = StorageModel()
    @Published var folders: [FolderUsage] = []
    @Published var disk: (total: Int64, free: Int64) = (0, 0)
    @Published var loading = false

    func appear() { if folders.isEmpty { reload() } }

    func reload() {
        let h = Files.home
        folders = [("Documenti", h + "/Documents", "doc.text"), ("Download", h + "/Downloads", "arrow.down.circle"),
                   ("Scrivania", h + "/Desktop", "menubar.dock.rectangle"), ("Immagini", h + "/Pictures", "photo"),
                   ("Filmati", h + "/Movies", "film"), ("Musica", h + "/Music", "music.note"),
                   ("Libreria (dati delle app)", h + "/Library", "books.vertical"), ("Applicazioni", "/Applications", "square.grid.2x2")]
            .map { FolderUsage(name: $0.0, path: $0.1, icon: $0.2, size: nil) }
        disk = SystemInfo.systemDisk()
        loading = true
        Task {
            for f in folders {
                let s = await Task.detached { Files.sizeInfo(f.path) }.value
                if let i = folders.firstIndex(where: { $0.path == f.path }) { folders[i].size = s.bytes; folders[i].partial = s.partial }
            }
            loading = false
        }
    }
}

struct StorageView: View {
    @ObservedObject var m = StorageModel.shared
    var body: some View {
        Page(title: "Archiviazione", subtitle: "Quanto spazio occupano le cartelle principali, per capire dove intervenire.") {
            let used = m.disk.total - m.disk.free
            Card {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Disco di sistema").font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                        Sub("\(Fmt.bytes(used)) usati, \(Fmt.bytes(m.disk.free)) liberi di \(Fmt.bytes(m.disk.total))")
                    }
                    Spacer()
                    Button("Apri Gestione spazio di macOS") { openURL("x-apple.systempreferences:com.apple.settings.Storage") }.secondary()
                    Button("Aggiorna") { m.reload() }.secondary().disabled(m.loading)
                }
                Bar(value: m.disk.total > 0 ? 100 * Double(used) / Double(m.disk.total) : 0,
                    color: levelColor(m.disk.total > 0 ? 100 * Double(used) / Double(m.disk.total) : 0, warn: 85, danger: 92), height: 10)
                Sub("Gestione spazio di macOS propone anche di spostare file su iCloud, svuotare il Cestino in automatico e togliere i film già visti.", size: 12)
            }
            Card(padding: 8) {
                ForEach(Array(m.folders.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { Rectangle().fill(T.line).frame(height: 1) }
                    HStack(spacing: 12) {
                        Image(systemName: f.icon).foregroundColor(T.accent).frame(width: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(f.name).font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                                Spacer()
                                if let s = f.size {
                                    if f.partial { Badge(text: "parziale", color: T.warn).help("Una parte è protetta da macOS e non si può misurare.") }
                                    Text((f.partial ? "almeno " : "") + Fmt.bytes(s)).font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                                } else { ProgressView().controlSize(.small) }
                            }
                            Bar(value: used > 0 ? 100 * Double(f.size ?? 0) / Double(used) : 0, color: T.accent, height: 5)
                            Text(Files.tilde(f.path) + (f.size.map { used > 0 ? "  •  \(Fmt.d1(100 * Double($0) / Double(used)))% dello spazio usato" : "" } ?? ""))
                                .font(.system(size: 11)).foregroundColor(T.sub)
                        }
                        Button("Mostra") { revealInFinder(f.path) }.secondary()
                        Button("Analizza") {
                            AppState.shared.go(.folder)
                            FolderModel.shared.analyze(f.path)
                        }.secondary().disabled(Files.isProtected(f.path) && f.path != Files.home + "/Library")
                    }
                    .padding(.horizontal, 8).padding(.vertical, 8)
                }
            }
            if m.folders.contains(where: \.partial) {
                Sub("«Parziale»: alcune parti sono protette da macOS (per esempio la libreria di Foto o i dati di Mail) e non si possono misurare, quindi la dimensione reale è maggiore. Per misurarle concedi a TurboMac «Accesso completo al disco» in Impostazioni di Sistema › Privacy e sicurezza.", size: 12)
            }
        }
        .onAppear { m.appear() }
    }
}

// MARK: - Cronologia e impostazioni

struct HistoryView: View {
    @ObservedObject var h = History.shared
    @ObservedObject var s = AppSettings.shared
    var body: some View {
        Page(title: "Cronologia e impostazioni", subtitle: "Tutto quello che TurboMac ha fatto sul tuo Mac, in ordine di tempo, e le opzioni automatiche.") {
            Card {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("Boost quando la memoria è sotto pressione").font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                            RiskBadge(risk: .sicuro)
                        }
                        Explain(what: "finché TurboMac è aperto, quando macOS segnala la memoria sotto pressione ti propone di eseguire Boost (al massimo una volta ogni 10 minuti). Serve la password, per questo chiede sempre prima.",
                                benefit: "eviti i rallentamenti da memoria piena senza doverci pensare.")
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { s.data.smartBoost }, set: { v in
                        s.data.smartBoost = v
                        HistoryLog.add("Impostazioni", "Boost con memoria sotto pressione: " + (v ? "attivato" : "disattivato"))
                    })).toggleStyle(.switch).labelsHidden()
                }
            }
            Card {
                OptionRow(title: "Icona nella barra dei menu", risk: .sicuro,
                          what: "mostra un fulmine in alto a destra: con un clic vedi CPU, memoria, disco e batteria, avvii Boost o apri la Pulizia.",
                          benefit: "controlli il Mac senza aprire la finestra. Con l'icona attiva TurboMac resta aperto anche quando chiudi la finestra.",
                          isOn: Binding(get: { s.data.menuBar }, set: { v in
                              MenuBarState.shared.set(v)
                              HistoryLog.add("Impostazioni", "Icona nella barra dei menu: " + (v ? "attivata" : "disattivata"))
                          }))
                Divider()
                OptionRow(title: "Effetto vetro (Liquid Glass)", risk: .sicuro,
                          what: "lo sfondo della finestra diventa semitrasparente e lascia intravedere, sfocato, ciò che c'è dietro; i riquadri diventano di vetro.",
                          benefit: "lo stesso aspetto delle app di Apple su macOS recenti. Se preferisci la massima leggibilità spegnilo e torna lo sfondo pieno. Con «Riduci trasparenza» attivo in Accessibilità, macOS lo rende pieno da solo.",
                          isOn: Binding(get: { LookState.shared.glass }, set: { v in
                              LookState.shared.set(v)
                              HistoryLog.add("Impostazioni", "Effetto vetro: " + (v ? "attivato" : "disattivato"))
                          }))
                Divider()
                OptionRow(title: "Promemoria settimanale di pulizia", risk: .sicuro,
                          what: "una volta alla settimana TurboMac controlla quanti file inutili ci sono e, se superano 300 MB, ti manda una notifica. Non cancella mai nulla da solo.",
                          benefit: "il Mac resta in ordine senza doverci pensare. Funziona finché TurboMac è aperto (anche solo nella barra dei menu).",
                          isOn: Binding(get: { s.data.reminder }, set: { v in
                              s.data.reminder = v
                              HistoryLog.add("Impostazioni", "Promemoria settimanale: " + (v ? "attivato" : "disattivato"))
                          }))
                HStack {
                    Text(s.data.lastReminder.map { "Ultimo controllo: " + Fmt.when($0) } ?? "Nessun controllo ancora.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Prova la notifica adesso") { CleanReminder.shared.check(force: true) }.secondary().controlSize(.small)
                }
                Divider()
                OptionRow(title: "Apri TurboMac all'accesso", risk: .sicuro,
                          what: "TurboMac parte da solo quando accedi al Mac, solo come icona nella barra dei menu.",
                          benefit: "il promemoria e l'icona sono sempre disponibili. Si toglie anche da Impostazioni di Sistema › Generali › Elementi login.",
                          isOn: Binding(get: { LoginLaunch.isEnabled }, set: { v in
                              let r = LoginLaunch.set(v)
                              if r.ok { HistoryLog.add("Impostazioni", "Apertura all'accesso: " + (v ? "attivata" : "disattivata")) }
                              else { Dialog.info("Non riuscito", r.message + "\n\nSe TurboMac è nella cartella Download, spostala prima in Applicazioni.") }
                              s.objectWillChange.send()
                          }))
            }
            HStack {
                SectionTitle(text: "Cronologia delle modifiche")
                Spacer()
                Button("Apri cartella dati") { NSWorkspace.shared.open(DataDir.url) }.secondary()
                Button("Svuota cronologia") {
                    if Dialog.confirm("Svuota cronologia", "L'elenco delle operazioni verrà cancellato. Le modifiche fatte restano (e si annullano dalle rispettive pagine).", ok: "Svuota") {
                        h.clear()
                    }
                }.secondary(T.danger).disabled(h.entries.isEmpty)
            }
            Card(padding: 6) {
                if h.entries.isEmpty {
                    Sub("Ancora nessuna modifica: qui comparirà ogni pulizia, ottimizzazione o riparazione eseguita.").padding(10)
                }
                ForEach(Array(h.entries.prefix(300).enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Rectangle().fill(T.line).frame(height: 1) }
                    HStack(alignment: .top, spacing: 12) {
                        Text(Fmt.date(e.time, "dd/MM/yyyy HH:mm")).font(.system(size: 12, design: .monospaced)).foregroundColor(T.sub).frame(width: 130, alignment: .leading)
                        Badge(text: e.category, color: T.accent)
                        Text(e.message).font(.system(size: 12.5)).foregroundColor(T.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                }
            }
        }
    }
}

struct OptionRow: View {
    let title: String
    let risk: Risk
    let what: String
    let benefit: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    RiskBadge(risk: risk)
                }
                Explain(what: what, benefit: benefit)
            }
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden()
        }
    }
}
