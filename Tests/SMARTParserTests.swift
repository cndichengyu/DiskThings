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
}
