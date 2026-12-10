import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct VolumeInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let fileSystem: String
    let mountPoint: String?
    let capacity: Int64
    let used: Int64
    let available: Int64
    let writable: Bool
    let encrypted: Bool

    var isMounted: Bool { mountPoint != nil }
    var usageRatio: Double {
        capacity > 0 ? min(1, max(0, Double(used) / Double(capacity))) : 0
    }
}

struct SMARTInfo: Hashable {
    let temperatureCelsius: Int?
    let powerOnHours: UInt64?
    let powerCycles: UInt64?
    let unsafeShutdowns: UInt64?
    let percentageUsed: UInt64?
    let availableSpare: UInt64?
    let availableSpareThreshold: UInt64?
    let mediaErrors: UInt64?
    let errorLogEntries: UInt64?
    let dataReadBytes: UInt64?
    let dataWrittenBytes: UInt64?
    let controllerBusyMinutes: UInt64?
    let hostReadCommands: UInt64?
    let hostWriteCommands: UInt64?

    static let unavailable = SMARTInfo(
        temperatureCelsius: nil,
        powerOnHours: nil,
        powerCycles: nil,
        unsafeShutdowns: nil,
        percentageUsed: nil,
        availableSpare: nil,
        availableSpareThreshold: nil,
        mediaErrors: nil,
        errorLogEntries: nil,
        dataReadBytes: nil,
        dataWrittenBytes: nil,
        controllerBusyMinutes: nil,
        hostReadCommands: nil,
        hostWriteCommands: nil
    )

    var hasData: Bool {
        powerOnHours != nil || powerCycles != nil || temperatureCelsius != nil || percentageUsed != nil
    }

    var remainingLifePercent: UInt64? {
        percentageUsed.map { 100 - min(100, $0) }
    }
}

enum HealthLevel: Int, Comparable, Hashable {
    case good = 0
    case unknown = 1
    case warning = 2
    case critical = 3

    static func < (lhs: HealthLevel, rhs: HealthLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .good: return "良好"
        case .unknown: return "未知"
        case .warning: return "需要关注"
        case .critical: return "存在风险"
        }
    }

    var color: Color {
        switch self {
        case .good: return .green
        case .unknown: return .secondary
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var symbol: String {
        switch self {
        case .good: return "checkmark.shield.fill"
        case .unknown: return "shield.fill"
        case .warning: return "exclamationmark.shield.fill"
        case .critical: return "xmark.shield.fill"
        }
    }
}

struct HealthIssue: Hashable {
    let level: HealthLevel
    let message: String
}

struct HealthAssessment: Hashable {
    let level: HealthLevel
    let issues: [HealthIssue]

    static func evaluate(smartStatus: String?, smart: SMARTInfo) -> HealthAssessment {
        var issues: [HealthIssue] = []

        if smartStatus == "Failing" {
            issues.append(HealthIssue(level: .critical, message: "S.M.A.R.T. 报告硬盘异常，请尽快备份数据"))
        }
        if let errors = smart.mediaErrors, errors > 0 {
            issues.append(HealthIssue(level: .critical, message: "检测到 \(errors) 个介质错误"))
        }
        if let life = smart.remainingLifePercent {
            if life < 10 {
                issues.append(HealthIssue(level: .critical, message: "剩余寿命仅 \(life)%，建议更换硬盘"))
            } else if life < 20 {
                issues.append(HealthIssue(level: .warning, message: "剩余寿命 \(life)%，建议规划更换"))
            }
        }
        if let spare = smart.availableSpare, let threshold = smart.availableSpareThreshold, threshold > 0 {
            if spare <= threshold {
                issues.append(HealthIssue(level: .critical, message: "备用空间 \(spare)% 已低于阈值 \(threshold)%"))
            } else if spare <= threshold + 10 {
                issues.append(HealthIssue(level: .warning, message: "备用空间 \(spare)% 接近阈值 \(threshold)%"))
            }
        }
        if let temperature = smart.temperatureCelsius {
            if temperature >= 70 {
                issues.append(HealthIssue(level: .critical, message: "温度 \(temperature) °C 过高，请立即改善散热"))
            } else if temperature >= 60 {
                issues.append(HealthIssue(level: .warning, message: "温度 \(temperature) °C 偏高，注意散热"))
            }
        }

        if let worst = issues.map(\.level).max() {
            return HealthAssessment(level: worst, issues: issues.sorted { $0.level > $1.level })
        }
        let level: HealthLevel = (smartStatus == "Verified" || smart.hasData) ? .good : .unknown
        return HealthAssessment(level: level, issues: [])
    }
}

struct DriveInfo: Identifiable, Hashable {
    let id: String
    let model: String
    let mediaName: String
    let busProtocol: String
    let partitionScheme: String
    let capacity: Int64
    let isSolidState: Bool
    let isWritable: Bool
    let isEjectable: Bool
    let smartStatus: String
    let blockSize: Int64
    let deviceTreePath: String
    let smart: SMARTInfo
    let health: HealthAssessment
    let volumes: [VolumeInfo]

    var mountedVolumeCount: Int { volumes.filter(\.isMounted).count }
    var used: Int64 {
        min(volumes.reduce(Int64(0)) { partial, volume in
            let (sum, overflow) = partial.addingReportingOverflow(volume.used)
            return overflow ? Int64.max : sum
        }, capacity)
    }

    var reportText: String {
        var lines = [
            "移动硬盘报告",
            "生成时间: \(DateFormatter.reportFormatter.string(from: Date()))",
            "",
            "设备型号: \(model)",
            "介质名称: \(mediaName)",
            "设备标识: /dev/\(id)",
            "容量: \(ByteCountFormatter.string(fromByteCount: capacity, countStyle: .file))",
            "接口: \(busProtocol)",
            "介质类型: \(isSolidState ? "固态硬盘" : "机械硬盘/闪存设备")",
            "分区方案: \(partitionScheme)",
            "S.M.A.R.T.: \(smartStatus)",
            "健康评估: \(health.level.title)",
            "逻辑块大小: \(blockSize > 0 ? "\(blockSize) 字节" : "未提供")",
            "写入权限: \(isWritable ? "可读写" : "只读")",
            "设备路径: \(deviceTreePath.isEmpty ? "未提供" : deviceTreePath)",
            "",
            "健康与通电信息",
            "温度: \(smart.temperatureCelsius.map { "\($0) C" } ?? "未提供")",
            "通电时间: \(smart.powerOnHours.map { "\($0) 小时" } ?? "未提供")",
            "通电次数: \(smart.powerCycles.map { "\($0) 次" } ?? "未提供")",
            "异常断电: \(smart.unsafeShutdowns.map { "\($0) 次" } ?? "未提供")",
            "剩余寿命: \(smart.remainingLifePercent.map { "\($0)%" } ?? "未提供")",
            "可用备用空间: \(smart.availableSpare.map { "\($0)%" } ?? "未提供")",
            "介质错误: \(smart.mediaErrors.map(String.init) ?? "未提供")",
            "错误日志条目: \(smart.errorLogEntries.map(String.init) ?? "未提供")",
            "累计读取: \(smart.dataReadBytes.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .file) } ?? "未提供")",
            "累计写入: \(smart.dataWrittenBytes.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .file) } ?? "未提供")",
            "控制器忙碌: \(smart.controllerBusyMinutes.map { "\($0) 分钟" } ?? "未提供")",
            ""
        ]

        if !health.issues.isEmpty {
            lines.append("健康提示")
            lines.append(contentsOf: health.issues.map { "- [\($0.level.title)] \($0.message)" })
            lines.append("")
        }

        lines.append("卷信息")
        for volume in volumes {
            lines.append("- \(volume.name) [\(volume.id)] \(volume.fileSystem), \(volume.isMounted ? volume.mountPoint ?? "已挂载" : "未挂载"), 已用 \(ByteCountFormatter.string(fromByteCount: volume.used, countStyle: .file))")
        }
        return lines.joined(separator: "\n")
    }

    /// Machine-readable report. Byte and counter values are raw numbers so the output can be diffed or tracked over time.
    var reportJSON: Data {
        func optional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
        let report: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "device": [
                "identifier": id,
                "model": model,
                "mediaName": mediaName,
                "busProtocol": busProtocol,
                "partitionScheme": partitionScheme,
                "capacityBytes": capacity,
                "usedBytes": used,
                "solidState": isSolidState,
                "writable": isWritable,
                "ejectable": isEjectable,
                "smartStatus": smartStatus,
                "blockSize": blockSize,
                "deviceTreePath": deviceTreePath
            ],
            "health": [
                "level": health.level.title,
                "issues": health.issues.map { ["level": $0.level.title, "message": $0.message] }
            ],
            "smart": [
                "temperatureCelsius": optional(smart.temperatureCelsius),
                "powerOnHours": optional(smart.powerOnHours),
                "powerCycles": optional(smart.powerCycles),
                "unsafeShutdowns": optional(smart.unsafeShutdowns),
                "percentageUsed": optional(smart.percentageUsed),
                "availableSpare": optional(smart.availableSpare),
                "availableSpareThreshold": optional(smart.availableSpareThreshold),
                "mediaErrors": optional(smart.mediaErrors),
                "errorLogEntries": optional(smart.errorLogEntries),
                "dataReadBytes": optional(smart.dataReadBytes),
                "dataWrittenBytes": optional(smart.dataWrittenBytes),
                "controllerBusyMinutes": optional(smart.controllerBusyMinutes),
                "hostReadCommands": optional(smart.hostReadCommands),
                "hostWriteCommands": optional(smart.hostWriteCommands)
            ],
            "volumes": volumes.map { volume -> [String: Any] in
                [
                    "identifier": volume.id,
                    "name": volume.name,
                    "fileSystem": volume.fileSystem,
                    "mountPoint": optional(volume.mountPoint),
                    "capacityBytes": volume.capacity,
                    "usedBytes": volume.used,
                    "availableBytes": volume.available,
                    "encrypted": volume.encrypted
                ]
            }
        ]
        return (try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}

private extension DateFormatter {
    static let reportFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static let fileStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}

private final class LockedData {
    private let lock = NSLock()
    private var storage = Data()

    func set(_ data: Data) {
        lock.lock()
        storage = data
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

enum DiskServiceError: LocalizedError {
    case commandFailed(String)
    case commandTimedOut
    case invalidData

    var errorDescription: String? {
        switch self {
        case .commandFailed(let message): return message
        case .commandTimedOut: return "磁盘响应超时，请检查连接后重试"
        case .invalidData: return "系统返回了无法识别的磁盘信息"
        }
    }
}

enum DiskService {
    struct CommandOutput {
        let stdout: Data
        let stderr: String
        let status: Int32
    }

    static func run(_ arguments: [String], timeout: TimeInterval = 8) throws -> CommandOutput {
        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        let output = LockedData()
        let errorOutput = LockedData()
        let readers = DispatchGroup()
        let finished = DispatchSemaphore(value: 0)

        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = standardError
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.terminationHandler = { _ in finished.signal() }

        try process.run()

        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            output.set(standardOutput.fileHandleForReading.readDataToEndOfFile())
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            errorOutput.set(standardError.fileHandleForReading.readDataToEndOfFile())
            readers.leave()
        }

        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            _ = finished.wait(timeout: .now() + 1)
            throw DiskServiceError.commandTimedOut
        }
        _ = readers.wait(timeout: .now() + 1)

        let error = String(data: errorOutput.get(), encoding: .utf8) ?? ""
        return CommandOutput(stdout: output.get(), stderr: error, status: process.terminationStatus)
    }

    static func runChecked(_ arguments: [String]) throws -> String {
        let result = try run(arguments)
        let output = String(data: result.stdout, encoding: .utf8) ?? ""
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw DiskServiceError.commandFailed(message.isEmpty ? fallback : message)
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func plist(_ arguments: [String]) throws -> [String: Any] {
        let result = try run(arguments)
        guard result.status == 0 else {
            throw DiskServiceError.commandFailed(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let object = try PropertyListSerialization.propertyList(from: result.stdout, options: [], format: nil)
        guard let dictionary = object as? [String: Any] else { throw DiskServiceError.invalidData }
        return dictionary
    }

    static func scanExternalDrives() throws -> [DriveInfo] {
        let diskList = try plist(["list", "-plist", "external"])
        let allEntries = diskList["AllDisksAndPartitions"] as? [[String: Any]] ?? []
        let diskEntries = allEntries.filter {
            guard let identifier = string($0, "DeviceIdentifier"), identifier.hasPrefix("disk") else { return false }
            let numericSuffix = identifier.dropFirst(4)
            let isWholeDiskID = !numericSuffix.isEmpty && numericSuffix.allSatisfy(\.isNumber)
            let isVirtualContainer = $0["APFSPhysicalStores"] != nil || $0["APFSVolumes"] != nil
            return isWholeDiskID && !isVirtualContainer
        }

        // `diskutil info` is the slow part of a scan; query every drive concurrently so one
        // sluggish USB bridge does not multiply the total refresh time.
        let identifiers = diskEntries.map { string($0, "DeviceIdentifier") ?? "" }
        var infos = [[String: Any]](repeating: [:], count: identifiers.count)
        let infoLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: identifiers.count) { index in
            guard !identifiers[index].isEmpty else { return }
            let info = (try? plist(["info", "-plist", "/dev/\(identifiers[index])"])) ?? [:]
            infoLock.lock()
            infos[index] = info
            infoLock.unlock()
        }

        let drives: [DriveInfo] = diskEntries.enumerated().compactMap { index, entry -> DriveInfo? in
            guard let identifier = string(entry, "DeviceIdentifier") else { return nil }
            let info = infos[index]
            let rawPartitions = entry["Partitions"] as? [[String: Any]] ?? []
            let volumes = discoverVolumes(for: identifier, partitions: rawPartitions, allEntries: allEntries, writable: boolean(info, "WritableMedia"))

            let mediaName = string(info, "MediaName") ?? "外置磁盘"
            let registryName = string(info, "IORegistryEntryName") ?? ""
            let model = registryName.isEmpty ? "\(mediaName) (\(identifier))" : registryName.replacingOccurrences(of: " Media", with: "")
            let smartDictionary = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:]
            let smart = parseSMART(smartDictionary)
            let rawSMARTStatus = string(info, "SMARTStatus")

            return DriveInfo(
                id: identifier,
                model: model,
                mediaName: mediaName,
                busProtocol: string(info, "BusProtocol") ?? "未知接口",
                partitionScheme: partitionSchemeName(string(entry, "Content") ?? string(info, "Content") ?? "未知"),
                capacity: integer(info, "TotalSize") ?? integer(entry, "Size") ?? 0,
                isSolidState: boolean(info, "SolidState"),
                isWritable: boolean(info, "WritableMedia"),
                isEjectable: info.isEmpty || boolean(info, "Ejectable"),
                smartStatus: smartName(rawSMARTStatus),
                blockSize: integer(info, "DeviceBlockSize") ?? 0,
                deviceTreePath: string(info, "DeviceTreePath") ?? "",
                smart: smart,
                health: HealthAssessment.evaluate(smartStatus: rawSMARTStatus, smart: smart),
                volumes: volumes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            )
        }
        .sorted { $0.model.localizedStandardCompare($1.model) == .orderedAscending }
        return drives
    }

    private static func discoverVolumes(
        for wholeDisk: String,
        partitions: [[String: Any]],
        allEntries: [[String: Any]],
        writable: Bool
    ) -> [VolumeInfo] {
        var volumes: [VolumeInfo] = []

        for container in allEntries {
            let stores = container["APFSPhysicalStores"] as? [[String: Any]] ?? []
            let belongsToDisk = stores.contains {
                guard let storeID = string($0, "DeviceIdentifier") else { return false }
                return storeID.hasPrefix(wholeDisk + "s")
            }
            guard belongsToDisk else { continue }

            let apfsVolumes = container["APFSVolumes"] as? [[String: Any]] ?? []
            let capacity = integer(container, "Size") ?? 0
            let totalUsed = apfsVolumes.reduce(Int64(0)) { partial, volume in
                let (sum, overflow) = partial.addingReportingOverflow(integer(volume, "CapacityInUse") ?? 0)
                return overflow ? Int64.max : sum
            }
            let available = max(0, capacity - totalUsed)
            for volume in apfsVolumes {
                guard let volumeID = string(volume, "DeviceIdentifier") else { continue }
                let mount = string(volume, "MountPoint").flatMap { $0.isEmpty ? nil : $0 }
                let usage = mountedVolumeUsage(at: mount)
                volumes.append(VolumeInfo(
                    id: volumeID,
                    name: string(volume, "VolumeName") ?? volumeID,
                    fileSystem: "APFS",
                    mountPoint: mount,
                    capacity: usage.capacity ?? capacity,
                    used: integer(volume, "CapacityInUse") ?? usage.used ?? 0,
                    available: usage.available ?? available,
                    writable: writable,
                    encrypted: boolean(volume, "Encryption") || boolean(volume, "FileVault")
                ))
            }
        }

        for partition in partitions {
            guard let partitionID = string(partition, "DeviceIdentifier") else { continue }
            let content = string(partition, "Content") ?? ""
            let name = string(partition, "VolumeName") ?? ""
            guard !name.isEmpty, content != "EFI", !volumes.contains(where: { $0.id == partitionID }) else { continue }
            let mount = string(partition, "MountPoint").flatMap { $0.isEmpty ? nil : $0 }
            let usage = mountedVolumeUsage(at: mount)
            let capacity = usage.capacity ?? integer(partition, "Size") ?? 0
            let available = usage.available ?? 0
            volumes.append(VolumeInfo(
                id: partitionID,
                name: name,
                fileSystem: fileSystemName(content),
                mountPoint: mount,
                capacity: capacity,
                used: usage.used ?? max(0, capacity - available),
                available: available,
                writable: writable,
                encrypted: boolean(partition, "Encryption")
            ))
        }
        return volumes
    }

    private static func mountedVolumeUsage(at mountPoint: String?) -> (capacity: Int64?, available: Int64?, used: Int64?) {
        guard let mountPoint else { return (nil, nil, nil) }
        let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) else {
            return (nil, nil, nil)
        }
        let capacity = values.volumeTotalCapacity.map(Int64.init)
        let available = values.volumeAvailableCapacity.map(Int64.init)
        let used: Int64?
        if let capacity, let available {
            used = max(0, capacity - available)
        } else {
            used = nil
        }
        return (capacity, available, used)
    }

    static func parseSMART(_ dictionary: [String: Any]) -> SMARTInfo {
        let temperatureRaw = unsigned(dictionary, "TEMPERATURE")
        let temperature = temperatureRaw.map { value -> Int in
            value > 200 ? Int(value) - 273 : Int(value)
        }
        return SMARTInfo(
            temperatureCelsius: temperature,
            powerOnHours: combinedUnsigned(dictionary, "POWER_ON_HOURS"),
            powerCycles: combinedUnsigned(dictionary, "POWER_CYCLES"),
            unsafeShutdowns: combinedUnsigned(dictionary, "UNSAFE_SHUTDOWNS"),
            percentageUsed: unsigned(dictionary, "PERCENTAGE_USED"),
            availableSpare: unsigned(dictionary, "AVAILABLE_SPARE"),
            availableSpareThreshold: unsigned(dictionary, "AVAILABLE_SPARE_THRESHOLD"),
            mediaErrors: combinedUnsigned(dictionary, "MEDIA_ERRORS"),
            errorLogEntries: combinedUnsigned(dictionary, "NUM_ERROR_INFO_LOG_ENTRIES"),
            dataReadBytes: byteCountFromDataUnits(combinedUnsigned(dictionary, "DATA_UNITS_READ")),
            dataWrittenBytes: byteCountFromDataUnits(combinedUnsigned(dictionary, "DATA_UNITS_WRITTEN")),
            controllerBusyMinutes: combinedUnsigned(dictionary, "CONTROLLER_BUSY_TIME"),
            hostReadCommands: combinedUnsigned(dictionary, "HOST_READ_COMMANDS"),
            hostWriteCommands: combinedUnsigned(dictionary, "HOST_WRITE_COMMANDS")
        )
    }

    private static func combinedUnsigned(_ dictionary: [String: Any], _ key: String) -> UInt64? {
        let low = unsigned(dictionary, key + "_0")
        let high = unsigned(dictionary, key + "_1")
        guard low != nil || high != nil else { return unsigned(dictionary, key) }
        return (high ?? 0) &* 4_294_967_296 &+ (low ?? 0)
    }

    private static func byteCountFromDataUnits(_ units: UInt64?) -> UInt64? {
        units.map { value in
            let (bytes, overflow) = value.multipliedReportingOverflow(by: 512_000)
            return overflow ? UInt64.max : bytes
        }
    }

    private static func unsigned(_ dictionary: [String: Any], _ key: String) -> UInt64? {
        if let number = dictionary[key] as? NSNumber { return number.uint64Value }
        if let value = dictionary[key] as? UInt64 { return value }
        if let value = dictionary[key] as? Int, value >= 0 { return UInt64(value) }
        return nil
    }

    private static func string(_ dictionary: [String: Any], _ key: String) -> String? {
        dictionary[key] as? String
    }

    private static func integer(_ dictionary: [String: Any], _ key: String) -> Int64? {
        if let number = dictionary[key] as? NSNumber { return number.int64Value }
        if let value = dictionary[key] as? Int64 { return value }
        if let value = dictionary[key] as? Int { return Int64(value) }
        return nil
    }

    private static func boolean(_ dictionary: [String: Any], _ key: String) -> Bool {
        (dictionary[key] as? NSNumber)?.boolValue ?? (dictionary[key] as? Bool) ?? false
    }

    private static func partitionSchemeName(_ raw: String) -> String {
        switch raw {
        case "GUID_partition_scheme": return "GUID 分区表"
        case "FDisk_partition_scheme": return "主引导记录 (MBR)"
        case "Apple_partition_scheme": return "Apple 分区表"
        default: return raw
        }
    }

    private static func fileSystemName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "apple_apfs": return "APFS"
        case "apple_hfs": return "Mac OS 扩展"
        case "microsoft basic data", "windows_ntfs": return "Windows 数据卷"
        case "linux filesystem": return "Linux 文件系统"
        default: return raw.isEmpty ? "未知格式" : raw
        }
    }

    private static func smartName(_ raw: String?) -> String {
        switch raw {
        case "Verified": return "已验证"
        case "Failing": return "异常"
        case "Not Supported": return "设备未提供"
        case .some(let value): return value
        case .none: return "未知"
        }
    }
}

final class DriveStore: ObservableObject {
    enum ReportFormat {
        case text
        case json
    }

    @Published var drives: [DriveInfo] = []
    @Published var selectedDriveID: String?
    @Published var isLoading = false
    @Published var operationDriveID: String?
    @Published var statusMessage = "正在读取外置硬盘…"
    @Published var isError = false
    @Published var selectedDetailSection = "概览"
    @Published var lastRefreshed: Date?

    private var observers: [NSObjectProtocol] = []
    private var refreshWorkItem: DispatchWorkItem?
    private var needsRefreshAfterLoad = false
    private var keepStatusOnNextRefresh = false

    var selectedDrive: DriveInfo? {
        drives.first { $0.id == selectedDriveID }
    }

    var mountedVolumeTotal: Int {
        drives.reduce(0) { $0 + $1.mountedVolumeCount }
    }

    var worstHealth: HealthLevel? {
        drives.map(\.health.level).max()
    }

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRefresh()
            })
        }
    }

    deinit {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    func refresh() {
        // A mount/unmount notification can arrive while a scan is still running; remember it
        // instead of dropping it, otherwise the list can show a stale state until the next event.
        guard !isLoading else {
            needsRefreshAfterLoad = true
            return
        }
        isLoading = true
        needsRefreshAfterLoad = false
        if drives.isEmpty { statusMessage = "正在读取外置硬盘…" }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Result { try DiskService.scanExternalDrives() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                switch outcome {
                case .success(let result):
                    self.drives = result
                    self.lastRefreshed = Date()
                    if self.selectedDriveID == nil || !result.contains(where: { $0.id == self.selectedDriveID }) {
                        self.selectedDriveID = result.first?.id
                    }
                    if self.keepStatusOnNextRefresh {
                        self.keepStatusOnNextRefresh = false
                    } else if self.operationDriveID == nil {
                        self.isError = false
                        self.statusMessage = result.isEmpty ? "未检测到外置硬盘" : "已读取 \(result.count) 个外置硬盘"
                    }
                case .failure(let error):
                    self.isError = true
                    self.statusMessage = error.localizedDescription
                }
                if self.needsRefreshAfterLoad {
                    self.scheduleRefresh(delay: 0.2)
                }
            }
        }
    }

    func open(_ volume: VolumeInfo) {
        guard let mountPoint = volume.mountPoint else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: mountPoint, isDirectory: true))
    }

    func isBusy(_ drive: DriveInfo) -> Bool {
        guard let operationDriveID else { return false }
        return operationDriveID == drive.id || drive.volumes.contains { $0.id == operationDriveID }
    }

    func copyReport(for drive: DriveInfo) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(drive.reportText, forType: .string)
        isError = false
        statusMessage = "\(drive.model) 的完整报告已复制"
    }

    func exportReport(for drive: DriveInfo, format: ReportFormat) {
        let panel = NSSavePanel()
        let stamp = DateFormatter.fileStampFormatter.string(from: Date())
        let baseName = "DiskThings-\(drive.model)-\(stamp)"
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        switch format {
        case .text:
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = baseName + ".txt"
        case .json:
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = baseName + ".json"
        }
        panel.canCreateDirectories = true
        panel.title = "导出磁盘报告"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data
        switch format {
        case .text: data = Data(drive.reportText.utf8)
        case .json: data = drive.reportJSON
        }
        do {
            try data.write(to: url, options: .atomic)
            isError = false
            statusMessage = "报告已导出到 \(url.lastPathComponent)"
        } catch {
            isError = true
            statusMessage = "导出失败: \(error.localizedDescription)"
        }
    }

    func mount(_ volume: VolumeInfo) {
        perform("正在挂载 \(volume.name)…", driveID: volume.id, arguments: ["mount", "/dev/\(volume.id)"])
    }

    func unmount(_ volume: VolumeInfo) {
        perform("正在卸载 \(volume.name)…", driveID: volume.id, arguments: ["unmount", "/dev/\(volume.id)"])
    }

    func mountAll(_ drive: DriveInfo) {
        perform("正在挂载 \(drive.model) 的所有卷…", driveID: drive.id, arguments: ["mountDisk", "/dev/\(drive.id)"])
    }

    func unmount(_ drive: DriveInfo) {
        perform("正在卸载 \(drive.model)…", driveID: drive.id, arguments: ["unmountDisk", "/dev/\(drive.id)"])
    }

    func eject(_ drive: DriveInfo) {
        perform("正在安全推出 \(drive.model)…", driveID: drive.id, arguments: ["eject", "/dev/\(drive.id)"])
    }

    /// Ejects every ejectable external drive one after another and reports which ones refused.
    func ejectAll() {
        let targets = drives.filter(\.isEjectable)
        guard operationDriveID == nil, !targets.isEmpty else { return }
        operationDriveID = targets[0].id
        statusMessage = "正在推出全部 \(targets.count) 个外置硬盘…"
        isError = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failures: [String] = []
            for drive in targets {
                DispatchQueue.main.async { self?.operationDriveID = drive.id }
                do {
                    _ = try DiskService.runChecked(["eject", "/dev/\(drive.id)"])
                } catch {
                    failures.append("\(drive.model): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.operationDriveID = nil
                if failures.isEmpty {
                    self.isError = false
                    self.statusMessage = "已安全推出 \(targets.count) 个外置硬盘"
                } else {
                    self.isError = true
                    self.statusMessage = "\(failures.count) 个硬盘未能推出 — " + failures.joined(separator: "；")
                }
                self.keepStatusOnNextRefresh = true
                self.scheduleRefresh(delay: 0.35)
            }
        }
    }

    private func perform(_ message: String, driveID: String, arguments: [String]) {
        guard operationDriveID == nil else { return }
        operationDriveID = driveID
        statusMessage = message
        isError = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let output = try DiskService.runChecked(arguments)
                DispatchQueue.main.async {
                    self?.operationDriveID = nil
                    self?.statusMessage = output.isEmpty ? "操作完成" : output
                    self?.keepStatusOnNextRefresh = true
                    self?.scheduleRefresh(delay: 0.35)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.operationDriveID = nil
                    self?.isError = true
                    self?.statusMessage = error.localizedDescription
                    self?.keepStatusOnNextRefresh = true
                    self?.scheduleRefresh(delay: 0.8)
                }
            }
        }
    }

    private func scheduleRefresh(delay: TimeInterval = 0.5) {
        refreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

struct ContentView: View {
    @ObservedObject var store: DriveStore

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 310)
        } detail: {
            Group {
                if let drive = store.selectedDrive {
                    DriveDetailView(drive: drive, store: store)
                } else {
                    EmptyDriveView(isLoading: store.isLoading, refresh: store.refresh)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 820, minHeight: 560)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: store.refresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新磁盘信息")
                .disabled(store.isLoading || store.operationDriveID != nil)
            }
        }
        .onAppear { store.refresh() }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("DiskThings")
                        .font(.title2.weight(.bold))
                }
                Text(store.drives.isEmpty ? "外置存储设备" : "\(store.drives.count) 台设备 · \(store.mountedVolumeTotal) 个卷已挂载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            List(selection: $store.selectedDriveID) {
                Section("外置硬盘") {
                    ForEach(store.drives) { drive in
                        DriveRow(drive: drive, isBusy: store.isBusy(drive))
                            .tag(drive.id)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            HStack(spacing: 7) {
                Image(systemName: store.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(store.isError ? Color.orange : Color.green)
                Text(store.statusMessage)
                    .font(.caption)
                    .lineLimit(2)
                    .help(store.statusMessage)
                Spacer(minLength: 0)
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(12)
        }
    }
}

struct DriveRow: View {
    let drive: DriveInfo
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: drive.isSolidState ? "externaldrive.fill" : "externaldrive")
                    .foregroundStyle(Color.accentColor)
                    .font(.system(size: 18, weight: .medium))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(drive.model)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text("\(ByteCountFormatter.string(fromByteCount: drive.capacity, countStyle: .file)) · \(drive.busProtocol)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if isBusy {
                ProgressView().controlSize(.small)
            } else if drive.health.level >= .warning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(drive.health.level.color)
                    .help(drive.health.issues.first?.message ?? drive.health.level.title)
            } else {
                Circle()
                    .fill(drive.mountedVolumeCount > 0 ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.vertical, 4)
    }
}

struct DriveDetailView: View {
    private enum DetailSection: String, CaseIterable, Identifiable {
        case overview = "概览"
        case health = "健康"
        case volumes = "卷"

        var id: String { rawValue }
    }

    let drive: DriveInfo
    @ObservedObject var store: DriveStore

    private var isBusy: Bool { store.isBusy(drive) }
    private var selectedSection: DetailSection {
        DetailSection(rawValue: store.selectedDetailSection) ?? .overview
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                sectionPicker
                switch selectedSection {
                case .overview:
                    capacitySection
                    healthSummary
                    informationSection
                case .health:
                    healthSection
                case .volumes:
                    volumesSection
                }
            }
            .padding(28)
            .frame(maxWidth: 920, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: 76, height: 76)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                Image(systemName: drive.isSolidState ? "externaldrive.fill" : "externaldrive")
                    .font(.system(size: 38, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(drive.model)
                    .font(.system(size: 26, weight: .bold))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    StatusPill(text: drive.busProtocol, color: .blue)
                    StatusPill(text: drive.isSolidState ? "固态硬盘" : "机械硬盘", color: drive.isSolidState ? .green : .orange)
                    StatusPill(text: "磁盘 \(drive.id.replacingOccurrences(of: "disk", with: ""))", color: .secondary)
                }
            }

            Spacer()

            HStack(spacing: 10) {
                Menu {
                    Button("复制报告") { store.copyReport(for: drive) }
                    Divider()
                    Button("导出为文本…") { store.exportReport(for: drive, format: .text) }
                    Button("导出为 JSON…") { store.exportReport(for: drive, format: .json) }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .menuStyle(.borderedButton)
                .controlSize(.large)
                .fixedSize()
                .help("复制或导出完整磁盘报告")

                Button {
                    store.eject(drive)
                } label: {
                    Label("安全推出", systemImage: "eject.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || !drive.isEjectable)
                .help("卸载所有卷并安全推出这台硬盘")
            }
        }
    }

    private var sectionPicker: some View {
        Picker("详细信息", selection: $store.selectedDetailSection) {
            ForEach(DetailSection.allCases) { section in
                Text(section.rawValue).tag(section.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 360)
    }

    private var capacitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("存储空间", systemImage: "chart.bar.fill")
                    .font(.headline)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: drive.capacity, countStyle: .file))
                    .font(.headline.monospacedDigit())
            }

            UsageBar(ratio: drive.capacity > 0 ? min(1, max(0, Double(drive.used) / Double(drive.capacity))) : 0)
                .frame(height: 9)

            HStack {
                LegendDot(color: Color.accentColor, text: "已使用 \(ByteCountFormatter.string(fromByteCount: drive.used, countStyle: .file))")
                Spacer()
                Text("可用空间以各卷信息为准")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private var informationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("设备信息").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                InfoField(label: "介质名称", value: drive.mediaName)
                InfoField(label: "连接接口", value: drive.busProtocol)
                InfoField(label: "分区方案", value: drive.partitionScheme)
                InfoField(label: "S.M.A.R.T.", value: drive.smartStatus)
                InfoField(label: "写入权限", value: drive.isWritable ? "可读写" : "只读")
                InfoField(label: "设备标识", value: "/dev/\(drive.id)")
                InfoField(label: "逻辑块大小", value: drive.blockSize > 0 ? "\(drive.blockSize) 字节" : "未提供")
                InfoField(label: "已挂载卷", value: "\(drive.mountedVolumeCount) / \(drive.volumes.count)")
                InfoField(label: "可安全推出", value: drive.isEjectable ? "支持" : "不支持")
            }
            if !drive.deviceTreePath.isEmpty {
                InfoField(label: "设备树路径", value: drive.deviceTreePath)
                    .padding(.top, 2)
            }
        }
    }

    private var healthSummary: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(healthColor.opacity(0.12))
                    .frame(width: 52, height: 52)
                Image(systemName: healthSymbol)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(healthColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("硬盘健康")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(drive.health.level.title)
                    .font(.title3.weight(.semibold))
                Text(drive.health.issues.first?.message ?? "S.M.A.R.T. \(drive.smartStatus)")
                    .font(.caption)
                    .foregroundStyle(drive.health.issues.isEmpty ? Color.secondary : drive.health.level.color)
                    .lineLimit(1)
            }
            Spacer()
            SummaryValue(label: "温度", value: drive.smart.temperatureCelsius.map { "\($0) C" } ?? "未提供")
            SummaryValue(label: "通电时间", value: drive.smart.powerOnHours.map { "\($0) 小时" } ?? "未提供")
            SummaryValue(label: "剩余寿命", value: drive.smart.remainingLifePercent.map { "\($0)%" } ?? "未提供")
            Button("查看全部") { store.selectedDetailSection = DetailSection.health.rawValue }
                .buttonStyle(.borderless)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(healthColor.opacity(0.12))
                        .frame(width: 56, height: 56)
                    Image(systemName: healthSymbol)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(healthColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("健康评估：\(drive.health.level.title)")
                        .font(.title3.weight(.semibold))
                    Text(drive.smart.hasData ? "S.M.A.R.T. \(drive.smartStatus) · NVMe / S.M.A.R.T. 设备统计" : "S.M.A.R.T. \(drive.smartStatus) · 该设备未向 macOS 提供详细健康统计")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let life = drive.smart.remainingLifePercent {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(life)%")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(life < 20 ? Color.orange : Color.green)
                        Text("预计剩余寿命")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))

            if !drive.health.issues.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(drive.health.issues, id: \.self) { issue in
                        Label(issue.message, systemImage: issue.level == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(issue.level.color)
                            .font(.callout)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(drive.health.level.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(drive.health.level.color.opacity(0.35), lineWidth: 1))
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                HealthMetricCard(icon: "clock.arrow.circlepath", label: "通电时间", value: powerOnText, detail: powerOnDetail, color: .blue)
                HealthMetricCard(icon: "power", label: "通电次数", value: countText(drive.smart.powerCycles), detail: "累计电源循环", color: .green)
                HealthMetricCard(icon: "bolt.trianglebadge.exclamationmark.fill", label: "异常断电", value: countText(drive.smart.unsafeShutdowns), detail: "累计非正常关机", color: .orange)
                HealthMetricCard(icon: "thermometer.medium", label: "当前温度", value: drive.smart.temperatureCelsius.map { "\($0) C" } ?? "未提供", detail: temperatureDetail, color: temperatureColor)
                HealthMetricCard(icon: "heart.fill", label: "剩余寿命", value: percentText(drive.smart.remainingLifePercent), detail: "已消耗 \(percentText(drive.smart.percentageUsed))", color: lifeColor)
                HealthMetricCard(icon: "shippingbox.fill", label: "备用空间", value: percentText(drive.smart.availableSpare), detail: "阈值 \(percentText(drive.smart.availableSpareThreshold))", color: .teal)
                HealthMetricCard(icon: "arrow.down.circle.fill", label: "累计读取", value: byteText(drive.smart.dataReadBytes), detail: commandDetail(drive.smart.hostReadCommands), color: .blue)
                HealthMetricCard(icon: "arrow.up.circle.fill", label: "累计写入", value: byteText(drive.smart.dataWrittenBytes), detail: commandDetail(drive.smart.hostWriteCommands), color: .indigo)
                HealthMetricCard(icon: "exclamationmark.octagon.fill", label: "介质错误", value: plainNumber(drive.smart.mediaErrors), detail: "硬件介质错误计数", color: errorColor)
                HealthMetricCard(icon: "doc.text.magnifyingglass", label: "错误日志", value: plainNumber(drive.smart.errorLogEntries), detail: "错误信息日志条目", color: .secondary)
                HealthMetricCard(icon: "timer", label: "控制器忙碌", value: minuteText(drive.smart.controllerBusyMinutes), detail: "累计控制器工作时间", color: .mint)
                HealthMetricCard(icon: "memorychip.fill", label: "逻辑块大小", value: drive.blockSize > 0 ? "\(drive.blockSize) B" : "未提供", detail: drive.busProtocol, color: .secondary)
            }
        }
    }

    private var healthColor: Color { drive.health.level.color }
    private var healthSymbol: String { drive.health.level.symbol }

    private var temperatureColor: Color {
        guard let value = drive.smart.temperatureCelsius else { return .secondary }
        return value >= 70 ? .red : value >= 60 ? .orange : value >= 50 ? .yellow : .green
    }

    private var temperatureDetail: String {
        guard let value = drive.smart.temperatureCelsius else { return "设备未提供" }
        return value >= 70 ? "温度过高" : value >= 60 ? "温度偏高" : value >= 50 ? "注意散热" : "温度正常"
    }

    private var lifeColor: Color {
        guard let value = drive.smart.remainingLifePercent else { return .secondary }
        return value < 20 ? .red : value < 50 ? .orange : .green
    }

    private var errorColor: Color {
        (drive.smart.mediaErrors ?? 0) > 0 ? .red : .green
    }

    private var powerOnText: String {
        drive.smart.powerOnHours.map { "\($0) 小时" } ?? "未提供"
    }

    private var powerOnDetail: String {
        guard let hours = drive.smart.powerOnHours else { return "设备未提供" }
        return "约 \(hours / 24) 天 \(hours % 24) 小时"
    }

    private func countText(_ value: UInt64?) -> String {
        value.map { "\($0) 次" } ?? "未提供"
    }

    private func percentText(_ value: UInt64?) -> String {
        value.map { "\($0)%" } ?? "未提供"
    }

    private func plainNumber(_ value: UInt64?) -> String {
        value.map(String.init) ?? "未提供"
    }

    private func minuteText(_ value: UInt64?) -> String {
        value.map { "\($0) 分钟" } ?? "未提供"
    }

    private func byteText(_ value: UInt64?) -> String {
        guard let value else { return "未提供" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    private func commandDetail(_ value: UInt64?) -> String {
        guard let value else { return "命令计数未提供" }
        return "\(value.formatted()) 条主机命令"
    }

    private var volumesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("卷").font(.headline)
                Text("\(drive.volumes.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if drive.mountedVolumeCount < drive.volumes.count {
                    Button {
                        store.mountAll(drive)
                    } label: {
                        Label("挂载所有卷", systemImage: "externaldrive.badge.plus")
                    }
                    .disabled(isBusy)
                }
                if drive.mountedVolumeCount > 0 {
                    Button {
                        store.unmount(drive)
                    } label: {
                        Label("卸载所有卷", systemImage: "externaldrive.badge.minus")
                    }
                    .disabled(isBusy)
                }
            }

            if drive.volumes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.dashed")
                        .foregroundStyle(.secondary)
                    Text("没有可识别的文件系统卷")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(drive.volumes.enumerated()), id: \.element.id) { index, volume in
                        VolumeRow(volume: volume, isBusy: isBusy, store: store)
                        if index < drive.volumes.count - 1 { Divider().padding(.leading, 52) }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
            }
        }
    }
}

struct VolumeRow: View {
    let volume: VolumeInfo
    let isBusy: Bool
    @ObservedObject var store: DriveStore

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill((volume.isMounted ? Color.green : Color.secondary).opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: volume.isMounted ? "internaldrive.fill" : "internaldrive")
                    .foregroundStyle(volume.isMounted ? Color.green : Color.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(volume.name).font(.body.weight(.semibold))
                    if volume.encrypted {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).help("已加密")
                    }
                }
                Text(volume.isMounted ? (volume.mountPoint ?? "已挂载") : "未挂载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(volume.fileSystem)
                    .font(.caption.weight(.medium))
                if volume.capacity > 0 {
                    UsageBar(ratio: volume.usageRatio)
                        .frame(width: 120, height: 5)
                    Text("\(ByteCountFormatter.string(fromByteCount: volume.used, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: volume.capacity, countStyle: .file))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    Text("已用 \(ByteCountFormatter.string(fromByteCount: volume.used, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 150, alignment: .trailing)

            if volume.isMounted {
                Button { store.open(volume) } label: { Image(systemName: "folder").accessibilityLabel("在访达中打开") }
                    .buttonStyle(.borderless)
                    .help("在访达中打开")
                    .disabled(isBusy)
                Button { store.unmount(volume) } label: { Image(systemName: "eject").accessibilityLabel("卸载此卷") }
                    .buttonStyle(.borderless)
                    .help("卸载此卷")
                    .disabled(isBusy)
            } else {
                Button { store.mount(volume) } label: { Image(systemName: "arrow.up.circle").accessibilityLabel("挂载卷") }
                    .buttonStyle(.borderless)
                    .help("挂载卷")
                    .disabled(isBusy)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 66)
    }
}

struct UsageBar: View {
    let ratio: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: .separatorColor).opacity(0.45))
                RoundedRectangle(cornerRadius: 3)
                    .fill(ratio > 0.9 ? Color.orange : Color.accentColor)
                    .frame(width: proxy.size.width * ratio)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("已使用 \(Int((ratio * 100).rounded()))%")
    }
}

struct SummaryValue: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
        }
        .frame(minWidth: 76, alignment: .trailing)
    }
}

struct HealthMetricCard: View {
    let icon: String
    let label: String
    let value: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(color.opacity(0.11))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.1), in: Capsule())
    }
}

struct InfoField: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).lineLimit(2)
        }
    }
}

struct LegendDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct EmptyDriveView: View {
    let isLoading: Bool
    let refresh: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.secondary)
            Text(isLoading ? "正在读取硬盘" : "未检测到外置硬盘")
                .font(.title2.weight(.semibold))
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Button(action: refresh) {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }
            }
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var store: DriveStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if store.drives.isEmpty {
            Text(store.isLoading ? "正在读取外置硬盘…" : "未检测到外置硬盘")
        } else {
            ForEach(store.drives) { drive in
                Menu(menuTitle(for: drive)) {
                    ForEach(drive.volumes) { volume in
                        if volume.isMounted {
                            Button("打开 \(volume.name)") { store.open(volume) }
                        } else {
                            Button("挂载 \(volume.name)") { store.mount(volume) }
                                .disabled(store.operationDriveID != nil)
                        }
                    }
                    if !drive.volumes.isEmpty { Divider() }
                    Button("复制报告") { store.copyReport(for: drive) }
                    Button("安全推出") { store.eject(drive) }
                        .disabled(store.operationDriveID != nil || !drive.isEjectable)
                }
            }
            Divider()
            Button("推出全部外置硬盘") { store.ejectAll() }
                .disabled(store.operationDriveID != nil || !store.drives.contains(where: \.isEjectable))
        }
        Divider()
        if store.isError || store.operationDriveID != nil {
            Text(store.statusMessage)
            Divider()
        }
        Button("刷新") { store.refresh() }
            .keyboardShortcut("r")
        Button("打开 DiskThings") {
            openWindow(id: DiskThingsApp.mainWindowID)
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("退出 DiskThings") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func menuTitle(for drive: DriveInfo) -> String {
        let capacity = ByteCountFormatter.string(fromByteCount: drive.capacity, countStyle: .file)
        let warning = drive.health.level >= .warning ? "⚠️ " : ""
        return "\(warning)\(drive.model) · \(capacity) · \(drive.mountedVolumeCount)/\(drive.volumes.count) 卷"
    }
}

struct SettingsView: View {
    @AppStorage(DiskThingsApp.showMenuBarKey) private var showMenuBarExtra = true

    var body: some View {
        Form {
            Toggle("在菜单栏显示 DiskThings", isOn: $showMenuBarExtra)
            Text("菜单栏图标可快速打开、挂载卷，以及安全推出单个或全部外置硬盘。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 380)
    }
}

#if !DISKTHINGS_TEST
@main
struct DiskThingsApp: App {
    static let mainWindowID = "main"
    static let showMenuBarKey = "showMenuBarExtra"

    @StateObject private var store = DriveStore()
    @AppStorage(showMenuBarKey) private var showMenuBarExtra = true

    var body: some Scene {
        Window("DiskThings", id: Self.mainWindowID) {
            ContentView(store: store)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(after: .newItem) {
                Button("刷新磁盘信息") { store.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("推出全部外置硬盘") { store.ejectAll() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(store.operationDriveID != nil || store.drives.isEmpty)
            }
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarContent(store: store)
        } label: {
            Image(systemName: (store.worstHealth ?? .good) >= .warning ? "externaldrive.badge.exclamationmark" : "externaldrive")
        }

        Settings {
            SettingsView()
        }
    }
}
#else
enum DiskThingsApp {
    static let mainWindowID = "main"
    static let showMenuBarKey = "showMenuBarExtra"
}
#endif
