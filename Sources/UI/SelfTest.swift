import Foundation
import AppKit
import SwiftUI

// Prove del motore senza interfaccia, solo su cartelle di prova:
//   TurboMac --prova-cartella <cartella di prova>
enum SelfTest {
    @MainActor
    static func runIfRequested() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--prova-cartella"), i + 1 < a.count { folder(a[i + 1]); exit(0) }
        if let i = a.firstIndex(of: "--prova-pulizia"), i + 1 < a.count {
            let dir = a[i + 1]
            print("== Categorie reali (sola lettura):")
            for c in Cleaner.categories() {
                let s = Cleaner.scan(c)
                print("   \(c.defaultOn ? "[x]" : "[ ]") \(c.title) [\(c.risk.rawValue)]: \(s.readable ? Fmt.bytes(s.size) : "non leggibile"), \(s.count) elementi")
            }
            print("   Stima Home: \(Fmt.bytes(Cleaner.estimateJunk()))")
            let test = CleanCategory(id: "test", title: "Prova", icon: "", what: "", benefit: "", risk: .sicuro, defaultOn: true,
                                     collect: { Files.children(dir) })
            let s = Cleaner.scan(test)
            print("== Cartella di prova: \(s.count) elementi, \(Fmt.bytes(s.size))")
            Task {
                let r = await Cleaner.clean(test, s) { print("   " + $0) }
                print("-- risultato: \(r.ok) ok, \(r.failed) errori; rimasti: \(Files.children(dir).count)")
                exit(0)
            }
            return
        }
        if a.contains("--prova-avvio") {
            let label = "it.christian.turbomac.prova"
            let path = StartupScanner.userAgents + "/\(label).plist"
            let plist: [String: Any] = ["Label": label, "ProgramArguments": ["/usr/bin/true"], "RunAtLoad": false, "StartInterval": 86400]
            try? FileManager.default.createDirectory(atPath: StartupScanner.userAgents, withIntermediateDirectories: true)
            (plist as NSDictionary).write(toFile: path, atomically: true)
            print("== Servizi trovati (non Apple):")
            for i in StartupScanner.launchItems() { print("   [\(i.enabled ? "on " : "off")] \(i.kindText): \(i.name) — \(i.vendor) — \(i.trigger)") }
            print("   Conteggio Home: \(StartupScanner.enabledCount())")
            Task {
                guard let item = StartupScanner.launchItems().first(where: { $0.label == label }) else { print("ERRORE: prova non trovata"); exit(1) }
                let d = await StartupScanner.disable(item)
                let after = StartupScanner.launchItems().first(where: { $0.label == label })
                print("-- disattiva: \(d.ok) \(d.message); plist originale presente? \(Files.exists(path)); in elenco come disattivato? \(after?.enabled == false)")
                if let a2 = after {
                    let e = await StartupScanner.enable(a2)
                    print("-- riattiva: \(e.ok) \(e.message); plist presente? \(Files.exists(path)); registro vuoto? \(!StartupScanner.records().contains { $0.label == label })")
                }
                _ = await Shell.runAsync("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
                try? Files.trash(path)
                print("-- pulizia prova: plist nel Cestino? \(!Files.exists(path))")
                exit(0)
            }
            return
        }
        if a.contains("--prova-varie") {
            Task {
                // Ottimizzazioni su un dominio di prova (non tocca le impostazioni vere).
                let dom = "it.christian.turbomac.prova"
                Shell.run("/usr/bin/defaults", ["write", dom, "valore", "-float", "0.5"])
                let t = Tweak(id: "prova", category: "Prova", title: "Prova", what: "", benefit: "", risk: .sicuro, recommended: false,
                              writes: [PrefWrite(domain: dom, key: "valore", type: "float", value: "0"),
                                       PrefWrite(domain: dom, key: "nuovo", type: "bool", value: "1")], restart: [])
                print("== Ottimizzazioni: attiva prima? \(TweakCatalog.isOn(t))")
                print("   applica: \(TweakCatalog.apply(t)); attiva? \(TweakCatalog.isOn(t)); valore=\(TweakCatalog.read(t.writes[0]) ?? "nil")")
                print("   ripristina: \(TweakCatalog.revert(t)); valore=\(TweakCatalog.read(t.writes[0]) ?? "nil") (atteso 0.5), nuovo=\(TweakCatalog.read(t.writes[1]) ?? "assente")")
                Shell.run("/usr/bin/defaults", ["delete", dom])
                print("   stato reale (sola lettura): " + TweakCatalog.all.map { "\($0.id)=\(TweakCatalog.isOn($0) ? "on" : "off")" }.joined(separator: " "))
                print("== Rete:")
                for item in ActionCatalog.network().prefix(2) { try? await item.run { print("   " + $0) } }
                print("== Aggiornamenti macOS:")
                let u = await MacUpdates.check()
                print("   " + (u.map { $0.isEmpty ? "nessuno" : $0.map { "\($0.title) \($0.size) riavvio=\($0.restart)" }.joined(separator: "; ") } ?? "controllo non riuscito"))
                print("== Verifica disco:")
                try? await ActionCatalog.repair()[0].run { print("   " + $0) }
                exit(0)
            }
            return
        }
        if a.contains("--prova-extra") {
            let b = BatteryMonitor.load()
            print("== Batteria: presente \(b.present), carica \(b.charge)%, in carica \(b.charging), alimentatore \(b.external) \(b.adapterWatts.map { "\($0) W" } ?? "-"), cicli \(b.cycles), condizione \(b.conditionText), capacità \(b.maxCapacity.map { "\($0)%" } ?? "-"), autonomia \(b.minutesLeft.map { "\($0) min" } ?? "-"), risparmio \(b.lowPowerMode)")
            let th = Thermal.read()
            print("== Temperature: chip \(Thermal.format(th.chip)) (max \(Thermal.format(th.chipMax))), SSD \(Thermal.format(th.ssd)), batteria \(Thermal.format(th.battery)), scheda \(Thermal.format(th.board)), stato \(th.stateText), sensori validi \(th.sensors.count)")
            let tm = TimeMachine.status()
            print("== Time Machine: configurato \(tm.configured), dischi \(tm.destinations), ultimo \(tm.latest.map { Fmt.when($0) } ?? "-"), in corso \(tm.running)")
            let ext = ExtensionsScanner.appExtensions()
            print("== Estensioni delle app: \(ext.count)")
            for (k, l) in Dictionary(grouping: ext, by: \.kindText).sorted(by: { $0.key < $1.key }) {
                print("   \(k): " + l.map { "\($0.name) [\($0.parent)]\($0.enabled ? "" : " (disattivata)")" }.joined(separator: "; "))
            }
            let low = ExtensionsScanner.lowLevel()
            print("== Componenti di sistema di terze parti: \(low.count)")
            for l in low { print("   \(l.kind): \(l.name) — \(l.detail)") }
            print("== Impostazioni: barra dei menu \(AppSettings.shared.data.menuBar), promemoria \(AppSettings.shared.data.reminder), all'accesso \(LoginLaunch.isEnabled)")
            exit(0)
        }
        if let i = a.firstIndex(of: "--foto-menu"), i + 1 < a.count {
            let path = a[i + 1]
            MenuStats.shared.start()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                let r = ImageRenderer(content: MenuBarPanel().background(Color(nsColor: .windowBackgroundColor)))
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                exit(0)
            }
            return
        }
        if a.contains("--prova-diagnosi") {
            var r = Diagnostics.analyze(days: 7, includeLog: true) { print("   … " + $0) }
            print("== Diagnosi 7 giorni con registro: \(r.verdict) — \(r.findings.count) voci")
            for f in r.findings { print("   [\(f.severity.text)] \(f.title) — \(f.whenText)") }
            if let first = r.findings.first {
                Diagnostics.dismiss(first)
                r = Diagnostics.analyze(days: 7, includeLog: false) { _ in }
                print("-- dopo Elimina «\(first.title)»: presente? \(r.findings.contains { $0.key == first.key }), eliminati \(Diagnostics.dismissedCount)")
                Diagnostics.restoreDismissed()
                r = Diagnostics.analyze(days: 7, includeLog: false) { _ in }
                print("-- dopo Ripristina: presente? \(r.findings.contains { $0.key == first.key }), eliminati \(Diagnostics.dismissedCount)")
            }
            exit(0)
        }
        if let i = a.firstIndex(of: "--prova-elenco"), i + 1 < a.count {
            let dir = a[i + 1]
            Task {
                do {
                    let r = try await ReinstallBackup.create(parent: dir) { print("   " + $0) }
                    print("== Elenco: \(r.apps) app, brew \(r.brewEntries), copia app \(r.appCopied), nota: \(r.brewNote ?? "-")")
                } catch { print("ERRORE \(error)") }
                exit(0)
            }
        }
    }

    static func folder(_ root: String) {
        func report(_ title: String) -> FolderReport {
            let r = FolderAnalyzer.analyze(root, cancel: CancelToken()) { _ in }
            print("== \(title): \(r.fileCount) file, \(Fmt.bytes(r.totalBytes)), sottocartelle \(r.folderCount), protetta \(r.isProtected)")
            for c in r.categories { print("   tipo \(c.name): \(c.count) file \(Fmt.bytes(c.bytes))") }
            for g in r.duplicates { print("   duplicati \(Fmt.bytes(g.size)): " + g.files.map(\.name).joined(separator: " | ")) }
            for s in r.suggestions { print("   [\(s.hasAction ? "AZIONE" : "info")] \(s.title)") }
            print("   cartelle vuote: \(r.emptyFolders.map { ($0 as NSString).lastPathComponent })")
            return r
        }
        func list() -> [String] { Files.children(root).map { ($0 as NSString).lastPathComponent }.sorted() }
        var r = report("Prima analisi")
        if let org = r.suggestions.first(where: { $0.kind == .organize }) {
            let res = FolderAnalyzer.organize(root: root, moves: org.moves)
            print("-- riorganizzati \(res.ok), errori \(res.failed); contenuto ora: \(list())")
            let u = FolderAnalyzer.undoOrganize()
            print("-- annullato: \(u.ok) rimessi, \(u.failed) errori; contenuto ora: \(list())")
        }
        r = report("Dopo annullamento")
        if let d = r.suggestions.first(where: { $0.kind == .trashDuplicates }) {
            let t = Files.trashAll(d.paths)
            print("-- duplicati nel Cestino: \(t.ok) (\(Fmt.bytes(t.bytes))), errori \(t.failed)")
        }
        if let e = r.suggestions.first(where: { $0.kind == .removeEmptyFolders }) {
            print("-- cartelle vuote nel Cestino: \(FolderAnalyzer.removeEmptyFolders(e.paths))")
        }
        _ = report("Dopo le azioni")
        print("== Protette: ~/Library \(Files.isProtected(Files.home + "/Library")), home \(Files.isProtected(Files.home)), / \(Files.isProtected("/")), ~/Downloads \(Files.isProtected(Files.home + "/Downloads"))")
    }
}
