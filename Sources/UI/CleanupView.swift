import SwiftUI

@MainActor
final class CleanupModel: ObservableObject {
    static let shared = CleanupModel()
    @Published var cats: [CleanCategory] = []
    @Published var scans: [String: CleanScan] = [:]
    @Published var selected = Set<String>()
    @Published var scanning = false
    @Published var status = ""
    let output = OutputModel()

    func appear() { if cats.isEmpty { analyze() } }

    func analyze() {
        guard !scanning else { return }
        scanning = true
        status = "Analisi in corso…"
        Task {
            let list = await Task.detached { Cleaner.categories() }.value
            if cats.isEmpty { selected = Set(list.filter(\.defaultOn).map(\.id)) }
            cats = list
            scans = [:]
            for c in list {
                let s = await Task.detached { Cleaner.scan(c) }.value
                scans[c.id] = s
            }
            scanning = false
            status = "Trovati \(Fmt.bytes(total(all: true))) che si possono liberare."
        }
    }

    func total(all: Bool = false) -> Int64 {
        cats.filter { all || selected.contains($0.id) }.reduce(0) { $0 + (scans[$1.id]?.size ?? 0) }
    }

    func clean() {
        let chosen = cats.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let lines = chosen.map { c -> String in
            let s = scans[c.id]
            return "• \(c.title)" + (s.map { $0.readable ? " — \(Fmt.bytes($0.size))" : "" } ?? "")
        }.joined(separator: "\n")
        var msg = "Verranno puliti:\n\n\(lines)\n\nI file vanno nel Cestino: potrai recuperarli finché non lo svuoti."
        if chosen.contains(where: { $0.kind == .trash }) {
            msg += "\n\nHai scelto anche «Cestino»: verrà svuotato per ultimo e il suo contenuto NON sarà più recuperabile."
        }
        if chosen.contains(where: { $0.id == "browser" }) { msg += "\n\nChiudi i browser prima di continuare." }
        guard Dialog.confirm("Pulisci selezionati", msg, ok: "Pulisci", destructive: chosen.contains { $0.kind == .trash }) else { return }
        let scansCopy = scans
        output.run("Pulizia") { log in
            var freed: Int64 = 0
            // Il Cestino per ultimo, così si svuota anche di quello appena spostato.
            for c in chosen.sorted(by: { ($0.kind == .trash ? 1 : 0) < ($1.kind == .trash ? 1 : 0) }) {
                guard let s = scansCopy[c.id] else { continue }
                var scan = s
                if c.kind == .trash { scan = Cleaner.scanTrash() }
                let r = await Cleaner.clean(c, scan, log: log)
                freed += r.bytes
            }
            log("")
            let emptied = chosen.contains { $0.kind == .trash }
            log("Totale: \(Fmt.bytes(freed))." + (emptied ? "" : " Lo spazio si libera del tutto quando svuoti il Cestino."))
            HistoryLog.add("Pulizia", "Puliti: " + chosen.map(\.title).joined(separator: ", ") + " (\(Fmt.bytes(freed)))")
            await MainActor.run {
                CleanupModel.shared.analyze()
                HomeModel.shared.junk = nil
            }
        }
    }
}

struct CleanupView: View {
    @ObservedObject var m = CleanupModel.shared

    var body: some View {
        Page(title: "Pulizia",
             subtitle: "Scegli cosa eliminare: per ogni voce trovi cosa contiene e cosa ci guadagni. Documenti, foto, app e password non vengono mai toccati.",
             output: m.output) {
            Card {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.scanning ? "Analisi in corso…" : "Selezionati: \(Fmt.bytes(m.total()))")
                            .font(.system(size: 18, weight: .semibold)).foregroundColor(T.text)
                        Sub(m.status)
                    }
                    Spacer()
                    if m.scanning { ProgressView().controlSize(.small) }
                    Button("Analizza di nuovo") { m.analyze() }.secondary().disabled(m.scanning || m.output.running)
                    Button("Pulisci selezionati") { m.clean() }.primary()
                        .disabled(m.scanning || m.output.running || m.selected.isEmpty)
                }
            }
            ForEach(m.cats) { c in
                let s = m.scans[c.id]
                Card {
                    HStack(alignment: .top, spacing: 12) {
                        Toggle("", isOn: Binding(get: { m.selected.contains(c.id) },
                                                 set: { v in if v { m.selected.insert(c.id) } else { m.selected.remove(c.id) } }))
                            .toggleStyle(.checkbox).labelsHidden().padding(.top, 2)
                        Image(systemName: c.icon).font(.system(size: 17)).foregroundColor(T.accent).frame(width: 24)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(c.title).font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                                RiskBadge(risk: c.risk)
                                Spacer()
                                if let s = s {
                                    Text(s.readable ? Fmt.bytes(s.size) : "—").font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(s.size > 100_000_000 ? T.warn : T.text)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                            Explain(what: c.what, benefit: c.benefit)
                            if let s = s, s.readable, s.count > 0 {
                                Text(Fmt.plural(s.count, "elemento", "elementi")).font(.system(size: 11.5)).foregroundColor(T.sub)
                            }
                            if let n = c.note { Sub(n, color: T.warn, size: 12) }
                            if let n = s?.note {
                                Sub(n, color: T.sub, size: 12)
                                Button("Apri Privacy e sicurezza") {
                                    openURL("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                                }.secondary()
                            }
                        }
                    }
                }
            }
        }
        .onAppear { m.appear() }
    }
}
