import Foundation
import HealthExport

/// A month as the export writes it, in the time zone of the iPhone that made the export.
public struct Month: Codable, Sendable, Hashable, Comparable {
    public let year, month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    /// From the start of an export's date, such as `2026-05-03 08:00:00 +0200`.
    init?(_ date: String?) {
        guard let parts = date?.utf8.prefix(8), parts.count == 8, parts.last == UInt8(ascii: "-"), parts.dropFirst(4).first == UInt8(ascii: "-"),
              let year = Self.number(parts.prefix(4)), let month = Self.number(parts.dropFirst(5).prefix(2)), 1...12 ~= month else { return nil }
        self.init(year: year, month: month)
    }

    /// The month an entry belongs to, or nil for one without. Most belong where they start.
    ///
    /// A workout that ends in the next month belongs to neither: some of its measurements would still be missing.
    init?(_ entry: Element) {
        self.init(entry["startDate"] ?? entry["dateIssued"])
        if entry.name == "Workout", Month(entry["endDate"]) != self { return nil }
    }

    public static func < (left: Month, right: Month) -> Bool { (left.year, left.month) < (right.year, right.month) }

    private static func number(_ digits: Substring.UTF8View) -> Int? {
        var number = 0
        for digit in digits {
            guard 48...57 ~= digit else { return nil }
            number = number * 10 + Int(digit) - 48
        }
        return number
    }
}
