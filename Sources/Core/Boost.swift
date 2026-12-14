import Foundation

enum Boost {
    /// Libera la RAM con `purge` (admin) e sposta nel Cestino i file temporanei vecchi.
    static func run(askPurge: Bool = true) async -> (ok: Bool, message: String) {
        let before = SystemInfo.memory().used
        var parts: [String] = []
        var ok = true
        if askPurge {
            let r = await Shell.admin("/usr/sbin/purge")
            if r.ok {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let after = SystemInfo.memory().used
                let freed = before > after ? Int64(before - after) : 0
                parts.append("liberati \(Fmt.mem(freed)) di RAM")
            } else {
                ok = false
                parts.append(r.out.contains("annullata") ? "memoria non svuotata (password non inserita)" : "memoria non svuotata")
            }
        }
        let t = await Task.detached { cleanTemp() }.value
        parts.append(t.count > 0 ? "\(Fmt.bytes(t.bytes)) di file temporanei nel Cestino" : "nessun file temporaneo vecchio")
        return (ok, "Fatto: " + parts.joined(separator: " e ") + ".")
    }

    /// File temporanei sicuri: elementi della cartella temporanea dell'utente non toccati da più di 3 giorni.
    static func tempCandidates() -> [String] {
        let tmp = NSTemporaryDirectory()
        let limit = Date().addingTimeInterval(-3 * 86400)
        return Files.children(tmp).filter { p in
            let name = (p as NSString).lastPathComponent
            if name.hasPrefix("com.apple.") || name.hasPrefix(".") || name == "TemporaryItems" { return false }
            if name.lowercased().contains("turbomac") { return false }
            guard let m = Files.modified(p) else { return false }
            return m < limit
        }
    }

    static func cleanTemp() -> (count: Int, bytes: Int64) {
        let r = Files.trashAll(tempCandidates())
        return (r.ok, r.bytes)
    }
}

/// Opzione «Boost quando la memoria è sotto pressione»: chiede prima di agire (serve la password).
@MainActor
final class SmartBoost {
    static let shared = SmartBoost()
    private var timer: Timer?
    private var lastAsk = Date.distantPast

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in SmartBoost.shared.tick() }
        }
    }

    func tick() {
        guard AppSettings.shared.data.smartBoost else { return }
        guard Date().timeIntervalSince(lastAsk) > 600 else { return }
        let m = SystemInfo.memory()
        guard m.pressure >= 2 else { return }
        lastAsk = Date()
        if Dialog.confirm("Memoria sotto pressione",
                          "La memoria del Mac è \(m.pressureText) (\(Fmt.mem(m.used)) usati di \(Fmt.mem(m.total))).\n\nVuoi eseguire Boost adesso? macOS ti chiederà la password per liberare la memoria.",
                          ok: "Esegui Boost") {
            Task {
                let r = await Boost.run()
                HistoryLog.add("Boost intelligente", "Memoria \(m.pressureText): " + r.message)
            }
        }
    }
}
