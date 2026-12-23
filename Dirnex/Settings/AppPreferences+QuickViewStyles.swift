import Foundation

/// The remembered Quick View style for each family of dual-style file — split out of `AppPreferences`
/// when JSON became the third family and the file reached SwiftLint's length ceiling (2026-09-15). The
/// preferences themselves stay there, since an extension cannot hold a stored property.
extension AppPreferences {
    /// Posted (on the main actor) when any of the remembered Quick View styles changes, so every open
    /// Quick View re-delivers its current file in the new style. `object` is the `AppPreferences` that
    /// changed. Here rather than beside the preferences for the file-length reason above.
    static let quickViewRenderStyleDidChange = Notification.Name(
        "Dirnex.quickViewRenderStyleDidChange"
    )

    /// Save a style that has just been set and tell the open previews, unless it is what it was.
    func quickViewStyleChanged(
        _ style: QuickViewRenderStyle, _ old: QuickViewRenderStyle, key: String
    ) {
        guard style != old else { return }
        defaults.set(style.rawValue, forKey: key)
        NotificationCenter.default.post(name: Self.quickViewRenderStyleDidChange, object: self)
    }

    /// The remembered style for a family of dual-style file.
    func quickViewRenderStyle(for kind: QuickViewDualStyleKind) -> QuickViewRenderStyle {
        switch kind {
        case .page: quickViewRenderStyle
        case .table: quickViewTableStyle
        case .json: quickViewJSONStyle
        case .xml: quickViewXMLStyle
        case .richText: quickViewRichTextStyle
        case .details: quickViewDetailsStyle
        }
    }

    func setQuickViewRenderStyle(_ style: QuickViewRenderStyle, for kind: QuickViewDualStyleKind) {
        switch kind {
        case .page: quickViewRenderStyle = style
        case .table: quickViewTableStyle = style
        case .json: quickViewJSONStyle = style
        case .xml: quickViewXMLStyle = style
        case .richText: quickViewRichTextStyle = style
        case .details: quickViewDetailsStyle = style
        }
    }

    /// How Quick View draws a film, a song, a picture or a PDF: as itself, or as what its headers say
    /// (PLAN.md §M46 ▸ Slice 12). Read from the defaults each time rather than kept beside the other
    /// styles, which `AppPreferences`' length ceiling has no room for; nothing observes it but the
    /// notification every style change posts.
    var quickViewDetailsStyle: QuickViewRenderStyle {
        get {
            QuickViewRenderStyle(rawValue: defaults.string(forKey: Keys.quickViewDetailsStyle) ?? "")
                ?? QuickViewDualStyleKind.details(.film).defaultStyle
        }
        set {
            guard newValue != quickViewDetailsStyle else { return }
            defaults.set(newValue.rawValue, forKey: Keys.quickViewDetailsStyle)
            NotificationCenter.default.post(name: Self.quickViewRenderStyleDidChange, object: self)
        }
    }
}
