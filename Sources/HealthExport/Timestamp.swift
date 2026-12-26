/// Reads an export's times as seconds since 1970. A date formatter takes far longer for millions of them.
public enum Timestamp {
    /// Such as `2026-01-31 18:05:00 +0100`.
    public static func record(_ text: String) -> Int? {
        let bytes = Array(text.utf8)
        guard bytes.count == 25, bytes[10] == UInt8(ascii: " "), bytes[19] == UInt8(ascii: " "),
              bytes[20] == UInt8(ascii: "+") || bytes[20] == UInt8(ascii: "-"),
              let time = seconds(bytes), let hours = number(bytes[21..<23]), let minutes = number(bytes[23..<25]) else { return nil }
        let offset = hours * 3600 + minutes * 60
        return bytes[20] == UInt8(ascii: "+") ? time - offset : time + offset
    }

    /// Such as `2026-01-31T17:05:00Z`, always in UTC.
    static func route(_ text: String) -> Int? {
        let bytes = Array(text.utf8.drop { $0 <= 32 })
        guard bytes.count >= 20, bytes[10] == UInt8(ascii: "T"), bytes[19] == UInt8(ascii: "Z") || bytes[19] == UInt8(ascii: ".") else { return nil }
        return seconds(bytes)
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> Int? {
        var value = 0
        for byte in bytes {
            guard byte >= 48, byte <= 57 else { return nil }
            value = value * 10 + Int(byte - 48)
        }
        return value
    }

    private static func seconds(_ bytes: [UInt8]) -> Int? {
        guard bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-"), bytes[13] == UInt8(ascii: ":"), bytes[16] == UInt8(ascii: ":"),
              let year = number(bytes[0..<4]), let month = number(bytes[5..<7]), let day = number(bytes[8..<10]),
              let hour = number(bytes[11..<13]), let minute = number(bytes[14..<16]), let second = number(bytes[17..<19]),
              (1...12).contains(month), day >= 1, hour < 24, minute < 60, second <= 60 else { return nil }
        let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        guard day <= [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1] else { return nil }
        // Days since 1970 in the Gregorian calendar, with years that start in March.
        let shifted = month <= 2 ? year - 1 : year
        let era = (shifted >= 0 ? shifted : shifted - 399) / 400
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return ((era * 146_097 + dayOfEra - 719_468) * 24 + hour) * 3600 + minute * 60 + second
    }
}
