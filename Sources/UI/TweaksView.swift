import SwiftUI

@MainActor
final class TweaksModel: ObservableObject {
    static let shared = TweaksModel()
    @Published var state: [String: Bool] = [:]
    @Published var saved = Set<String>()
    @Published var loading = false
    @Published var status = ""

    func appear() { reload() }

    func reload() {
        loading = true
        Task {
            let s = await Task.detached { Dictionary(uniqueKeysWithValues: TweakCatalog.all.map { ($0.id, TweakCatalog.isOn($0)) }) }.value
            state = s
            saved = Set(TweakCatalog.loadOriginals().keys)
            loading = false
            let on = s.values.filter { $0 }.count
            status = "\(on) di \(TweakCatalog.all.count) già attive."
        }
    }

    func set(_ t: Tweak, on: Bool) {
        var msg = on ? "\(t.what)\n\nTurboMac salva le impostazioni attuali: potrai tornare indietro con «Ripristina»."
                     : "Verranno rimesse le impostazioni che c'erano prima."
        if !t.restart.isEmpty { msg += "\n\nPer applicare la modifica \(t.restart.map { $0 == "SystemUIServer" ? "la barra dei menu" : $0 }.joined(separator: " e ")) si riavvierà per un istante (le finestre aperte non si chiudono)." }
        guard Dialog.confirm(on ? t.title : "Ripristina: \(t.title)", msg, ok: on ? "Attiva" : "Ripristina") else { return }
        Task {
            let r = await Task.detached { on ? TweakCatalog.apply(t) : TweakCatalog.revert(t) }.value
            if r.ok {
                HistoryLog.add("Ottimizzazioni", (on ? "Attivata: " : "Ripristinata: ") + t.title)
                status = "«\(t.title)» " + (on ? "attivata." : "ripristinata.")
            } else {
                Dialog.info("Non riuscito", r.message)
            }
            reload()
        }
    }
}

struct TweaksView: View {
    @ObservedObject var m = TweaksModel.shared

    var body: some View {
        Page(title: "Ottimizzazioni",
             subtitle: "Impostazioni utili e reversibili per un Mac più rapido e ordinato. Ogni voce mostra lo stato attuale e si annulla con «Ripristina».") {
            HStack {
                if m.loading { ProgressView().controlSize(.small) }
                Sub(m.status)
                Spacer()
                Button("Aggiorna stato") { m.reload() }.secondary()
            }
            let cats = TweakCatalog.all.map(\.category).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            ForEach(cats, id: \.self) { cat in
                SectionTitle(text: cat)
                ForEach(TweakCatalog.all.filter { $0.category == cat }) { t in
                    let on = m.state[t.id] ?? false
                    Card {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Text(t.title).font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                                    RiskBadge(risk: t.risk)
                                    if t.recommended { Badge(text: "Consigliata", color: T.accent) }
                                }
                                Explain(what: t.what, benefit: t.benefit)
                                Text(m.state[t.id] == nil ? "Lettura dello stato…" : (on ? "Stato attuale: attiva" : "Stato attuale: non attiva"))
                                    .font(.system(size: 12, weight: .medium)).foregroundColor(on ? T.ok : T.sub)
                                if !t.note.isEmpty { Sub(t.note, size: 12) }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 8) {
                                Toggle("", isOn: Binding(get: { on }, set: { m.set(t, on: $0) }))
                                    .toggleStyle(.switch).labelsHidden().disabled(m.state[t.id] == nil)
                                if on || m.saved.contains(t.id) {
                                    Button("Ripristina") { m.set(t, on: false) }.secondary()
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { m.appear() }
    }
}
