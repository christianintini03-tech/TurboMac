import SwiftUI

struct HealthItem: Identifiable {
    let id = UUID()
    var ok: Bool = true
    var color: Color = T.ok
    var title: String
    var detail: String
    var button: String? = nil
    var target: PageID? = nil
}

@MainActor
final class HomeModel: ObservableObject {
    static let shared = HomeModel()

    @Published var mem = MemInfo()
    @Published var cpu: Double = 0
    @Published var gpu: Double?
    @Published var gpuChecked = false
    @Published var disk: (total: Int64, free: Int64) = (0, 0)
    @Published var specs: HardwareSpecs?
    @Published var disks: [PhysicalDisk] = []
    @Published var disksLoaded = false
    @Published var junk: Int64?
    @Published var health: [HealthItem] = []
    @Published var score: Int?
    @Published var status = "Analisi in corso…"
    @Published var analyzing = false
    @Published var boosting = false
    @Published var boostResult = ""
    @Published var updatesNote: HealthItem?
    @Published var battery: BatteryInfo?
    @Published var thermal = ThermalReading()

    private let cpuSampler = CPUSampler()
    private var timer: Timer?
    private var lastAnalysis = Date.distantPast

    init() { _ = cpuSampler.sample() }

    func appear() {
        refreshLive()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshLive() }
        }
        if specs == nil { Task { await loadSpecs() } }
        if Date().timeIntervalSince(lastAnalysis) > 60 { Task { await analyze() } }
    }

    func disappear() {
        timer?.invalidate()
        timer = nil
    }

    func refreshLive() {
        mem = SystemInfo.memory()
        cpu = cpuSampler.sample()
        gpu = SystemInfo.gpuUtilization()
        gpuChecked = true
        thermal = Thermal.read()
        disk = SystemInfo.systemDisk()
    }

    func loadSpecs() async {
        async let s = Task.detached { SystemInfo.loadSpecs() }.value
        async let d = Task.detached { Disks.load() }.value
        specs = await s
        disks = await d
        disksLoaded = true
    }

    var systemPhysicalDisk: PhysicalDisk? { disks.first { $0.isSystem } }

    func analyze() async {
        guard !analyzing else { return }
        analyzing = true
        lastAnalysis = Date()
        status = "Analisi in corso…"
        let r = await Task.detached { () -> (Int64, Int, Int, Int, Int) in
            let junk = Cleaner.estimateJunk()
            let startup = StartupScanner.enabledCount()
            let todo = TweakCatalog.todoCount()
            let crashes = Diagnostics.quickCounts(days: 7)
            return (junk, startup, todo, crashes.serious, crashes.watch)
        }.value
        junk = r.0
        buildHealth(junk: r.0, startup: r.1, todo: r.2, serious: r.3, watch: r.4)
        // Batteria e Time Machine.
        let extra = await Task.detached { (BatteryMonitor.load(), TimeMachine.status()) }.value
        battery = extra.0.present ? extra.0 : nil
        var penalty = 0
        if let b = battery {
            if b.needsService {
                penalty += 8
                health.append(HealthItem(ok: false, color: T.danger, title: "Batteria da far controllare",
                                         detail: "Capacità massima \(b.maxCapacity.map { "\($0)%" } ?? "—"), condizione «\(b.conditionText)»: l'autonomia è ridotta.",
                                         button: "Batteria", target: .battery))
            } else {
                health.append(HealthItem(title: "Batteria in buono stato",
                                         detail: "Capacità massima \(b.maxCapacity.map { "\($0)%" } ?? "—"), \(Fmt.num(b.cycles)) cicli di ricarica su 1.000 previsti.",
                                         button: "Batteria", target: .battery))
            }
        }
        let th = Thermal.read()
        if th.state == .serious || th.state == .critical || (th.chipMax ?? 0) >= 95 {
            penalty += 10
            health.append(HealthItem(ok: false, color: T.danger, title: "Il Mac è molto caldo",
                                     detail: "Chip a \(Thermal.format(th.chipMax)), stato termico «\(th.stateText)». macOS rallenta per raffreddarsi: chiudi le app pesanti e non coprire le prese d'aria.",
                                     button: "Processi", target: .processes))
        } else if th.available {
            health.append(HealthItem(title: "Temperature nella norma",
                                     detail: "Chip \(Thermal.format(th.chip))" + (th.ssd != nil ? ", SSD \(Thermal.format(th.ssd))" : "") + (th.battery != nil ? ", batteria \(Thermal.format(th.battery))" : "") + "."))
        }
        let tm = extra.1
        if !tm.configured {
            penalty += 8
            health.append(HealthItem(ok: false, color: T.warn, title: "Nessun backup con Time Machine",
                                     detail: "Se il disco si guasta o il Mac viene perso, documenti e foto non si possono recuperare. Collega un disco esterno e attiva Time Machine.",
                                     button: "Backup", target: .repair))
        } else if let d = tm.daysSinceLatest, d > 7 {
            penalty += d > 30 ? 8 : 4
            health.append(HealthItem(ok: false, color: d > 30 ? T.danger : T.warn, title: "Ultimo backup \(Fmt.plural(d, "giorno", "giorni")) fa",
                                     detail: "Collega il disco di Time Machine per aggiornare il backup.", button: "Backup", target: .repair))
        } else {
            health.append(HealthItem(title: "Backup Time Machine recente",
                                     detail: tm.latest.map { "Ultimo backup: " + Fmt.when($0) + "." } ?? "Time Machine è configurato.", button: "Vedi", target: .repair))
        }
        if let sc = score { score = max(30, sc - penalty) }
        if let sc = score { status = sc >= 85 ? "Il Mac è in ottima forma" : (sc >= 65 ? "Qualcosa si può migliorare" : "Il Mac ha bisogno di attenzione") }
        health.sort { ($0.ok ? 1 : 0) < ($1.ok ? 1 : 0) }
        analyzing = false
        // Gli aggiornamenti di macOS richiedono Internet e qualche secondo: arrivano dopo.
        if updatesNote == nil {
            let list = await MacUpdates.check()
            if let list = list {
                updatesNote = list.isEmpty
                    ? HealthItem(title: "macOS aggiornato", detail: "Nessun aggiornamento di sistema in attesa.", button: "Vedi", target: .updates)
                    : HealthItem(ok: false, color: T.accent, title: Fmt.plural(list.count, "aggiornamento di macOS disponibile", "aggiornamenti di macOS disponibili"),
                                 detail: list.map(\.title).prefix(2).joined(separator: ", ") + ". Gli aggiornamenti correggono problemi di sicurezza e stabilità.",
                                 button: "Aggiorna", target: .updates)
            } else {
                updatesNote = HealthItem(ok: false, color: T.sub, title: "Aggiornamenti di macOS non verificati",
                                         detail: "Il controllo non è riuscito (serve la connessione a Internet).", button: "Riprova", target: .updates)
            }
            if !health.contains(where: { $0.target == .updates }), let u = updatesNote {
                health.append(u)
                if !u.ok, let s = score { score = max(30, s - 4) }
            }
        }
    }

    private func buildHealth(junk: Int64, startup: Int, todo: Int, serious: Int, watch: Int) {
        var list: [HealthItem] = []
        var s = 100

        if junk > 300_000_000 {
            s -= junk > 2_000_000_000 ? 12 : 6
            list.append(HealthItem(ok: false, color: T.warn, title: "\(Fmt.bytes(junk)) di file inutili da eliminare",
                                   detail: "Cache, log e download interrotti che occupano spazio senza servire a nulla.",
                                   button: "Pulisci", target: .clean))
        } else {
            list.append(HealthItem(title: "Disco pulito", detail: "Pochi file inutili: nessuna pulizia necessaria."))
        }

        if startup > 6 {
            s -= startup > 12 ? 12 : 6
            list.append(HealthItem(ok: false, color: T.warn, title: "\(startup) programmi partono insieme al Mac",
                                   detail: "Ogni programma in avvio automatico allunga l'accensione e occupa memoria anche se non lo usi.",
                                   button: "Gestisci", target: .startup))
        } else {
            list.append(HealthItem(title: "Avvio leggero",
                                   detail: "\(Fmt.plural(startup, "programma", "programmi")) in avvio automatico: un numero che non rallenta l'accensione.",
                                   button: "Vedi", target: .startup))
        }

        let d = SystemInfo.systemDisk()
        if d.total > 0 {
            let freePct = 100 * Double(d.free) / Double(d.total)
            if freePct < 15 {
                s -= freePct < 8 ? 20 : 10
                list.append(HealthItem(ok: false, color: T.danger, title: "Spazio sul disco di sistema quasi esaurito",
                                       detail: "Restano \(Fmt.bytes(d.free)). Sotto il 15% macOS rallenta e gli aggiornamenti possono fallire.",
                                       button: "Libera spazio", target: .storage))
            } else {
                list.append(HealthItem(title: "Spazio su disco sufficiente", detail: "Liberi \(Fmt.bytes(d.free)) di \(Fmt.bytes(d.total)) (\(Fmt.pct(freePct))).",
                                       button: "Vedi", target: .storage))
            }
        }

        let m = SystemInfo.memory()
        if m.pressure >= 4 {
            s -= 12
            list.append(HealthItem(ok: false, color: T.danger, title: "Memoria in pressione critica",
                                   detail: "macOS sta comprimendo e spostando su disco molta memoria. Chiudi i programmi che non usi o premi Boost.",
                                   button: "Vedi processi", target: .processes))
        } else if m.pressure >= 2 {
            s -= 6
            list.append(HealthItem(ok: false, color: T.warn, title: "Memoria sotto pressione",
                                   detail: "La RAM non basta per tutto quello che è aperto: il Mac può rallentare. Chiudi qualche programma o premi Boost.",
                                   button: "Vedi processi", target: .processes))
        } else {
            list.append(HealthItem(title: "Memoria in buono stato", detail: "La pressione della memoria è normale.", button: "Vedi processi", target: .processes))
        }

        if serious > 0 {
            s -= min(20, 8 * serious)
            list.append(HealthItem(ok: false, color: T.danger, title: serious == 1 ? "1 problema serio negli ultimi 7 giorni" : "\(serious) problemi seri negli ultimi 7 giorni",
                                   detail: "Blocchi del sistema, kernel panic o app che si chiudono di continuo. La diagnosi spiega cosa significano e come risolverli.",
                                   button: "Diagnosi", target: .diagnosis))
        } else if watch > 0 {
            s -= min(8, 2 * watch)
            list.append(HealthItem(ok: false, color: T.warn, title: watch == 1 ? "1 crash o blocco recente da controllare" : "\(watch) crash o blocchi recenti da controllare",
                                   detail: "Negli ultimi 7 giorni qualche app si è chiusa da sola o si è bloccata.",
                                   button: "Diagnosi", target: .diagnosis))
        } else {
            list.append(HealthItem(title: "Nessun crash recente", detail: "Negli ultimi 7 giorni nessuna app si è chiusa da sola.", button: "Diagnosi", target: .diagnosis))
        }

        if todo > 0 {
            s -= min(6, todo)
            list.append(HealthItem(ok: false, color: T.accent, title: Fmt.plural(todo, "ottimizzazione consigliata non ancora attiva", "ottimizzazioni consigliate non ancora attive"),
                                   detail: "Modifiche sicure e reversibili per un Mac più rapido e ordinato, ognuna spiegata in dettaglio.",
                                   button: "Vedi", target: .tweaks))
        } else {
            list.append(HealthItem(title: "Ottimizzazioni consigliate attive", detail: "Tutte le modifiche consigliate sono già applicate.", button: "Vedi", target: .tweaks))
        }

        if let u = updatesNote {
            list.append(u)
            if !u.ok { s -= 4 }
        }

        s = max(30, min(100, s))
        score = s
        status = s >= 85 ? "Il Mac è in ottima forma" : (s >= 65 ? "Qualcosa si può migliorare" : "Il Mac ha bisogno di attenzione")
        health = list.sorted { ($0.ok ? 1 : 0) < ($1.ok ? 1 : 0) }
    }

    func boost() {
        guard !boosting else { return }
        guard Dialog.confirm("Boost",
            "Boost fa due cose:\n\n1. Libera la memoria RAM che macOS tiene occupata con dati non più necessari (comando «purge»). macOS lo permette solo all'amministratore, quindi ti verrà chiesta la password del Mac.\n\n2. Sposta nel Cestino i file temporanei più vecchi di 3 giorni.\n\nÈ sicuro: non tocca documenti, impostazioni o programmi.",
            ok: "Esegui Boost") else { return }
        boosting = true
        boostResult = "Boost in corso…"
        Task {
            let r = await Boost.run()
            boostResult = r.message
            boosting = false
            HistoryLog.add("Boost", r.message)
            refreshLive()
            await analyze()
        }
    }
}

struct HomeView: View {
    @ObservedObject var m = HomeModel.shared

    var subtitle: String {
        var parts = [SystemInfo.osName]
        if let s = m.specs {
            parts.append(s.chip)
            if !s.modelName.isEmpty { parts.append(s.modelName) }
        } else {
            parts.append(SystemInfo.cpuBrand)
        }
        return parts.joined(separator: "  •  ")
    }

    var body: some View {
        Page(title: "Stato del Mac", subtitle: subtitle) {
            scoreCard
            tiles
            disksSection
            healthSection
        }
        .onAppear { m.appear() }
        .onDisappear { m.disappear() }
    }

    // MARK: punteggio + Boost

    var scoreCard: some View {
        Card(padding: 20) {
            HStack(spacing: 24) {
                ZStack {
                    Circle().stroke(T.line, lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: CGFloat(m.score ?? 0) / 100)
                        .stroke(T.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.6), value: m.score)
                    VStack(spacing: 0) {
                        Text(m.score.map { "\($0)" } ?? "--").font(.system(size: 34, weight: .bold)).foregroundColor(T.text)
                        Text("su 100").font(.system(size: 11)).foregroundColor(T.sub)
                    }
                }
                .frame(width: 112, height: 112)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(m.status).font(.system(size: 20, weight: .semibold)).foregroundColor(T.text)
                        if m.analyzing { ProgressView().controlSize(.small) }
                    }
                    Sub("Boost libera la memoria RAM non usata dai programmi e sposta nel Cestino i file temporanei vecchi. È sicuro: non tocca documenti, impostazioni o programmi.")
                    if !m.boostResult.isEmpty {
                        Text(m.boostResult).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.ok)
                    }
                }
                Spacer()
                Button {
                    m.boost()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                        Text("Boost")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                }
                .primary()
                .disabled(m.boosting)
            }
        }
    }

    // MARK: riquadri live

    var tiles: some View {
        let columns = [GridItem(.adaptive(minimum: 142), spacing: 12)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            LiveTile(title: "RAM", icon: "memorychip", pct: m.mem.percent,
                     color: m.mem.pressure >= 4 ? T.danger : (m.mem.pressure >= 2 ? T.warn : T.accent),
                     lines: [
                        "\(Fmt.mem(m.mem.used)) usati di \(Fmt.mem(m.mem.total))",
                        "Pressione: \(m.mem.pressureText)",
                        m.specs?.ramText ?? "…"
                     ],
                     lineColors: [nil, m.mem.pressure >= 2 ? (m.mem.pressure >= 4 ? T.danger : T.warn) : T.ok, nil])

            LiveTile(title: "CPU", icon: "cpu", pct: m.cpu, color: levelColor(m.cpu, warn: 70, danger: 90),
                     lines: [m.specs?.chip ?? SystemInfo.cpuBrand, m.specs?.cpuText ?? "…"])

            if let g = m.gpu {
                LiveTile(title: "GPU", icon: "cube.transparent", pct: g, color: levelColor(g, warn: 70, danger: 90),
                         lines: [m.specs.map { s in s.gpuName + (s.gpuCores.map { ", \($0) core" } ?? "") } ?? "…",
                                 g < 1 ? "A riposo" : "In uso"])
            } else if m.gpuChecked {
                LiveTile(title: "GPU", icon: "cube.transparent", pct: nil, color: T.sub,
                         lines: [m.specs?.gpuName ?? "…", "Utilizzo non disponibile su questo Mac"])
            }

            let usedPct = m.disk.total > 0 ? 100 * Double(m.disk.total - m.disk.free) / Double(m.disk.total) : 0
            let sd = m.systemPhysicalDisk
            LiveTile(title: "Disco di sistema", icon: "internaldrive", pct: usedPct, color: levelColor(usedPct, warn: 85, danger: 92),
                     lines: [
                        "\(Fmt.bytes(m.disk.free)) liberi di \(Fmt.bytes(m.disk.total))",
                        sd?.kind ?? "…",
                        sd.map { $0.health == .good ? "Salute: buona" : ($0.health == .failing ? "Salute: a rischio" : "Salute: non disponibile") } ?? ""
                     ],
                     lineColors: [nil, nil, sd.map { $0.health == .good ? T.ok : ($0.health == .failing ? T.danger : T.sub) }])

            JunkTile(junk: m.junk) { AppState.shared.go(.clean) }

            TempTile(t: m.thermal)

            if let b = m.battery {
                LiveTile(title: "Batteria", icon: b.charging ? "battery.100.bolt" : "battery.75", pct: Double(b.charge),
                         color: b.charge <= 20 ? T.danger : T.ok,
                         lines: ["Condizione: " + b.conditionText.lowercased(),
                                 "Capacità \(b.maxCapacity.map { "\($0)%" } ?? "—")  •  \(Fmt.num(b.cycles)) cicli"],
                         lineColors: [b.isHealthy ? T.ok : T.danger, nil])
            }
        }
    }

    // MARK: dischi

    @ViewBuilder var disksSection: some View {
        SectionTitle(text: "Dischi", detail: m.disksLoaded ? nil : "Lettura dei dischi…")
        ForEach(m.disks) { d in DiskCard(disk: d) }
        if m.disksLoaded && m.disks.isEmpty {
            Card { Sub("Nessun disco fisico leggibile.") }
        }
    }

    // MARK: controllo integrità

    @ViewBuilder var healthSection: some View {
        SectionTitle(text: "Controllo integrità",
                     detail: "Cosa abbiamo trovato e cosa conviene fare. Ogni voce porta alla pagina dove decidere tu, con la spiegazione di ogni modifica.")
        Card(padding: 6) {
            if m.health.isEmpty {
                HStack { ProgressView().controlSize(.small); Sub("Controllo in corso…") }.padding(12)
            }
            ForEach(Array(m.health.enumerated()), id: \.element.id) { i, h in
                if i > 0 { Rectangle().fill(T.line).frame(height: 1).padding(.horizontal, 10) }
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: h.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 18)).foregroundColor(h.color).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(T.text)
                        Sub(h.detail)
                    }
                    Spacer()
                    if let b = h.button, let t = h.target {
                        Button(b) { AppState.shared.go(t) }.secondary()
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
    }
}

struct LiveTile: View {
    let title: String
    let icon: String
    let pct: Double?
    let color: Color
    let lines: [String]
    var lineColors: [Color?] = []

    var body: some View {
        Card(padding: 14) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundColor(T.sub).font(.system(size: 12))
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.sub)
            }
            Text(pct.map { Fmt.pct($0) } ?? "—").font(.system(size: 28, weight: .bold)).foregroundColor(T.text)
            Bar(value: pct ?? 0, color: color)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                    if !l.isEmpty {
                        Text(l).font(.system(size: 11.5))
                            .foregroundColor((i < lineColors.count ? lineColors[i] : nil) ?? T.sub)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct JunkTile: View {
    let junk: Int64?
    let go: () -> Void
    var body: some View {
        Card(padding: 14) {
            HStack(spacing: 6) {
                Image(systemName: "trash").foregroundColor(T.sub).font(.system(size: 12))
                Text("File inutili").font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.sub)
            }
            Text(junk.map { Fmt.bytes($0) } ?? "…").font(.system(size: 28, weight: .bold)).foregroundColor(T.text)
                .lineLimit(1).minimumScaleFactor(0.6)
            Sub("Cache, log e download interrotti", size: 11.5)
            Button("Vai alla pulizia", action: go).secondary()
        }
    }
}

struct DiskCard: View {
    let disk: PhysicalDisk
    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: disk.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                    .font(.system(size: 24)).foregroundColor(T.accent).frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(disk.model).font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                        if disk.isSystem { Badge(text: "Disco di avvio", color: T.accent) }
                    }
                    Sub("\(disk.kind)  •  \(Fmt.bytes(disk.size))")
                    Text(disk.healthText).font(.system(size: 12, weight: .medium))
                        .foregroundColor(disk.health == .good ? T.ok : (disk.health == .failing ? T.danger : T.sub))
                    ForEach(disk.volumes) { v in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(v.name).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.text)
                                Spacer()
                                Text("\(Fmt.bytes(v.free)) liberi di \(Fmt.bytes(v.total))").font(.system(size: 12)).foregroundColor(T.sub)
                            }
                            Bar(value: v.usedPct, color: levelColor(v.usedPct, warn: 85, danger: 92))
                        }
                        .padding(.top, 6)
                    }
                    if disk.volumes.isEmpty {
                        Sub("Nessun volume montato su questo disco.", size: 12)
                    }
                }
            }
        }
    }
}

struct TempTile: View {
    let t: ThermalReading
    var body: some View {
        Card(padding: 14) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium").foregroundStyle(.secondary).font(.system(size: 12))
                Text("Temperature").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
            }
            if t.available {
                Text(Thermal.format(t.chip)).font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Thermal.level(t.chipMax, .chip) == .ok ? Color.primary : Thermal.level(t.chipMax, .chip).color)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Bar(value: min(100, (t.chipMax ?? 0) / 1.05), color: Thermal.level(t.chipMax, .chip).color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Chip (CPU e GPU), max \(Thermal.format(t.chipMax))").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    if t.ssd != nil { Text("SSD \(Thermal.format(t.ssd))").font(.system(size: 11.5)).foregroundStyle(Thermal.level(t.ssd, .ssd) == .ok ? .secondary : Thermal.level(t.ssd, .ssd).color) }
                    if t.battery != nil { Text("Batteria \(Thermal.format(t.battery))").font(.system(size: 11.5)).foregroundStyle(Thermal.level(t.battery, .battery) == .ok ? .secondary : Thermal.level(t.battery, .battery).color) }
                    Text("Stato termico: \(t.stateText)").font(.system(size: 11.5)).foregroundStyle(t.state == .nominal ? T.ok : (t.state == .fair ? T.warn : T.danger))
                }
            } else {
                Text("—").font(.system(size: 26, weight: .bold))
                Sub("Sensori non disponibili su questo Mac.", size: 11.5)
                Text("Stato termico: \(t.stateText)").font(.system(size: 11.5)).foregroundStyle(t.state == .nominal ? T.ok : T.warn)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
