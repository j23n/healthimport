import Foundation
import HealthExport
import TestExports
import Testing

@Suite struct HealthExportTests {
    private func names(_ export: HealthExport) throws -> [String] {
        var names: [String] = []
        var items = try export.items()
        while let item = try items.next() { names.append(item.name) }
        return names
    }

    @Test func findsTheMainFileByItsContents() throws {
        let file = try TestExport(files: [
            ("apple_health_export/export_cda.xml", "<ClinicalDocument/>"),
            ("apple_health_export/Экспорт.xml", TestExport.xml("<Record/><Workout/>", version: 13)),
        ])
        let export = try HealthExport(url: file.url)
        #expect(export.version == 13)
        #expect(try names(export) == ["Record", "Workout"])
        #expect(try names(export) == ["Record", "Workout"], "It can be read again")
    }

    @Test func refusesWhatIsNoExport() throws {
        let other = try TestExport(files: [("notes.xml", "<notes/>")])
        #expect(throws: ExportError.notAnExport) { try HealthExport(url: other.url) }

        let damaged = try TestExport("<Record/>")
        var data = try Data(contentsOf: damaged.url)
        try data.prefix(data.count / 2).write(to: damaged.url)
        #expect(throws: ExportError.unreadableZip) { try HealthExport(url: damaged.url) }
        data = Data("no zip".utf8)
        try data.write(to: damaged.url)
        #expect(throws: ExportError.unreadableZip) { try HealthExport(url: damaged.url) }
    }

    @Test func noticesDamagedContents() throws {
        let file = try TestExport("<Record value=\"70\"/>")
        var data = try Data(contentsOf: file.url)
        let range = try #require(data.range(of: Data("value=\"70".utf8)))
        data[range.upperBound - 1] = UInt8(ascii: "9")
        try data.write(to: file.url)
        #expect(throws: ExportError.unreadableZip) { try names(HealthExport(url: file.url)) }
    }

    @Test func readsARoute() throws {
        let gpx = """
        <?xml version="1.0"?><gpx><metadata><time>2026-01-01T00:00:00Z</time></metadata><trk><trkseg>
        <trkpt lon="10.5" lat="50.25"><ele>40</ele><time>2026-01-01T18:00:05Z</time>
        <extensions><speed>2.8</speed><course>90</course><hAcc>2</hAcc><vAcc>3</vAcc></extensions></trkpt>
        <trkpt lon="10.6" lat="50.3"><time>2026-01-01T18:00:06Z</time></trkpt></trkseg></trk></gpx>
        """
        let file = try TestExport(files: [("x/export.xml", TestExport.xml("")), ("x/workout-routes/route_1.gpx", gpx)])
        let export = try HealthExport(url: file.url)
        let points = try #require(try export.route(at: "/workout-routes/route_1.gpx"))
        #expect(points.count == 2)
        #expect(points[0].latitude == 50.25)
        #expect(points[0].longitude == 10.5)
        #expect(points[0].time == Date(timeIntervalSince1970: 1_767_290_405))
        #expect(points[0].verticalAccuracy == 3)
        #expect(points[1].altitude == nil)
        #expect(try export.route(at: "/workout-routes/route_2.gpx") == nil)
    }

    @Test func readsTimes() {
        #expect(Timestamp.record("1970-01-01 01:00:00 +0100") == 0)
        #expect(Timestamp.record("2024-02-29 12:00:00 -0330") == 1_709_220_600)
        #expect(Timestamp.record("1960-05-01 00:00:00 +0000") == -305_164_800)
        for wrong in ["", "2026-02-29 12:00:00 +0000", "2026-13-01 12:00:00 +0000", "2026-01-01T12:00:00 +0000", "2026-01-01 12:00:00", "2026-01-01 1x:00:00 +0000"] {
            #expect(Timestamp.record(wrong) == nil, "\(wrong)")
        }
    }

    @Test func readsADevice() {
        let device = Device("<<HKDevice: 0x66e>, name:Watch, black, manufacturer:Apple Inc., model:Watch, hardware:Watch6,2, software:26.0, creation date:2025-09-11 15:25:46 +0000>")
        #expect(device.name == "Watch, black")
        #expect(device.manufacturer == "Apple Inc.")
        #expect(device.hardware == "Watch6,2")
        #expect(device.software == "26.0")
        #expect(device.firmware == nil)
    }
}
