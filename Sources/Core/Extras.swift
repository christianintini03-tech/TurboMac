import Foundation
import UserNotifications
import ServiceManagement
import AppKit

// MARK: - Batteria

struct BatteryInfo {
    var present = false
    var charge = 0
    var charging = false
    var external = false
    var fullyCharged = false
    var cycles = 0
    var condition = ""          // «Good», «Service Recommended»…
    var maxCapacity: Int?       // % rispetto alla capacità originale (dato di Apple)
    var adapterWatts: Int?
    var minutesLeft: Int?
    var lowPowerMode = false

    static let ratedCycles = 1000   // cicli previsti da Apple per i portatili recenti

    var conditionText: String {
        switch condition {
        case "Good", "Normal": return "Buona"
        case "Fair": return "Discreta"
        case "Poor", "Check Battery": return "Da controllare"
        case "Service Recommended", "Replace Soon", "Replace Now", "Service Battery": return "Assistenza consigliata"
        default: return condition.isEmpty ? "Non disponibile" : condition
        }
    }
    var isHealthy: Bool { (condition == "Good" || condition == "Normal") && (maxCapacity ?? 100) >= 80 }
    var needsService: Bool { conditionText == "Assistenza consigliata" || (maxCapacity ?? 100) < 80 }
}

enum BatteryMonitor {
    static func load() -> BatteryInfo {
        var b = BatteryInfo()
        let r = Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"], timeout: 30)
        let items = ((try? JSONSerialization.jsonObject(with: Data(r.out.utf8))) as? [String: Any])?["SPPowerDataType"] as? [[String: Any]] ?? []
        for it in items {
            if let health = it["sppower_battery_health_info"] as? [String: Any] {
                b.present = true
                b.cycles = health["sppower_battery_cycle_count"] as? Int ?? 0
                b.condition = health["sppower_battery_health"] as? String ?? ""
                if let m = health["sppower_battery_health_maximum_capacity"] as? String { b.maxCapacity = Int(m.replacingOccurrences(of: "%", with: "")) }
            }
            if let ch = it["sppower_battery_charge_info"] as? [String: Any] {
                b.charge = ch["sppower_battery_state_of_charge"] as? Int ?? 0
                b.charging = (ch["sppower_battery_is_charging"] as? String) == "TRUE"
                b.fullyCharged = (ch["sppower_battery_fully_charged"] as? String) == "TRUE"
            }
            if let w = it["sppower_ac_charger_watts"] as? String { b.adapterWatts = Int(w) }
            if let c = it["sppower_battery_charger_connected"] as? String { b.external = c == "TRUE" }
        }
        // Tempo residuo dal registro della batteria (solo quando va a batteria).
        let io = Shell.run("/usr/sbin/ioreg", ["-rn", "AppleSmartBattery", "-a"], timeout: 15)
        if let arr = try? PropertyListSerialization.propertyList(from: Data(io.out.utf8), format: nil) as? [[String: Any]], let d = arr.first {
            if let e = d["ExternalConnected"] as? Bool { b.external = e }
            if let t = d["AvgTimeToEmpty"] as? Int, !b.external, t > 0, t < 65535 { b.minutesLeft = t }
        }
        b.lowPowerMode = Shell.run("/usr/bin/pmset", ["-g"], timeout: 10).out
            .split(separator: "\n").contains { $0.contains("lowpowermode") && $0.trimmingCharacters(in: .whitespaces).hasSuffix("1") }
        return b
    }
}

// MARK: - Time Machine

struct TimeMachineStatus {
    var configured = false
    var destinations: [String] = []
    var latest: Date?
    var autoBackup: Bool?
    var running = false

    var daysSinceLatest: Int? {
        latest.map { Calendar.current.dateComponents([.day], from: $0, to: Date()).day ?? 0 }
    }
}

enum TimeMachine {
    static func status() -> TimeMachineStatus {
        var s = TimeMachineStatus()
        let info = Shell.run("/usr/bin/tmutil", ["destinationinfo"], timeout: 20).out
        if !info.contains("No destinations") {
            s.destinations = info.split(separator: "\n").compactMap { l in
                let t = l.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("Name") else { return nil }
                return t.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
            }
            s.configured = !s.destinations.isEmpty
        }
        // Le date dei backup sono nelle preferenze di Time Machine (leggibili senza amministratore).
        if let prefs = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.TimeMachine.plist") {
            s.autoBackup = prefs["AutoBackup"] as? Bool
            for d in prefs["Destinations"] as? [[String: Any]] ?? [] {
                for case let date as Date in d["SnapshotDates"] as? [Any] ?? [] where date > (s.latest ?? .distantPast) { s.latest = date }
            }
        }
        if s.latest == nil, s.configured {
            let lb = Shell.run("/usr/bin/tmutil", ["latestbackup"], timeout: 30).out
            if let r = lb.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) { s.latest = Diagnostics.fileDate.date(from: String(lb[r])) }
        }
        s.running = Shell.run("/usr/bin/tmutil", ["status"], timeout: 15).out.contains("Running = 1")
        return s
    }
}

// MARK: - Estensioni e plug-in

struct ExtItem: Identifiable, Hashable {
    var id: String { identifier }
    let identifier: String
    let name: String
    let parent: String
    let sdk: String
    let path: String
    var enabled: Bool

    var kindText: String { ExtensionsScanner.kinds[sdk] ?? "Altra estensione" }
    /// Le estensioni che lavorano dentro Finder, archivi cloud e Safari sono quelle che più spesso rallentano o bloccano.
    var sensitive: Bool { ["com.apple.FinderSync", "com.apple.fileprovider-nonui", "com.apple.Safari.web-extension", "com.apple.Safari.extension"].contains(sdk) }
}

struct LowLevelItem: Identifiable {
    let id = UUID()
    let kind: String
    let name: String
    let detail: String
    let path: String
}

enum ExtensionsScanner {
    static let kinds: [String: String] = [
        "com.apple.FinderSync": "Integrazione nel Finder",
        "com.apple.fileprovider-nonui": "Archivio cloud (File Provider)",
        "com.apple.fileprovider-actionsui": "Archivio cloud (azioni)",
        "com.apple.Safari.web-extension": "Estensione di Safari",
        "com.apple.Safari.extension": "Estensione di Safari",
        "com.apple.Safari.content-blocker": "Blocco contenuti di Safari",
        "com.apple.widgetkit-extension": "Widget",
        "com.apple.widget-extension": "Widget",
        "com.apple.share-services": "Condivisione",
        "com.apple.quicklook.preview": "Anteprima Quick Look",
        "com.apple.quicklook.thumbnail": "Miniature Quick Look",
        "com.apple.intents-service": "Siri e Comandi Rapidi",
        "com.apple.appintents-extension": "Comandi Rapidi",
        "com.apple.usernotifications.service": "Notifiche",
        "com.apple.photo-editing": "Modifica in Foto",
        "com.apple.services": "Menu Servizi",
        "com.apple.ui-services": "Azioni",
        "com.apple.spotlight.import": "Importazione Spotlight",
        "com.apple.authentication-services-credential-provider-ui": "Riempimento password",
    ]

    static func appExtensions() -> [ExtItem] {
        let out = Shell.run("/usr/bin/pluginkit", ["-mAvvv"], timeout: 60).out
        var items: [String: ExtItem] = [:]
        var cur: (election: String, id: String)?
        var fields: [String: String] = [:]
        func flush() {
            guard let c = cur else { return }
            let path = fields["Path"] ?? ""
            defer { cur = nil; fields = [:] }
            guard !c.id.hasPrefix("com.apple."), !path.hasPrefix("/System"), !path.hasPrefix("/Library/Apple"), items[c.id] == nil else { return }
            items[c.id] = ExtItem(identifier: c.id, name: fields["Display Name"] ?? fields["Short Name"] ?? c.id,
                                  parent: fields["Parent Name"] ?? ((fields["Parent Bundle"] ?? "") as NSString).lastPathComponent,
                                  sdk: fields["SDK"] ?? "", path: path, enabled: c.election != "-")
        }
        let header = try! NSRegularExpression(pattern: #"^\s*([+\-!=]?)\s*([A-Za-z0-9._-]+)\((.*)\)\s*$"#)
        for line in out.split(separator: "\n").map(String.init) {
            if !line.contains(" = "), let m = header.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                flush()
                let ns = line as NSString
                cur = (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
            } else if cur != nil, let eq = line.range(of: " = ") {
                fields[line[..<eq.lowerBound].trimmingCharacters(in: .whitespaces)] = String(line[eq.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        flush()
        return items.values.sorted { ($0.parent, $0.name) < ($1.parent, $1.name) }
    }

    /// Estensioni di sistema, del kernel e plug-in installati in cartelle di sistema.
    static func lowLevel() -> [LowLevelItem] {
        var out: [LowLevelItem] = []
        let sys = Shell.run("/usr/bin/systemextensionsctl", ["list"], timeout: 20).out
        for line in sys.split(separator: "\n") where line.contains("\t") && !line.contains("enabled\tactive\tteamID") {
            let cols = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "*" }
            guard cols.count >= 3 else { continue }
            out.append(LowLevelItem(kind: "Estensione di sistema", name: cols.last ?? "", detail: cols.joined(separator: " · "), path: ""))
        }
        let k = Shell.run("/usr/bin/kmutil", ["showloaded", "--list-only"], timeout: 30).out
        for line in k.split(separator: "\n") where !line.contains("com.apple") && line.contains("(") {
            let parts = line.split(separator: " ").map(String.init)
            if let id = parts.first(where: { $0.contains(".") && !$0.hasPrefix("0x") }) {
                out.append(LowLevelItem(kind: "Estensione del kernel", name: id, detail: "Caricata nel kernel di macOS", path: ""))
            }
        }
        let folders: [(String, String)] = [
            ("Pannello di Impostazioni", "/Library/PreferencePanes"), ("Pannello di Impostazioni", Files.home + "/Library/PreferencePanes"),
            ("Driver audio", "/Library/Audio/Plug-Ins/HAL"), ("Plug-in Internet", "/Library/Internet Plug-Ins"),
            ("Plug-in Quick Look", "/Library/QuickLook"), ("Plug-in Quick Look", Files.home + "/Library/QuickLook"),
            ("Metodo di inserimento", "/Library/Input Methods"),
        ]
        for (kind, dir) in folders {
            for p in Files.children(dir) where !(p as NSString).lastPathComponent.hasPrefix(".") {
                let name = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
                out.append(LowLevelItem(kind: kind, name: name, detail: Files.tilde(dir), path: p))
            }
        }
        return out
    }

    /// Disattiva o riattiva un'estensione delle app (reversibile).
    static func setEnabled(_ e: ExtItem, _ on: Bool) -> Bool {
        Shell.run("/usr/bin/pluginkit", ["-e", on ? "use" : "ignore", "-i", e.identifier], timeout: 20).code == 0
    }
}

// MARK: - Promemoria pulizia settimanale

@MainActor
final class CleanReminder: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CleanReminder()
    private var timer: Timer?
    static let threshold: Int64 = 300_000_000

    func start() {
        UNUserNotificationCenter.current().delegate = self
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in Task { @MainActor in CleanReminder.shared.check() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { CleanReminder.shared.check() }
    }

    func check(force: Bool = false) {
        let s = AppSettings.shared
        guard s.data.reminder || force else { return }
        if !force, let last = s.data.lastReminder, Date().timeIntervalSince(last) < 7 * 86400 { return }
        s.data.lastReminder = Date()
        Task {
            let junk = await Task.detached { Cleaner.estimateJunk() }.value
            guard junk >= CleanReminder.threshold || force else { return }
            await notify(junk)
        }
    }

    func notify(_ junk: Int64) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let c = UNMutableNotificationContent()
        c.title = "TurboMac: puoi liberare \(Fmt.bytes(junk))"
        c.body = "Cache, log e download interrotti occupano spazio. Apri la Pulizia per scegliere cosa eliminare: niente viene toccato senza conferma."
        c.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "pulizia-settimanale", content: c, trigger: nil))
        HistoryLog.add("Promemoria", "Notifica inviata: \(Fmt.bytes(junk)) da pulire")
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            AppState.shared.go(.clean)
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

// MARK: - Apertura all'accesso

enum LoginLaunch {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) -> (ok: Bool, message: String) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return (true, "")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
