import Testing
@testable import HealthExport

@Suite struct XMLStreamTests {
    /// Fed in pieces of the given size, since a piece can end anywhere.
    private func items(_ text: String, piece: Int = 1000) throws -> [Element] {
        var items: [Element] = []
        try withoutActuallyEscaping({ (element: Element) in items.append(element) }) { onItem in
            var stream = XMLStream(isItem: { _, depth in depth == 1 }, onItem: onItem)
            let bytes = Array(text.utf8)
            for start in stride(from: 0, to: bytes.count, by: piece) {
                try bytes[start..<min(start + piece, bytes.count)].withUnsafeBytes { try stream.feed($0) }
            }
            try stream.finish()
        }
        return items
    }

    @Test(arguments: [1, 2, 3, 7, 1000])
    func readsElementsWhereverAPieceEnds(piece: Int) throws {
        let text = """
        <?xml version="1.0"?><!DOCTYPE a [ <!ELEMENT a (b)> broken > ]>
        <a><!-- <b no="1"/> --><b one="x &gt; y" two='"é"'><c/>text &amp; more<![CDATA[<raw>]]></b ><b/></a>
        """
        #expect(try items(text, piece: piece) == [
            Element(name: "b", attributes: [.init(name: "one", value: "x > y"), .init(name: "two", value: "\"é\"")],
                    children: [Element(name: "c")], text: "text & more<raw>"),
            Element(name: "b"),
        ])
    }

    @Test func aGreaterThanSignMayStandInQuotes() throws {
        #expect(try items(#"<a><b device="<<HKDevice>, name:x>"/></a>"#).first?["device"] == "<<HKDevice>, name:x>")
    }

    @Test func leavesOutControlCharacters() throws {
        #expect(try items("<a><b c=\"1\u{b}2&#11;3&#x1F;4&#65;\n5\"/></a>").first?["c"] == "1234A 5")
    }

    @Test(arguments: ["<a><b></a>", "<a></b>", "<a><b c></b></a>", "<a><b c=1/></a>", "<a/><a/>", "<a><b c=\"1></b></a>"])
    func refusesBrokenXML(text: String) {
        #expect(throws: ExportError.self) { try items(text) }
    }

    @Test(arguments: ["", "<a>", "<a><b/>", "<a><b", "<a><b></b>"])
    func noticesAFileThatStops(text: String) {
        #expect(throws: ExportError.endsEarly) { try items(text) }
    }
}
