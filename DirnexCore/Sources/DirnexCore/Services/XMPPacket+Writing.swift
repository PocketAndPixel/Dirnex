import Foundation

/// The writing half of ``XMPPacket`` (PLAN.md §M46 ▸ Slice 5): a property set, replaced or removed in
/// every form the packet holds it, and the packet written out again.
extension XMPPacket {
    /// Writes a simple property, or removes it for `nil`.
    func setText(_ value: String?, for property: Property) {
        remove(property)
        guard let value else { return }
        let element = makeElement(property)
        element.stringValue = value
        add(element)
    }

    /// Writes a language alternative's default, keeping its other languages; `nil` removes it whole.
    func setDefaultLanguageText(_ value: String?, for property: Property) {
        let others = (descriptions.lazy.compactMap {
            $0.elements(forLocalName: property.name, uri: property.namespace).first
        }.first).map(Self.items(of:))?.filter {
            let language = $0.attribute(forName: "xml:lang")?.stringValue
            return language != nil && language != "x-default"
        } ?? []
        remove(property)
        guard let value else { return }
        let item = XMLElement(name: rdfName("li"), uri: Namespace.rdf)
        if let language = Self.node(
            XMLNode.attribute(withName: "xml:lang", stringValue: "x-default")
        ) {
            item.addAttribute(language)
        }
        item.stringValue = value
        let alternatives = XMLElement(name: rdfName("Alt"), uri: Namespace.rdf)
        alternatives.addChild(item)
        for other in others {
            other.detach()
            alternatives.addChild(other)
        }
        let element = makeElement(property)
        element.addChild(alternatives)
        add(element)
    }

    /// Writes an unordered (`rdf:Bag`) or ordered (`rdf:Seq`) array; an empty one removes it.
    func setList(_ values: [String], ordered: Bool, for property: Property) {
        remove(property)
        guard !values.isEmpty else { return }
        let array = XMLElement(name: rdfName(ordered ? "Seq" : "Bag"), uri: Namespace.rdf)
        for value in values {
            let item = XMLElement(name: rdfName("li"), uri: Namespace.rdf)
            item.stringValue = value
            array.addChild(item)
        }
        let element = makeElement(property)
        element.addChild(array)
        add(element)
    }

    /// Removes a property in every form and every description.
    func remove(_ property: Property) {
        for description in descriptions {
            if let attribute = description.attribute(
                   forLocalName: property.name,
                   uri: property.namespace
               ),
               let name = attribute.name {
                description.removeAttribute(forName: name)
            }
            for element in description.elements(forLocalName: property.name, uri: property.namespace) {
                element.detach()
            }
        }
    }

    /// Removes every property of the namespace whose name starts `prefix`: `exif:GPS…`.
    func removeAll(namespace: String, namePrefix prefix: String) {
        for description in descriptions {
            for node in matching(in: description, namespace: namespace, namePrefix: prefix) {
                if node.kind == .attribute, let name = node.name {
                    description.removeAttribute(forName: name)
                } else {
                    node.detach()
                }
            }
        }
    }

    /// The packet with its `xpacket` wrapper and `padding` bytes of room, in UTF-8.
    func serialized(padding: Int = 2048) -> Data {
        let body = root.xmlString(
            options: [.nodePreserveNamespaceOrder, .nodePreserveAttributeOrder]
        )
        var room = ""
        var left = max(0, padding)
        while left > 0 {
            let line = min(left, 100)
            room += String(repeating: " ", count: line - 1) + "\n"
            left -= line
        }
        let text = "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n" + body + "\n"
            + room + "<?xpacket end=\"w\"?>"
        return Data(text.utf8)
    }

    // MARK: - Details

    /// The `rdf:` name under whatever prefix the packet binds to RDF's namespace.
    private func rdfName(_ local: String) -> String {
        let prefix = rdf.resolvePrefix(forNamespaceURI: Namespace.rdf) ?? "rdf"
        return prefix.isEmpty ? local : "\(prefix):\(local)"
    }

    private func makeElement(_ property: Property) -> XMLElement {
        let prefix = prefixDeclared(for: property)
        return XMLElement(
            name: prefix.isEmpty ? property.name : "\(prefix):\(property.name)",
            uri: property.namespace
        )
    }

    private func add(_ element: XMLElement) {
        targetDescription().addChild(element)
    }

    /// The first description, where new properties go, made where the packet has none.
    private func targetDescription() -> XMLElement {
        if let first = descriptions.first { return first }
        let description = XMLElement(name: rdfName("Description"), uri: Namespace.rdf)
        if let about = Self.node(XMLNode.attribute(
            withName: rdfName("about"), uri: Namespace.rdf, stringValue: ""
        )) {
            description.addAttribute(about)
        }
        rdf.addChild(description)
        return description
    }

    /// `XMLNode`'s factories answer `Any`.
    private static func node(_ value: Any) -> XMLNode? {
        value as? XMLNode
    }

    /// The prefix the first description sees bound to the property's namespace, declaring the usual one
    /// there, or a numbered one where the usual one means something else, when none is.
    private func prefixDeclared(for property: Property) -> String {
        let description = targetDescription()
        if let bound = description.resolvePrefix(forNamespaceURI: property.namespace) { return bound }
        var prefix = property.prefix
        var number = 1
        while let taken = description.resolveNamespace(forName: "\(prefix):x"),
              taken.stringValue != property.namespace {
            prefix = "\(property.prefix)\(number)"
            number += 1
        }
        if let namespace = Self.node(
            XMLNode.namespace(withName: prefix, stringValue: property.namespace)
        ) {
            description.addNamespace(namespace)
        }
        return prefix
    }
}
