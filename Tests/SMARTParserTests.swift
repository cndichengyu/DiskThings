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

        print("SMART parser tests passed")
    }
}
