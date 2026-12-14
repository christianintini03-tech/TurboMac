import Foundation
import CryptoKit

/// Tono di un elemento (la UI lo traduce in colore).
enum Tone { case ok, warn, danger, accent, neutral }

final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
}

struct FileItem: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let size: Int64
    let modified: Date
    var name: String { (path as NSString).lastPathComponent }
}

struct DupGroup: Identifiable {
    let id = UUID()
    let size: Int64
    var files: [FileItem]          // il primo è quello da tenere (il più vecchio)
    var waste: Int64 { size * Int64(max(0, files.count - 1)) }
}

struct CategoryStat: Identifiable {
    var id: String { name }
    let name: String
    let folder: String
    let icon: String
    let colorHex: UInt32
    var count = 0
    var bytes: Int64 = 0
    var percent: Double = 0
}

struct FolderStat: Identifiable {
    var id: String { path }
    let name: String
    let path: String
    var bytes: Int64 = 0
    var files = 0
    var percent: Double = 0
}

enum SuggestionKind { case info, trashDuplicates, organize, trashFiles, removeEmptyFolders }

struct Suggestion: Identifiable {
    let id = UUID()
    var icon: String
    var tone: Tone
    var title: String
    var detail: String
    var kind: SuggestionKind
    var actionLabel = ""
    var paths: [String] = []
    var bytes: Int64 = 0
    var moves: [(file: String, targetDir: String)] = []
    var hasAction: Bool { kind != .info }
}

struct FolderReport {
    var root = ""
    var fileCount = 0
    var folderCount = 0
    var totalBytes: Int64 = 0
    var cancelled = false
    var isProtected = false
    var categories: [CategoryStat] = []
    var subfolders: [FolderStat] = []
    var largest: [FileItem] = []
    var duplicates: [DupGroup] = []
    var emptyFolders: [String] = []
    var suggestions: [Suggestion] = []
    var duplicateWaste: Int64 { duplicates.reduce(0) { $0 + $1.waste } }
}

struct MoveRecord: Codable { let from: String; let to: String }
struct OrganizeLog: Codable { let root: String; let date: Date; let moves: [MoveRecord] }

enum FolderAnalyzer {
    struct Cat { let name: String; let folder: String; let icon: String; let color: UInt32; let ext: [String] }

    static let cats: [Cat] = [
        Cat(name: "Immagini", folder: "Immagini", icon: "photo", color: 0x4C8DFF,
            ext: ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "tif", "tiff", "raw", "cr2", "cr3", "nef", "arw", "dng", "svg", "ico", "psd", "afphoto"]),
        Cat(name: "Video", folder: "Video", icon: "film", color: 0xA78BFA,
            ext: ["mp4", "mkv", "avi", "mov", "wmv", "m4v", "webm", "flv", "mpg", "mpeg", "3gp", "mts"]),
        Cat(name: "Musica e audio", folder: "Musica", icon: "music.note", color: 0xF472B6,
            ext: ["mp3", "wav", "flac", "aac", "m4a", "ogg", "wma", "opus", "aiff", "aif", "caf"]),
        Cat(name: "Documenti", folder: "Documenti", icon: "doc.text", color: 0x34D399,
            ext: ["pdf", "doc", "docx", "xls", "xlsx", "xlsm", "ppt", "pptx", "odt", "ods", "odp", "txt", "rtf", "csv", "md", "epub", "msg", "eml", "pages", "numbers", "key", "xps"]),
        Cat(name: "Archivi compressi", folder: "Archivi", icon: "archivebox", color: 0xFBBF24,
            ext: ["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "cab", "sit", "sitx"]),
        Cat(name: "Installer e immagini disco", folder: "Installer", icon: "shippingbox", color: 0xF87171,
            ext: ["dmg", "pkg", "mpkg", "iso", "img", "exe", "msi", "apk", "app", "xip"]),
        Cat(name: "Progetti e codice", folder: "Codice", icon: "chevron.left.forwardslash.chevron.right", color: 0x22D3EE,
            ext: ["swift", "m", "h", "c", "cpp", "cs", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "java", "kt", "html", "css", "json", "xml", "yml", "yaml", "toml", "sql", "sh", "zsh", "ipynb", "dwg", "dxf", "step", "stp"]),
    ]
    static let other = Cat(name: "Altro", folder: "Altro", icon: "questionmark.folder", color: 0x93A0B4, ext: [])

    static let byExt: [String: Cat] = {
        var d: [String: Cat] = [:]
        for c in cats { for e in c.ext where d[e] == nil { d[e] = c } }
        return d
    }()

    static func category(of path: String) -> Cat {
        byExt[(path as NSString).pathExtension.lowercased()] ?? other
    }

    static let tempExt: Set<String> = ["tmp", "temp", "crdownload", "part", "partial", "download", "opdownload", "bak", "old"]
    static let copyName = try! NSRegularExpression(
        pattern: #"(\(\d+\)$|\s-\s(Copia|Copy)$|\s(copia|copy)(\s\d+)?$|^Copia di |^Copy of )"#, options: [.caseInsensitive])
    static let dupMin: Int64 = 100 * 1024

    static func looksLikeDownloads(_ dir: String) -> Bool {
        let l = dir.lowercased()
        return dir.hasPrefix(Files.home + "/Downloads") || l.contains("download") || l.contains("scaric")
    }

    // MARK: analisi

    static func analyze(_ rootIn: String, cancel: CancelToken, progress: @escaping (String) -> Void) -> FolderReport {
        // Niente standardizingPath: toglierebbe «/private» e i percorsi dell'enumeratore non combacerebbero.
        var root = rootIn
        while root.count > 1 && root.hasSuffix("/") { root.removeLast() }
        let rootDepth = URL(fileURLWithPath: root).pathComponents.count
        var r = FolderReport()
        r.root = root
        r.isProtected = Files.isProtected(root)
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isDirectoryKey,
                                      .isPackageKey, .isSymbolicLinkKey, .isHiddenKey]

        var catStats: [String: CategoryStat] = [:]
        var subs: [String: FolderStat] = [:]
        var bySize: [Int64: [FileItem]] = [:]
        var rootFiles: [FileItem] = []
        var temp: [FileItem] = [], installers: [FileItem] = [], archives: [FileItem] = [], copyNamed: [FileItem] = []
        var oldCount = 0
        var oldBytes: Int64 = 0
        let oldLimit = Calendar.current.date(byAdding: .year, value: -2, to: Date())!
        let installerLimit = Date().addingTimeInterval(-30 * 86400)
        var all: [FileItem] = []
        var dirs: [String] = []

        // Sottocartelle di primo livello (anche quelle vuote).
        for c in Files.children(root) where Files.isDir(c) && !(c as NSString).lastPathComponent.hasPrefix(".") {
            let isPkg = (try? URL(fileURLWithPath: c).resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            if !isPkg { subs[(c as NSString).lastPathComponent] = FolderStat(name: (c as NSString).lastPathComponent, path: c) }
        }

        guard let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                     options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return r }
        for case let url as URL in en {
            if cancel.isCancelled { r.cancelled = true; break }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isSymbolicLink == true { continue }
            let path = url.path
            let isPackage = v.isPackage == true
            if v.isDirectory == true && !isPackage {
                dirs.append(path)
                continue
            }
            let name = url.lastPathComponent
            if name == ".DS_Store" || name == ".localized" { continue }
            let size: Int64 = isPackage ? Files.sizeOf(path) : Int64(v.fileSize ?? 0)
            let mod = v.contentModificationDate ?? Date.distantPast
            let item = FileItem(path: path, size: size, modified: mod)
            r.fileCount += 1
            r.totalBytes += size
            all.append(item)
            if r.fileCount % 1500 == 0 {
                progress("Analisi in corso… \(Fmt.num(r.fileCount)) file (\(Fmt.bytes(r.totalBytes)))")
            }

            let cat = category(of: name)
            var cs = catStats[cat.name] ?? CategoryStat(name: cat.name, folder: cat.folder, icon: cat.icon, colorHex: cat.color)
            cs.count += 1
            cs.bytes += size
            catStats[cat.name] = cs

            let dir = url.deletingLastPathComponent().path
            let comps = url.pathComponents
            if comps.count <= rootDepth + 1 {
                if v.isHidden != true && !name.hasPrefix(".") && !isPackage { rootFiles.append(item) }
            } else {
                let first = comps[rootDepth]
                var fs = subs[first] ?? FolderStat(name: first, path: root + "/" + first)
                fs.bytes += size
                fs.files += 1
                subs[first] = fs
            }

            if !isPackage && size >= dupMin { bySize[size, default: []].append(item) }
            let ext = (name as NSString).pathExtension.lowercased()
            if tempExt.contains(ext) || name.hasPrefix("~$") || name.hasPrefix(".~lock.") { temp.append(item) }
            if ["dmg", "pkg", "mpkg"].contains(ext) && mod < installerLimit && looksLikeDownloads(dir) { installers.append(item) }
            if cat.folder == "Archivi" { archives.append(item) }
            let base = (name as NSString).deletingPathExtension
            if copyName.firstMatch(in: base, range: NSRange(base.startIndex..., in: base)) != nil { copyNamed.append(item) }
            if mod < oldLimit { oldCount += 1; oldBytes += size }
        }

        let total = Double(max(1, r.totalBytes))
        r.categories = catStats.values.map { var c = $0; c.percent = 100 * Double(c.bytes) / total; return c }.sorted { $0.bytes > $1.bytes }
        r.folderCount = subs.count
        r.subfolders = subs.values.filter { $0.bytes > 0 }
            .map { var s = $0; s.percent = 100 * Double(s.bytes) / total; return s }
            .sorted { $0.bytes > $1.bytes }.prefix(15).map { $0 }
        r.largest = Array(all.sorted { $0.size > $1.size }.prefix(25))

        if !cancel.isCancelled {
            progress("Ricerca dei file duplicati…")
            r.duplicates = findDuplicates(bySize, cancel: cancel, progress: progress)
        }
        if !cancel.isCancelled {
            progress("Ricerca delle cartelle vuote…")
            // Dal basso verso l'alto: una cartella che contiene solo cartelle vuote è vuota anche lei.
            var empty = Set<String>()
            for d in dirs.sorted(by: { $0.count > $1.count }) where !cancel.isCancelled {
                guard let entries = try? fm.contentsOfDirectory(atPath: d) else { continue }
                if entries.allSatisfy({ $0 == ".DS_Store" || $0 == ".localized" || empty.contains(d + "/" + $0) }) { empty.insert(d) }
            }
            // Si propongono solo quelle più in alto (spostandole nel Cestino si portano dietro le altre).
            r.emptyFolders = empty.filter { e in !empty.contains((e as NSString).deletingLastPathComponent) }.sorted()
        }
        if cancel.isCancelled { r.cancelled = true }
        buildSuggestions(&r, rootFiles: rootFiles, temp: temp, installers: installers, archives: archives,
                         copyNamed: copyNamed, oldCount: oldCount, oldBytes: oldBytes)
        return r
    }

    /// SHA-256 dei primi `limit` byte (nil = tutto il file).
    static func hash(_ path: String, limit: Int? = nil) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            let chunk = autoreleasepool { h.readData(ofLength: min(1 << 20, remaining)) }
            if chunk.isEmpty { break }
            sha.update(data: chunk)
            remaining -= chunk.count
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Stessa dimensione → stesso hash dei primi 64 KB → stesso hash completo.
    static func findDuplicates(_ bySize: [Int64: [FileItem]], cancel: CancelToken, progress: (String) -> Void) -> [DupGroup] {
        var groups: [DupGroup] = []
        let candidates = bySize.filter { $0.value.count > 1 }
        var done = 0
        for (size, files) in candidates {
            if cancel.isCancelled { break }
            done += 1
            if done % 200 == 0 { progress("Ricerca dei file duplicati… \(Fmt.num(done)) di \(Fmt.num(candidates.count)) gruppi") }
            var quick: [String: [FileItem]] = [:]
            for f in files { if let h = hash(f.path, limit: 65536) { quick[h, default: []].append(f) } }
            for (_, q) in quick where q.count > 1 {
                var full: [String: [FileItem]] = [:]
                if size <= 65536 {
                    full["q"] = q
                } else {
                    for f in q { if let h = hash(f.path) { full[h, default: []].append(f) } }
                }
                for (_, g) in full where g.count > 1 {
                    let sorted = g.sorted { ($0.modified, $0.path.count) < ($1.modified, $1.path.count) }
                    groups.append(DupGroup(size: size, files: sorted))
                }
            }
        }
        return Array(groups.sorted { $0.waste > $1.waste }.prefix(300))
    }

    static func buildSuggestions(_ r: inout FolderReport, rootFiles: [FileItem], temp: [FileItem], installers: [FileItem],
                                 archives: [FileItem], copyNamed: [FileItem], oldCount: Int, oldBytes: Int64) {
        let prot = r.isProtected
        var s: [Suggestion] = []

        if !r.duplicates.isEmpty {
            let copies = r.duplicates.reduce(0) { $0 + $1.files.count - 1 }
            s.append(Suggestion(icon: "doc.on.doc", tone: .danger,
                title: "Sposta nel Cestino \(Fmt.plural(copies, "copia duplicata", "copie duplicate")) e recupera \(Fmt.bytes(r.duplicateWaste))",
                detail: "Ci sono \(Fmt.plural(r.duplicates.count, "gruppo", "gruppi")) di file identici (stesso contenuto, anche se con nome diverso). Per ogni gruppo viene tenuta la copia più vecchia e le altre vanno nel Cestino. Puoi controllarle una per una nella sezione «Duplicati» qui sotto.",
                kind: prot ? .info : .trashDuplicates, actionLabel: "Sposta le copie nel Cestino",
                paths: r.duplicates.flatMap { $0.files.dropFirst().map(\.path) }, bytes: r.duplicateWaste))
        }

        // Riordino dei file sparsi nella cartella principale.
        let loose = rootFiles
        let byFolder = Dictionary(grouping: loose) { category(of: $0.name).folder }
        if loose.count >= 10 && byFolder.keys.filter({ $0 != "Altro" }).count >= 2 {
            var moves: [(String, String)] = []
            for (folder, files) in byFolder {
                for f in files { moves.append((f.path, r.root + "/" + folder)) }
            }
            let summary = byFolder.sorted { $0.value.count > $1.value.count }.map { "\($0.key) (\($0.value.count))" }.joined(separator: ", ")
            s.append(Suggestion(icon: "folder.badge.plus", tone: .accent,
                title: "Riordina \(Fmt.num(moves.count)) file sparsi in sottocartelle per tipo",
                detail: "Nella cartella principale ci sono \(Fmt.num(loose.count)) file mescolati. Proposta: \(summary). I file vengono solo spostati (nessuna cancellazione) e puoi annullare l'operazione con un clic.",
                kind: prot ? .info : .organize, actionLabel: "Riorganizza ora", moves: moves))
        }

        if !installers.isEmpty {
            let b = installers.reduce(0) { $0 + $1.size }
            s.append(Suggestion(icon: "shippingbox", tone: .warn,
                title: "\(Fmt.plural(installers.count, "vecchio installer scaricato", "vecchi installer scaricati")) (\(Fmt.bytes(b)))",
                detail: "File .dmg/.pkg scaricati più di 30 giorni fa: di solito il programma è già installato e l'installer non serve più (si può sempre riscaricare l'ultima versione dal sito ufficiale).",
                kind: prot ? .info : .trashFiles, actionLabel: "Sposta nel Cestino", paths: installers.map(\.path), bytes: b))
        }

        let extracted = archives.filter { a in
            let base = (a.path as NSString).deletingPathExtension.replacingOccurrences(of: ".tar", with: "")
            return Files.isDir(base)
        }
        if !extracted.isEmpty {
            let b = extracted.reduce(0) { $0 + $1.size }
            s.append(Suggestion(icon: "archivebox", tone: .warn,
                title: "\(Fmt.plural(extracted.count, "archivio già estratto", "archivi già estratti")) (\(Fmt.bytes(b)))",
                detail: "Accanto a questi file .zip/.rar/.7z c'è già una cartella con lo stesso nome: il contenuto è stato estratto e l'archivio è probabilmente superfluo.",
                kind: prot ? .info : .trashFiles, actionLabel: "Sposta gli archivi nel Cestino", paths: extracted.map(\.path), bytes: b))
        }

        if !temp.isEmpty {
            let b = temp.reduce(0) { $0 + $1.size }
            s.append(Suggestion(icon: "clock.badge.xmark", tone: .warn,
                title: "\(Fmt.plural(temp.count, "file temporaneo o download interrotto", "file temporanei o download interrotti")) (\(Fmt.bytes(b)))",
                detail: "File .tmp, .crdownload, .part, .download, .bak e file «~$» lasciati da Office: sono residui che si possono eliminare.",
                kind: prot ? .info : .trashFiles, actionLabel: "Sposta nel Cestino", paths: temp.map(\.path), bytes: b))
        }

        if !r.emptyFolders.isEmpty {
            s.append(Suggestion(icon: "folder", tone: .accent,
                title: Fmt.plural(r.emptyFolders.count, "cartella vuota", "cartelle vuote"),
                detail: "Non contengono nulla e rendono più difficile orientarsi: puoi spostarle nel Cestino.",
                kind: prot ? .info : .removeEmptyFolders, actionLabel: "Sposta nel Cestino", paths: r.emptyFolders))
        }

        let huge = r.largest.filter { $0.size >= 1_000_000_000 }
        if !huge.isEmpty {
            s.append(Suggestion(icon: "externaldrive", tone: .accent,
                title: "\(Fmt.plural(huge.count, "file", "file")) oltre 1 GB (\(Fmt.bytes(huge.reduce(0) { $0 + $1.size })))",
                detail: "Video, immagini disco o backup molto grandi: se non li usi spesso conviene spostarli su un disco esterno o su iCloud Drive. Li trovi in «File più grandi».",
                kind: .info))
        }

        if oldCount > 50 && oldBytes > 500_000_000 {
            s.append(Suggestion(icon: "calendar", tone: .accent,
                title: "\(Fmt.num(oldCount)) file non modificati da oltre 2 anni (\(Fmt.bytes(oldBytes)))",
                detail: "Valuta di raccoglierli in una cartella «Archivio» o di spostarli su un disco esterno: libererai spazio e la cartella sarà più ordinata.",
                kind: .info))
        }

        let dupPaths = Set(r.duplicates.flatMap { $0.files.map(\.path) })
        let copies2 = copyNamed.filter { !dupPaths.contains($0.path) }
        if copies2.count >= 5 {
            s.append(Suggestion(icon: "doc.badge.ellipsis", tone: .accent,
                title: "\(Fmt.num(copies2.count)) file con nomi da copia («copia», «(1)», «copy»)",
                detail: "Non sono identici all'originale, quindi sono versioni diverse: controllali e tieni solo quella giusta. Esempi: " + copies2.prefix(3).map(\.name).joined(separator: ", ") + ".",
                kind: .info))
        }

        if let big = r.subfolders.first, big.percent >= 60, r.subfolders.count > 1 {
            s.append(Suggestion(icon: "chart.pie", tone: .accent,
                title: "«\(big.name)» occupa il \(Fmt.pct(big.percent)) dello spazio",
                detail: "Da sola pesa \(Fmt.bytes(big.bytes)): analizzala a parte per capire cosa contiene.", kind: .info))
        }

        if prot {
            s.insert(Suggestion(icon: "lock.shield", tone: .warn, title: "Cartella di sistema: solo analisi",
                detail: "Per sicurezza, nella radice di un disco, nella cartella Inizio e nelle cartelle di sistema, delle applicazioni o della Libreria TurboMac mostra i suggerimenti ma non sposta né elimina nulla in automatico.",
                kind: .info), at: 0)
        }
        if s.isEmpty {
            s.append(Suggestion(icon: "checkmark.seal", tone: .ok, title: "Cartella già in ordine",
                detail: "Nessun duplicato, file temporaneo o disordine evidente.", kind: .info))
        }
        r.suggestions = s
    }

    // MARK: azioni

    static func removeEmptyFolders(_ dirs: [String]) -> (ok: Int, failed: Int) {
        var ok = 0, failed = 0
        // Prima le più profonde.
        for d in dirs.sorted(by: { $0.count > $1.count }) {
            // Ricontrolla al momento: nessun file deve essere comparso nel frattempo.
            guard isEmptyTree(d) else { failed += 1; continue }
            do { try Files.trash(d); ok += 1 } catch { failed += 1 }
        }
        return (ok, failed)
    }

    static func isEmptyTree(_ d: String) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: d) else { return false }
        return entries.allSatisfy { e in
            e == ".DS_Store" || e == ".localized" || (Files.isDir(d + "/" + e) && isEmptyTree(d + "/" + e))
        }
    }

    static let undoFile = "ultima-riorganizzazione.json"

    static func organize(root: String, moves: [(file: String, targetDir: String)]) -> (ok: Int, failed: Int) {
        let fm = FileManager.default
        var done: [MoveRecord] = []
        var failed = 0
        for (file, target) in moves {
            guard fm.fileExists(atPath: file) else { continue }
            do {
                try fm.createDirectory(atPath: target, withIntermediateDirectories: true)
                let dest = uniquePath(target + "/" + (file as NSString).lastPathComponent)
                try fm.moveItem(atPath: file, toPath: dest)
                done.append(MoveRecord(from: file, to: dest))
            } catch { failed += 1 }
        }
        DataDir.writeJSON(undoFile, OrganizeLog(root: root, date: Date(), moves: done))
        return (done.count, failed)
    }

    static var lastOrganize: OrganizeLog? {
        guard let l = DataDir.readJSON(undoFile, as: OrganizeLog.self), !l.moves.isEmpty else { return nil }
        return l
    }

    static func undoOrganize() -> (ok: Int, failed: Int) {
        guard let log = lastOrganize else { return (0, 0) }
        let fm = FileManager.default
        var ok = 0, failed = 0
        var dirs = Set<String>()
        for m in log.moves {
            if fm.fileExists(atPath: m.to) && !fm.fileExists(atPath: m.from) {
                do {
                    try fm.moveItem(atPath: m.to, toPath: m.from)
                    ok += 1
                    dirs.insert((m.to as NSString).deletingLastPathComponent)
                } catch { failed += 1 }
            } else { failed += 1 }
        }
        // Le cartelle create dal riordino, se rimaste vuote, vengono tolte (sono vuote: nessun dato perso).
        for d in dirs {
            let entries = (try? fm.contentsOfDirectory(atPath: d)) ?? ["?"]
            if entries.allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(atPath: d) }
        }
        try? fm.removeItem(at: DataDir.file(undoFile))
        return (ok, failed)
    }

    static func uniquePath(_ path: String) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return path }
        let dir = (path as NSString).deletingLastPathComponent
        let ext = (path as NSString).pathExtension
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var i = 2
        while true {
            let p = dir + "/" + name + " \(i)" + (ext.isEmpty ? "" : "." + ext)
            if !FileManager.default.fileExists(atPath: p) { return p }
            i += 1
        }
    }
}
