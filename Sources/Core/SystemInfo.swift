import Foundation
import IOKit
import Darwin

struct MemInfo {
    var total: UInt64 = 0
    var used: UInt64 = 0
    var compressed: UInt64 = 0
    var swapUsed: UInt64 = 0
    var pressure = 1          // 1 normale, 2 attenzione, 4 critica
    var percent: Double { total > 0 ? 100 * Double(used) / Double(total) : 0 }
    var pressureText: String {
        switch pressure {
        case 4: return "critica"
        case 2: return "sotto pressione"
        default: return "normale"
        }
    }
}

struct HardwareSpecs {
    var modelName = ""        // «MacBook Pro»
    var modelId = ""          // «Mac14,7»
    var chip = ""             // «Apple M2»
    var serial = ""
    var ramText = ""          // «16 GB LPDDR5 • Micron»
    var cpuText = ""          // «4 core prestazioni + 4 efficienza»
    var gpuName = ""
    var gpuCores: String?
    var isAppleSilicon = false
}

enum SystemInfo {
    // MARK: sysctl

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    static func sysctlInt(_ name: String) -> Int? {
        var v: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return nil }
        return size == 4 ? Int(Int32(truncatingIfNeeded: v)) : Int(v)
    }

    // MARK: sistema

    static var osName: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let names = [13: "Ventura", 14: "Sonoma", 15: "Sequoia", 26: "Tahoe"]
        var s = "macOS"
        if let n = names[v.majorVersion] { s += " " + n }
        s += " \(v.majorVersion).\(v.minorVersion)"
        if v.patchVersion > 0 { s += ".\(v.patchVersion)" }
        return s
    }

    static var osBuild: String { sysctlString("kern.osversion") ?? "" }

    static var cpuBrand: String { sysctlString("machdep.cpu.brand_string") ?? "Processore" }

    static var isAppleSilicon: Bool {
        // anche quando l'app gira sotto Rosetta
        if sysctlInt("hw.optional.arm64") == 1 { return true }
        return cpuBrand.hasPrefix("Apple")
    }

    static var hostName: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }

    // MARK: memoria

    static func memory() -> MemInfo {
        var m = MemInfo()
        m.total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            var ps: vm_size_t = 0
            host_page_size(mach_host_self(), &ps)
            let page = UInt64(ps)
            // Come «Memoria usata» di Monitoraggio Attività: memoria app + wired + compressa.
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            let app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
            let wired = UInt64(stats.wire_count) * page
            m.compressed = UInt64(stats.compressor_page_count) * page
            m.used = min(m.total, app + wired + m.compressed)
        }
        m.pressure = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        var sw = xsw_usage()
        var sz = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &sw, &sz, nil, 0) == 0 { m.swapUsed = sw.xsu_used }
        return m
    }

    // MARK: disco di sistema

    static func volumeSpace(_ path: String) -> (total: Int64, free: Int64) {
        let u = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let v = try? u.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity else { return (0, 0) }
        var free = Int64(v.volumeAvailableCapacity ?? 0)
        if let imp = v.volumeAvailableCapacityForImportantUsage, imp > 0 { free = imp }
        return (Int64(total), free)
    }

    static func systemDisk() -> (total: Int64, free: Int64) { volumeSpace("/") }

    // MARK: GPU (IOKit, senza admin)

    static func gpuUtilization() -> Double? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        var result: Double?
        while true {
            let s = IOIteratorNext(it)
            if s == 0 { break }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(s, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let d = props?.takeRetainedValue() as? [String: Any],
               let perf = d["PerformanceStatistics"] as? [String: Any],
               let u = perf["Device Utilization %"] as? NSNumber {
                result = max(result ?? 0, u.doubleValue)
            }
            IOObjectRelease(s)
        }
        return result
    }

    // MARK: caratteristiche hardware (system_profiler)

    static func loadSpecs() -> HardwareSpecs {
        var h = HardwareSpecs()
        h.isAppleSilicon = isAppleSilicon
        h.chip = cpuBrand
        let r = Shell.run("/usr/sbin/system_profiler", ["SPHardwareDataType", "SPMemoryDataType", "SPDisplaysDataType", "-json"], timeout: 60)
        let json = (try? JSONSerialization.jsonObject(with: Data(r.out.utf8))) as? [String: Any] ?? [:]

        if let hw = (json["SPHardwareDataType"] as? [[String: Any]])?.first {
            h.modelName = hw["machine_name"] as? String ?? ""
            h.modelId = hw["machine_model"] as? String ?? ""
            h.serial = hw["serial_number"] as? String ?? ""
            if let c = hw["chip_type"] as? String { h.chip = c }
            else if let c = hw["cpu_type"] as? String, let s = hw["current_processor_speed"] as? String { h.chip = "\(c) \(s)" }
        }

        // RAM: Apple Silicon ha i campi in alto; i Mac Intel hanno un elenco di banchi.
        if let mem = (json["SPMemoryDataType"] as? [[String: Any]])?.first {
            var parts: [String] = []
            if let size = mem["SPMemoryDataType"] as? String {
                parts.append([size, mem["dimm_type"] as? String].compactMap { $0 }.joined(separator: " "))
                if let m = mem["dimm_manufacturer"] as? String, !m.isEmpty { parts.append(m) }
            } else if let banks = mem["_items"] as? [[String: Any]] {
                let used = banks.filter { ($0["dimm_size"] as? String ?? "").contains("GB") }
                let type = used.first?["dimm_type"] as? String
                let speed = used.first?["dimm_speed"] as? String
                let total = ProcessInfo.processInfo.physicalMemory
                parts.append([Fmt.bytes(Int64(total)), type].compactMap { $0 }.joined(separator: " "))
                if let s = speed { parts.append(s) }
                parts.append(Fmt.plural(used.count, "banco", "banchi"))
            }
            h.ramText = parts.joined(separator: "  •  ")
        }
        if h.ramText.isEmpty { h.ramText = Fmt.bytes(Int64(ProcessInfo.processInfo.physicalMemory)) }

        // CPU
        if let p = sysctlInt("hw.perflevel0.physicalcpu"), let e = sysctlInt("hw.perflevel1.physicalcpu"), h.isAppleSilicon {
            h.cpuText = "\(p) core prestazioni + \(e) efficienza"
        } else {
            let phys = sysctlInt("hw.physicalcpu") ?? ProcessInfo.processInfo.processorCount
            let log = sysctlInt("hw.logicalcpu") ?? ProcessInfo.processInfo.processorCount
            h.cpuText = "\(phys) core, \(log) thread"
        }

        // GPU
        if let gpus = json["SPDisplaysDataType"] as? [[String: Any]], let g = gpus.first {
            h.gpuName = g["sppci_model"] as? String ?? g["_name"] as? String ?? ""
            if let c = g["sppci_cores"] as? String { h.gpuCores = c }
            if gpus.count > 1 {
                h.gpuName += " + " + gpus.dropFirst().compactMap { $0["sppci_model"] as? String }.joined(separator: ", ")
            }
        }
        return h
    }
}

/// Utilizzo CPU calcolato dalla differenza tra due letture di host_processor_info.
final class CPUSampler {
    private var prev: [(busy: UInt64, total: UInt64)] = []

    func sample() -> Double {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info = info else { return 0 }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var cur: [(busy: UInt64, total: UInt64)] = []
        for i in 0..<Int(cpuCount) {
            let b = i * Int(CPU_STATE_MAX)
            let user = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]))
            let sys = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]))
            cur.append((user + sys + nice, user + sys + nice + idle))
        }
        defer { prev = cur }
        guard prev.count == cur.count else { return 0 }
        var busy: UInt64 = 0, total: UInt64 = 0
        for (a, b) in zip(prev, cur) {
            busy += b.busy &- a.busy
            total += b.total &- a.total
        }
        return total > 0 ? min(100, 100 * Double(busy) / Double(total)) : 0
    }
}
