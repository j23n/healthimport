/// One element of an XML file, with everything inside it.
public struct Element: Sendable, Equatable {
    public struct Attribute: Sendable, Equatable {
        public let name: String
        public let value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public var name: String
    public var attributes: [Attribute]
    public var children: [Element] = []
    public var text = ""

    public init(name: String, attributes: [Attribute] = [], children: [Element] = [], text: String = "") {
        self.name = name
        self.attributes = attributes
        self.children = children
        self.text = text
    }

    public subscript(attribute: String) -> String? {
        attributes.first { $0.name == attribute }?.value
    }

    public func first(_ name: String) -> Element? {
        children.first { $0.name == name }
    }

    /// The metadata as the export writes it. The first entry wins when a key repeats.
    public var metadata: [String: String] {
        var entries: [String: String] = [:]
        for child in children where child.name == "MetadataEntry" {
            if let key = child["key"], entries[key] == nil {
                entries[key] = child["value"] ?? ""
            }
        }
        return entries
    }
}
