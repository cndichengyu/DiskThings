import Foundation

/// One readable value from diskutil or the IOKit registry, flattened to text for display.
struct RawProperty: Hashable, Identifiable {
    let key: String
    let value: String
    /// Values that identify the physical device (serial numbers and descriptors that embed them).
    let isSensitive: Bool

    var id: String { key }
}

/// Every property from one source, such as `diskutil info disk6` or one IOKit registry node.
struct RawPropertyGroup: Hashable, Identifiable {
    let id: String
    let title: String
    let source: String
    let properties: [RawProperty]

    func filtered(by query: String) -> [RawProperty] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return properties }
        return properties.filter {
            $0.key.localizedCaseInsensitiveContains(needle) || (!$0.isSensitive && $0.value.localizedCaseInsensitiveContains(needle))
        }
    }
}

enum RawPropertyFormatter {
    /// Nested dictionaries are flattened with dotted keys and arrays with `[index]`, so every leaf value is visible.
    static func flatten(_ dictionary: [String: Any], prefix: String = "") -> [RawProperty] {
        var result: [RawProperty] = []
        for key in dictionary.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            append(dictionary[key] as Any, key: prefix.isEmpty ? key : "\(prefix).\(key)", into: &result)
        }
        return result
    }

    private static func append(_ value: Any, key: String, into result: inout [RawProperty]) {
        switch value {
        case let dictionary as [String: Any]:
            if dictionary.isEmpty {
                result.append(RawProperty(key: key, value: "{}", isSensitive: isSensitive(key)))
            } else {
                result.append(contentsOf: flatten(dictionary, prefix: key))
            }
        case let array as [Any]:
            if array.isEmpty {
                result.append(RawProperty(key: key, value: "[]", isSensitive: isSensitive(key)))
            }
            for (index, element) in array.enumerated() {
                append(element, key: "\(key)[\(index)]", into: &result)
            }
        case let string as String where string.hasSuffix("is not serializable"):
            // IOKit placeholders for kernel objects; they carry no information.
            return
        default:
            result.append(RawProperty(key: key, value: describe(value), isSensitive: isSensitive(key)))
        }
    }

    static func describe(_ value: Any) -> String {
        switch value {
        case let string as String:
            return string.isEmpty ? "\"\"" : string
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            if CFNumberIsFloatType(number) { return number.stringValue }
            let integer = number.int64Value
            // Show large or flag-like integers in hex as well, which is how IOKit documents most of them.
            return integer > 9 || integer < 0 ? "\(number.stringValue) (0x\(String(UInt64(bitPattern: integer), radix: 16, uppercase: true)))" : number.stringValue
        case let data as Data:
            let bytes = data.prefix(64).map { String(format: "%02X", $0) }.joined(separator: " ")
            return data.count > 64 ? "<\(bytes) …> (\(data.count) 字节)" : "<\(bytes)>"
        case let date as Date:
            return ISO8601DateFormatter().string(from: date)
        case let url as URL:
            return url.isFileURL ? url.path : url.absoluteString
        case let object as AnyObject where CFGetTypeID(object) == CFUUIDGetTypeID():
            return (CFUUIDCreateString(nil, (object as! CFUUID)) as String?) ?? String(describing: value)
        default:
            return String(describing: value)
        }
    }

    static func isSensitive(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return lowered.contains("serial") || lowered.contains("usbdevicesignature")
    }
}
