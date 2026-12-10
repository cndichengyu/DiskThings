import Foundation
import IOKit

/// Reads hardware details that `diskutil` does not expose (firmware, USB link, transport,
/// PCIe link, live I/O counters) by walking the IOKit service plane upward from a BSD disk.
enum IORegistryProbe {
    struct Node {
        let className: String
        let properties: [String: Any]
    }

    /// Nodes from the disk's IOMedia object up to (but not including) the platform root, nearest first.
    static func ancestry(bsdName: String) -> [Node] {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return [] }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        var nodes: [Node] = []

        while entry != 0 {
            let className = className(of: entry)
            if className == "IOPlatformExpertDevice" || nodes.count >= 48 {
                IOObjectRelease(entry)
                break
            }
            nodes.append(Node(className: className, properties: properties(of: entry)))

            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = result == KERN_SUCCESS ? parent : 0
        }
        return nodes
    }

    static func hardwareInfo(bsdName: String) -> (HardwareInfo, IOStatistics?, [RawPropertyGroup]) {
        let nodes = ancestry(bsdName: bsdName)
        return (hardwareInfo(from: nodes), statistics(from: nodes), rawGroups(from: nodes, bsdName: bsdName))
    }

    /// Registry nodes from the disk up to the device itself (USB device, PCIe function or Thunderbolt port).
    /// Host controllers above that describe the Mac, not the drive, so they are left out.
    static func rawGroups(from nodes: [Node], bsdName: String) -> [RawPropertyGroup] {
        var groups: [RawPropertyGroup] = []
        for (index, node) in nodes.enumerated() {
            let properties = RawPropertyFormatter.flatten(node.properties)
            if !properties.isEmpty {
                groups.append(RawPropertyGroup(
                    id: "ioreg-\(bsdName)-\(index)",
                    title: node.className,
                    source: "IOKit 注册表 · 第 \(index + 1) 层",
                    properties: properties
                ))
            }
            let isDeviceBoundary = node.className == "IOUSBHostDevice" || node.properties["bcdUSB"] != nil
                || node.className == "IOPCIDevice" || node.className.contains("Thunderbolt")
            if isDeviceBoundary { break }
        }
        return groups
    }

    /// Only the counters, for frequent polling.
    static func statistics(bsdName: String) -> IOStatistics? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        // The block storage driver is the IOMedia object's direct provider.
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(media, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        guard let raw = IORegistryEntryCreateCFProperty(parent, "Statistics" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any] else { return nil }
        return parseStatistics(raw)
    }

    static func hardwareInfo(from nodes: [Node]) -> HardwareInfo {
        var info = HardwareInfo()
        let classNames = nodes.map(\.className)

        for node in nodes {
            let props = node.properties
            if let device = props["Device Characteristics"] as? [String: Any] {
                info.vendor = info.vendor ?? trimmed(device["Vendor Name"])
                info.product = info.product ?? trimmed(device["Product Name"])
                info.firmware = info.firmware ?? trimmed(device["Product Revision Level"])
                info.serialNumber = info.serialNumber ?? trimmed(device["Serial Number"])
                info.mediumType = info.mediumType ?? trimmed(device["Medium Type"])
            }
            if let protocolInfo = props["Protocol Characteristics"] as? [String: Any] {
                info.interconnect = info.interconnect ?? trimmed(protocolInfo["Physical Interconnect"])
                info.interconnectLocation = info.interconnectLocation ?? trimmed(protocolInfo["Physical Interconnect Location"])
            }
            info.interconnect = info.interconnect ?? trimmed(props["Physical Interconnect"])
            info.interconnectLocation = info.interconnectLocation ?? trimmed(props["Physical Interconnect Location"])
        }

        // The USB device node carries the link speed and descriptors. Interface nodes below it
        // also have idVendor/idProduct, so prefer the node that has bcdUSB.
        let usbNode = nodes.first(where: { $0.properties["bcdUSB"] != nil || $0.className == "IOUSBHostDevice" })
            ?? nodes.first(where: { $0.properties["idVendor"] != nil })
        if let props = usbNode?.properties {
            info.usbVendorID = int(props["idVendor"])
            info.usbProductID = int(props["idProduct"])
            if let bcd = int(props["bcdUSB"]) {
                info.usbVersion = "USB \(bcd >> 8).\((bcd >> 4) & 0xF)"
            }
            if let speed = props["UsbLinkSpeed"] as? NSNumber {
                info.usbLinkSpeedBitsPerSecond = speed.uint64Value
            }
            info.usbPowerMilliamps = int(props["UsbPowerSinkAllocation"])
            info.vendor = info.vendor ?? trimmed(props["USB Vendor Name"]) ?? trimmed(props["kUSBVendorString"])
            info.product = info.product ?? trimmed(props["USB Product Name"]) ?? trimmed(props["kUSBProductString"])
            info.serialNumber = info.serialNumber ?? trimmed(props["USB Serial Number"]) ?? trimmed(props["kUSBSerialNumberString"])
        }

        if classNames.contains(where: { $0.contains("UAS") }) {
            info.transport = "UAS（USB 连接 SCSI）"
        } else if classNames.contains(where: { $0.hasPrefix("IOUSBMassStorage") }) {
            info.transport = "BOT（USB 大容量存储）"
        } else if classNames.contains(where: { $0.contains("NVMe") }) {
            info.transport = "NVMe"
        } else if classNames.contains(where: { $0.contains("AHCI") }) {
            info.transport = "SATA（AHCI）"
        }

        // A PCIe link only describes the drive itself when it is not behind a USB bridge;
        // otherwise it would be the host's USB controller.
        if !info.hasUSB,
           let pci = nodes.first(where: { $0.properties["IOPCIExpressLinkStatus"] != nil })?.properties {
            if let status = int(pci["IOPCIExpressLinkStatus"]) {
                info.pcieLinkGeneration = status & 0xF
                info.pcieLinkWidth = (status >> 4) & 0x3F
            }
            if let capabilities = int(pci["IOPCIExpressLinkCapabilities"]) {
                info.pcieMaxLinkGeneration = capabilities & 0xF
                info.pcieMaxLinkWidth = (capabilities >> 4) & 0x3F
            }
        }
        if info.interconnect == nil, classNames.contains(where: { $0.contains("Thunderbolt") }) {
            info.interconnect = "Thunderbolt"
        }
        return info
    }

    static func statistics(from nodes: [Node]) -> IOStatistics? {
        guard let raw = nodes.lazy.compactMap({ $0.properties["Statistics"] as? [String: Any] }).first else { return nil }
        return parseStatistics(raw)
    }

    static func parseStatistics(_ raw: [String: Any]) -> IOStatistics {
        func value(_ key: String) -> UInt64 { (raw[key] as? NSNumber)?.uint64Value ?? 0 }
        return IOStatistics(
            bytesRead: value("Bytes (Read)"),
            bytesWritten: value("Bytes (Write)"),
            readOperations: value("Operations (Read)"),
            writeOperations: value("Operations (Write)"),
            readErrors: value("Errors (Read)"),
            writeErrors: value("Errors (Write)"),
            readRetries: value("Retries (Read)"),
            writeRetries: value("Retries (Write)"),
            readTimeNanoseconds: value("Total Time (Read)"),
            writeTimeNanoseconds: value("Total Time (Write)")
        )
    }

    private static func className(of entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(entry, &buffer)
        return String(cString: buffer)
    }

    private static func properties(of entry: io_registry_entry_t) -> [String: Any] {
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = unmanaged?.takeRetainedValue() as? [String: Any] else { return [:] }
        return dictionary
    }

    private static func trimmed(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let result = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private static func int(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }
}
