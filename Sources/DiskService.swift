import Foundation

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
            if finished.wait(timeout: .now() + 1) != .success {
                // A diskutil blocked in the kernel can ignore SIGTERM; don't leave it behind.
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 1)
            }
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
        // Device-level fields (S.M.A.R.T., bus, solid state) are read through the first partition:
        // `diskutil info` on a whole disk also opens the raw device, which can block for seconds.
        let partitionIDs = diskEntries.map { entry in
            (entry["Partitions"] as? [[String: Any]] ?? []).compactMap { string($0, "DeviceIdentifier") }.first
        }
        var infos = [[String: Any]](repeating: [:], count: identifiers.count)
        var arbitration = [[String: Any]](repeating: [:], count: identifiers.count)
        var probes = [(HardwareInfo, IOStatistics?, [RawPropertyGroup])](repeating: (HardwareInfo(), nil, []), count: identifiers.count)
        let infoLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: identifiers.count) { index in
            guard !identifiers[index].isEmpty else { return }
            let description = DiskArbitrationProbe.description(bsdName: identifiers[index])
            let info = diskInfo(partitionIDs[index] ?? identifiers[index])
            let probe = IORegistryProbe.hardwareInfo(bsdName: identifiers[index])
            infoLock.lock()
            infos[index] = info
            arbitration[index] = description
            probes[index] = probe
            infoLock.unlock()
        }

        let drives: [DriveInfo] = diskEntries.enumerated().compactMap { index, entry -> DriveInfo? in
            guard let identifier = string(entry, "DeviceIdentifier") else { return nil }
            let info = infos[index]
            let rawPartitions = entry["Partitions"] as? [[String: Any]] ?? []
            let partitions = rawPartitions.compactMap { partition -> PartitionInfo? in
                guard let partitionID = string(partition, "DeviceIdentifier") else { return nil }
                return PartitionInfo(
                    id: partitionID,
                    name: string(partition, "VolumeName") ?? "",
                    type: partitionTypeName(string(partition, "Content") ?? ""),
                    size: integer(partition, "Size") ?? 0
                )
            }
            let volumes = discoverVolumes(for: identifier, partitions: rawPartitions, allEntries: allEntries, writable: boolean(info, "WritableMedia"))

            let arbitrated = arbitration[index]
            let hardware = probes[index].0
            let mediaName = string(arbitrated, "DADeviceModel") ?? hardware.product ?? "外置磁盘"
            let registryName = string(arbitrated, "DAMediaName") ?? ""
            let model = registryName.isEmpty ? "\(mediaName) (\(identifier))" : registryName.replacingOccurrences(of: " Media", with: "")
            let smartDictionary = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:]
            let smart = parseSMART(smartDictionary)
            let rawSMARTStatus = string(info, "SMARTStatus")
            let solidState = boolean(info, "SolidState") || hardware.mediumType == "Solid State"
            let ejectable = info["Ejectable"] != nil ? boolean(info, "Ejectable") : !boolean(arbitrated, "DADeviceInternal")

            return DriveInfo(
                id: identifier,
                model: model,
                mediaName: mediaName,
                busProtocol: string(arbitrated, "DADeviceProtocol") ?? string(info, "BusProtocol") ?? "未知接口",
                partitionScheme: partitionSchemeName(string(entry, "Content") ?? string(arbitrated, "DAMediaContent") ?? "未知"),
                capacity: integer(arbitrated, "DAMediaSize") ?? integer(entry, "Size") ?? 0,
                isSolidState: solidState,
                isWritable: arbitrated["DAMediaWritable"] != nil ? boolean(arbitrated, "DAMediaWritable") : boolean(info, "WritableMedia"),
                isEjectable: ejectable,
                smartStatus: smartName(rawSMARTStatus),
                blockSize: integer(arbitrated, "DAMediaBlockSize") ?? integer(info, "DeviceBlockSize") ?? 0,
                deviceTreePath: string(arbitrated, "DABusPath") ?? string(info, "DeviceTreePath") ?? "",
                smart: smart,
                health: HealthAssessment.evaluate(smartStatus: rawSMARTStatus, smart: smart),
                volumes: volumes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                isRemovable: boolean(arbitrated, "DAMediaRemovable"),
                hardware: probes[index].0,
                partitions: partitions,
                ioStatistics: probes[index].1,
                isInfoComplete: !info.isEmpty && !arbitrated.isEmpty,
                rawGroups: rawGroups(
                    identifier: identifier,
                    infoSource: partitionIDs[index] ?? identifier,
                    info: info,
                    arbitration: arbitrated,
                    listEntry: entry,
                    allEntries: allEntries
                ) + probes[index].2
            )
        }
        .sorted { $0.model.localizedStandardCompare($1.model) == .orderedAscending }
        return attachVolumeDetails(to: drives)
    }

    /// Fills in per-volume details with one concurrent `diskutil info` per volume plus file-system attributes.
    private static func attachVolumeDetails(to drives: [DriveInfo]) -> [DriveInfo] {
        let volumes = drives.flatMap(\.volumes)
        guard !volumes.isEmpty else { return drives }
        var details = [String: VolumeDetails]()
        var groups = [String: RawPropertyGroup]()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: volumes.count) { index in
            let volume = volumes[index]
            let info = diskInfo(volume.id)
            let result = volumeDetails(info: info, mountPoint: volume.mountPoint)
            lock.lock()
            details[volume.id] = result
            groups[volume.id] = RawPropertyGroup(
                id: "volume-\(volume.id)",
                title: "卷 \(volume.name) (\(volume.id))",
                source: "diskutil info /dev/\(volume.id)",
                properties: RawPropertyFormatter.flatten(info) + fileSystemProperties(mountPoint: volume.mountPoint)
            )
            lock.unlock()
        }
        return drives.map { drive in
            var drive = drive
            for index in drive.volumes.indices {
                if let found = details[drive.volumes[index].id] { drive.volumes[index].details = found }
            }
            drive.rawGroups += drive.volumes.compactMap { groups[$0.id] }
            return drive
        }
    }

    /// `diskutil info`, retried once: right after launch or a hot-plug it occasionally fails transiently.
    private static func diskInfo(_ identifier: String) -> [String: Any] {
        for attempt in 0..<2 {
            if let info = try? plist(["info", "-plist", "/dev/\(identifier)"]), !info.isEmpty { return info }
            if attempt == 0 { Thread.sleep(forTimeInterval: 0.3) }
        }
        return [:]
    }

    private static func rawGroups(
        identifier: String,
        infoSource: String,
        info: [String: Any],
        arbitration: [String: Any],
        listEntry: [String: Any],
        allEntries: [[String: Any]]
    ) -> [RawPropertyGroup] {
        let smartKey = "SMARTDeviceSpecificKeysMayVaryNotGuaranteed"
        var groups = [
            RawPropertyGroup(
                id: "da-\(identifier)",
                title: "磁盘 \(identifier)",
                source: "DiskArbitration 磁盘描述",
                properties: RawPropertyFormatter.flatten(arbitration)
            ),
            RawPropertyGroup(
                id: "info-\(identifier)",
                title: "设备信息（经由 \(infoSource)）",
                source: "diskutil info /dev/\(infoSource)",
                properties: RawPropertyFormatter.flatten(info.filter { $0.key != smartKey })
            )
        ]
        if let smart = info[smartKey] as? [String: Any], !smart.isEmpty {
            groups.append(RawPropertyGroup(
                id: "smart-\(identifier)",
                title: "S.M.A.R.T. / NVMe 原始数据",
                source: "diskutil info · \(smartKey)",
                properties: RawPropertyFormatter.flatten(smart)
            ))
        }
        groups.append(RawPropertyGroup(
            id: "list-\(identifier)",
            title: "分区表",
            source: "diskutil list -plist external",
            properties: RawPropertyFormatter.flatten(listEntry)
        ))
        for container in allEntries {
            let stores = container["APFSPhysicalStores"] as? [[String: Any]] ?? []
            guard stores.contains(where: { string($0, "DeviceIdentifier")?.hasPrefix(identifier + "s") == true }),
                  let containerID = string(container, "DeviceIdentifier") else { continue }
            groups.append(RawPropertyGroup(
                id: "container-\(containerID)",
                title: "APFS 容器 \(containerID)",
                source: "diskutil list -plist external",
                properties: RawPropertyFormatter.flatten(container)
            ))
        }
        return groups
    }

    /// Attributes the file system reports about itself through Foundation.
    private static func fileSystemProperties(mountPoint: String?) -> [RawProperty] {
        guard let mountPoint else { return [] }
        let keys: [(URLResourceKey, String)] = [
            (.volumeLocalizedFormatDescriptionKey, "文件系统描述"),
            (.volumeTotalCapacityKey, "总容量"),
            (.volumeAvailableCapacityKey, "可用容量"),
            (.volumeAvailableCapacityForImportantUsageKey, "可用容量（重要用途）"),
            (.volumeAvailableCapacityForOpportunisticUsageKey, "可用容量（机会性用途）"),
            (.volumeResourceCountKey, "文件数量"),
            (.volumeMaximumFileSizeKey, "最大文件大小"),
            (.volumeIsJournalingKey, "日志式"),
            (.volumeIsReadOnlyKey, "只读"),
            (.volumeIsEncryptedKey, "已加密"),
            (.volumeIsLocalKey, "本地卷"),
            (.volumeIsRemovableKey, "可移除"),
            (.volumeIsEjectableKey, "可推出"),
            (.volumeIsInternalKey, "内置"),
            (.volumeIsBrowsableKey, "可在访达中浏览"),
            (.volumeIsAutomountedKey, "自动挂载"),
            (.volumeSupportsCaseSensitiveNamesKey, "区分大小写"),
            (.volumeSupportsCasePreservedNamesKey, "保留大小写"),
            (.volumeSupportsFileCloningKey, "支持文件克隆"),
            (.volumeSupportsCompressionKey, "支持压缩"),
            (.volumeSupportsSparseFilesKey, "支持稀疏文件"),
            (.volumeSupportsHardLinksKey, "支持硬链接"),
            (.volumeSupportsSymbolicLinksKey, "支持符号链接"),
            (.volumeSupportsExtendedSecurityKey, "支持 ACL"),
            (.volumeSupportsPersistentIDsKey, "支持持久 ID"),
            (.volumeSupportsVolumeSizesKey, "报告卷大小"),
            (.volumeSupportsRootDirectoryDatesKey, "支持根目录日期"),
            (.volumeSupportsAccessPermissionsKey, "支持访问权限"),
            (.volumeSupportsImmutableFilesKey, "支持不可变文件"),
            (.volumeSupportsExclusiveRenamingKey, "支持独占重命名"),
            (.volumeSupportsSwapRenamingKey, "支持交换重命名"),
            (.volumeCreationDateKey, "创建时间"),
            (.volumeUUIDStringKey, "卷 UUID")
        ]
        let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
        var result: [RawProperty] = []
        if let values = try? url.resourceValues(forKeys: Set(keys.map(\.0))) {
            result = keys.compactMap { key, label in
                guard let value = values.allValues[key] else { return nil }
                return RawProperty(key: "文件系统.\(label)", value: RawPropertyFormatter.describe(value), isSensitive: false)
            }
        }
        return result + mountTableProperties(mountPoint: mountPoint)
    }

    /// Kernel mount-table entry for the volume (`statfs`), including the mount flags.
    static func mountTableProperties(mountPoint: String) -> [RawProperty] {
        var stats = statfs()
        guard statfs(mountPoint, &stats) == 0 else { return [] }
        func text<T>(_ tuple: T) -> String {
            withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        let flagNames: [(Int32, String)] = [
            (MNT_RDONLY, "rdonly"), (MNT_SYNCHRONOUS, "synchronous"), (MNT_NOEXEC, "noexec"), (MNT_NOSUID, "nosuid"),
            (MNT_NODEV, "nodev"), (MNT_UNION, "union"), (MNT_ASYNC, "async"), (MNT_CPROTECT, "protect"),
            (MNT_QUARANTINE, "quarantine"), (MNT_LOCAL, "local"), (MNT_QUOTA, "quota"), (MNT_ROOTFS, "rootfs"),
            (MNT_DOVOLFS, "dovolfs"), (MNT_DONTBROWSE, "nobrowse"), (MNT_IGNORE_OWNERSHIP, "noowners"),
            (MNT_AUTOMOUNTED, "automounted"), (MNT_JOURNALED, "journaled"), (MNT_NOUSERXATTR, "nouserxattr"),
            (MNT_DEFWRITE, "defwrite"), (MNT_MULTILABEL, "multilabel"), (MNT_NOATIME, "noatime"), (MNT_SNAPSHOT, "snapshot")
        ]
        let flags = Int32(bitPattern: stats.f_flags)
        let names = flagNames.filter { flags & $0.0 != 0 }.map(\.1)
        let blockSize = UInt64(stats.f_bsize)
        return [
            RawProperty(key: "挂载表.文件系统类型", value: text(stats.f_fstypename), isSensitive: false),
            RawProperty(key: "挂载表.设备", value: text(stats.f_mntfromname), isSensitive: false),
            RawProperty(key: "挂载表.挂载点", value: text(stats.f_mntonname), isSensitive: false),
            RawProperty(key: "挂载表.挂载选项", value: names.isEmpty ? "无" : names.joined(separator: ", "), isSensitive: false),
            RawProperty(key: "挂载表.块大小", value: "\(blockSize) 字节", isSensitive: false),
            RawProperty(key: "挂载表.最佳 I/O 大小", value: "\(stats.f_iosize) 字节", isSensitive: false),
            RawProperty(key: "挂载表.总块数", value: "\(stats.f_blocks)", isSensitive: false),
            RawProperty(key: "挂载表.空闲块数", value: "\(stats.f_bfree)", isSensitive: false),
            RawProperty(key: "挂载表.用户可用块数", value: "\(stats.f_bavail)", isSensitive: false),
            RawProperty(key: "挂载表.文件节点总数", value: "\(stats.f_files)", isSensitive: false),
            RawProperty(key: "挂载表.空闲文件节点", value: "\(stats.f_ffree)", isSensitive: false),
            RawProperty(key: "挂载表.挂载用户 UID", value: "\(stats.f_owner)", isSensitive: false)
        ]
    }

    static func volumeDetails(info: [String: Any], mountPoint: String?) -> VolumeDetails {
        var details = VolumeDetails()
        details.fileSystemName = string(info, "FilesystemUserVisibleName") ?? string(info, "FilesystemName")
        details.volumeUUID = string(info, "VolumeUUID")
        details.diskUUID = string(info, "DiskUUID")
        details.allocationBlockSize = integer(info, "VolumeAllocationBlockSize")
        details.containerReference = string(info, "APFSContainerReference")
        details.containerFree = integer(info, "APFSContainerFree")
        details.locked = boolean(info, "Locked")
        details.bootable = boolean(info, "Bootable")
        if info["GlobalPermissionsEnabled"] != nil, boolean(info, "SupportsGlobalPermissionsDisable") {
            details.ownersEnabled = boolean(info, "GlobalPermissionsEnabled")
        }
        details.sealed = string(info, "Sealed")

        if let mountPoint {
            let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
            let keys: Set<URLResourceKey> = [
                .volumeIsJournalingKey, .volumeSupportsCaseSensitiveNamesKey, .volumeSupportsFileCloningKey,
                .volumeSupportsCompressionKey, .volumeIsReadOnlyKey, .volumeMaximumFileSizeKey,
                .volumeAvailableCapacityForImportantUsageKey
            ]
            if let values = try? url.resourceValues(forKeys: keys) {
                details.journaled = values.volumeIsJournaling
                details.caseSensitive = values.volumeSupportsCaseSensitiveNames
                details.supportsCloning = values.volumeSupportsFileCloning
                details.supportsCompression = values.volumeSupportsCompression
                details.readOnly = values.volumeIsReadOnly
                details.maxFileSize = values.volumeMaximumFileSize.map(Int64.init)
                details.availableForImportantUsage = values.volumeAvailableCapacityForImportantUsage
            }
        }
        return details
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

    static func partitionTypeName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "efi": return "EFI 系统分区"
        case "apple_apfs": return "APFS 容器"
        case "apple_apfs_isc": return "APFS (iSC)"
        case "apple_apfs_recovery": return "APFS 恢复"
        case "apple_boot": return "Apple 启动"
        case "microsoft reserved": return "Microsoft 保留"
        case "windows_fat_32", "dos_fat_32": return "FAT32"
        case "windows_ntfs": return "NTFS / exFAT"
        default: return fileSystemName(raw)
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
