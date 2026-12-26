import HealthExport

/// Something that wrote records into Health, by the name people see.
public struct Source: Hashable, Sendable, Codable {
    /// In the order in which they win.
    public enum Kind: Int, Comparable, Sendable, Codable {
        case watch, phone, other

        public static func < (left: Kind, right: Kind) -> Bool { left.rawValue < right.rawValue }
    }

    public let kind: Kind
    public let name: String

    public init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }

    init(_ record: Element) {
        name = record["sourceName"] ?? ""
        let model = record["device"].flatMap { Device($0).model } ?? name
        if model.contains("Watch") {
            kind = .watch
        } else if ["iPhone", "iPad", "iPod"].contains(where: model.contains) {
            kind = .phone
        } else {
            kind = .other
        }
    }
}

/// Finds the time that a better source covers too, for one type.
struct Overlaps: Sendable {
    /// Half-open, in seconds since 1970.
    typealias Span = Range<Int>

    private var spans: [Source: [Span]] = [:]
    private var counts: [Source: Int] = [:]
    /// For each source, the time that the ones before it cover, sorted and without gaps of zero.
    private var covered: [Source: [Span]] = [:]

    /// The sources in the order in which they win. The Watch comes first, then the iPhone, then the source with the most records.
    private(set) var order: [Source] = []

    mutating func add(_ source: Source, _ span: Span) {
        counts[source, default: 0] += 1
        if !span.isEmpty {
            spans[source, default: []].append(span)
        }
    }

    mutating func settle() {
        order = counts.keys.sorted {
            ($0.kind.rawValue, -(counts[$0] ?? 0), $0.name) < ($1.kind.rawValue, -(counts[$1] ?? 0), $1.name)
        }
        var union: [Span] = []
        for (index, source) in order.enumerated() {
            if index > 0 { covered[source] = union }
            if index + 1 < order.count { union = Self.merge(union + (spans[source] ?? [])) }
        }
        spans = [:]
    }

    /// The parts of the span that no better source covers. A moment has no length, so it's either kept or not.
    func uncovered(_ source: Source, _ span: Span) -> [Span] {
        guard let covered = covered[source], !covered.isEmpty else { return [span] }
        // The first covered span that ends after this one starts.
        var low = 0, high = covered.count
        while low < high {
            let middle = (low + high) / 2
            if covered[middle].upperBound > span.lowerBound { high = middle } else { low = middle + 1 }
        }
        if span.isEmpty {
            return low < covered.count && covered[low].contains(span.lowerBound) ? [] : [span]
        }
        var parts: [Span] = []
        var from = span.lowerBound
        while low < covered.count, covered[low].lowerBound < span.upperBound {
            if covered[low].lowerBound > from { parts.append(from..<covered[low].lowerBound) }
            from = covered[low].upperBound
            low += 1
        }
        if from < span.upperBound { parts.append(from..<span.upperBound) }
        return parts
    }

    private static func merge(_ spans: [Span]) -> [Span] {
        var merged: [Span] = []
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, span.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                merged.append(span)
            }
        }
        return merged
    }
}
