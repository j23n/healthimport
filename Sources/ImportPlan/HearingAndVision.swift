import Coverage
import Foundation
import HealthExport

/// A number with its unit, as the export writes it.
public struct Amount: Sendable, Equatable {
    public var value: Double
    public var unit: String
}

/// A hearing test as the importer will save it.
public struct PlannedHearingTest: Sendable, Equatable {
    /// The name that stands for hearing tests where a type is asked for.
    public static let typeName = "Audiogram"

    public struct Ear: Sendable, Equatable {
        public var sensitivity: Amount
        /// The other ear heard noise, so it couldn't help.
        public var isMasked: Bool
        /// The levels between which the test could measure.
        public var lowestLevel, highestLevel: Double?
    }

    /// What both ears hear of one tone.
    public struct Point: Sendable, Equatable {
        public var frequency: Amount
        public var left, right: Ear?
    }

    public var start, end: Date
    public var identifier: String
    public var device: Device?
    public var details: [String: DetailValue]
    public var points: [Point]
}

/// A prescription for glasses or contact lenses as the importer will save it.
public struct PlannedPrescription: Sendable, Equatable {
    /// The name that stands for prescriptions where a type is asked for.
    public static let typeName = "VisionPrescription"

    public enum Kind: Sendable, Equatable {
        case glasses
        case contacts(brand: String)
    }

    /// What an export says about a lens, by the name it uses.
    public enum Field: String, Sendable, CaseIterable {
        case sphere, cylinder, axis, add, vertex, prismAmount, prismAngle, farPD, nearPD, baseCurve, diameter
    }

    public var kind: Kind
    public var issued: Date
    public var expires: Date?
    public var identifier: String
    public var details: [String: DetailValue]
    /// Each has at least a sphere, and at least one of them is there.
    public var left, right: [Field: Amount]?
}

// MARK: Reading them

extension ImportPlan {
    /// Nil when a date or a number can't be read. A test with a wrong number helps nobody.
    static func hearingTest(_ element: Element, _ coverage: Coverage) -> PlannedHearingTest? {
        guard let span = Self.span(element) else { return nil }
        var points: [PlannedHearingTest.Point] = []
        for child in element.children where child.name == "SensitivityPoint" {
            guard let frequency = amount(child, "frequencyValue", "frequencyUnit"), case .some(let left) = ear(child, "leftEar"), case .some(let right) = ear(child, "rightEar"),
                  left != nil || right != nil else { return nil }
            points.append(.init(frequency: frequency, left: left, right: right))
        }
        guard !points.isEmpty else { return nil }
        return PlannedHearingTest(
            start: Date(timeIntervalSince1970: TimeInterval(span.lowerBound)), end: Date(timeIntervalSince1970: TimeInterval(span.upperBound)),
            identifier: Fingerprint(element, contents: ["SensitivityPoint"]).text, device: element["device"].map { Device($0) }, details: details(element, coverage), points: points
        )
    }

    /// `.some(nil)` for an ear that wasn't tested, and nil for one that can't be read.
    private static func ear(_ point: Element, _ side: String) -> PlannedHearingTest.Ear?? {
        guard point[side + "Value"] != nil else { return .some(nil) }
        guard let sensitivity = amount(point, side + "Value", side + "Unit") else { return nil }
        return PlannedHearingTest.Ear(
            sensitivity: sensitivity, isMasked: ["1", "true", "yes"].contains(point[side + "Masked"]?.lowercased()),
            lowestLevel: number(point[side + "ClampingRangeLowerBound"]), highestLevel: number(point[side + "ClampingRangeUpperBound"])
        )
    }

    static func prescription(_ element: Element, _ coverage: Coverage) -> PlannedPrescription? {
        guard let issued = day(element["dateIssued"]), case .some(let left) = lens(element.first("LeftEye")), case .some(let right) = lens(element.first("RightEye")),
              left != nil || right != nil else { return nil }
        let expires = day(element["expirationDate"])
        guard expires != nil || element["expirationDate"] == nil else { return nil }
        let isContacts = element["type"] == "2" || element["type"]?.lowercased().contains("contact") == true || [left, right].contains { $0?[.baseCurve] != nil || $0?[.diameter] != nil }
        return PlannedPrescription(
            kind: isContacts ? .contacts(brand: element["brand"] ?? "") : .glasses, issued: issued, expires: expires,
            identifier: Fingerprint(element, contents: ["LeftEye", "RightEye"]).text, details: healthKitDetails(element, coverage), left: left, right: right
        )
    }

    /// `.some(nil)` for an eye without a lens, and nil for one that can't be read.
    private static func lens(_ eye: Element?) -> [PlannedPrescription.Field: Amount]?? {
        guard let eye, !eye.attributes.isEmpty else { return .some(nil) }
        var fields: [PlannedPrescription.Field: Amount] = [:]
        for field in PlannedPrescription.Field.allCases where eye[field.rawValue] != nil {
            guard let amount = amount(eye, field.rawValue, field.rawValue + "Unit") else { return nil }
            fields[field] = amount
        }
        // A lens always has a sphere, and a prism has a strength and a direction.
        guard fields[.sphere] != nil, (fields[.prismAmount] == nil) == (fields[.prismAngle] == nil) else { return nil }
        return fields
    }

    private static func amount(_ element: Element, _ value: String, _ unit: String) -> Amount? {
        guard let number = number(element[value]), let unit = element[unit], !unit.isEmpty else { return nil }
        return Amount(value: number, unit: unit)
    }

    /// A moment, or noon of a day without a time.
    private static func day(_ text: String?) -> Date? {
        date(text) ?? date(text.map { $0 + " 12:00:00 +0000" })
    }
}
