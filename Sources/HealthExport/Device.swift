/// The device in a record, which an export writes as the description of an `HKDevice`.
public struct Device: Sendable, Equatable {
    public var name, manufacturer, model, hardware, firmware, software: String?

    /// Such as `<<HKDevice: 0x66e>, name:Apple Watch, manufacturer:Apple Inc., model:Watch, hardware:Watch6,2>`.
    /// The values can hold commas, so each one goes on until the next name that's known.
    /// It works on bytes, because an export has a description for every record.
    public init(_ description: String) {
        let text = Array(description.utf8)
        let end = text.last == UInt8(ascii: ">") ? text.count - 1 : text.count
        var current: Field?
        var start = 0
        var at = 0
        while at < end {
            guard text[at] == UInt8(ascii: ","), let (field, length) = Self.field(in: text, at: at) else {
                at += 1
                continue
            }
            if let current { set(current, text[start..<at]) }
            current = field
            at += length
            start = at
        }
        if let current, start <= end { set(current, text[start..<end]) }
    }

    private enum Field {
        case name, manufacturer, model, hardware, firmware, software, localIdentifier, udi, creationDate
    }

    private static let starts: [(Field, [UInt8])] = [
        (.name, "name"), (.manufacturer, "manufacturer"), (.model, "model"), (.hardware, "hardware"), (.firmware, "firmware"), (.software, "software"),
        (.localIdentifier, "localIdentifier"), (.udi, "UDI Device Identifier"), (.creationDate, "creation date"),
    ].map { ($0, Array(", \($1):".utf8)) }

    private static func field(in text: [UInt8], at: Int) -> (Field, Int)? {
        for (field, start) in starts where text.count - at >= start.count && text[at + 2] == start[2] && text[at..<(at + start.count)].elementsEqual(start) {
            return (field, start.count)
        }
        return nil
    }

    private mutating func set(_ field: Field, _ bytes: ArraySlice<UInt8>) {
        let value = String(decoding: bytes, as: UTF8.self)
        switch field {
        case .name: name = value
        case .manufacturer: manufacturer = value
        case .model: model = value
        case .hardware: hardware = value
        case .firmware: firmware = value
        case .software: software = value
        case .localIdentifier, .udi, .creationDate: break
        }
    }
}
