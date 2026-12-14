import SwiftUI

@MainActor
final class DiagModel: ObservableObject {
    static let shared = DiagModel()
    @Published var days = 7
    @Published var report: DiagReport?
    @Published var scanning = false
    @Published var status = ""
    @Published var includeLog = false
    @Published var dismissedCount = Diagnostics.dismissedCount
    @Published var expanded = Set<String>()
    let output = OutputModel()

    func appear() { if report == nil { analyze() } }

    func analyze(withLog: Bool? = nil) {
        guard !scanning else { return }
        if let w = withLog { includeLog = w }
        scanning = true
        status = "Lettura dei rapporti…"
        let d = days, log = includeLog
        Task {
            let r = await Task.detached {
                Diagnostics.analyze(days: d, includeLog: log) { msg in Task { @MainActor in DiagModel.shared.status = msg } }
            }.value
            report = r
            scanning = false
            dismissedCount = Diagnostics.dismissedCount
            status = "Letti \(Fmt.num(r.scanned)) rapporti diagnostici" + (r.logChecked ? " e il registro di sistema." : ".")
            HistoryLog.add("Diagnosi problemi", "Analisi (\(d) giorni\(log ? ", con registro di sistema" : "")): \(r.grave) gravi, \(r.warn) da controllare")
        }
    }

    func dismiss(_ f: DiagFinding) {
        Diagnostics.dismiss(f)
        HistoryLog.add("Diagnosi problemi", "Eliminato dall'elenco: " + f.title)
        report?.findings.removeAll { $0.key == f.key }
        dismissedCount = Diagnostics.dismissedCount
        status = "«\(f.title)» eliminato. Ricomparirà solo se il problema si ripresenta."
    }

    func restore() {
        Diagnostics.restoreDismissed()
        analyze()
        status = "Problemi eliminati rimessi nell'elenco."
    }

    func clearReports() {
        guard Dialog.confirm("Svuota i rapporti di crash",
            "I rapporti di crash e blocco della tua cartella (~/Library/Logs/DiagnosticReports) verranno spostati nel Cestino e la diagnosi ripartirà da zero: da adesso vedrai solo i problemi nuovi.\n\nPrima TurboMac ne salva una copia di sicurezza in uno zip nella sua cartella dati.\n\nAttenzione: i problemi non spariscono davvero; se una causa non è risolta, i rapporti torneranno.",
            ok: "Svuota", destructive: true) else { return }
        output.run("Svuotamento dei rapporti di crash") { log in
            let ok = await Diagnostics.clearReports(log: log)
            HistoryLog.add("Diagnosi problemi", ok ? "Rapporti di crash svuotati (copia di sicurezza salvata)" : "Svuotamento dei rapporti non riuscito")
            await MainActor.run { DiagModel.shared.analyze() }
        }
    }

    func fix(_ fx: DiagFix) {
        switch fx.action {
        case .url(let u): openURL(u)
        case .app(let p): openApp(p)
        case .page(let p): AppState.shared.go(p)
        case .search(let q): searchOnline(q)
        case .reveal(let p): revealInFinder(p)
        case .safeMode:
            let apple = SystemInfo.isAppleSilicon
            Dialog.info("Avviare in modalità sicura",
                (apple
                 ? "Sui Mac con chip Apple:\n1. Spegni il Mac.\n2. Tieni premuto il tasto di accensione finché compare «Caricamento opzioni di avvio».\n3. Seleziona il disco di avvio.\n4. Tieni premuto il tasto Maiuscole (⇧) e fai clic su «Continua in modalità sicura»."
                 : "Sui Mac con processore Intel:\n1. Riavvia il Mac.\n2. Tieni premuto subito il tasto Maiuscole (⇧) finché compare la finestra di login.")
                + "\n\nIn modalità sicura macOS controlla il disco e non carica le estensioni di terze parti: se il problema sparisce, la causa è un programma installato. Per uscire basta riavviare normalmente.")
        }
    }
}

struct DiagnosticsView: View {
    @ObservedObject var m = DiagModel.shared

    var body: some View {
        Page(title: "Diagnosi problemi",
             subtitle: "Legge i rapporti di crash, blocchi e spegnimenti anomali di macOS e li spiega in parole semplici, con le soluzioni.",
             output: m.output) {
            Card {
                HStack(spacing: 10) {
                    Picker("", selection: $m.days) {
                        Text("Ultimi 7 giorni").tag(7)
                        Text("Ultimi 30 giorni").tag(30)
                    }
                    .pickerStyle(.segmented).frame(width: 280)
                    .onChange(of: m.days) { _ in m.analyze() }
                    Button("Analizza") { m.analyze() }.primary().disabled(m.scanning)
                    Spacer()
                    if m.dismissedCount > 0 {
                        Button(m.dismissedCount == 1 ? "Ripristina 1 problema eliminato" : "Ripristina \(m.dismissedCount) problemi eliminati") { m.restore() }.secondary()
                    }
                    Button("Svuota i rapporti di crash…") { m.clearReports() }.secondary(T.warn).disabled(m.scanning || m.output.running)
                }
                HStack(spacing: 8) {
                    if m.scanning { ProgressView().controlSize(.small) }
                    Sub(m.status)
                }
            }

            if let r = m.report {
                Card(accentBar: r.grave > 0 ? T.danger : (r.warn > 0 ? T.warn : T.ok)) {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: r.grave > 0 ? "exclamationmark.octagon.fill" : (r.warn > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill"))
                            .font(.system(size: 28)).foregroundColor(r.grave > 0 ? T.danger : (r.warn > 0 ? T.warn : T.ok))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.verdict).font(.system(size: 18, weight: .semibold)).foregroundColor(T.text)
                            Sub("Ultimi \(r.days) giorni: " + (r.grave == 1 ? "1 problema grave" : "\(r.grave) problemi gravi") + ", \(r.warn) da controllare"
                                + (r.harmless > 0 ? ", \(Fmt.num(r.harmless)) segnalazioni innocue che puoi ignorare." : ".") + " I problemi sono ordinati dal più importante.")
                            if !r.logChecked {
                                HStack {
                                    Sub("Spegnimenti e riavvii anomali: non ancora controllati (la lettura del registro di sistema richiede circa un minuto).", color: T.sub, size: 12)
                                    Button("Controlla ora") { m.analyze(withLog: true) }.secondary().disabled(m.scanning)
                                }
                            } else {
                                Sub("Registro di sistema controllato: spegnimenti e riavvii anomali inclusi.", color: T.ok, size: 12)
                            }
                        }
                    }
                }

                let main = r.findings.filter { $0.severity != .innocuo }
                let harmless = r.findings.filter { $0.severity == .innocuo }
                ForEach(main) { f in FindingCard(f: f, m: m) }
                if !harmless.isEmpty {
                    SectionTitle(text: "Segnalazioni innocue", detail: "Messaggi automatici di macOS che non indicano un guasto: puoi ignorarli.")
                    ForEach(harmless) { f in FindingCard(f: f, m: m) }
                }
                if r.findings.isEmpty {
                    Card { Sub("Nessun crash, blocco o spegnimento anomalo nel periodo scelto.") }
                }
            }
        }
        .onAppear { m.appear() }
    }
}

struct FindingCard: View {
    let f: DiagFinding
    @ObservedObject var m: DiagModel

    var body: some View {
        Card(accentBar: f.severity.tone.color) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: f.icon).font(.system(size: 18)).foregroundColor(f.severity.tone.color).frame(width: 24)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(f.title).font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                        Badge(text: f.severity.text, color: f.severity.tone.color)
                        Spacer()
                        Button("Elimina") { m.dismiss(f) }.secondary()
                            .help("Nasconde il problema; ricompare solo se si ripresenta.")
                    }
                    Text(f.whenText).font(.system(size: 11.5)).foregroundColor(T.sub)
                    Explain(what: f.meaning, benefit: f.cause, whatLabel: "Cosa significa: ", benefitLabel: "Causa probabile: ")
                    if !f.details.isEmpty {
                        Text(f.details.map { "• " + $0 }.joined(separator: "\n")).font(.system(size: 12)).foregroundColor(T.sub)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if !f.fixes.isEmpty {
                        Flow {
                            Text("Soluzioni proposte:").font(.system(size: 12, weight: .semibold)).foregroundColor(T.text).padding(.top, 5)
                            ForEach(f.fixes) { fx in Button(fx.title) { m.fix(fx) }.secondary() }
                        }
                    }
                    if !f.sample.isEmpty {
                        DisclosureGroup(isExpanded: Binding(get: { m.expanded.contains(f.key) },
                                                            set: { v in if v { m.expanded.insert(f.key) } else { m.expanded.remove(f.key) } })) {
                            Text(f.sample).font(T.mono).foregroundColor(T.sub).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8).background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
                        } label: {
                            Text("Dettagli tecnici").font(.system(size: 12)).foregroundColor(T.sub)
                        }
                    }
                }
            }
        }
    }
}
