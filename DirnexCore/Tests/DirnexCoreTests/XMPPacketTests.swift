import Foundation
import Testing

@testable import DirnexCore

/// An XMP packet edited property by property, everything else in it kept (PLAN.md §M46 ▸ Slice 5).
@Suite("XMP packet")
struct XMPPacketTests {
    private static func packet(_ body: String) throws -> XMPPacket {
        try XMPPacket(Data(("<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>"
                + "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">"
                + body + "</rdf:RDF></x:xmpmeta>   \n<?xpacket end=\"w\"?>\0\0").utf8))
    }

    @Test("A namespace under a prefix of the packet's own is read, and written under that prefix")
    func ownPrefix() throws {
        let xmp = try Self.packet(
            #"<rdf:Description xmlns:d="http://purl.org/dc/elements/1.1/" d:format="image/jpeg"/>"#
        )
        xmp.setList(["one"], ordered: false, for: .subject)
        let text = try #require(String(data: xmp.serialized(), encoding: .utf8))
        #expect(text.contains("<d:subject>"))
        #expect(try XMPPacket(xmp.serialized()).list(.subject) == ["one"])
    }

    @Test(
        "A prefix the packet binds to something else is not taken: the property gets a numbered one"
    )
    func prefixClash() throws {
        let xmp = try Self.packet(
            #"<rdf:Description xmlns:dc="http://example.com/other/" dc:thing="kept"/>"#
        )
        xmp.setText("5", for: .rating)
        xmp.setDefaultLanguageText("A title", for: .title)
        let read = try XMPPacket(xmp.serialized())
        #expect(read.text(.title) == "A title")
        #expect(
            read.text(
                XMPPacket.Property(
                    namespace: "http://example.com/other/",
                    prefix: "dc",
                    name: "thing"
                )
            ) == "kept"
        )
    }

    @Test("A property in a later description is taken out there and written in the first")
    func severalDescriptions() throws {
        let xmp = try Self.packet(
            #"<rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="Tool"/>"#
                + #"<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">"#
                + "<dc:title><rdf:Alt><rdf:li xml:lang=\"x-default\">Old</rdf:li></rdf:Alt></dc:title>"
                + "</rdf:Description>"
        )
        #expect(xmp.text(.title) == "Old")
        xmp.setDefaultLanguageText("New", for: .title)
        let text = try #require(String(data: xmp.serialized(), encoding: .utf8))
        #expect(!text.contains("Old"))
        #expect(try XMPPacket(Data(text.utf8)).text(.title) == "New")
    }

    @Test("A packet made for a file with none reads back, wrapper and padding included")
    func empty() throws {
        let xmp = XMPPacket.empty()
        xmp.setText("2", for: .rating)
        let data = xmp.serialized(padding: 500)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.hasPrefix("<?xpacket begin="))
        #expect(text.hasSuffix("<?xpacket end=\"w\"?>"))
        #expect(try XMPPacket(data).text(.rating) == "2")
        #expect(data.count > 500)
    }

    @Test(
        "A packet trimmed of its padding to fit a segment still reads, and one with too little is not"
    )
    func fitted() throws {
        let xmp = XMPPacket.empty()
        xmp.setText("A caption", for: .description)
        let data = xmp.serialized(padding: 2000)
        let fitted = try #require(JPEGMetadataWrite.fitted(data, room: data.count - 1500))
        #expect(fitted.count == data.count - 1500)
        #expect(try XMPPacket(fitted).text(.description) == "A caption")
        #expect(JPEGMetadataWrite.fitted(data, room: data.count - 2500) == nil)
    }

    @Test("What is not XMP does not read")
    func unreadable() {
        #expect(throws: XMPPacket.Failure.unreadable) { try XMPPacket(
            Data("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"/>".utf8)
        ) }
        #expect(throws: XMPPacket.Failure.unreadable) { try XMPPacket(Data([0xFF, 0xFE, 0x00])) }
    }
}
