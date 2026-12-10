import Foundation
import SwiftUI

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
    var details = VolumeDetails()

    var isMounted: Bool { mountPoint != nil }
    var usageRatio: Double {
        capacity > 0 ? min(1, max(0, Double(used) / Double(capacity))) : 0
    }
}

/// Extra per-volume attributes from `diskutil info` and, when mounted, from the file system itself.
struct VolumeDetails: Hashable {
    var fileSystemName: String?
    var volumeUUID: String?
    var diskUUID: String?
    var allocationBlockSize: Int64?
    var containerReference: String?
    var containerFree: Int64?
    var locked = false
    var bootable = false
    var ownersEnabled: Bool?
    var sealed: String?
    var mountedSnapshots = 0
    var journaled: Bool?
    var caseSensitive: Bool?
    var supportsCloning: Bool?
    var supportsCompression: Bool?
    var readOnly: Bool?
    var maxFileSize: Int64?
    /// Free space including purgeable data macOS can reclaim on demand.
    var availableForImportantUsage: Int64?
}

struct PartitionInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let type: String
    let size: Int64
}

/// Hardware and link details found by walking the IOKit registry above the disk.
struct HardwareInfo: Hashable {
    var vendor: String?
    var product: String?
    var firmware: String?
    var serialNumber: String?
    var mediumType: String?
    var interconnect: String?
    var interconnectLocation: String?
    var transport: String?
    var usbVersion: String?
    var usbLinkSpeedBitsPerSecond: UInt64?
    var usbVendorID: Int?
    var usbProductID: Int?
    var usbPowerMilliamps: Int?
    var pcieLinkGeneration: Int?
    var pcieLinkWidth: Int?
    var pcieMaxLinkGeneration: Int?
    var pcieMaxLinkWidth: Int?

    var hasUSB: Bool { usbVendorID != nil || usbLinkSpeedBitsPerSecond != nil }
    var hasPCIe: Bool { pcieLinkGeneration != nil }

    var usbLinkDescription: String? {
        guard let speed = usbLinkSpeedBitsPerSecond, speed > 0 else { return nil }
        let rate = HardwareInfo.formatBitRate(speed)
        switch speed {
        case ..<2_000_000: return "低速 \(rate)"
        case ..<20_000_000: return "全速 \(rate)"
        case ..<1_000_000_000: return "高速 USB 2.0 · \(rate)"
        case ..<6_000_000_000: return "USB 3.2 Gen 1 · \(rate)"
        case ..<15_000_000_000: return "USB 3.2 Gen 2 · \(rate)"
        case ..<30_000_000_000: return "USB 3.2 Gen 2x2 · \(rate)"
        default: return "USB4 / 雷雳 · \(rate)"
        }
    }

    var pcieLinkDescription: String? {
        guard let generation = pcieLinkGeneration else { return nil }
        let width = pcieLinkWidth.map { " x\($0)" } ?? ""
        let rate = HardwareInfo.pcieTransferRate(generation).map { " · \($0)" } ?? ""
        return "PCIe \(generation).0\(width)\(rate)"
    }

    var pcieMaxDescription: String? {
        guard let generation = pcieMaxLinkGeneration else { return nil }
        return "PCIe \(generation).0" + (pcieMaxLinkWidth.map { " x\($0)" } ?? "")
    }

    var usbIDs: String? {
        guard let vendor = usbVendorID, let product = usbProductID else { return nil }
        return String(format: "%04X:%04X", vendor, product)
    }

    static func formatBitRate(_ bitsPerSecond: UInt64) -> String {
        if bitsPerSecond >= 1_000_000_000 {
            let value = Double(bitsPerSecond) / 1_000_000_000
            return value == value.rounded() ? "\(Int(value)) Gb/s" : String(format: "%.1f Gb/s", value)
        }
        if bitsPerSecond >= 1_000_000 { return "\(bitsPerSecond / 1_000_000) Mb/s" }
        return "\(bitsPerSecond / 1_000) kb/s"
    }

    static func pcieTransferRate(_ generation: Int) -> String? {
        switch generation {
        case 1: return "2.5 GT/s"
        case 2: return "5 GT/s"
        case 3: return "8 GT/s"
        case 4: return "16 GT/s"
        case 5: return "32 GT/s"
        case 6: return "64 GT/s"
        default: return nil
        }
    }

    /// Hides the middle of a serial number so it can be shown on screen without exposing it in screenshots.
    static func masked(_ serial: String) -> String {
        guard serial.count > 6 else { return String(repeating: "•", count: serial.count) }
        return String(serial.prefix(4)) + String(repeating: "•", count: serial.count - 7) + String(serial.suffix(3))
    }
}

/// Cumulative block-storage counters kept by macOS since the drive was attached.
struct IOStatistics: Hashable {
    var bytesRead: UInt64 = 0
    var bytesWritten: UInt64 = 0
    var readOperations: UInt64 = 0
    var writeOperations: UInt64 = 0
    var readErrors: UInt64 = 0
    var writeErrors: UInt64 = 0
    var readRetries: UInt64 = 0
    var writeRetries: UInt64 = 0
    var readTimeNanoseconds: UInt64 = 0
    var writeTimeNanoseconds: UInt64 = 0

    var averageReadLatencyMilliseconds: Double? {
        readOperations > 0 ? Double(readTimeNanoseconds) / Double(readOperations) / 1_000_000 : nil
    }

    var averageWriteLatencyMilliseconds: Double? {
        writeOperations > 0 ? Double(writeTimeNanoseconds) / Double(writeOperations) / 1_000_000 : nil
    }

    var totalErrors: UInt64 { readErrors &+ writeErrors }
}

struct ThroughputSample: Hashable {
    let date: Date
    let readBytesPerSecond: Double
    let writeBytesPerSecond: Double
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

    /// Average bytes written per powered-on day.
    var averageDailyWriteBytes: UInt64? {
        guard let written = dataWrittenBytes, let hours = powerOnHours, hours >= 24 else { return nil }
        return written / (hours / 24)
    }

    /// How many times the full capacity has been written.
    func driveWrites(capacity: Int64) -> Double? {
        guard let written = dataWrittenBytes, capacity > 0 else { return nil }
        return Double(written) / Double(capacity)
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
    var volumes: [VolumeInfo]
    var isRemovable = false
    var hardware = HardwareInfo()
    var partitions: [PartitionInfo] = []
    var ioStatistics: IOStatistics?
    /// False when `diskutil info` could not be read, so model, bus and S.M.A.R.T. fields are placeholders.
    var isInfoComplete = true
    /// Every property read for this drive and its volumes, grouped by source.
    var rawGroups: [RawPropertyGroup] = []

    var mountedVolumeCount: Int { volumes.filter(\.isMounted).count }
    var used: Int64 {
        min(volumes.reduce(Int64(0)) { partial, volume in
            let (sum, overflow) = partial.addingReportingOverflow(volume.used)
            return overflow ? Int64.max : sum
        }, capacity)
    }

    var reportText: String { reportText(includeSerialNumber: false) }

    func reportText(includeSerialNumber: Bool) -> String {
        func bytes(_ value: UInt64?) -> String {
            value.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .file) } ?? "未提供"
        }
        func size(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
        func text(_ value: String?) -> String { value.flatMap { $0.isEmpty ? nil : $0 } ?? "未提供" }
        func yesNo(_ value: Bool?) -> String { value.map { $0 ? "是" : "否" } ?? "未提供" }

        var lines = [
            "移动硬盘报告",
            "生成时间: \(DateFormatter.reportFormatter.string(from: Date()))",
            "",
            "设备型号: \(model)",
            "介质名称: \(mediaName)",
            "厂商: \(text(hardware.vendor))",
            "产品: \(text(hardware.product))",
            "固件版本: \(text(hardware.firmware))",
            "序列号: \(includeSerialNumber ? text(hardware.serialNumber) : (hardware.serialNumber == nil ? "未提供" : "已隐藏"))",
            "设备标识: /dev/\(id)",
            "容量: \(size(capacity)) (\(capacity) 字节)",
            "介质类型: \(isSolidState ? "固态硬盘" : "机械硬盘/闪存设备")",
            "分区方案: \(partitionScheme)",
            "S.M.A.R.T.: \(smartStatus)",
            "健康评估: \(health.level.title)",
            "逻辑块大小: \(blockSize > 0 ? "\(blockSize) 字节" : "未提供")",
            "写入权限: \(isWritable ? "可读写" : "只读")",
            "可移除介质: \(yesNo(isRemovable))",
            "设备路径: \(deviceTreePath.isEmpty ? "未提供" : deviceTreePath)",
            "",
            "连接",
            "接口: \(busProtocol)",
            "物理连接: \(text(hardware.interconnect)) / \(text(hardware.interconnectLocation))",
            "传输协议: \(text(hardware.transport))"
        ]
        if hardware.hasUSB {
            lines += [
                "USB 版本: \(text(hardware.usbVersion))",
                "USB 链路: \(text(hardware.usbLinkDescription))",
                "USB VID:PID: \(text(hardware.usbIDs))",
                "USB 供电分配: \(hardware.usbPowerMilliamps.map { "\($0) mA" } ?? "未提供")"
            ]
        }
        if hardware.hasPCIe {
            lines += [
                "PCIe 当前链路: \(text(hardware.pcieLinkDescription))",
                "PCIe 最大链路: \(text(hardware.pcieMaxDescription))"
            ]
        }

        lines += [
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
            "累计读取: \(bytes(smart.dataReadBytes))",
            "累计写入: \(bytes(smart.dataWrittenBytes))",
            "日均写入: \(bytes(smart.averageDailyWriteBytes))",
            "全盘写入次数: \(smart.driveWrites(capacity: capacity).map { String(format: "%.1f", $0) } ?? "未提供")",
            "主机读取命令: \(smart.hostReadCommands.map(String.init) ?? "未提供")",
            "主机写入命令: \(smart.hostWriteCommands.map(String.init) ?? "未提供")",
            "控制器忙碌: \(smart.controllerBusyMinutes.map { "\($0) 分钟" } ?? "未提供")",
            ""
        ]

        if !health.issues.isEmpty {
            lines.append("健康提示")
            lines.append(contentsOf: health.issues.map { "- [\($0.level.title)] \($0.message)" })
            lines.append("")
        }

        if let stats = ioStatistics {
            lines += [
                "本次连接 I/O 统计",
                "读取: \(bytes(stats.bytesRead)), \(stats.readOperations) 次操作, 错误 \(stats.readErrors), 重试 \(stats.readRetries)",
                "写入: \(bytes(stats.bytesWritten)), \(stats.writeOperations) 次操作, 错误 \(stats.writeErrors), 重试 \(stats.writeRetries)",
                "平均读取延迟: \(stats.averageReadLatencyMilliseconds.map { String(format: "%.2f ms", $0) } ?? "未提供")",
                "平均写入延迟: \(stats.averageWriteLatencyMilliseconds.map { String(format: "%.2f ms", $0) } ?? "未提供")",
                ""
            ]
        }

        if !partitions.isEmpty {
            lines.append("分区")
            for partition in partitions {
                lines.append("- \(partition.id) \(partition.name.isEmpty ? "(未命名)" : partition.name) · \(partition.type) · \(size(partition.size))")
            }
            lines.append("")
        }

        lines.append("卷信息")
        for volume in volumes {
            let details = volume.details
            lines.append("- \(volume.name) [\(volume.id)] \(details.fileSystemName ?? volume.fileSystem), \(volume.isMounted ? volume.mountPoint ?? "已挂载" : "未挂载"), 已用 \(size(volume.used)) / \(size(volume.capacity))")
            var extras: [String] = []
            if let uuid = details.volumeUUID { extras.append("UUID \(uuid)") }
            if let block = details.allocationBlockSize { extras.append("分配块 \(block) 字节") }
            if volume.encrypted { extras.append("已加密") }
            if details.locked { extras.append("已锁定") }
            if let caseSensitive = details.caseSensitive { extras.append(caseSensitive ? "区分大小写" : "不区分大小写") }
            if details.journaled == true { extras.append("日志式") }
            if let owners = details.ownersEnabled { extras.append(owners ? "启用所有权" : "忽略所有权") }
            if !extras.isEmpty { lines.append("  " + extras.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }

    /// Machine-readable report. Byte and counter values are raw numbers so the output can be diffed or tracked over time.
    var reportJSON: Data { reportJSON(includeSerialNumber: false) }

    func reportJSON(includeSerialNumber: Bool) -> Data {
        func optional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
        var report: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "device": [
                "identifier": id,
                "model": model,
                "mediaName": mediaName,
                "vendor": optional(hardware.vendor),
                "product": optional(hardware.product),
                "firmware": optional(hardware.firmware),
                "serialNumber": includeSerialNumber ? optional(hardware.serialNumber) : NSNull(),
                "busProtocol": busProtocol,
                "partitionScheme": partitionScheme,
                "capacityBytes": capacity,
                "usedBytes": used,
                "solidState": isSolidState,
                "writable": isWritable,
                "ejectable": isEjectable,
                "removable": isRemovable,
                "smartStatus": smartStatus,
                "blockSize": blockSize,
                "deviceTreePath": deviceTreePath
            ],
            "connection": [
                "interconnect": optional(hardware.interconnect),
                "location": optional(hardware.interconnectLocation),
                "transport": optional(hardware.transport),
                "usbVersion": optional(hardware.usbVersion),
                "usbLinkSpeedBitsPerSecond": optional(hardware.usbLinkSpeedBitsPerSecond),
                "usbVendorID": optional(hardware.usbVendorID),
                "usbProductID": optional(hardware.usbProductID),
                "usbPowerMilliamps": optional(hardware.usbPowerMilliamps),
                "pcieLinkGeneration": optional(hardware.pcieLinkGeneration),
                "pcieLinkWidth": optional(hardware.pcieLinkWidth),
                "pcieMaxLinkGeneration": optional(hardware.pcieMaxLinkGeneration),
                "pcieMaxLinkWidth": optional(hardware.pcieMaxLinkWidth)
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
                "averageDailyWriteBytes": optional(smart.averageDailyWriteBytes),
                "driveWrites": optional(smart.driveWrites(capacity: capacity)),
                "controllerBusyMinutes": optional(smart.controllerBusyMinutes),
                "hostReadCommands": optional(smart.hostReadCommands),
                "hostWriteCommands": optional(smart.hostWriteCommands)
            ],
            "partitions": partitions.map { ["identifier": $0.id, "name": $0.name, "type": $0.type, "sizeBytes": $0.size] },
            "volumes": volumes.map { volume -> [String: Any] in
                let details = volume.details
                return [
                    "identifier": volume.id,
                    "name": volume.name,
                    "fileSystem": volume.fileSystem,
                    "fileSystemName": optional(details.fileSystemName),
                    "mountPoint": optional(volume.mountPoint),
                    "capacityBytes": volume.capacity,
                    "usedBytes": volume.used,
                    "availableBytes": volume.available,
                    "availableForImportantUsageBytes": optional(details.availableForImportantUsage),
                    "encrypted": volume.encrypted,
                    "locked": details.locked,
                    "volumeUUID": optional(details.volumeUUID),
                    "diskUUID": optional(details.diskUUID),
                    "allocationBlockSize": optional(details.allocationBlockSize),
                    "apfsContainer": optional(details.containerReference),
                    "caseSensitive": optional(details.caseSensitive),
                    "journaled": optional(details.journaled),
                    "ownersEnabled": optional(details.ownersEnabled),
                    "readOnly": optional(details.readOnly),
                    "bootable": details.bootable
                ]
            }
        ]
        if let stats = ioStatistics {
            report["ioStatistics"] = [
                "bytesRead": stats.bytesRead,
                "bytesWritten": stats.bytesWritten,
                "readOperations": stats.readOperations,
                "writeOperations": stats.writeOperations,
                "readErrors": stats.readErrors,
                "writeErrors": stats.writeErrors,
                "readRetries": stats.readRetries,
                "writeRetries": stats.writeRetries,
                "averageReadLatencyMs": optional(stats.averageReadLatencyMilliseconds),
                "averageWriteLatencyMs": optional(stats.averageWriteLatencyMilliseconds)
            ]
        }
        return (try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}

extension DateFormatter {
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
