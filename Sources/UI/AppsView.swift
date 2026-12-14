import SwiftUI
import AppKit

@MainActor
final class AppsModel: ObservableObject {
    static let shared = AppsModel()
    @Published var apps: [InstalledApp] = []
    @Published var loading = false
    @Published var search = ""
    @Published var sort = 0       // 0 nome, 1 dimensione, 2 ultimo uso
    @Published var status = ""
    let output = OutputModel()
    private var loaded = false

    func appear() { if !loaded { reload() } }

    func reload() {
        loaded = true
        loading = true
        Task {
            let list = await Task.detached { AppsManager.list() }.value
            apps = list
            loading = false
            status = "\(apps.count) app in Applicazioni. Calcolo delle dimensioni…"
            // Dimensioni in sottofondo, a gruppi.
            let paths = list.map(\.path)
            for chunk in stride(from: 0, to: paths.count, by: 12).map({ Array(paths[$0..<min($0 + 12, paths.count)]) }) {
                let sizes = await Task.detached { chunk.map { ($0, Files.sizeOf($0)) } }.value
                for (p, s) in sizes { if let i = apps.firstIndex(where: { $0.path == p }) { apps[i].size = s } }
            }
            let total = apps.compactMap(\.size).reduce(0, +)
            status = "\(apps.count) app, \(Fmt.bytes(total)) in tutto."
        }
    }

    var visible: [InstalledApp] {
        let q = search.trimmingCharacters(in: .whitespaces)
        var l = q.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.bundleId.localizedCaseInsensitiveContains(q) }
        switch sort {
        case 1: l.sort { ($0.size ?? 0) > ($1.size ?? 0) }
        case 2: l.sort { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        default: break
        }
        return l
    }

    func trash(_ a: InstalledApp) {
        if a.isApple && a.path.hasPrefix("/Applications") && !a.fromAppStore {
            Dialog.info("App di sistema", "«\(a.name)» fa parte di macOS e non si può rimuovere.")
            return
        }
        if let run = AppsManager.isRunning(a) {
            guard Dialog.confirm("«\(a.name)» è aperta", "Per spostarla nel Cestino bisogna prima chiuderla. Chiuderla adesso? Salva prima eventuali documenti aperti.", ok: "Chiudi l'app") else { return }
            run.terminate()
            Thread.sleep(forTimeInterval: 1.5)
            if !run.isTerminated {
                Dialog.info("L'app è ancora aperta", "«\(a.name)» non si è chiusa (forse chiede di salvare). Chiudila e riprova.")
                return
            }
        }
        let left = AppsManager.leftovers(a)
        var msg = "«\(a.name)» \(a.version.isEmpty ? "" : "(versione \(a.version)) ")verrà spostata nel Cestino."
        if let s = a.size { msg += " Occupa \(Fmt.bytes(s))." }
        msg += "\n\nPotrai recuperarla dal Cestino finché non lo svuoti."
        if !left.isEmpty {
            msg += "\n\nAttenzione: nella Libreria restano \(Fmt.plural(left.count, "file residuo", "file residui")) (impostazioni, cache, dati). Dopo ti chiederò se spostare anche quelli."
        }
        guard Dialog.confirm("Sposta nel Cestino", msg, ok: "Sposta nel Cestino") else { return }
        Task {
            let r = await AppsManager.trash(a)
            if !r.ok {
                Dialog.info("Non riuscito", "«\(a.name)» non è stata spostata: \(r.message)")
                return
            }
            HistoryLog.add("App installate", "Nel Cestino: \(a.name) \(a.version)" + (a.size.map { " (\(Fmt.bytes($0)))" } ?? ""))
            apps.removeAll { $0.path == a.path }
            status = "«\(a.name)» spostata nel Cestino."
            let left = AppsManager.leftovers(a)
            guard !left.isEmpty else { return }
            let sizes = left.map { ($0, Files.sizeOf($0)) }
            let total = sizes.reduce(0) { $0 + $1.1 }
            let list = sizes.prefix(12).map { "• \(Files.tilde($0.0)) (\(Fmt.bytes($0.1)))" }.joined(separator: "\n")
            if Dialog.confirm("File residui di «\(a.name)»",
                              "Questi file sono rimasti nella Libreria (\(Fmt.bytes(total))):\n\n\(list)\n\nContengono impostazioni e dati dell'app: spostali nel Cestino solo se non pensi di reinstallarla.",
                              ok: "Sposta anche questi nel Cestino") {
                let t = Files.trashAll(left)
                HistoryLog.add("App installate", "File residui di \(a.name) nel Cestino: \(t.ok) (\(Fmt.bytes(t.bytes)))")
                status = "«\(a.name)» e \(Fmt.plural(t.ok, "file residuo", "file residui")) spostati nel Cestino."
            }
        }
    }

    func saveList() {
        let usb = ReinstallBackup.externalVolumes()
        var start = URL(fileURLWithPath: Files.home + "/Desktop")
        var hint = "Scegli dove salvare la cartella con l'elenco dei programmi."
        if let u = usb.first {
            start = URL(fileURLWithPath: u)
            hint += " Consigliato: la chiavetta «\((u as NSString).lastPathComponent)»."
        } else {
            hint += " Meglio una chiavetta USB: collegala prima di continuare."
        }
        guard let dir = Dialog.pickFolder(hint, start: start, prompt: "Salva qui") else { return }
        output.run("Salvataggio dell'elenco dei programmi") { log in
            let r = try await ReinstallBackup.create(parent: dir.path, log: log)
            log("")
            log("Fatto: \(r.apps) app nell'elenco" + (r.brewEntries > 0 ? ", \(r.brewEntries) voci nel Brewfile per la reinstallazione automatica." : ". Reinstallazione automatica non disponibile (Homebrew non installato)."))
            HistoryLog.add("App installate", "Elenco programmi salvato in \(Files.tilde(r.folder)) (\(r.apps) app)")
            await MainActor.run { revealInFinder(r.folder) }
        }
    }

    func reinstall() {
        guard let dir = Dialog.pickFolder("Scegli la cartella «TurboMac - Programmi installati…» salvata prima della formattazione.", prompt: "Usa questa") else { return }
        let brewfile = dir.path + "/" + ReinstallBackup.brewfile
        guard Files.exists(brewfile) else {
            Dialog.info("Brewfile non trovato",
                        "In questa cartella non c'è il Brewfile: l'elenco è stato creato senza Homebrew, quindi la reinstallazione automatica non è disponibile.\n\nApri «Programmi-installati.html» e reinstalla le app a mano (il link «Cerca» aiuta a trovarle).")
            if Files.exists(dir.path + "/Programmi-installati.html") { NSWorkspace.shared.open(URL(fileURLWithPath: dir.path + "/Programmi-installati.html")) }
            return
        }
        guard Dialog.confirm("Reinstalla i programmi",
                             "Si aprirà il Terminale con la reinstallazione automatica: se manca, prima verrà installato Homebrew (dal sito ufficiale brew.sh), poi tutti i programmi del Brewfile nell'ultima versione.\n\nServe Internet e può richiedere molto tempo; alcune app chiederanno la password del Mac.",
                             ok: "Avvia nel Terminale") else { return }
        var script = dir.path + "/" + ReinstallBackup.script
        if !Files.exists(script) {
            script = NSTemporaryDirectory() + "TurboMac-reinstalla.command"
            let text = ReinstallBackup.commandScript().replacingOccurrences(of: "$(dirname \"$0\")/Brewfile", with: brewfile)
                .replacingOccurrences(of: "cd \"$(dirname \"$0\")\"", with: "cd \(Shell.quote(dir.path))")
            try? text.write(toFile: script, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        }
        NSWorkspace.shared.open([URL(fileURLWithPath: script)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                configuration: NSWorkspace.OpenConfiguration())
        HistoryLog.add("App installate", "Avviata la reinstallazione da \(Files.tilde(dir.path))")
    }
}

struct AppsView: View {
    @ObservedObject var m = AppsModel.shared

    var body: some View {
        Page(title: "App installate", subtitle: "Trova le app che non usi più e rimuovile, oppure salva l'elenco prima di formattare.", output: m.output) {
            Card {
                Explain(what: "«Sposta nel Cestino» toglie l'app da Applicazioni; poi ti mostra i file residui nella Libreria e ti chiede se spostare anche quelli.",
                        benefit: "recuperi spazio su disco ed elimini avvii automatici e servizi che l'app si portava dietro.")
            }
            Card(accentBar: T.accent) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "externaldrive.badge.checkmark").font(.system(size: 26)).foregroundColor(T.accent).frame(width: 34)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Devi formattare il Mac? Salva l'elenco dei programmi").font(.system(size: 15, weight: .semibold)).foregroundColor(T.text)
                        Sub("Crea una cartella (meglio su chiavetta USB) con l'elenco di tutte le app in HTML e CSV, il Brewfile e uno script che dopo la formattazione reinstalla da solo i programmi di Homebrew, più una copia di TurboMac.")
                        if Shell.which("brew") == nil {
                            Sub("Homebrew non è installato: l'elenco si crea comunque, ma la reinstallazione automatica non sarà disponibile.", color: T.warn)
                        }
                        HStack {
                            Button("Salva elenco programmi…") { m.saveList() }.primary().disabled(m.output.running)
                            Button("Reinstalla da un elenco salvato…") { m.reinstall() }.secondary()
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Picker("Ordina", selection: $m.sort) {
                    Text("Per nome").tag(0)
                    Text("Per dimensione").tag(1)
                    Text("Meno usate").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 330)
                Spacer()
                Button("Aggiorna") { m.reload() }.secondary()
            }
            HStack {
                if m.loading { ProgressView().controlSize(.small) }
                Sub(m.status)
            }

            Card(padding: 6) {
                let list = m.visible
                ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                    if i > 0 { Rectangle().fill(T.line).frame(height: 1) }
                    AppRow(a: a, m: m)
                }
                if list.isEmpty && !m.loading { Sub("Nessuna app trovata.").padding(10) }
            }
        }
        .searchable(text: $m.search, placement: .toolbar, prompt: "Cerca un'app")
        .onAppear { m.appear() }
    }
}

struct AppRow: View {
    let a: InstalledApp
    @ObservedObject var m: AppsModel
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundColor(T.text)
                    Badge(text: a.source, color: a.fromAppStore ? T.accent : (a.isApple ? T.sub : T.ok))
                }
                Text([a.version.isEmpty ? nil : "Versione \(a.version)",
                      a.lastUsed.map { "usata l'ultima volta il " + Fmt.date($0, "dd/MM/yyyy") } ?? "mai aperta di recente"]
                        .compactMap { $0 }.joined(separator: "  •  "))
                    .font(.system(size: 11.5)).foregroundColor(T.sub)
            }
            Spacer()
            Text(a.size.map { Fmt.bytes($0) } ?? "…").font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.text)
            Button("Mostra") { revealInFinder(a.path) }.secondary()
            Button("Sposta nel Cestino") { m.trash(a) }.secondary(T.danger)
                .disabled(a.isApple && !a.fromAppStore && a.path.hasPrefix("/Applications"))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}
