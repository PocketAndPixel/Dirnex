import Foundation

/// An XMP packet, the RDF a photo carries beside its EXIF (PLAN.md §M46 ▸ Slice 5), read so that an
/// edit replaces the properties it names and leaves every other one as it was: a phone's own
/// namespaces, Lightroom's history, an Ultra HDR photo's container directory.
///
/// A property may be written as an attribute of an `rdf:Description` or as an element under it, in
/// any of several descriptions, and under any prefix the packet binds to its namespace. Setting one
/// removes it in every form and writes it again as an element of the first description.
final class XMPPacket {
    enum Namespace {
        static let meta = "adobe:ns:meta/"
        static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
        static let dc = "http://purl.org/dc/elements/1.1/"
        static let xmp = "http://ns.adobe.com/xap/1.0/"
        static let photoshop = "http://ns.adobe.com/photoshop/1.0/"
        static let exif = "http://ns.adobe.com/exif/1.0/"
        static let tiff = "http://ns.adobe.com/tiff/1.0/"
        static let pdf = "http://ns.adobe.com/pdf/1.3/"
    }

    struct Property: Hashable, Sendable {
        let namespace: String
        /// The prefix written where the packet binds none to the namespace.
        let prefix: String
        let name: String

        static let title = Property(namespace: Namespace.dc, prefix: "dc", name: "title")
        static let description = Property(namespace: Namespace.dc, prefix: "dc", name: "description")
        static let subject = Property(namespace: Namespace.dc, prefix: "dc", name: "subject")
        static let creator = Property(namespace: Namespace.dc, prefix: "dc", name: "creator")
        static let rights = Property(namespace: Namespace.dc, prefix: "dc", name: "rights")
        static let rating = Property(namespace: Namespace.xmp, prefix: "xmp", name: "Rating")
        static let createDate = Property(namespace: Namespace.xmp, prefix: "xmp", name: "CreateDate")
        static let dateCreated = Property(
            namespace: Namespace.photoshop,
            prefix: "photoshop",
            name: "DateCreated"
        )
        static let dateTimeOriginal = Property(
            namespace: Namespace.exif,
            prefix: "exif",
            name: "DateTimeOriginal"
        )
        static let dateTimeDigitized = Property(
            namespace: Namespace.exif, prefix: "exif", name: "DateTimeDigitized"
        )
        static let offsetTimeOriginal = Property(
            namespace: Namespace.exif, prefix: "exif", name: "OffsetTimeOriginal"
        )
        static let offsetTimeDigitized = Property(
            namespace: Namespace.exif, prefix: "exif", name: "OffsetTimeDigitized"
        )
        static let gpsLatitude = Property(
            namespace: Namespace.exif,
            prefix: "exif",
            name: "GPSLatitude"
        )
        static let gpsLongitude = Property(
            namespace: Namespace.exif,
            prefix: "exif",
            name: "GPSLongitude"
        )
        static let gpsAltitude = Property(
            namespace: Namespace.exif,
            prefix: "exif",
            name: "GPSAltitude"
        )
        static let gpsAltitudeRef = Property(
            namespace: Namespace.exif,
            prefix: "exif",
            name: "GPSAltitudeRef"
        )
        static let gpsVersionID = Property(
            namespace: Namespace.exif,
            prefix: "exif",
            name: "GPSVersionID"
        )
    }

    enum Failure: Error, Equatable {
        /// The packet is not XML, or holds no `rdf:RDF`.
        case unreadable
    }

    let root: XMLElement
    let rdf: XMLElement

    /// Reads a packet as a JPEG's APP1 or a HEIF's `mime` item holds it, the `xpacket` wrapper and its
    /// padding included.
    init(_ data: Data) throws(Failure) {
        guard var text = String(data: data, encoding: .utf8) else { throw .unreadable }
        if let begin = text.range(of: "<?xpacket begin="), let close = text.range(
            of: "?>", range: begin.upperBound..<text.endIndex
        ) {
            text = String(text[close.upperBound...])
        }
        if let end = text.range(of: "<?xpacket end=", options: .backwards) {
            text = String(text[..<end.lowerBound])
        }
        text = text.trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0\u{FEFF}"))
        )
        guard let document = try? XMLDocument(xmlString: text, options: Self.options),
              let root = document.rootElement()
        else { throw .unreadable }
        let rdf = root.localName == "RDF" && root.uri == Namespace.rdf
            ? root : root.elements(forLocalName: "RDF", uri: Namespace.rdf).first
        guard let rdf else { throw .unreadable }
        self.root = root
        self.rdf = rdf
    }

    /// A packet holding nothing, for a file that has none.
    static func empty() -> XMPPacket {
        let text = """
        <x:xmpmeta xmlns:x="\(Namespace.meta)"><rdf:RDF xmlns:rdf="\(Namespace.rdf)">\
        <rdf:Description rdf:about=""/></rdf:RDF></x:xmpmeta>
        """
        // A literal that always reads.
        // swiftlint:disable:next force_try
        return try! XMPPacket(Data(text.utf8))
    }

    private static let options: XMLNode.Options = [
        .nodePreserveWhitespace, .nodePreserveNamespaceOrder, .nodePreserveAttributeOrder,
        .nodePreserveEmptyElements, .nodePreserveCharacterReferences
    ]

    var descriptions: [XMLElement] {
        rdf.elements(forLocalName: "Description", uri: Namespace.rdf)
    }

    // MARK: - Reading

    func contains(_ property: Property) -> Bool {
        descriptions.contains { description in
            description.attribute(forLocalName: property.name, uri: property.namespace) != nil
                || !description.elements(forLocalName: property.name, uri: property.namespace).isEmpty
        }
    }

    /// Whether any property of the namespace has a name starting `prefix`: `exif:GPS…`.
    func contains(namespace: String, namePrefix prefix: String) -> Bool {
        descriptions.contains { !matching(in: $0, namespace: namespace, namePrefix: prefix).isEmpty }
    }

    /// A simple property's text, or a language alternative's default.
    func text(_ property: Property) -> String? {
        for description in descriptions {
            if let attribute = description.attribute(
                forLocalName: property.name,
                uri: property.namespace
            ) {
                return attribute.stringValue
            }
            guard let element = description.elements(
                forLocalName: property.name,
                uri: property.namespace
            )
            .first else { continue }
            let items = Self.items(of: element)
            guard !items.isEmpty else { return element.stringValue }
            let fallback = items.first?.stringValue
            return items.first { $0.attribute(forName: "xml:lang")?.stringValue == "x-default" }?
                .stringValue ?? fallback
        }
        return nil
    }

    /// An array property's items.
    func list(_ property: Property) -> [String] {
        for description in descriptions {
            if let element = description.elements(
                forLocalName: property.name,
                uri: property.namespace
            )
            .first {
                return Self.items(of: element).compactMap(\.stringValue)
            }
            if let attribute = description.attribute(
                   forLocalName: property.name,
                   uri: property.namespace
               ),
               let value = attribute.stringValue {
                return [value]
            }
        }
        return []
    }

    // MARK: - Details

    static func items(of element: XMLElement) -> [XMLElement] {
        for container in ["Alt", "Bag", "Seq"] {
            if let array = element.elements(forLocalName: container, uri: Namespace.rdf).first {
                return array.elements(forLocalName: "li", uri: Namespace.rdf)
            }
        }
        return []
    }

    func matching(in description: XMLElement, namespace: String, namePrefix prefix: String) -> [
        XMLNode
    ] {
        let attributes = (description.attributes ?? []).filter {
            $0.uri == namespace && ($0.localName ?? "").hasPrefix(prefix)
        }
        let elements = (description.children ?? []).compactMap { $0 as? XMLElement }.filter {
            $0.uri == namespace && ($0.localName ?? "").hasPrefix(prefix)
        }
        return attributes + elements
    }
}
