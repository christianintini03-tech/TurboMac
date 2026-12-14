import SwiftUI

@MainActor
final class StartupModel: ObservableObject {
    static let shared = StartupModel()
    @Published var items: [StartupItem] = []
    @Published var loginLoaded = false
    @Published var loginError: String?
    @Published var loading = false
    @Published var busy = Set<String>()
    @Published var status = ""

    func appear() {
        if items.isEmpty { reload(withLogin: DataDir.readJSON(StartupScanner.loginCache, as: [StartupScanner.LoginEntry].self) != nil) }
    }

    func reload(withLogin: Bool) {
        loading = true
        Task {
            let r = await Task.detached { () -> ([StartupItem], [StartupItem], String?, Bool) in
                let launch = StartupScanner.launchItems()
                guard withLogin else { return (launch, [], nil, false) }
                let l = StartupScanner.loginItems()
                return (launch, StartupScanner.loginStartupItems(l.items), l.error, true)
            }.value
            items = (r.1 + r.0).sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
            loginError = r.2
            loginLoaded = r.3 && r.2 == nil
            loading = false
            let active = items.filter { $0.enabled && $0.startsAtLogin && $0.trigger != "Su richiesta" }.count
            status = "\(Fmt.plural(active, "elemento attivo", "elementi attivi")) all'avvio, \(Fmt.plural(items.filter { !$0.enabled }.count, "disattivato", "disattivati")) da TurboMac."
        }
    }

    func toggle(_ item: StartupItem, to on: Bool) {
        var msg: String
        if on {
            msg = "«\(item.name)» tornerà ad avviarsi automaticamente come prima."
        } else {
            switch item.kind {
            case .loginItem: msg = "«\(item.name)» non si aprirà più da sola all'accesso. L'app resta installata e la puoi aprire quando vuoi."
            default: msg = "«\(item.name)» (\(item.label)) non partirà più automaticamente. Il file di configurazione viene spostato in una cartella di TurboMac, così puoi riattivarlo con lo stesso interruttore."
            }
            if item.name.lowercased().contains("aggiornamento") || item.label.lowercased().contains("update") {
                msg += "\n\nÈ un servizio di aggiornamento: disattivandolo, l'app non si aggiornerà più da sola. Ricordati di aggiornarla a mano ogni tanto."
            }
        }
        if item.needsAdmin { msg += "\n\nÈ un servizio per tutti gli utenti: macOS chiederà la password di amministratore." }
        guard Dialog.confirm(on ? "Riattiva all'avvio" : "Disattiva all'avvio", msg, ok: on ? "Riattiva" : "Disattiva") else { return }
        busy.insert(item.id)
        Task {
            let r = on ? await StartupScanner.enable(item) : await StartupScanner.disable(item)
            busy.remove(item.id)
            if r.ok {
                HistoryLog.add("Avvio automatico", (on ? "Riattivato: " : "Disattivato: ") + "\(item.name) (\(item.label))")
                status = "«\(item.name)» " + (on ? "riattivato." : "disattivato.")
            } else {
                Dialog.info("Non riuscito", r.message.isEmpty ? "Operazione non riuscita." : r.message)
            }
            reload(withLogin: loginLoaded || item.kind == .loginItem)
        }
    }
}

struct StartupView: View {
    @ObservedObject var m = StartupModel.shared

    var body: some View {
        Page(title: "Avvio automatico",
             subtitle: "Programmi e servizi che partono da soli quando accendi il Mac o accedi. Meno sono, più l'avvio è rapido e più memoria resta libera.") {
            Card {
                Explain(what: "l'interruttore disattiva l'avvio automatico senza disinstallare nulla; i servizi disattivati restano in elenco e si riattivano con lo stesso interruttore.",
                        benefit: "accensione più veloce, meno memoria e processore occupati in sottofondo.")
                HStack {
                    if m.loading { ProgressView().controlSize(.small) }
                    Sub(m.status)
                    Spacer()
                    Button("Aggiorna") { m.reload(withLogin: m.loginLoaded) }.secondary()
                    Button("Elementi di login in Impostazioni") { openURL("x-apple.systempreferences:com.apple.LoginItems-Settings.extension") }.secondary()
                }
            }
            if !m.loginLoaded {
                Card(accentBar: T.accent) {
                    Text("Elementi di login (app che si aprono all'accesso)").font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                    Sub(m.loginError ?? "Per leggerli TurboMac usa «Eventi di Sistema»: la prima volta macOS ti chiederà di consentirlo.")
                    Button("Leggi gli elementi di login") { m.reload(withLogin: true) }.primary().disabled(m.loading)
                }
            }
            Sub("Le app aggiunte con «Consenti in background» nelle Impostazioni di Sistema si gestiscono da lì (pulsante qui sopra).", size: 12)

            let groups: [(StartupItem.Kind, String, String)] = [
                (.loginItem, "Elementi di login", "App che si aprono quando accedi."),
                (.userAgent, "Servizi del tuo utente", "In ~/Library/LaunchAgents: partono quando accedi."),
                (.systemAgent, "Servizi per tutti gli utenti", "In /Library/LaunchAgents: per modificarli serve la password di amministratore."),
                (.systemDaemon, "Servizi di sistema", "In /Library/LaunchDaemons: partono all'accensione, anche prima dell'accesso. Serve la password di amministratore."),
            ]
            ForEach(groups, id: \.0) { kind, title, detail in
                let list = m.items.filter { $0.kind == kind }
                if !list.isEmpty {
                    SectionTitle(text: "\(title) (\(list.count))", detail: detail)
                    Card(padding: 6) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            if i > 0 { Rectangle().fill(T.line).frame(height: 1) }
                            StartupRow(item: item, m: m)
                        }
                    }
                }
            }
        }
        .onAppear { m.appear() }
    }
}

struct StartupRow: View {
    let item: StartupItem
    @ObservedObject var m: StartupModel
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind == .loginItem ? "app.badge" : "gearshape.2")
                .font(.system(size: 16)).foregroundColor(item.enabled ? T.accent : T.faint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundColor(item.enabled ? T.text : T.sub)
                    Badge(text: item.trigger, color: item.enabled ? T.sub : T.faint)
                    if !item.enabled { Badge(text: "Disattivato", color: T.warn) }
                }
                Text("\(item.vendor)  •  \(item.kind == .loginItem ? Files.tilde(item.program) : item.label)")
                    .font(.system(size: 11.5)).foregroundColor(T.sub).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if m.busy.contains(item.id) { ProgressView().controlSize(.small) }
            Button("Mostra") { revealInFinder(item.kind == .loginItem ? item.program : item.plistPath) }.secondary()
            Toggle("", isOn: Binding(get: { item.enabled }, set: { m.toggle(item, to: $0) }))
                .toggleStyle(.switch).labelsHidden().disabled(m.busy.contains(item.id))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}
