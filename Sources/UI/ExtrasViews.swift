import SwiftUI
import AppKit

// MARK: - Batteria

@MainActor
final class BatteryModel: ObservableObject {
    static let shared = BatteryModel()
    @Published var info: BatteryInfo?
    @Published var loading = false

    func reload() {
        loading = true
        Task {
            info = await Task.detached { BatteryMonitor.load() }.value
            loading = false
        }
    }
}

struct BatteryView: View {
    @ObservedObject var m = BatteryModel.shared

    var body: some View {
        Page(title: "Batteria", subtitle: "Salute della batteria, cicli di ricarica e consigli per farla durare di più.") {
            if let b = m.info {
                if !b.present {
                    Card { Sub("Questo Mac non ha una batteria (è un Mac da scrivania): niente da controllare qui.") }
                } else {
                    content(b)
                }
            } else {
                Card { HStack { ProgressView().controlSize(.small); Sub("Lettura della batteria…") } }
            }
        }
        .onAppear { m.reload() }
    }

    @ViewBuilder func content(_ b: BatteryInfo) -> some View {
        Card {
            HStack(spacing: 22) {
                ZStack {
                    Circle().stroke(T.line, lineWidth: 9)
                    Circle().trim(from: 0, to: CGFloat(b.charge) / 100)
                        .stroke(b.charge <= 20 ? T.danger : T.ok, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(b.charge)%").font(.system(size: 26, weight: .bold))
                        Image(systemName: b.charging ? "bolt.fill" : (b.external ? "powerplug.fill" : "battery.75"))
                            .foregroundStyle(.secondary).font(.system(size: 12))
                    }
                }
                .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 5) {
                    Text(b.charging ? "In carica" : (b.external ? "Collegata all'alimentatore" : "A batteria"))
                        .font(.system(size: 18, weight: .semibold))
                    if let min = b.minutesLeft {
                        Sub("Autonomia stimata: \(min / 60) h \(min % 60) min")
                    } else if b.external && !b.charging && !b.fullyCharged && b.charge >= 75 && b.charge <= 85 {
                        Sub("La carica è ferma all'\(b.charge)%: è la «carica ottimizzata» di macOS, che protegge la batteria quando il Mac resta spesso collegato.")
                    }
                    if let w = b.adapterWatts, b.external { Sub("Alimentatore collegato: \(w) W") }
                    if b.lowPowerMode { Badge(text: "Risparmio energetico attivo", color: T.warn) }
                }
                Spacer()
            }
        }

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
            Card {
                Text("Condizione").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(b.conditionText).font(.system(size: 22, weight: .bold)).foregroundStyle(b.isHealthy ? T.ok : (b.needsService ? T.danger : T.warn))
                Sub("Valutazione di macOS sullo stato della batteria.", size: 11.5)
            }
            Card {
                Text("Capacità massima").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(b.maxCapacity.map { "\($0)%" } ?? "—").font(.system(size: 22, weight: .bold))
                Bar(value: Double(b.maxCapacity ?? 0), color: (b.maxCapacity ?? 100) >= 80 ? T.ok : T.danger)
                Sub("Rispetto a quando era nuova. Sotto l'80% conviene sostituirla.", size: 11.5)
            }
            Card {
                let t = Thermal.read().battery
                Text("Temperatura").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(Thermal.format(t)).font(.system(size: 22, weight: .bold)).foregroundStyle(Thermal.level(t, .battery) == .ok ? Color.primary : Thermal.level(t, .battery).color)
                Sub(t == nil ? "Sensore non disponibile su questo Mac." : "Ideale tra 10 e 35 °C; oltre 40 °C la batteria si consuma più in fretta.", size: 11.5)
            }
            Card {
                Text("Cicli di ricarica").font(.system(size: 12)).foregroundStyle(.secondary)
                Text("\(Fmt.num(b.cycles)) di \(Fmt.num(BatteryInfo.ratedCycles))").font(.system(size: 22, weight: .bold))
                Bar(value: 100 * Double(b.cycles) / Double(BatteryInfo.ratedCycles), color: b.cycles > 800 ? T.warn : T.accent)
                Sub("Un ciclo è una scarica completa, anche se fatta in più volte. Apple prevede 1.000 cicli.", size: 11.5)
            }
        }

        SectionTitle(text: "Consigli")
        Card(padding: 6) {
            ForEach(Array(advice(b).enumerated()), id: \.offset) { i, a in
                if i > 0 { Divider().padding(.horizontal, 10) }
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: a.ok ? "checkmark.circle.fill" : "lightbulb.fill").foregroundStyle(a.ok ? T.ok : T.warn).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.system(size: 13, weight: .semibold))
                        Sub(a.detail)
                    }
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
            }
        }
        HStack {
            Button("Impostazioni Batteria") { openURL("x-apple.systempreferences:com.apple.Battery-Settings.extension") }.secondary()
            Button("Consumo delle app (Monitoraggio Attività)") { openApp("/System/Applications/Utilities/Activity Monitor.app") }.secondary()
            Spacer()
            Button("Aggiorna") { m.reload() }.secondary().disabled(m.loading)
        }
    }

    func advice(_ b: BatteryInfo) -> [(ok: Bool, title: String, detail: String)] {
        var a: [(Bool, String, String)] = []
        if b.needsService {
            a.append((false, "Batteria da far controllare", "La capacità è scesa sotto l'80% o macOS consiglia l'assistenza: l'autonomia è ridotta e il Mac può spegnersi all'improvviso. Rivolgiti a un centro Apple."))
        } else {
            a.append((true, "Batteria in buono stato", "Capacità e condizione sono nella norma per \(Fmt.num(b.cycles)) cicli."))
        }
        if let w = b.adapterWatts, b.external, w < 30 {
            a.append((false, "Alimentatore poco potente (\(w) W)", "Carica lentamente e, con un uso intenso, la batteria può scendere anche col Mac collegato. Per un MacBook Pro conviene l'alimentatore originale (di solito 67 W o più)."))
        }
        a.append((true, "Carica ottimizzata", "Se il Mac resta spesso collegato, lascia attiva la «Ricarica ottimizzata» in Impostazioni › Batteria: macOS si ferma all'80% e completa la carica solo quando serve."))
        a.append((true, "Calore", "Il calore consuma la batteria più dei cicli: evita di usare il Mac su coperte o cuscini e di lasciarlo al sole."))
        return a.map { (ok: $0.0, title: $0.1, detail: $0.2) }
    }
}

// MARK: - Estensioni e plug-in

@MainActor
final class ExtensionsModel: ObservableObject {
    static let shared = ExtensionsModel()
    @Published var apps: [ExtItem] = []
    @Published var low: [LowLevelItem] = []
    @Published var loading = false
    @Published var status = ""

    func appear() { if apps.isEmpty && low.isEmpty { reload() } }

    func reload() {
        loading = true
        Task {
            let r = await Task.detached { (ExtensionsScanner.appExtensions(), ExtensionsScanner.lowLevel()) }.value
            apps = r.0
            low = r.1
            loading = false
            status = "\(Fmt.plural(apps.count, "estensione delle app", "estensioni delle app")) (\(apps.filter { !$0.enabled }.count) disattivate), \(Fmt.plural(low.count, "componente di sistema", "componenti di sistema")) di terze parti."
        }
    }

    func toggle(_ e: ExtItem, _ on: Bool) {
        var msg = on ? "«\(e.name)» di \(e.parent) tornerà attiva." : "«\(e.name)» (\(e.kindText)) di \(e.parent) verrà disattivata. L'app resta installata; puoi riattivarla con lo stesso interruttore."
        if !on && e.sdk == "com.apple.fileprovider-nonui" { msg += "\n\nAttenzione: è l'archivio cloud di \(e.parent). Disattivandolo i file di \(e.parent) potrebbero non comparire più nel Finder." }
        if !on && e.sdk == "com.apple.FinderSync" { msg += "\n\nSpariranno le icone di stato e i comandi di \(e.parent) nel Finder." }
        guard Dialog.confirm(on ? "Riattiva estensione" : "Disattiva estensione", msg, ok: on ? "Riattiva" : "Disattiva") else { return }
        if ExtensionsScanner.setEnabled(e, on) {
            HistoryLog.add("Estensioni", (on ? "Riattivata: " : "Disattivata: ") + "\(e.name) (\(e.parent))")
            status = "«\(e.name)» " + (on ? "riattivata." : "disattivata.")
        } else {
            Dialog.info("Non riuscito", "macOS non ha accettato la modifica.")
        }
        reload()
    }
}

struct ExtensionsView: View {
    @ObservedObject var m = ExtensionsModel.shared

    var body: some View {
        Page(title: "Estensioni e plug-in",
             subtitle: "Componenti aggiuntivi che le app installano dentro macOS, Finder e Safari. Sono una causa frequente di rallentamenti, blocchi e kernel panic.") {
            Card {
                Explain(what: "elenca le estensioni di terze parti; quelle delle app si possono disattivare e riattivare con un interruttore, senza disinstallare nulla.",
                        benefit: "se il Mac si blocca o il Finder è lento, disattivare un'estensione alla volta aiuta a trovare il colpevole.")
                HStack {
                    if m.loading { ProgressView().controlSize(.small) }
                    Sub(m.status)
                    Spacer()
                    Button("Estensioni in Impostazioni") { openURL("x-apple.systempreferences:com.apple.ExtensionsPreferences") }.secondary()
                    Button("Aggiorna") { m.reload() }.secondary().disabled(m.loading)
                }
            }

            SectionTitle(text: "Estensioni di sistema, del kernel e plug-in",
                         detail: "Lavorano al livello più basso di macOS (antivirus, VPN, driver): se il Mac ha avuto kernel panic, controlla prima queste.")
            Card(padding: 6) {
                if m.low.isEmpty && !m.loading {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(T.ok)
                        Sub("Nessuna estensione di sistema o del kernel di terze parti: ottimo per la stabilità.")
                    }.padding(10)
                }
                ForEach(Array(m.low.enumerated()), id: \.element.id) { i, l in
                    if i > 0 { Divider().padding(.horizontal, 10) }
                    HStack(spacing: 12) {
                        Image(systemName: l.kind.contains("kernel") || l.kind.contains("sistema") ? "cpu" : "puzzlepiece.extension")
                            .foregroundStyle(T.warn).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) { Text(l.name).font(.system(size: 13, weight: .semibold)); Badge(text: l.kind, color: T.sub) }
                            Text(l.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if !l.path.isEmpty { Button("Mostra") { revealInFinder(l.path) }.secondary() }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                }
            }

            let groups = Dictionary(grouping: m.apps, by: \.kindText).sorted { a, b in
                let sa = a.value.contains(where: \.sensitive), sb = b.value.contains(where: \.sensitive)
                return sa != sb ? sa : a.key < b.key
            }
            ForEach(groups, id: \.key) { kind, list in
                SectionTitle(text: "\(kind) (\(list.count))",
                             detail: list.contains(where: \.sensitive) ? "Lavorano dentro Finder o Safari: sono le prime da provare a disattivare se qualcosa è lento o si blocca." : nil)
                Card(padding: 6) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                        if i > 0 { Divider().padding(.horizontal, 10) }
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: (e.path as NSString).deletingLastPathComponent.components(separatedBy: "/Contents/").first ?? e.path))
                                .resizable().frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(e.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(e.enabled ? .primary : .secondary)
                                    if !e.enabled { Badge(text: "Disattivata", color: T.warn) }
                                }
                                Text("\(e.parent)  •  \(e.identifier)").font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Button("Mostra") { revealInFinder(e.path) }.secondary()
                            Toggle("", isOn: Binding(get: { e.enabled }, set: { m.toggle(e, $0) })).toggleStyle(.switch).labelsHidden()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                }
            }
        }
        .onAppear { m.appear() }
    }
}

// MARK: - Barra dei menu

@MainActor
final class MenuStats: ObservableObject {
    static let shared = MenuStats()
    @Published var cpu: Double = 0
    @Published var mem = MemInfo()
    @Published var disk: (total: Int64, free: Int64) = (0, 0)
    @Published var battery: BatteryInfo?
    @Published var thermal = ThermalReading()
    private let sampler = CPUSampler()
    private var timer: Timer?

    func start() {
        _ = sampler.sample()
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in Task { @MainActor in MenuStats.shared.refresh() } }
        Task { battery = await Task.detached { BatteryMonitor.load() }.value }
    }
    func stop() { timer?.invalidate(); timer = nil }

    func refresh() {
        cpu = sampler.sample()
        mem = SystemInfo.memory()
        disk = SystemInfo.systemDisk()
        thermal = Thermal.read()
    }
}

struct MenuBarPanel: View {
    @ObservedObject var s = MenuStats.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AppLogo(size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("TurboMac").font(.system(size: 13, weight: .semibold))
                    Text(SystemInfo.osName).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            row("CPU", "cpu", s.cpu, Fmt.pct(s.cpu), levelColor(s.cpu, warn: 70, danger: 90))
            row("Memoria", "memorychip", s.mem.percent, "\(Fmt.mem(s.mem.used)) di \(Fmt.mem(s.mem.total))",
                s.mem.pressure >= 4 ? T.danger : (s.mem.pressure >= 2 ? T.warn : T.accent))
            let used = s.disk.total > 0 ? 100 * Double(s.disk.total - s.disk.free) / Double(s.disk.total) : 0
            row("Disco", "internaldrive", used, "\(Fmt.bytes(s.disk.free)) liberi", levelColor(used, warn: 85, danger: 92))
            if s.thermal.available {
                row("Temperatura chip", "thermometer.medium", min(100, (s.thermal.chipMax ?? 0) / 1.05),
                    "\(Thermal.format(s.thermal.chip))  •  \(s.thermal.stateText)", Thermal.level(s.thermal.chipMax, .chip).color)
            }
            if let b = s.battery, b.present {
                row("Batteria", "battery.75", Double(b.charge), "\(b.charge)%  •  \(b.conditionText.lowercased())", b.charge <= 20 ? T.danger : T.ok)
            }
            Divider()
            HStack {
                Button { HomeModel.shared.boost() } label: { Label("Boost", systemImage: "bolt.fill") }.primary()
                Button("Pulizia") { open(.clean) }.secondary()
                Spacer()
                Button("Apri TurboMac") { open(nil) }.secondary()
            }
            HStack {
                Spacer()
                Button("Esci da TurboMac") { NSApp.terminate(nil) }.buttonStyle(.link).font(.system(size: 11))
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { s.start() }
        .onDisappear { s.stop() }
    }

    func row(_ title: String, _ icon: String, _ value: Double, _ detail: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: icon).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Bar(value: value, color: color)
        }
    }

    func open(_ page: PageID?) {
        if let p = page { AppState.shared.go(p) }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
