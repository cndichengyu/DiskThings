import Foundation

@main
struct SMARTParserTests {
    static func main() {
        let sample: [String: Any] = [
            "TEMPERATURE": 304,
            "POWER_ON_HOURS_0": 1_821,
            "POWER_ON_HOURS_1": 0,
            "POWER_CYCLES_0": 285,
            "POWER_CYCLES_1": 0,
            "UNSAFE_SHUTDOWNS_0": 137,
            "UNSAFE_SHUTDOWNS_1": 0,
            "PERCENTAGE_USED": 4,
            "AVAILABLE_SPARE": 96,
            "DATA_UNITS_READ_0": 8_337_136,
            "DATA_UNITS_READ_1": 0,
            "MEDIA_ERRORS_0": 0,
            "MEDIA_ERRORS_1": 1
        ]

        let smart = DiskService.parseSMART(sample)
        precondition(smart.temperatureCelsius == 31)
        precondition(smart.powerOnHours == 1_821)
        precondition(smart.powerCycles == 285)
        precondition(smart.unsafeShutdowns == 137)
        precondition(smart.remainingLifePercent == 96)
        precondition(smart.availableSpare == 96)
        precondition(smart.dataReadBytes == 8_337_136 * 512_000)
        precondition(smart.mediaErrors == 4_294_967_296)

        let unavailable = DiskService.parseSMART([:])
        precondition(!unavailable.hasData)
        precondition(unavailable.temperatureCelsius == nil)
        precondition(unavailable.remainingLifePercent == nil)

        testHealthAssessment()
        testJSONReport()
        testHardwareProbeParsing()
        testDerivedMetrics()
        testRawProperties()

        print("SMART parser tests passed")
    }

    static func smart(
        temperature: Int? = 35,
        percentageUsed: UInt64? = 2,
        spare: UInt64? = 100,
        spareThreshold: UInt64? = 10,
        mediaErrors: UInt64? = 0
    ) -> SMARTInfo {
        SMARTInfo(
            temperatureCelsius: temperature,
            powerOnHours: 100,
            powerCycles: 10,
            unsafeShutdowns: 1,
            percentageUsed: percentageUsed,
            availableSpare: spare,
            availableSpareThreshold: spareThreshold,
            mediaErrors: mediaErrors,
            errorLogEntries: 0,
            dataReadBytes: nil,
            dataWrittenBytes: nil,
            controllerBusyMinutes: nil,
            hostReadCommands: nil,
            hostWriteCommands: nil
        )
    }

    static func testHealthAssessment() {
        let healthy = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart())
        precondition(healthy.level == .good && healthy.issues.isEmpty)

        let noData = HealthAssessment.evaluate(smartStatus: "Not Supported", smart: .unavailable)
        precondition(noData.level == .unknown)

        let warm = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(temperature: 62))
        precondition(warm.level == .warning && warm.issues.count == 1)

        let hot = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(temperature: 72))
        precondition(hot.level == .critical)

        let wornOut = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(percentageUsed: 85))
        precondition(wornOut.level == .warning)
        let dying = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(percentageUsed: 95))
        precondition(dying.level == .critical)

        let lowSpare = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(spare: 8, spareThreshold: 10))
        precondition(lowSpare.level == .critical)
        let nearSpare = HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(spare: 18, spareThreshold: 10))
        precondition(nearSpare.level == .warning)

        let failing = HealthAssessment.evaluate(smartStatus: "Failing", smart: smart(temperature: 62, mediaErrors: 3))
        precondition(failing.level == .critical)
        precondition(failing.issues.count == 3)
        precondition(failing.issues.last?.level == .warning, "issues are sorted most severe first")
    }

    static func testJSONReport() {
        let drive = DriveInfo(
            id: "disk9",
            model: "Test SSD",
            mediaName: "Test Media",
            busProtocol: "USB",
            partitionScheme: "GUID 分区表",
            capacity: 1_000,
            isSolidState: true,
            isWritable: true,
            isEjectable: true,
            smartStatus: "已验证",
            blockSize: 512,
            deviceTreePath: "",
            smart: smart(temperature: nil),
            health: HealthAssessment.evaluate(smartStatus: "Verified", smart: smart(temperature: nil)),
            volumes: [
                VolumeInfo(id: "disk9s1", name: "Data", fileSystem: "APFS", mountPoint: nil, capacity: 800, used: 200, available: 600, writable: true, encrypted: false)
            ]
        )
        let object = try? JSONSerialization.jsonObject(with: drive.reportJSON) as? [String: Any]
        let device = object?["device"] as? [String: Any]
        let smartObject = object?["smart"] as? [String: Any]
        let volumes = object?["volumes"] as? [[String: Any]]
        precondition(device?["identifier"] as? String == "disk9")
        precondition(smartObject?["temperatureCelsius"] is NSNull)
        precondition((smartObject?["percentageUsed"] as? NSNumber)?.intValue == 2)
        precondition(volumes?.first?["mountPoint"] is NSNull)
        precondition(drive.volumes[0].usageRatio == 0.25)
        precondition(drive.reportText.contains("健康评估: 良好"))
    }

    static func testHardwareProbeParsing() {
        let nodes: [IORegistryProbe.Node] = [
            .init(className: "IOMedia", properties: [:]),
            .init(className: "IOBlockStorageDriver", properties: [
                "Statistics": ["Bytes (Read)": 2_000, "Bytes (Write)": 1_000, "Operations (Read)": 4, "Operations (Write)": 2,
                               "Total Time (Read)": 8_000_000, "Total Time (Write)": 1_000_000, "Errors (Read)": 1, "Retries (Write)": 3]
            ]),
            .init(className: "IOBlockStorageServices", properties: [
                "Device Characteristics": ["Vendor Name": "Samsung ", "Product Name": "PSSD T7", "Product Revision Level": "1.0", "Medium Type": "Solid State"],
                "Protocol Characteristics": ["Physical Interconnect": "USB", "Physical Interconnect Location": "External"]
            ]),
            .init(className: "IOUSBMassStorageUASDriver", properties: [:]),
            .init(className: "IOUSBHostInterface", properties: ["idVendor": 1256, "idProduct": 1]),
            .init(className: "IOUSBHostDevice", properties: [
                "idVendor": 1256, "idProduct": 25083, "bcdUSB": 0x0320, "UsbLinkSpeed": 10_000_000_000,
                "UsbPowerSinkAllocation": 896, "USB Serial Number": "S6SHNS0T700000X"
            ])
        ]
        let hardware = IORegistryProbe.hardwareInfo(from: nodes)
        precondition(hardware.vendor == "Samsung", "vendor is trimmed")
        precondition(hardware.firmware == "1.0")
        precondition(hardware.transport?.hasPrefix("UAS") == true)
        precondition(hardware.usbProductID == 25083, "device node wins over interface node")
        precondition(hardware.usbIDs == "04E8:61FB")
        precondition(hardware.usbVersion == "USB 3.2")
        precondition(hardware.usbLinkDescription == "USB 3.2 Gen 2 · 10 Gb/s")
        precondition(hardware.usbPowerMilliamps == 896)
        precondition(hardware.serialNumber == "S6SHNS0T700000X")
        precondition(!hardware.hasPCIe, "no PCIe link behind a USB bridge")

        let stats = IORegistryProbe.statistics(from: nodes)
        precondition(stats?.bytesRead == 2_000 && stats?.writeOperations == 2)
        precondition(stats?.averageReadLatencyMilliseconds == 2)
        precondition(stats?.readErrors == 1 && stats?.writeRetries == 3 && stats?.totalErrors == 1)

        let nvme = IORegistryProbe.hardwareInfo(from: [
            .init(className: "IONVMeBlockStorageDevice", properties: [:]),
            .init(className: "IOPCIDevice", properties: ["IOPCIExpressLinkStatus": 0x43, "IOPCIExpressLinkCapabilities": 0x44])
        ])
        precondition(nvme.transport == "NVMe")
        precondition(nvme.pcieLinkGeneration == 3 && nvme.pcieLinkWidth == 4 && nvme.pcieMaxLinkGeneration == 4)
        precondition(nvme.pcieLinkDescription == "PCIe 3.0 x4 · 8 GT/s")

        precondition(HardwareInfo.masked("S6SHNS0T700116V") == "S6SH••••••••16V")
        precondition(HardwareInfo.formatBitRate(480_000_000) == "480 Mb/s")
        precondition(HardwareInfo.formatBitRate(20_000_000_000) == "20 Gb/s")
    }

    static func testDerivedMetrics() {
        let info = SMARTInfo(
            temperatureCelsius: nil, powerOnHours: 240, powerCycles: nil, unsafeShutdowns: nil, percentageUsed: nil,
            availableSpare: nil, availableSpareThreshold: nil, mediaErrors: nil, errorLogEntries: nil,
            dataReadBytes: nil, dataWrittenBytes: 5_000, controllerBusyMinutes: nil, hostReadCommands: nil, hostWriteCommands: nil
        )
        precondition(info.averageDailyWriteBytes == 500)
        precondition(info.driveWrites(capacity: 1_000) == 5)
        precondition(info.driveWrites(capacity: 0) == nil)

        let volumeDetails = DiskService.volumeDetails(info: [
            "FilesystemUserVisibleName": "ExFAT", "VolumeUUID": "ABC", "VolumeAllocationBlockSize": 131_072,
            "Locked": false, "GlobalPermissionsEnabled": false, "SupportsGlobalPermissionsDisable": true
        ], mountPoint: nil)
        precondition(volumeDetails.fileSystemName == "ExFAT" && volumeDetails.allocationBlockSize == 131_072)
        precondition(volumeDetails.ownersEnabled == false)
        precondition(DiskService.partitionTypeName("EFI") == "EFI 系统分区")

        var drive = DriveInfo(
            id: "disk9", model: "Test", mediaName: "Test", busProtocol: "USB", partitionScheme: "GUID", capacity: 1,
            isSolidState: true, isWritable: true, isEjectable: true, smartStatus: "已验证", blockSize: 512, deviceTreePath: "",
            smart: .unavailable, health: HealthAssessment.evaluate(smartStatus: nil, smart: .unavailable), volumes: []
        )
        drive.hardware.serialNumber = "SERIAL123456"
        precondition(!drive.reportText.contains("SERIAL123456"), "serial hidden by default")
        precondition(drive.reportText(includeSerialNumber: true).contains("SERIAL123456"))
        let json = try? JSONSerialization.jsonObject(with: drive.reportJSON) as? [String: Any]
        precondition((json?["device"] as? [String: Any])?["serialNumber"] is NSNull)
    }

    static func testRawProperties() {
        let flattened = RawPropertyFormatter.flatten([
            "Size": 1_000,
            "Flag": true,
            "Device Characteristics": ["Serial Number": "ABC123", "Vendor Name": "Samsung"],
            "Stores": [["DeviceIdentifier": "disk6s2"]],
            "Empty": [String](),
            "Signature": Data([0xE8, 0x04]),
            "IOGeneralInterest": "IOCommand is not serializable"
        ])
        let byKey = Dictionary(uniqueKeysWithValues: flattened.map { ($0.key, $0) })
        precondition(byKey["Size"]?.value == "1000 (0x3E8)")
        precondition(byKey["Flag"]?.value == "true")
        precondition(byKey["Device Characteristics.Vendor Name"]?.value == "Samsung")
        precondition(byKey["Device Characteristics.Serial Number"]?.isSensitive == true)
        precondition(byKey["Device Characteristics.Vendor Name"]?.isSensitive == false)
        precondition(byKey["Stores[0].DeviceIdentifier"]?.value == "disk6s2")
        precondition(byKey["Empty"]?.value == "[]")
        precondition(byKey["Signature"]?.value == "<E8 04>")
        precondition(byKey["IOGeneralInterest"] == nil, "IOKit placeholders are dropped")

        let group = RawPropertyGroup(id: "g", title: "t", source: "s", properties: flattened)
        precondition(group.filtered(by: "vendor").count == 1)
        precondition(group.filtered(by: "ABC123").isEmpty, "search must not reveal hidden serial values")
        precondition(group.filtered(by: "").count == flattened.count)
    }
}
