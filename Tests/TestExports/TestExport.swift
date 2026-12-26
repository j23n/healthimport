import CZlib
import Foundation

/// A made-up export on disk, which goes away with it.
public final class TestExport: Sendable {
    public let url: URL

    /// Files by path, in a zip that isn't compressed.
    public init(files: [(name: String, contents: String)]) throws {
        var zip: [UInt8] = [], directory: [UInt8] = []
        func number(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(value >> (8 * $0) & 0xff) } }
        for file in files {
            let name = Array(file.name.utf8), contents = Array(file.contents.utf8)
            let checksum = Int(crc32(0, contents, uInt(contents.count)))
            let common = number(0, 2) + number(0, 2) + number(0, 4) + number(checksum, 4) + number(contents.count, 4) + number(contents.count, 4)
                + number(name.count, 2) + number(0, 2)
            directory += number(0x0201_4b50, 4) + number(20, 2) + number(20, 2) + common + number(0, 10) + number(zip.count, 4) + name
            zip += number(0x0403_4b50, 4) + number(20, 2) + common + name + contents
        }
        let end = number(0x0605_4b50, 4) + number(0, 4) + number(files.count, 2) + number(files.count, 2)
            + number(directory.count, 4) + number(zip.count, 4) + number(0, 2)
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        try Data(zip + directory + end).write(to: url)
    }

    /// An export that holds these entries.
    public convenience init(_ entries: String, version: Int = 14) throws {
        try self.init(files: [("apple_health_export/Export.xml", Self.xml(entries, version: version))])
    }

    public static func xml(_ entries: String, version: Int = 14) -> String {
        // Some iOS versions write a document type like this one, with a stray "]" and an attribute outside its list.
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE HealthData [
        <!-- HealthKit Export Version: \(version) -->
        <!ELEMENT HealthData (ExportDate,Me,(Record|Workout)*)>
          startDate CDATA #REQUIRED
        >
        ]>
        <HealthData locale="en_US">
        \(entries)
        </HealthData>
        """
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
