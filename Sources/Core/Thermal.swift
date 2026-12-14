import Foundation
import IOKit

// Temperature lette dai sensori HID di macOS, senza privilegi di amministratore (come fanno Stats e iStat Menus).
// Sono API non pubbliche di IOKit: vanno bene per la distribuzione diretta, non per l'App Store.

@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func IOHIDEventSystemClientSetMatching(_ client: CFTypeRef, _ matching: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ client: CFTypeRef) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ service: CFTypeRef, _ key: CFString) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ service: CFTypeRef, _ type: Int64, _ options: Int32, _ timestamp: Int64) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ event: CFTypeRef, _ field: Int32) -> Double

struct ThermalReading {
    var chip: Double?          // media dei sensori del chip (CPU e GPU sono sullo stesso chip)
    var chipMax: Double?
    var ssd: Double?
    var battery: Double?
    var board: Double?
    var sensors: [(name: String, value: Double)] = []
    var state: ProcessInfo.ThermalState = .nominal

    var available: Bool { chip != nil || ssd != nil || battery != nil }

    var stateText: String {
        switch state {
        case .nominal: return "normale"
        case .fair: return "leggermente caldo"
        case .serious: return "caldo: il Mac rallenta per raffreddarsi"
        case .critical: return "critico"
        @unknown default: return "sconosciuto"
        }
    }
}

enum Thermal {
    private static let kTemperatureEvent: Int64 = 15
    private static let client: CFTypeRef? = {
        guard let c = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        // Pagina 0xFF00, uso 5 = sensori di temperatura.
        _ = IOHIDEventSystemClientSetMatching(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        return c
    }()
    private static let lock = NSLock()

    /// Valori plausibili soltanto: alcuni sensori restituiscono numeri senza senso (es. −1,8 °C).
    private static func plausible(_ v: Double) -> Bool { v > 5 && v < 130 }

    static func read() -> ThermalReading {
        var r = ThermalReading()
        r.state = ProcessInfo.processInfo.thermalState
        lock.lock(); defer { lock.unlock() }
        guard let c = client, let services = IOHIDEventSystemClientCopyServices(c)?.takeRetainedValue() as? [CFTypeRef] else { return r }
        var die: [Double] = [], dev: [Double] = [], nand: [Double] = [], batt: [Double] = []
        for s in services {
            let name = (IOHIDServiceClientCopyProperty(s, "Product" as CFString)?.takeRetainedValue() as? String) ?? ""
            guard let ev = IOHIDServiceClientCopyEvent(s, kTemperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
            let v = IOHIDEventGetFloatValue(ev, Int32(kTemperatureEvent << 16))
            guard plausible(v) else { continue }
            r.sensors.append((name, v))
            let n = name.lowercased()
            if n.contains("tcal") { continue }                     // valore di calibrazione, fisso
            if n.contains("tdie") || n.contains("cpu") || n.contains("soc") || n.contains("gpu") { die.append(v) }
            else if n.contains("nand") || n.contains("ssd") { nand.append(v) }
            else if n.contains("battery") || n.contains("gas gauge") { batt.append(v) }
            else if n.contains("tdev") { dev.append(v) }
        }
        func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }
        r.chip = avg(die)
        r.chipMax = die.max()
        r.ssd = nand.max()
        r.battery = avg(batt)
        r.board = avg(dev)
        r.sensors.sort { $0.name < $1.name }
        return r
    }

    static func format(_ v: Double?) -> String { v.map { Fmt.d1($0) + " °C" } ?? "—" }

    /// Soglie semplici: chip oltre 80 °C caldo, oltre 95 °C molto caldo; SSD oltre 65/75; batteria oltre 40/45.
    enum Part { case chip, ssd, battery }
    static func level(_ v: Double?, _ part: Part) -> Tone {
        guard let v = v else { return .neutral }
        let (warn, hot): (Double, Double) = part == .chip ? (80, 95) : (part == .ssd ? (65, 75) : (40, 45))
        return v >= hot ? .danger : (v >= warn ? .warn : .ok)
    }
}
