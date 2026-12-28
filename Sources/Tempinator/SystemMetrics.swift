import AppKit
import Darwin
import Foundation
import IOKit

// MARK: - Telemetry Models

struct MemoryStats {
    let totalBytes: UInt64
    let activeBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let usedBytes: UInt64
    let availableBytes: UInt64
    let swapUsedBytes: UInt64
    let swapTotalBytes: UInt64
    let freePercent: Int

    var usedFraction: Double {
        totalBytes > 0 ? min(1.0, Double(usedBytes) / Double(totalBytes)) : 0
    }
}

struct DiskStats {
    let totalBytes: UInt64
    let availableNowBytes: UInt64
    let availableImportantBytes: UInt64
    let usedBytes: UInt64
    let purgeableBytes: UInt64
    let localSnapshots: [String]

    var usedFraction: Double {
        totalBytes > 0 ? min(1.0, Double(usedBytes) / Double(totalBytes)) : 0
    }
}

struct BatteryStats {
    let present: Bool
    let percent: Int
    let externalPower: Bool
    let isCharging: Bool
    let cycleCount: Int
    let healthPercent: Int
    let designCapacity: Int
    let nominalCapacity: Int
}

struct AppProcessGroup: Identifiable {
    let id: String
    let name: String
    let processCount: Int
    let rssBytes: UInt64
    let cpuPercent: Double
    let bundlePath: String?
    let pids: [pid_t]
    let canQuit: Bool
}

struct UserAgentStatus: Identifiable {
    let id: String
    let label: String
    let pid: Int?
    var isRunning: Bool { pid != nil }
}

struct SystemSnapshot {
    let capturedAt: Date
    let hostChip: String
    let osVersion: String
    let memory: MemoryStats
    let disk: DiskStats
    let battery: BatteryStats
    let load1m: Double
    let load5m: Double
    let cpuCores: Int
    let uptimeSeconds: TimeInterval
    let topApps: [AppProcessGroup]
    let userAgents: [UserAgentStatus]
}

// MARK: - Collectors

enum SystemCollector {
    static func capture() -> SystemSnapshot {
        SystemSnapshot(
            capturedAt: Date(),
            hostChip: readSysctlString("machdep.cpu.brand_string") ?? "Apple Silicon",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            memory: readMemory(),
            disk: readDisk(),
            battery: readBattery(),
            load1m: readLoad().0,
            load5m: readLoad().1,
            cpuCores: ProcessInfo.processInfo.processorCount,
            uptimeSeconds: readUptime(),
            topApps: readTopApps(),
            userAgents: readUserLaunchAgents()
        )
    }

    static func runCommand(_ path: String, _ args: [String]) -> String {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func readSysctlString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    // MARK: Memory

    private static func readMemory() -> MemoryStats {
        let total = ProcessInfo.processInfo.physicalMemory

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize)

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        var active: UInt64 = 0
        var wired: UInt64 = 0
        var compressed: UInt64 = 0
        var used: UInt64 = 0
        var available: UInt64 = 0

        if kr == KERN_SUCCESS {
            active = UInt64(vmStats.active_count) * ps
            wired = UInt64(vmStats.wire_count) * ps
            compressed = UInt64(vmStats.compressor_page_count) * ps
            let internalPages = UInt64(vmStats.internal_page_count) * ps
            let purgeable = UInt64(vmStats.purgeable_count) * ps
            let appMemory = internalPages > purgeable ? (internalPages - purgeable) : 0
            used = appMemory + wired + compressed
            available = total > used ? (total - used) : 0
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        var swapUsed: UInt64 = 0
        var swapTotal: UInt64 = 0
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            swapUsed = swap.xsu_used
            swapTotal = swap.xsu_total
        }

        let mpOut = runCommand("/usr/bin/memory_pressure", [])
        var freePct = total > 0 ? Int(round(Double(available) / Double(total) * 100.0)) : 0
        for line in mpOut.split(separator: "\n") {
            if line.contains("System-wide memory free percentage:"),
               let last = line.split(separator: ":").last {
                let digits = last.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
                if let parsed = Int(digits) { freePct = parsed }
            }
        }

        return MemoryStats(
            totalBytes: total,
            activeBytes: active,
            wiredBytes: wired,
            compressedBytes: compressed,
            usedBytes: used,
            availableBytes: available,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            freePercent: freePct
        )
    }

    // MARK: Disk & APFS Snapshots

    private static func readDisk() -> DiskStats {
        let rootURL = URL(fileURLWithPath: "/")
        var total: UInt64 = 0
        var availNow: UInt64 = 0
        var availImp: UInt64 = 0

        if let vals = try? rootURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]) {
            total = UInt64(max(0, vals.volumeTotalCapacity ?? 0))
            availNow = UInt64(max(0, vals.volumeAvailableCapacity ?? 0))
            availImp = UInt64(max(0, vals.volumeAvailableCapacityForImportantUsage ?? 0))
        }
        let purgeable = availImp > availNow ? (availImp - availNow) : 0
        let used = total > availNow ? (total - availNow) : 0

        let snapOut = runCommand("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
        let snaps = snapOut
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("com.apple.TimeMachine.") }

        return DiskStats(
            totalBytes: total,
            availableNowBytes: availNow,
            availableImportantBytes: availImp,
            usedBytes: used,
            purgeableBytes: purgeable,
            localSnapshots: snaps
        )
    }

    // MARK: Battery (IOKit AppleSmartBattery)

    private static func readBattery() -> BatteryStats {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            return BatteryStats(present: false, percent: 0, externalPower: true, isCharging: false,
                                cycleCount: 0, healthPercent: 100, designCapacity: 0, nominalCapacity: 0)
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return BatteryStats(present: false, percent: 0, externalPower: true, isCharging: false,
                                cycleCount: 0, healthPercent: 100, designCapacity: 0, nominalCapacity: 0)
        }

        let current = props["CurrentCapacity"] as? Int ?? 0
        let ext = props["ExternalConnected"] as? Bool ?? false
        let charging = props["IsCharging"] as? Bool ?? false
        let cycles = props["CycleCount"] as? Int ?? 0
        let design = props["DesignCapacity"] as? Int ?? 0
        let nominal = props["NominalChargeCapacity"] as? Int ?? (props["AppleRawMaxCapacity"] as? Int ?? 0)
        let health: Int = design > 0 ? min(100, Int(round(Double(nominal) / Double(design) * 100.0))) : 100

        return BatteryStats(
            present: true,
            percent: current,
            externalPower: ext,
            isCharging: charging,
            cycleCount: cycles,
            healthPercent: health,
            designCapacity: design,
            nominalCapacity: nominal
        )
    }

    // MARK: CPU Load & Uptime

    private static func readLoad() -> (Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        return (loads[0], loads[1])
    }

    private static func readUptime() -> TimeInterval {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 {
            let boot = TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000.0
            return max(0, Date().timeIntervalSince1970 - boot)
        }
        return ProcessInfo.processInfo.systemUptime
    }

    // MARK: Top Apps by RAM

    private static let protectedNames: Set<String> = [
        "Tempinator", "Finder", "WindowServer", "Dock", "SystemUIServer",
        "ControlCenter", "loginwindow",
    ]

    private static func readTopApps() -> [AppProcessGroup] {
        let out = runCommand("/bin/ps", ["-axo", "pid,rss,pcpu,comm"])
        struct Accum {
            var count = 0
            var rssKB: UInt64 = 0
            var cpu: Double = 0
            var bundlePath: String? = nil
            var pids: [pid_t] = []
        }
        var map: [String: Accum] = [:]

        for line in out.split(separator: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 4,
                  let pid = pid_t(parts[0]),
                  let rss = UInt64(parts[1]),
                  let cpu = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { continue }
            let comm = String(parts[3])
            if comm.hasPrefix("/System/") || comm.hasPrefix("/usr/") || comm.hasPrefix("/sbin/") {
                continue
            }

            let name: String
            var bundlePath: String? = nil
            if let range = comm.range(of: ".app/") {
                let prefix = String(comm[..<range.lowerBound])
                bundlePath = prefix + ".app"
                if let slash = prefix.lastIndex(of: "/") {
                    name = String(prefix[prefix.index(after: slash)...])
                } else {
                    name = prefix
                }
            } else {
                name = URL(fileURLWithPath: comm).lastPathComponent
            }

            var key = name
            if key.contains(" Helper") {
                key = String(key.split(separator: " ").first ?? Substring(key))
            }
            if key == "Google" && comm.contains("Google Chrome.app") { key = "Google Chrome" }
            if key == "plugin-container" && comm.contains("Firefox.app") { key = "Firefox" }

            var acc = map[key, default: Accum()]
            acc.count += 1
            acc.rssKB += rss
            acc.cpu += cpu
            if acc.bundlePath == nil, let bp = bundlePath, !bp.contains("/Frameworks/"), !bp.contains("/Helpers/") {
                acc.bundlePath = bp
            }
            acc.pids.append(pid)
            map[key] = acc
        }

        return map
            .map { (k, v) in
                AppProcessGroup(
                    id: k,
                    name: k,
                    processCount: v.count,
                    rssBytes: v.rssKB * 1024,
                    cpuPercent: v.cpu,
                    bundlePath: v.bundlePath,
                    pids: v.pids,
                    canQuit: !protectedNames.contains(k) && v.bundlePath != nil
                )
            }
            .filter { $0.rssBytes >= 15 * 1024 * 1024 }
            .sorted { $0.rssBytes > $1.rssBytes }
            .prefix(12)
            .map { $0 }
    }

    static func terminateApp(_ group: AppProcessGroup) {
        if let path = group.bundlePath {
            let url = URL(fileURLWithPath: path)
            for app in NSWorkspace.shared.runningApplications where app.bundleURL == url {
                app.terminate()
                return
            }
        }
        for pid in group.pids {
            kill(pid, SIGTERM)
        }
    }

    // MARK: Dynamic User LaunchAgents Discovery (works on any Mac)

    private static func readUserLaunchAgents() -> [UserAgentStatus] {
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let plists = files.filter { $0.pathExtension == "plist" }.sorted { $0.lastPathComponent < $1.lastPathComponent }

        // Parse launchctl list once into [label: pid?]
        var pidMap: [String: Int] = [:]
        let lcOut = runCommand("/bin/launchctl", ["list"])
        for line in lcOut.split(separator: "\n").dropFirst() {
            let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            if parts.count == 3, let pid = Int(parts[0]) {
                pidMap[String(parts[2])] = pid
            }
        }

        return plists.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = dict["Label"] as? String else { return nil }
            return UserAgentStatus(id: label, label: label, pid: pidMap[label])
        }
    }
}

// MARK: - Formatting Helpers

enum ByteFmt {
    static func string(_ bytes: UInt64) -> String {
        let b = Double(bytes)
        if b >= 1_073_741_824 { return String(format: "%.2f GB", b / 1_073_741_824) }
        if b >= 1_048_576 { return String(format: "%.0f MB", b / 1_048_576) }
        if b >= 1024 { return String(format: "%.0f KB", b / 1024) }
        return "\(bytes) B"
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let totalMins = Int(seconds) / 60
        let days = totalMins / (60 * 24)
        let hours = (totalMins % (60 * 24)) / 60
        let mins = totalMins % 60
        if days > 0 { return "\(days)d \(hours)h \(mins)m" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }
}
