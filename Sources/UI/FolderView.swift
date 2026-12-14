import SwiftUI

extension Tone {
    var color: Color {
        switch self {
        case .ok: return T.ok
        case .warn: return T.warn
        case .danger: return T.danger
        case .accent: return T.accent
        case .neutral: return T.sub
        }
    }
}

@MainActor
final class FolderModel: ObservableObject {
    static let shared = FolderModel()
    @Published var path = Files.home + "/Downloads"
    @Published var report: FolderReport?
    @Published var scanning = false
    @Published var status = ""
    @Published var canUndo = FolderAnalyzer.lastOrganize != nil
    private var token: CancelToken?

    init() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--analizza"), i + 1 < a.count {
            path = a[i + 1]
            Task { @MainActor in self.analyze() }
        }
    }

    func pick() {
        if let u = Dialog.pickFolder("Scegli la cartella da analizzare", start: URL(fileURLWithPath: path), prompt: "Analizza") {
            path = u.path
            analyze()
        }
    }

    func quick(_ sub: String) {
        path = Files.home + "/" + sub
        analyze()
    }

    func analyze(_ p: String? = nil) {
        if let p = p { path = p }
        guard !scanning else { return }
        guard Files.isDir(path) else { status = "La cartella non esiste."; return }
        scanning = true
        status = "Analisi in corso…"
        let t = CancelToken()
        token = t
        let root = path
        Task {
            let r = await Task.detached { () -> FolderReport in
                FolderAnalyzer.analyze(root, cancel: t) { msg in Task { @MainActor in FolderModel.shared.status = msg } }
            }.value
            self.report = r
            self.scanning = false
            self.status = r.cancelled
                ? "Analisi annullata: i risultati sono parziali."
                : "Analizzati \(Fmt.num(r.fileCount)) file in \(Files.tilde(r.root))."
            self.canUndo = FolderAnalyzer.lastOrganize != nil
        }
    }

    func cancel() { token?.cancel() }

    func run(_ s: Suggestion) {
        guard let r = report else { return }
        switch s.kind {
        case .info: return
        case .trashDuplicates, .trashFiles:
            let list = s.paths.prefix(8).map { "• " + Files.tilde($0) }.joined(separator: "\n") + (s.paths.count > 8 ? "\n… e altri \(s.paths.count - 8)" : "")
            guard Dialog.confirm(s.actionLabel,
                "Verranno spostati nel Cestino \(Fmt.plural(s.paths.count, "file", "file")) (\(Fmt.bytes(s.bytes))):\n\n\(list)\n\nPotrai recuperarli dal Cestino finché non lo svuoti.",
                ok: "Sposta nel Cestino") else { return }
            let res = Files.trashAll(s.paths)
            HistoryLog.add("Analisi cartella", "\(Files.tilde(r.root)): \(res.ok) file nel Cestino (\(Fmt.bytes(res.bytes)))" + (res.failed > 0 ? ", \(res.failed) non spostati" : ""))
            status = "Spostati nel Cestino \(Fmt.plural(res.ok, "file", "file")) (\(Fmt.bytes(res.bytes)))" + (res.failed > 0 ? "; \(res.failed) non spostati." : ".")
        case .removeEmptyFolders:
            guard Dialog.confirm("Cartelle vuote",
                "Verranno spostate nel Cestino \(Fmt.plural(s.paths.count, "cartella vuota", "cartelle vuote")). Non contengono file.",
                ok: "Sposta nel Cestino") else { return }
            let res = FolderAnalyzer.removeEmptyFolders(s.paths)
            HistoryLog.add("Analisi cartella", "\(Files.tilde(r.root)): \(res.ok) cartelle vuote nel Cestino")
            status = "\(Fmt.plural(res.ok, "cartella vuota spostata", "cartelle vuote spostate")) nel Cestino."
        case .organize:
            let byFolder = Dictionary(grouping: s.moves) { ($0.targetDir as NSString).lastPathComponent }
            let summary = byFolder.sorted { $0.value.count > $1.value.count }.map { "• \($0.key): \($0.value.count) file" }.joined(separator: "\n")
            guard Dialog.confirm("Riorganizza per tipo",
                "I \(s.moves.count) file sparsi in «\((r.root as NSString).lastPathComponent)» verranno spostati in queste sottocartelle:\n\n\(summary)\n\nNessun file viene cancellato. Puoi annullare con «Annulla l'ultima riorganizzazione».",
                ok: "Riorganizza") else { return }
            let res = FolderAnalyzer.organize(root: r.root, moves: s.moves)
            HistoryLog.add("Analisi cartella", "Riorganizzati per tipo \(res.ok) file in \(Files.tilde(r.root))")
            status = "Riorganizzati \(Fmt.plural(res.ok, "file", "file"))." + (res.failed > 0 ? " \(res.failed) non spostati." : "")
        }
        analyze()
    }

    func undo() {
        guard let log = FolderAnalyzer.lastOrganize else { return }
        guard Dialog.confirm("Annulla l'ultima riorganizzazione",
            "I \(log.moves.count) file spostati il \(Fmt.when(log.date)) in «\(Files.tilde(log.root))» torneranno dove erano.",
            ok: "Rimetti a posto") else { return }
        let res = FolderAnalyzer.undoOrganize()
        HistoryLog.add("Analisi cartella", "Annullata la riorganizzazione di \(Files.tilde(log.root)): \(res.ok) file rimessi a posto")
        status = "\(Fmt.plural(res.ok, "file rimesso", "file rimessi")) a posto." + (res.failed > 0 ? " \(res.failed) non trovati." : "")
        canUndo = false
        analyze(log.root)
    }

    func trashOne(_ f: FileItem) {
        guard let r = report else { return }
        if r.isProtected {
            Dialog.info("Cartella protetta", "Questa è una cartella di sistema: TurboMac non sposta file da qui. Se sei sicuro, usa il Finder («Mostra»).")
            return
        }
        guard Dialog.confirm("Nel Cestino", "Spostare nel Cestino «\(f.name)» (\(Fmt.bytes(f.size)))?\n\n\(Files.tilde(f.path))", ok: "Sposta nel Cestino") else { return }
        do {
            try Files.trash(f.path)
            HistoryLog.add("Analisi cartella", "Nel Cestino: \(Files.tilde(f.path)) (\(Fmt.bytes(f.size)))")
            status = "«\(f.name)» spostato nel Cestino."
            report?.largest.removeAll { $0.path == f.path }
            for i in (report?.duplicates.indices ?? 0..<0) { report?.duplicates[i].files.removeAll { $0.path == f.path } }
            report?.duplicates.removeAll { $0.files.count < 2 }
        } catch {
            status = "Non è stato possibile spostare «\(f.name)»: \(error.localizedDescription)"
        }
    }
}

struct FolderView: View {
    @ObservedObject var m = FolderModel.shared

    var body: some View {
        Page(title: "Analisi cartella",
             subtitle: "Scegli una cartella: TurboMac trova duplicati, file più pesanti e disordine, e ti suggerisce come riorganizzarla.") {
            Card {
                Explain(what: "un'unica scansione che misura i tipi di file, le sottocartelle più pesanti, i file più grandi e i duplicati (confrontando il contenuto, non il nome).",
                        benefit: "niente viene toccato senza conferma. Le eliminazioni vanno nel Cestino e la riorganizzazione si può annullare.",
                        benefitLabel: "Sicurezza: ")
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundColor(T.accent)
                    Text(Files.tilde(m.path)).font(.system(size: 13, weight: .medium)).foregroundColor(T.text)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Sfoglia…") { m.pick() }.secondary().disabled(m.scanning)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(T.cardHi))
                HStack(spacing: 6) {
                    Text("Rapido:").font(.system(size: 12)).foregroundColor(T.sub)
                    ForEach([("Download", "Downloads"), ("Documenti", "Documents"), ("Scrivania", "Desktop"), ("Immagini", "Pictures"), ("Filmati", "Movies")], id: \.1) { label, dir in
                        Button(label) { m.quick(dir) }.secondary().disabled(m.scanning)
                    }
                    Spacer()
                    if m.scanning {
                        Button("Annulla") { m.cancel() }.secondary(T.danger)
                    } else {
                        Button("Analizza cartella") { m.analyze() }.primary()
                    }
                }
                HStack(spacing: 8) {
                    if m.scanning { ProgressView().controlSize(.small) }
                    if !m.status.isEmpty { Sub(m.status) }
                    Spacer()
                    if m.canUndo && !m.scanning {
                        Button("Annulla l'ultima riorganizzazione") { m.undo() }.secondary(T.warn)
                    }
                }
            }
            if let r = m.report { ReportView(r: r, m: m) }
        }
    }
}

struct ReportView: View {
    let r: FolderReport
    @ObservedObject var m: FolderModel

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            Stat(label: "Spazio totale", value: Fmt.bytes(r.totalBytes))
            Stat(label: "File", value: Fmt.num(r.fileCount))
            Stat(label: "Duplicati recuperabili", value: Fmt.bytes(r.duplicateWaste), color: r.duplicateWaste > 0 ? T.warn : T.text)
            Stat(label: "Sottocartelle", value: Fmt.num(r.folderCount))
        }

        SectionTitle(text: "Suggerimenti")
        ForEach(r.suggestions) { s in
            Card(accentBar: s.tone.color) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: s.icon).font(.system(size: 18)).foregroundColor(s.tone.color).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.title).font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                        Sub(s.detail)
                    }
                    Spacer()
                    if s.hasAction {
                        Button(s.actionLabel) { m.run(s) }.primary().disabled(m.scanning)
                    }
                }
            }
        }

        HStack(alignment: .top, spacing: 12) {
            Card {
                Text("Tipi di file").font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                ForEach(r.categories) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Image(systemName: c.icon).foregroundColor(Color(hex: c.colorHex)).frame(width: 18)
                            Text(c.name).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.text)
                            Spacer()
                            Text(Fmt.bytes(c.bytes)).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.text)
                        }
                        Bar(value: c.percent, color: Color(hex: c.colorHex), height: 5)
                        Text("\(Fmt.num(c.count)) file  •  \(Fmt.d1(c.percent))%").font(.system(size: 11)).foregroundColor(T.sub)
                    }
                    .padding(.top, 4)
                }
            }
            Card {
                Text("Sottocartelle più pesanti").font(.system(size: 14, weight: .semibold)).foregroundColor(T.text)
                if r.subfolders.isEmpty { Sub("Nessuna sottocartella con file.") }
                ForEach(r.subfolders) { f in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(f.name).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.text).lineLimit(1)
                            Spacer()
                            Text(Fmt.bytes(f.bytes)).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.text)
                            Button("Analizza") { m.analyze(f.path) }.secondary().disabled(m.scanning)
                        }
                        Bar(value: f.percent, color: T.accent, height: 5)
                        Text("\(Fmt.num(f.files)) file  •  \(Fmt.d1(f.percent))% della cartella").font(.system(size: 11)).foregroundColor(T.sub)
                    }
                    .padding(.top, 4)
                }
            }
        }

        SectionTitle(text: "File più grandi")
        Card(padding: 8) {
            ForEach(Array(r.largest.enumerated()), id: \.element.id) { i, f in
                if i > 0 { Rectangle().fill(T.line).frame(height: 1) }
                FileRow(f: f, m: m, note: nil)
            }
            if r.largest.isEmpty { Sub("Nessun file.").padding(8) }
        }

        if !r.duplicates.isEmpty {
            SectionTitle(text: "Duplicati", detail: "Per ogni gruppo la prima riga è la copia più vecchia, quella che TurboMac propone di tenere.")
            ForEach(r.duplicates.prefix(60)) { g in
                Card(padding: 8) {
                    Text("\(g.files.count) copie da \(Fmt.bytes(g.size)) — recuperabili \(Fmt.bytes(g.waste))")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.warn).padding(.horizontal, 8).padding(.top, 4)
                    ForEach(Array(g.files.enumerated()), id: \.element.id) { i, f in
                        FileRow(f: f, m: m, note: i == 0 ? "da tenere" : nil)
                    }
                }
            }
            if r.duplicates.count > 60 { Sub("… e altri \(r.duplicates.count - 60) gruppi (usa il suggerimento in alto per spostarli tutti).") }
        }
    }
}

struct Stat: View {
    let label: String
    let value: String
    var color: Color = T.text
    var body: some View {
        Card(padding: 14) {
            Text(label).font(.system(size: 12)).foregroundColor(T.sub)
            Text(value).font(.system(size: 22, weight: .bold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

struct FileRow: View {
    let f: FileItem
    @ObservedObject var m: FolderModel
    let note: String?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: FolderAnalyzer.category(of: f.name).icon).foregroundColor(T.sub).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(f.name).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.text).lineLimit(1).truncationMode(.middle)
                    if let n = note { Badge(text: n, color: T.ok) }
                }
                Text(Files.tilde((f.path as NSString).deletingLastPathComponent) + "  •  " + Fmt.date(f.modified, "dd/MM/yyyy"))
                    .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.bytes(f.size)).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.text)
            Button("Mostra") { revealInFinder(f.path) }.secondary()
            Button("Nel Cestino") { m.trashOne(f) }.secondary(T.danger).disabled(m.scanning)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}
