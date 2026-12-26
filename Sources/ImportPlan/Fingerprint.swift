import HealthExport

/// A number made from what an entry says, which stays the same from export to export.
///
/// It leaves out the device, because its description holds a memory address, and reads the dates as
/// moments, because an export writes them in the time zone the phone is in. Swift's own hashes
/// change with every launch.
struct Fingerprint: Hashable, Sendable {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325  // FNV-1a

    init(_ element: Element) {
        add(element.name)
        for name in ["type", "workoutActivityType", "sourceName", "value", "unit"] {
            add(element[name] ?? "")
        }
        for name in ["creationDate", "startDate", "endDate", "dateIssued"] {
            let text = element[name] ?? ""
            add(Timestamp.record(text).map(String.init) ?? text)
        }
    }

    /// One that also depends on what's inside, for groups that start at the same time.
    init(_ element: Element, parts: [Fingerprint]) {
        self.init(element)
        for part in parts.map(\.value).sorted() {
            add(String(part))
        }
    }

    private mutating func add(_ text: String) {
        for byte in text.utf8 {
            value = (value ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        value = (value ^ 0xff) &* 0x100_0000_01b3  // a byte no text has, so "a" + "bc" isn't "ab" + "c"
    }

    var text: String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }
}
