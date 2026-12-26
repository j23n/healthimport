import CZlib
import Foundation

/// Reads the files of a zip, one after the other and in pieces.
final class ZipArchive {
    struct Entry: Equatable {
        let name: String
        let size: Int
        fileprivate let isDeflated: Bool
        fileprivate let isEncrypted: Bool
        fileprivate let compressedSize: Int
        fileprivate let checksum: UInt32
        fileprivate let headerOffset: Int
    }

    let entries: [Entry]
    private let file: FileHandle
    private static let chunk = 1 << 18

    init(url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        entries = try Self.directory(of: file)
    }

    deinit {
        try? file.close()
    }

    /// Hands over the file's contents in pieces, until it ends or `body` returns false.
    func read(_ entry: Entry, _ body: (UnsafeRawBufferPointer) throws -> Bool) throws {
        guard !entry.isEncrypted else { throw ExportError.unreadableZip }
        let header = try Self.bytes(of: file, at: entry.headerOffset, count: 30)
        guard header.number(at: 0, bytes: 4) == 0x0403_4b50 else { throw ExportError.unreadableZip }
        try file.seek(toOffset: UInt64(entry.headerOffset + 30 + header.number(at: 26, bytes: 2) + header.number(at: 28, bytes: 2)))

        var left = entry.compressedSize
        var written = 0
        var checksum = crc32(0, nil, 0)
        var goesOn = true
        func pass(_ piece: UnsafeRawBufferPointer) throws {
            checksum = crc32(checksum, piece.bindMemory(to: UInt8.self).baseAddress, uInt(piece.count))
            written += piece.count
            goesOn = try body(piece)
        }
        func nextPiece() throws -> Data {
            guard let data = try file.read(upToCount: min(left, Self.chunk)), !data.isEmpty else { throw ExportError.unreadableZip }
            left -= data.count
            return data
        }

        if entry.isDeflated {
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ExportError.unreadableZip }
            defer { inflateEnd(&stream) }
            var output = [UInt8](repeating: 0, count: Self.chunk * 4)
            var status = Z_OK
            while goesOn, status != Z_STREAM_END {
                try pooled {
                    var input = [UInt8](try nextPiece())
                    try input.withUnsafeMutableBufferPointer { input in
                        stream.next_in = input.baseAddress
                        stream.avail_in = uInt(input.count)
                        var isFull = false
                        while goesOn, status != Z_STREAM_END, stream.avail_in > 0 || isFull {
                            let count = output.withUnsafeMutableBufferPointer { output in
                                stream.next_out = output.baseAddress
                                stream.avail_out = uInt(output.count)
                                status = inflate(&stream, Z_NO_FLUSH)
                                return output.count - Int(stream.avail_out)
                            }
                            // Z_BUF_ERROR only says that there was nothing left to do.
                            guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else { throw ExportError.unreadableZip }
                            isFull = stream.avail_out == 0
                            if count > 0 {
                                try output.withUnsafeBytes { try pass(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
                            }
                        }
                    }
                }
            }
        } else {
            while goesOn, left > 0 {
                try pooled { try nextPiece().withUnsafeBytes { try pass($0) } }
            }
        }
        guard !goesOn || (written == entry.size && UInt32(truncatingIfNeeded: checksum) == entry.checksum) else { throw ExportError.unreadableZip }
    }

    // MARK: The list of files, at the end of a zip

    private static func bytes(of file: FileHandle, at offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0 else { throw ExportError.unreadableZip }
        guard count > 0 else { return Data() }
        try file.seek(toOffset: UInt64(offset))
        guard let data = try file.read(upToCount: count), data.count == count else { throw ExportError.unreadableZip }
        return data
    }

    private static func directory(of file: FileHandle) throws -> [Entry] {
        let length = Int(try file.seekToEnd())
        let tailLength = min(length, 22 + 65_535)
        let tail = try bytes(of: file, at: length - tailLength, count: tailLength)
        guard let end = stride(from: tailLength - 22, through: 0, by: -1).first(where: { tail.number(at: $0, bytes: 4) == 0x0605_4b50 }) else {
            throw ExportError.unreadableZip
        }
        var count = tail.number(at: end + 10, bytes: 2)
        var size = tail.number(at: end + 12, bytes: 4)
        var offset = tail.number(at: end + 16, bytes: 4)
        if count == 0xffff || size == 0xffff_ffff || offset == 0xffff_ffff {  // zip64, for large files
            let locator = try bytes(of: file, at: length - tailLength + end - 20, count: 20)
            guard locator.number(at: 0, bytes: 4) == 0x0706_4b50 else { throw ExportError.unreadableZip }
            let record = try bytes(of: file, at: locator.number(at: 8, bytes: 8), count: 56)
            guard record.number(at: 0, bytes: 4) == 0x0606_4b50 else { throw ExportError.unreadableZip }
            count = record.number(at: 32, bytes: 8)
            size = record.number(at: 40, bytes: 8)
            offset = record.number(at: 48, bytes: 8)
        }
        guard offset >= 0, size >= 0, size <= length, offset <= length - size else { throw ExportError.unreadableZip }

        let directory = try bytes(of: file, at: offset, count: size)
        var entries: [Entry] = []
        var at = 0
        while at + 46 <= size, directory.number(at: at, bytes: 4) == 0x0201_4b50 {
            let nameEnd = at + 46 + directory.number(at: at + 28, bytes: 2)
            let extraEnd = nameEnd + directory.number(at: at + 30, bytes: 2)
            guard extraEnd <= size else { throw ExportError.unreadableZip }
            var uncompressed = directory.number(at: at + 24, bytes: 4)
            var compressed = directory.number(at: at + 20, bytes: 4)
            var header = directory.number(at: at + 42, bytes: 4)
            // Numbers too large for their field follow in this order in an extra field.
            var extra = nameEnd
            while extra + 4 <= extraEnd {
                let fieldEnd = extra + 4 + directory.number(at: extra + 2, bytes: 2)
                guard fieldEnd <= extraEnd else { break }
                if directory.number(at: extra, bytes: 2) == 1 {
                    var value = extra + 4
                    func large(_ number: inout Int) throws {
                        guard number == 0xffff_ffff else { return }
                        guard value + 8 <= fieldEnd else { throw ExportError.unreadableZip }
                        number = directory.number(at: value, bytes: 8)
                        value += 8
                    }
                    try large(&uncompressed)
                    try large(&compressed)
                    try large(&header)
                }
                extra = fieldEnd
            }
            let method = directory.number(at: at + 10, bytes: 2)
            guard method == 0 || method == 8 else { throw ExportError.unreadableZip }
            entries.append(Entry(
                name: String(decoding: directory[(directory.startIndex + at + 46)..<(directory.startIndex + nameEnd)], as: UTF8.self),
                size: uncompressed, isDeflated: method == 8, isEncrypted: directory.number(at: at + 8, bytes: 2) & 1 == 1,
                compressedSize: compressed, checksum: UInt32(directory.number(at: at + 16, bytes: 4)), headerOffset: header
            ))
            at = extraEnd + directory.number(at: at + 32, bytes: 2)
        }
        guard entries.count == count else { throw ExportError.unreadableZip }
        return entries
    }
}

private extension Data {
    /// A little-endian number. A caller checks that it lies inside the data.
    func number(at offset: Int, bytes: Int) -> Int {
        var value: UInt64 = 0
        for index in (0..<bytes).reversed() {
            value = value << 8 | UInt64(self[startIndex + offset + index])
        }
        return Int(truncatingIfNeeded: value)
    }
}

/// On Apple platforms, `FileHandle` leaves what it read to the next autorelease pool.
private func pooled<Result>(_ body: () throws -> Result) rethrows -> Result {
    #if canImport(ObjectiveC)
    try autoreleasepool(invoking: body)
    #else
    try body()
    #endif
}
