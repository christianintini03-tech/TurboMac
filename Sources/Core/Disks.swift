import Foundation

struct VolumeInfo: Identifiable {
    var id: String { mount }
    let name: String
    let mount: String
    let total: Int64
    let free: Int64
    var usedPct: Double { total > 0 ? 100 * Double(total - free) / Double(total) : 0 }
}

enum DiskHealth {
    case good, failing, unknown
}

struct PhysicalDisk: Identifiable {
    let id: String            // disk0
    let model: String
    let kind: String          // «SSD interno», «SSD esterno USB»
    let size: Int64
    let smartRaw: String
    let isSystem: Bool
    let isInternal: Bool
    var volumes: [VolumeInfo]

    var health: DiskHealth {
        switch smartRaw {
        case "Verified": return .good
        case "Failing": return .failing
        default: return .unknown
        }
    }
    var healthText: String {
        switch health {
        case .good: return "Salute SMART: buona (Verified)"
        case .failing: return "Salute SMART: guasto imminente, fai subito un backup"
        case .unknown: return "Salute SMART: non disponibile su questo disco"
        }
    }
}

enum Disks {
    private static func plist(_ args: [String]) -> [String: Any] {
        let r = Shell.run("/usr/sbin/diskutil", args, timeout: 30)
        guard r.code == 0,
              let obj = try? PropertyListSerialization.propertyList(from: Data(r.out.utf8), options: [], format: nil) as? [String: Any]
        else { return [:] }
        return obj
    }

    /// Da «disk0s2» a «disk0».
    static func wholeDisk(of id: String) -> String {
        if let r = id.range(of: #"^disk\d+"#, options: .regularExpression) { return String(id[r]) }
        return id
    }

    private static func describeKind(_ info: [String: Any]) -> String {
        let ssd = info["SolidState"] as? Bool ?? false
        let internalDisk = info["Internal"] as? Bool ?? false
        let bus = info["BusProtocol"] as? String ?? ""
        let base = ssd ? "SSD" : "Disco rigido"
        if internalDisk { return base + " interno" }
        switch bus {
        case "USB": return base + " esterno USB"
        case "Thunderbolt": return base + " esterno Thunderbolt"
        case "PCI-Express", "PCI": return base + " esterno Thunderbolt/PCIe"
        case "SATA": return base + " esterno SATA"
        case "Disk Image": return "Immagine disco"
        case "": return base + " esterno"
        default: return base + " esterno " + bus
        }
    }

    static func load() -> [PhysicalDisk] {
        let list = plist(["list", "-plist"])
        let entries = list["AllDisksAndPartitions"] as? [[String: Any]] ?? []
        let whole = Set(list["WholeDisks"] as? [String] ?? [])

        // Il disco fisico che contiene il volume di avvio.
        let rootInfo = plist(["info", "-plist", "/"])
        var systemDisk = ""
        if let stores = rootInfo["APFSPhysicalStores"] as? [[String: Any]], let s = stores.first?["APFSPhysicalStore"] as? String {
            systemDisk = wholeDisk(of: s)
        } else if let parent = rootInfo["ParentWholeDisk"] as? String {
            systemDisk = parent
        }

        var volumesByDisk: [String: [VolumeInfo]] = [:]
        var containers = Set<String>()

        func addVolume(_ v: [String: Any], to disk: String) {
            guard let mount = v["MountPoint"] as? String else { return }
            let name = v["VolumeName"] as? String ?? (mount as NSString).lastPathComponent
            // Solo i volumi che vede l'utente: il disco di avvio e quelli in /Volumes.
            guard mount == "/" || (mount.hasPrefix("/Volumes/") && !["Recovery", "Update", "Preboot", "VM"].contains(name)) else { return }
            let space = SystemInfo.volumeSpace(mount)
            guard space.total > 0 else { return }
            volumesByDisk[disk, default: []].append(VolumeInfo(name: name, mount: mount, total: space.total, free: space.free))
        }

        for e in entries {
            let id = e["DeviceIdentifier"] as? String ?? ""
            if let stores = e["APFSPhysicalStores"] as? [[String: Any]] {
                containers.insert(id)
                let phys = stores.compactMap { $0["DeviceIdentifier"] as? String }.map(wholeDisk(of:))
                for v in e["APFSVolumes"] as? [[String: Any]] ?? [] {
                    for p in Set(phys) { addVolume(v, to: p) }
                }
            }
            for p in e["Partitions"] as? [[String: Any]] ?? [] { addVolume(p, to: id) }
            if e["MountPoint"] != nil { addVolume(e, to: id) }
        }

        var disks: [PhysicalDisk] = []
        for id in whole.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where !containers.contains(id) {
            let info = plist(["info", "-plist", id])
            if (info["VirtualOrPhysical"] as? String) == "Virtual" { continue }
            if (info["BusProtocol"] as? String) == "Disk Image" { continue }
            let model = (info["MediaName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            disks.append(PhysicalDisk(
                id: id,
                model: model.isEmpty ? "Disco \(id)" : model,
                kind: describeKind(info),
                size: (info["TotalSize"] as? NSNumber)?.int64Value ?? (info["Size"] as? NSNumber)?.int64Value ?? 0,
                smartRaw: info["SMARTStatus"] as? String ?? "",
                isSystem: id == systemDisk,
                isInternal: info["Internal"] as? Bool ?? false,
                volumes: (volumesByDisk[id] ?? []).sorted { $0.mount == "/" || ($1.mount != "/" && $0.name < $1.name) }
            ))
        }
        return disks.sorted { ($0.isSystem ? 0 : 1, $0.id) < ($1.isSystem ? 0 : 1, $1.id) }
    }
}
