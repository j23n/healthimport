import Foundation

/// The device in a record, which an export writes as the description of an `HKDevice`.
public struct Device: Sendable, Equatable {
    public var name, manufacturer, model, hardware, firmware, software: String?

    /// Such as `<<HKDevice: 0x66e>, name:Apple Watch, manufacturer:Apple Inc., model:Watch, hardware:Watch6,2>`.
    /// The values can hold commas, so each one goes on until the next name that's known.
    public init(_ description: String) {
        let names = ["name", "manufacturer", "model", "hardware", "firmware", "software", "localIdentifier", "UDI Device Identifier", "creation date"]
        let text = description.hasSuffix(">") ? description.dropLast() : description[...]
        var found: [(name: String, range: Range<Substring.Index>)] = []
        for name in names {
            if let range = text.range(of: ", \(name):") {
                found.append((name, range))
            }
        }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        for (index, field) in found.enumerated() {
            let end = index + 1 < found.count ? found[index + 1].range.lowerBound : text.endIndex
            guard field.range.upperBound <= end else { continue }
            let value = String(text[field.range.upperBound..<end])
            switch field.name {
            case "name": name = value
            case "manufacturer": manufacturer = value
            case "model": model = value
            case "hardware": hardware = value
            case "firmware": firmware = value
            case "software": software = value
            default: break
            }
        }
    }
}
