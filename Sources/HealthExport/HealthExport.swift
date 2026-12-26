import Foundation

/// An Apple Health export, as the zip that Health shares. It's read as a stream each time.
public struct HealthExport: Sendable {
    /// The version of Apple's format, from the comment at the top of the export.
    public let version: Int?
    private let archive: ZipArchive
    private let main: ZipArchive.Entry
    /// By their path inside the export's folder, such as `workout-routes/route_1.gpx`.
    private let routes: [String: ZipArchive.Entry]

    public init(url: URL) throws {
        archive = try ZipArchive(url: url)
        // The main file's name depends on the phone's language, so its contents decide.
        let candidates = archive.entries
            .filter { $0.name.lowercased().hasSuffix(".xml") && !$0.name.contains("__MACOSX") }
            .sorted { ($0.name.split(separator: "/").count, $0.name) < ($1.name.split(separator: "/").count, $1.name) }
        var found: (ZipArchive.Entry, String)?
        for entry in candidates where found == nil {
            let reader = try archive.reader(of: entry)
            var head: [UInt8] = []
            while head.count < 1 << 20, let piece = try reader.next() { head += piece }
            let text = String(decoding: head, as: UTF8.self)
            if let start = text.range(of: "<HealthData") {
                found = (entry, String(text[..<start.lowerBound]))
            }
        }
        guard let (main, header) = found else { throw ExportError.notAnExport }
        self.main = main
        version = header.range(of: "HealthKit Export Version:").flatMap { range in
            Int(header[range.upperBound...].drop { $0 == " " }.prefix { $0.isNumber })
        }
        let folder = main.name.lastIndex(of: "/").map { String(main.name[...$0]) } ?? ""
        routes = Dictionary(archive.entries.compactMap { entry in
            guard entry.name.lowercased().hasSuffix(".gpx"), entry.name.hasPrefix(folder) else { return nil }
            return (String(entry.name.dropFirst(folder.count)), entry)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The same for the same export, so an import can tell whether it's continuing with the right one.
    public var fingerprint: String {
        "\(main.size)-\(main.checksum)"
    }

    /// Each record, workout and other entry, in the order of the file.
    public func items() throws -> ItemReader {
        ItemReader(reader: try archive.reader(of: main), stream: XMLStream { _, depth in depth == 1 })
    }

    /// The route at a path as a workout names it, or nil when the export doesn't have it.
    public func route(at path: String) throws -> [RoutePoint]? {
        guard let entry = routes[String(path.drop { $0 == "/" })] else { return nil }
        var points: [RoutePoint] = []
        var reader = ItemReader(reader: try archive.reader(of: entry), stream: XMLStream { name, _ in name == "trkpt" })
        while let element = try reader.next() {
            guard let point = RoutePoint(element) else { throw ExportError.malformed(offset: 0) }
            points.append(point)
        }
        return points
    }
}

/// Reads an XML file's entries one by one, without holding more than a piece of the file.
public struct ItemReader {
    private let reader: ZipArchive.Reader
    private var stream: XMLStream
    private var waiting: ArraySlice<Element> = []

    init(reader: ZipArchive.Reader, stream: XMLStream) {
        self.reader = reader
        self.stream = stream
    }

    /// How much of the file was read, from 0 to 1.
    public var fraction: Double { reader.fraction }

    /// Nil at the end. Throws when the file is damaged or stops early.
    public mutating func next() throws -> Element? {
        while waiting.isEmpty {
            guard let piece = try reader.next() else {
                try stream.finish()
                return nil
            }
            try stream.feed(piece)
            waiting = stream.items[...]
            stream.items = []
        }
        return waiting.removeFirst()
    }
}

public struct RoutePoint: Sendable, Equatable {
    public var latitude, longitude: Double
    public var time: Date
    public var altitude, speed, course, horizontalAccuracy, verticalAccuracy: Double?

    init?(_ element: Element) {
        func number(_ text: String?) -> Double? {
            text.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }.flatMap { $0.isFinite ? $0 : nil }
        }
        guard let latitude = number(element["lat"]), let longitude = number(element["lon"]),
              let time = element.first("time").flatMap({ Timestamp.route($0.text) }) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
        self.time = Date(timeIntervalSince1970: TimeInterval(time))
        altitude = number(element.first("ele")?.text)
        let more = element.first("extensions")
        speed = number(more?.first("speed")?.text)
        course = number(more?.first("course")?.text)
        horizontalAccuracy = number(more?.first("hAcc")?.text)
        verticalAccuracy = number(more?.first("vAcc")?.text)
    }
}
