import AppKit
import IOKit.ps

public enum SystemInfo {
    public static func summary() -> String {
        let info = ProcessInfo.processInfo
        var lines = [
            "Now: \(Date.now.formatted(date: .complete, time: .shortened))",
            "Mac: \(sysctl("hw.model") ?? "Mac"), \(sysctl("machdep.cpu.brand_string") ?? "Apple chip"), \(info.physicalMemory >> 30) GB memory",
            "macOS: \(info.operatingSystemVersionString)",
        ]
        if let battery { lines.append("Battery: \(battery)") }
        if let storage { lines.append("Storage: \(storage)") }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        lines.append("Open apps: \(apps.joined(separator: ", "))")
        return lines.joined(separator: "\n")
    }

    private static var battery: String? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        guard let source = sources.first,
              let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              let level = details[kIOPSCurrentCapacityKey] as? Int
        else { return nil }
        let charging = details[kIOPSIsChargingKey] as? Bool == true
        let plugged = details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        return "\(level)%" + (charging ? ", charging" : plugged ? ", plugged in" : "")
    }

    private static var storage: String? {
        let values = try? URL(filePath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage, let total = values?.volumeTotalCapacity else { return nil }
        let format = ByteCountFormatStyle(style: .file)
        return "\(format.format(free)) free of \(format.format(Int64(total)))"
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}
