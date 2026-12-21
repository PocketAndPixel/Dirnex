import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// The color of a sidebar row's icon: the accent on a row the user added, and on a built-in one gray,
/// or the label's color while the row is selected.
///
/// Built from rows handed in rather than from the stores, because this target runs inside the app and
/// the stores are the developer's own sidebar.
@Suite("Sidebar icon tint")
@MainActor
struct SidebarIconTintTests {
    private let pin = SidebarPlace.favorite(FavoriteEntry(path: .local("/opt/projects")))
    private let home = SidebarPlace.favorite(FavoriteEntry(path: .local(NSHomeDirectory())))
    private let search = SidebarPlace.savedSearch(
        SavedSearch(name: "PDFs", query: FileQuery(nameContains: "pdf"))
    )
    private let vault = SidebarPlace.vault(
        VaultLocation(imagePath: "/opt/Docs.sparsebundle", volumeName: "Docs")
    )
    private let server = SidebarPlace.server(ServerConnection(
        name: "NAS",
        endpoint: .sftp(
            location: SFTPLocation(host: "nas.example", username: "user"),
            authentication: .password
        )
    ))
    private let iCloud = SidebarPlace.iCloudDrive(.local("/Users/u/Library/Mobile Documents/x"))

    /// The cell the table would be handed for `row`, through the delegate method it asks.
    private func cell(for row: SidebarViewController.Row) throws -> SidebarCellView {
        let sidebar = SidebarViewController()
        sidebar.loadView()
        sidebar.rows = [row]
        return try #require(
            sidebar.tableView(sidebar.tableView, viewFor: nil, row: 0) as? SidebarCellView
        )
    }

    @Test("a row the user added draws its icon in the accent")
    func userRows() throws {
        for place in [pin, search, vault, server] {
            let tint = try cell(for: .place(place)).imageView?.contentTintColor
            #expect(tint == AppPreferences.shared.palette.resolvedAccent, "\(place)")
        }
    }

    /// The accent is the one set in Settings, not only the system's. Set on the cell rather than in the
    /// preferences, which are the developer's own.
    @Test("an accent of the user's own colors the rows they added and no other")
    func customAccent() throws {
        let added = try cell(for: .place(pin))
        added.accent = .systemYellow
        #expect(added.imageView?.contentTintColor == .systemYellow)

        let builtIn = try cell(for: .place(.recents))
        builtIn.accent = .systemYellow
        #expect(builtIn.imageView?.contentTintColor == .systemGray)
    }

    @Test("a built-in row draws its icon in gray")
    func builtInRows() throws {
        for place in [SidebarPlace.recents, home, iCloud, .photos, .trash] {
            let tint = try cell(for: .place(place)).imageView?.contentTintColor
            #expect(tint == .systemGray, "\(place)")
        }
    }

    @Test("a tag's dot is left in the tag's own color")
    func tagDot() throws {
        let cell = try cell(for: .place(.tag(FinderTag(name: "Red", color: .red))))
        #expect(cell.imageView?.contentTintColor == nil)
        #expect(try !#require(cell.imageView?.image).isTemplate)
    }

    /// The selection a pane's focus has left behind. A built-in row's icon joins its label there, and
    /// has to go back to gray when the selection moves on.
    @Test("a built-in row's icon takes the label's color only while the row is selected")
    func selectedBuiltInRow() throws {
        let cell = try cell(for: .place(.recents))
        let row = SidebarRowView()
        row.isSelected = true
        row.addSubview(cell)
        #expect(cell.imageView?.contentTintColor == .textColor)

        row.isSelected = false
        #expect(cell.imageView?.contentTintColor == .systemGray)
    }

    @Test("a row the user added keeps the accent while it is selected")
    func selectedUserRow() throws {
        let cell = try cell(for: .place(pin))
        let row = SidebarRowView()
        row.isSelected = true
        row.addSubview(cell)
        #expect(cell.imageView?.contentTintColor == AppPreferences.shared.palette.resolvedAccent)
    }

    /// The user's own cursor color is painted into the glyph, so there is no tint to add to it.
    @Test("with a cursor color set, the selected row's icon takes it and goes back to gray after")
    func cursorColor() throws {
        let cell = try cell(for: .place(.recents))
        let row = SidebarRowView()
        row.cursorColor = .systemYellow
        row.isSelected = true
        row.addSubview(cell)
        #expect(cell.glyphForeground == .systemYellow)
        #expect(cell.imageView?.contentTintColor == nil)

        row.isSelected = false
        #expect(cell.imageView?.contentTintColor == .systemGray)
    }

    /// The table hands a scrolled-off cell to the next row, whose answer may be the other one.
    @Test("a recycled cell takes the new row's color")
    func recycledCell() {
        let cell = SidebarCellView()
        func show(_ image: NSImage, isUserAdded: Bool) -> NSColor? {
            cell.configure(name: "Row", image: image, canEject: false, tooltip: nil)
            cell.isUserAdded = isUserAdded
            return cell.imageView?.contentTintColor
        }
        let glyph = SidebarViewController.templateSymbol("folder", pointSize: 15)
        let dot = TagDotStyle.menuImage(for: .red, diameter: 12)
        #expect(show(glyph, isUserAdded: true) == .controlAccentColor)
        #expect(show(glyph, isUserAdded: false) == .systemGray)
        #expect(show(dot, isUserAdded: false) == nil)
        #expect(show(glyph, isUserAdded: false) == .systemGray)
    }
}
