import Foundation
import AppKit

// MARK: - Formati italiani

enum Fmt {
    static let it = Locale(identifier: "it_IT")

    private static let intF: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = it
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    private static func dec(_ v: Double, _ digits: Int) -> String {
        let f = NumberFormatter()
        f.locale = it
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: v)) ?? String(format: "%.\(digits)f", v)
    }

    /// Byte in unità decimali, come il Finder: «1,5 GB», «820 MB».
    static func bytes<I: BinaryInteger>(_ b: I) -> String {
        var v = Double(max(0, Int64(b)))
        if v < 1000 { return "\(Int(v)) byte" }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var i = -1
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return dec(v, v >= 100 ? 0 : 1) + " " + units[i]
    }

    /// Memoria RAM in unità binarie, come Apple: «16 GB».
    static func mem<I: BinaryInteger>(_ b: I) -> String {
        let gb = Double(Int64(b)) / 1_073_741_824
        return gb >= 1 ? dec(gb, gb >= 100 ? 0 : 1) + " GB" : dec(gb * 1024, 0) + " MB"
    }

    static func num<I: BinaryInteger>(_ n: I) -> String { intF.string(from: NSNumber(value: Int64(n))) ?? "\(n)" }
    static func pct(_ v: Double) -> String { dec(v, 0) + "%" }
    static func d1(_ v: Double) -> String { dec(v, 1) }

    /// «1 volta», «2 volte».
    static func plural(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "1 \(one)" : "\(num(n)) \(many)"
    }

    static func date(_ d: Date, _ format: String = "dd/MM/yyyy HH:mm") -> String {
        let f = DateFormatter()
        f.locale = it
        f.dateFormat = format
        return f.string(from: d)
    }

    static func when(_ d: Date) -> String { date(d, "dd/MM/yyyy 'alle' HH:mm") }
}

// MARK: - Cartella dati

enum DataDir {
    static let url: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TurboMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    static func readJSON<V: Decodable>(_ name: String, as: V.Type) -> V? {
        guard let d = try? Data(contentsOf: file(name)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(V.self, from: d)
    }
    static func writeJSON<V: Encodable>(_ name: String, _ value: V) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(value) { try? d.write(to: file(name), options: .atomic) }
    }
}

// MARK: - Cronologia

struct HistoryEntry: Identifiable {
    let id = UUID()
    let time: Date
    let category: String
    let message: String
}

@MainActor
final class History: ObservableObject {
    static let shared = History()
    @Published private(set) var entries: [HistoryEntry] = []
    private let path = DataDir.file("cronologia.log")
    private let iso = ISO8601DateFormatter()

    init() { load() }

    func load() {
        guard let text = try? String(contentsOf: path, encoding: .utf8) else { return }
        var list: [HistoryEntry] = []
        for line in text.split(separator: "\n").reversed().prefix(500) {
            let p = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard p.count == 3, let t = iso.date(from: String(p[0])) else { continue }
            list.append(HistoryEntry(time: t, category: String(p[1]), message: String(p[2])))
        }
        entries = list
    }

    /// Scrive ogni operazione con data, categoria e descrizione.
    nonisolated func add(_ category: String, _ message: String) {
        Task { @MainActor in self.append(category, message) }
    }

    private func append(_ category: String, _ message: String) {
        let e = HistoryEntry(time: Date(), category: category, message: message)
        let clean = message.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        let line = "\(iso.string(from: e.time))\t\(category)\t\(clean)\n"
        if let h = try? FileHandle(forWritingTo: path) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: path, atomically: true, encoding: .utf8)
        }
        entries.insert(e, at: 0)
    }

    func clear() {
        entries = []
        try? FileManager.default.removeItem(at: path)
    }
}

// MARK: - Impostazioni

struct AppSettingsData: Codable, Equatable {
    var smartBoost = false
    var menuBar = true          // icona nella barra dei menu
    var reminder = true         // promemoria pulizia settimanale
    var glass = true            // effetto vetro (sfondo semitrasparente)
    var lastReminder: Date?

    init() {}
    // Legge anche i file salvati dalle versioni precedenti (campi mancanti = valore predefinito).
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        smartBoost = try c.decodeIfPresent(Bool.self, forKey: .smartBoost) ?? false
        menuBar = try c.decodeIfPresent(Bool.self, forKey: .menuBar) ?? true
        reminder = try c.decodeIfPresent(Bool.self, forKey: .reminder) ?? true
        glass = try c.decodeIfPresent(Bool.self, forKey: .glass) ?? true
        lastReminder = try c.decodeIfPresent(Date.self, forKey: .lastReminder)
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @Published var data: AppSettingsData {
        didSet { if data != oldValue { DataDir.writeJSON("impostazioni.json", data) } }
    }
    init() { data = DataDir.readJSON("impostazioni.json", as: AppSettingsData.self) ?? AppSettingsData() }
}

// MARK: - Comandi

enum Shell {
    static let env: [String: String] = {
        var e = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin"
        e["PATH"] = extra + ":" + (e["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        e["LANG"] = "it_IT.UTF-8"
        e["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        e["HOMEBREW_NO_ENV_HINTS"] = "1"
        return e
    }()

    /// Esegue un programma e restituisce codice di uscita e output (stdout + stderr). Da chiamare fuori dal main thread.
    @discardableResult
    static func run(_ exe: String, _ args: [String] = [], timeout: TimeInterval = 120) -> (code: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func sh(_ cmd: String, timeout: TimeInterval = 120) -> (code: Int32, out: String) {
        run("/bin/zsh", ["-c", cmd], timeout: timeout)
    }

    static func runAsync(_ exe: String, _ args: [String] = [], timeout: TimeInterval = 120) async -> (code: Int32, out: String) {
        await Task.detached { run(exe, args, timeout: timeout) }.value
    }

    static func shAsync(_ cmd: String, timeout: TimeInterval = 120) async -> (code: Int32, out: String) {
        await Task.detached { sh(cmd, timeout: timeout) }.value
    }

    /// Esegue e passa l'output riga per riga (per il pannello di log).
    static func stream(_ exe: String, _ args: [String], log: @escaping (String) -> Void) async -> Int32 {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.environment = env
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            final class LineBuffer: @unchecked Sendable {
                private var data = Data()
                private let lock = NSLock()
                func feed(_ d: Data) -> [String] {
                    lock.lock(); defer { lock.unlock() }
                    data.append(d)
                    var out: [String] = []
                    while let r = data.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                        out.append(String(decoding: data[data.startIndex..<r], as: UTF8.self))
                        data.removeSubrange(data.startIndex...r)
                    }
                    return out
                }
                func rest() -> String {
                    lock.lock(); defer { lock.unlock() }
                    let s = String(decoding: data, as: UTF8.self)
                    data = Data()
                    return s
                }
            }
            let buf = LineBuffer()
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty else { return }
                for line in buf.feed(d) where !line.trimmingCharacters(in: .whitespaces).isEmpty { log(line) }
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let tailData = pipe.fileHandleForReading.readDataToEndOfFile()
                var lines = buf.feed(tailData)
                lines.append(buf.rest())
                for l in lines where !l.trimmingCharacters(in: .whitespaces).isEmpty { log(l) }
                cont.resume(returning: proc.terminationStatus)
            }
            do { try p.run() } catch {
                log("Impossibile avviare \(exe): \(error.localizedDescription)")
                cont.resume(returning: -1)
            }
        }
    }

    static func shStream(_ cmd: String, log: @escaping (String) -> Void) async -> Int32 {
        await stream("/bin/zsh", ["-c", cmd], log: log)
    }

    /// Comando con privilegi di amministratore: macOS mostra la sua finestra per la password.
    static func admin(_ cmd: String) async -> (ok: Bool, out: String) {
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let r = await runAsync("/usr/bin/osascript", ["-e", script], timeout: 1800)
        if r.code != 0 && r.out.contains("-128") { return (false, "Operazione annullata: password non inserita.") }
        return (r.code == 0, r.out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func which(_ tool: String) -> String? {
        for d in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] {
            let p = d + "/" + tool
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

// MARK: - File: Cestino, dimensioni, percorsi

enum Files {
    static let fm = FileManager.default
    static let home = fm.homeDirectoryForCurrentUser.path

    /// Sposta nel Cestino (mai cancellazione definitiva).
    static func trash(_ path: String) throws {
        try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    }

    static func trashAll(_ paths: [String]) -> (ok: Int, failed: Int, bytes: Int64) {
        var ok = 0, failed = 0
        var bytes: Int64 = 0
        for p in paths {
            let size = sizeOf(p)
            do { try trash(p); ok += 1; bytes += size } catch { failed += 1 }
        }
        return (ok, failed, bytes)
    }

    /// Dimensione occupata su disco (file o cartella, ricorsiva).
    static func sizeOf(_ path: String, cancel: (() -> Bool)? = nil) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        if let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true || v.isSymbolicLink == true {
            return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
        var n = 0
        for case let u as URL in e {
            n += 1
            if n % 2000 == 0, cancel?() == true { break }
            if let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// Come sizeOf, ma dice anche se qualche parte non era leggibile (protetta da macOS).
    static func sizeInfo(_ path: String) -> (bytes: Int64, partial: Bool) {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        final class Flag: @unchecked Sendable { var hit = false }
        let flag = Flag()
        guard let e = fm.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys, options: [],
                                    errorHandler: { _, _ in flag.hit = true; return true }) else { return (0, true) }
        var total: Int64 = 0
        for case let u as URL in e {
            if let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return (total, flag.hit)
    }

    static func children(_ path: String) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: path)) ?? []).map { (path as NSString).appendingPathComponent($0) }
    }

    static func exists(_ p: String) -> Bool { fm.fileExists(atPath: p) }
    static func isDir(_ p: String) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }
    static func modified(_ p: String) -> Date? {
        (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date
    }
    static func tilde(_ p: String) -> String {
        p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }

    /// Cartelle protette: niente suggerimenti di cancellazione.
    static func isProtected(_ path: String) -> Bool {
        let p = (path as NSString).standardizingPath
        if p == "/" || p == home { return true }
        if p.hasPrefix("/Volumes/") && p.split(separator: "/").count == 2 { return true } // radice di un disco esterno
        for root in ["/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/private", "/var", "/etc", "/cores", "/dev", "/opt", home + "/Library", home + "/Applications"] {
            if p == root || p.hasPrefix(root + "/") { return true }
        }
        return false
    }
}

/// Scrive nella cronologia da qualunque thread.
enum HistoryLog {
    static func add(_ category: String, _ message: String) {
        Task { @MainActor in History.shared.add(category, message) }
    }
}
