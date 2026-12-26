import Foundation

public enum ExportError: Error, Equatable {
    /// Not a zip, or one that is damaged or encrypted.
    case unreadableZip
    /// No file in the zip holds Health data.
    case notAnExport
    /// The XML breaks its own rules. The offset is in bytes.
    case malformed(offset: Int)
    /// The file stops before its end, as after an interrupted download.
    case endsEarly
}

/// Reads XML in pieces and hands over the elements it's asked for, each with everything inside it.
///
/// Foundation's parser stops at an export's document type, which is malformed in some iOS versions, and
/// at control characters, which some apps write into their data. This reader skips both. It knows
/// only what exports and their routes use: no namespaces and no entities of the file's own.
struct XMLStream {
    /// The document type as written, once it was read.
    private(set) var documentType = ""

    private let isItem: (_ name: String, _ depth: Int) -> Bool
    private let onItem: (Element) throws -> Void
    private var buffer: [UInt8] = []
    private var consumed = 0
    /// The names of the open elements outside an item.
    private var open: [String] = []
    /// The open elements of the current item, the item first.
    private var building: [Element] = []
    private var sawRoot = false

    init(isItem: @escaping (_ name: String, _ depth: Int) -> Bool, onItem: @escaping (Element) throws -> Void) {
        self.isItem = isItem
        self.onItem = onItem
    }

    mutating func feed(_ bytes: UnsafeRawBufferPointer) throws {
        buffer.append(contentsOf: bytes)
        let input = buffer
        buffer = []
        let used = try input.withUnsafeBufferPointer { try parse($0) }
        buffer = Array(input[used...])
        consumed += used
    }

    func finish() throws {
        guard sawRoot, open.isEmpty, building.isEmpty, !buffer.contains(UInt8(ascii: "<")) else { throw ExportError.endsEarly }
    }

    // MARK: Tokens

    /// Returns how many bytes make up whole tokens.
    private mutating func parse(_ input: UnsafeBufferPointer<UInt8>) throws -> Int {
        var at = 0
        while at < input.count {
            guard input[at] == UInt8(ascii: "<") else {
                guard let next = find(UInt8(ascii: "<"), in: input, from: at) else { return at }
                if !building.isEmpty {
                    addText(Self.decode(input[at..<next]))
                }
                at = next
                continue
            }
            guard at + 1 < input.count else { return at }
            let end: Int?
            switch input[at + 1] {
            case UInt8(ascii: "?"):
                end = Self.find("?>", in: input, from: at + 2)
            case UInt8(ascii: "!"):
                // Enough to tell a comment, CDATA and the document type apart.
                guard at + 9 <= input.count else { return at }
                if Self.has("<!--", in: input, at: at) {
                    end = Self.find("-->", in: input, from: at + 4)
                } else if Self.has("<![CDATA[", in: input, at: at) {
                    end = Self.find("]]>", in: input, from: at + 9)
                    if let end {
                        addText(Self.string(input[(at + 9)..<(end - 3)].filter { !Self.isControl($0) }))
                    }
                } else {
                    end = Self.endOfDocumentType(input, from: at)
                    if let end {
                        documentType = String(decoding: input[at..<end], as: UTF8.self)
                    }
                }
            case UInt8(ascii: "/"):
                end = find(UInt8(ascii: ">"), in: input, from: at).map { $0 + 1 }
                if let end {
                    try close(Self.string(Self.trimmed(input[(at + 2)..<(end - 1)])), offset: consumed + at)
                }
            default:
                end = Self.endOfTag(input, from: at)
                if let end {
                    try openTag(input[(at + 1)..<(end - 1)], offset: consumed + at)
                }
            }
            guard let end else { return at }
            at = end
        }
        return at
    }

    private func find(_ byte: UInt8, in input: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        guard start < input.count, let base = input.baseAddress, let found = memchr(base + start, Int32(byte), input.count - start) else { return nil }
        return UnsafeRawPointer(found) - UnsafeRawPointer(base)
    }

    private static func has(_ text: StaticString, in input: UnsafeBufferPointer<UInt8>, at start: Int) -> Bool {
        guard let base = input.baseAddress, start + text.utf8CodeUnitCount <= input.count else { return false }
        return memcmp(base + start, text.utf8Start, text.utf8CodeUnitCount) == 0
    }

    /// The offset after the text.
    private static func find(_ text: StaticString, in input: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var at = start
        while at + text.utf8CodeUnitCount <= input.count {
            if has(text, in: input, at: at) { return at + text.utf8CodeUnitCount }
            at += 1
        }
        return nil
    }

    /// A ">" may stand inside an attribute's quotes.
    private static func endOfTag(_ input: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var quote: UInt8?
        for at in start..<input.count {
            let byte = input[at]
            if let open = quote {
                if byte == open { quote = nil }
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                quote = byte
            } else if byte == UInt8(ascii: ">") {
                return at + 1
            }
        }
        return nil
    }

    private static func endOfDocumentType(_ input: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        for at in start..<input.count {
            if input[at] == UInt8(ascii: ">") { return at + 1 }
            if input[at] == UInt8(ascii: "[") { return find("]>", in: input, from: at) }
        }
        return nil
    }

    // MARK: Elements

    private mutating func openTag(_ tag: Slice<UnsafeBufferPointer<UInt8>>, offset: Int) throws {
        let isEmpty = tag.last == UInt8(ascii: "/")
        let body = isEmpty ? tag.dropLast() : tag
        var at = body.startIndex
        func skipSpace() {
            while at < body.endIndex, Self.isSpace(body[at]) { at += 1 }
        }
        func name() -> Slice<UnsafeBufferPointer<UInt8>> {
            let start = at
            while at < body.endIndex, !Self.isSpace(body[at]), body[at] != UInt8(ascii: "=") { at += 1 }
            return body[start..<at]
        }

        let tagName = name()
        guard !tagName.isEmpty else { throw ExportError.malformed(offset: offset) }
        var element = Element(name: Self.string(tagName))
        skipSpace()
        while at < body.endIndex {
            let key = name()
            skipSpace()
            guard !key.isEmpty, at < body.endIndex, body[at] == UInt8(ascii: "=") else { throw ExportError.malformed(offset: offset) }
            at += 1
            skipSpace()
            guard at < body.endIndex, body[at] == UInt8(ascii: "\"") || body[at] == UInt8(ascii: "'") else { throw ExportError.malformed(offset: offset) }
            let quote = body[at]
            guard let end = body[(at + 1)...].firstIndex(of: quote) else { throw ExportError.malformed(offset: offset) }
            element.attributes.append(.init(name: Self.string(key), value: Self.decode(body[(at + 1)..<end])))
            at = end + 1
            skipSpace()
        }

        // Only one element may stand outside every other one.
        guard !(sawRoot && open.isEmpty && building.isEmpty) else { throw ExportError.malformed(offset: offset) }
        sawRoot = true
        if !building.isEmpty || isItem(element.name, open.count) {
            building.append(element)
            if isEmpty { try closeBuilding() }
        } else if !isEmpty {
            open.append(element.name)
        }
    }

    private mutating func close(_ name: String, offset: Int) throws {
        if let last = building.last {
            guard last.name == name else { throw ExportError.malformed(offset: offset) }
            try closeBuilding()
        } else {
            guard open.popLast() == name else { throw ExportError.malformed(offset: offset) }
        }
    }

    private mutating func closeBuilding() throws {
        let element = building.removeLast()
        if building.isEmpty {
            try onItem(element)
        } else {
            building[building.count - 1].children.append(element)
        }
    }

    private mutating func addText(_ text: String) {
        guard !building.isEmpty else { return }
        building[building.count - 1].text += text
    }

    // MARK: Characters

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    private static func isControl(_ byte: UInt8) -> Bool {
        byte < 32 && !isSpace(byte)
    }

    private static func trimmed(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) -> Slice<UnsafeBufferPointer<UInt8>> {
        var bytes = bytes
        while let last = bytes.last, isSpace(last) { bytes.removeLast() }
        return bytes
    }

    private static func string(_ bytes: some Collection<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// Replaces entities, turns line breaks into spaces and leaves out control characters.
    private static func decode(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) -> String {
        guard bytes.contains(where: { $0 < 32 || $0 == UInt8(ascii: "&") }) else { return string(bytes) }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var at = bytes.startIndex
        while at < bytes.endIndex {
            let byte = bytes[at]
            if byte == UInt8(ascii: "&"), let end = bytes[at...].prefix(12).firstIndex(of: UInt8(ascii: ";")) {
                let name = string(bytes[(at + 1)..<end])
                if let character = entity(name) {
                    result.append(contentsOf: character.utf8)
                } else {
                    result.append(contentsOf: bytes[at...end])
                }
                at = end + 1
                continue
            }
            if isSpace(byte) {
                result.append(32)
            } else if !isControl(byte) {
                result.append(byte)
            }
            at += 1
        }
        return string(result)
    }

    /// Empty for a control character, nil for a name XML doesn't define.
    private static func entity(_ name: String) -> String? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default:
            guard name.hasPrefix("#") else { return nil }
            let digits = name.dropFirst()
            let number = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let number, let scalar = Unicode.Scalar(number) else { return nil }
            return number < 32 && ![9, 10, 13].contains(number) ? "" : String(Character(scalar))
        }
    }
}
