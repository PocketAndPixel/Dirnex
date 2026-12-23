import Foundation

extension AppPreferences {
    /// The `UserDefaults` key for every preference above.
    ///
    /// Its own file since the remote-refresh floor took `AppPreferences` past SwiftLint's ceiling,
    /// and a good seam regardless: these are the app's **on-disk vocabulary**, which outlives any
    /// property that reads them — a key renamed here silently discards what a user already set, so
    /// it is worth being a list somebody can read in one screen. `internal` rather than `private`
    /// only because Swift's `private` does not cross files (docs/NOTES.md ▸ Lint ceilings).
    enum Keys {
        static let restoreSession = "Dirnex.pref.restoreSession"
        static let showHidden = "Dirnex.pref.showHidden"
        static let showTags = "Dirnex.pref.showTags"
        static let showSyncStatus = "Dirnex.pref.showSyncStatus"
        static let showIconPreviews = "Dirnex.pref.showIconPreviews"
        static let showFunctionBar = "Dirnex.pref.showFunctionBar"
        static let rowDensity = "Dirnex.pref.rowDensity"
        static let tileSize = "Dirnex.pref.tileSize"
        static let sizeVizDisplayMode = "Dirnex.pref.sizeVizDisplayMode"
        static let quickViewRenderStyle = "Dirnex.pref.quickViewRenderStyle"
        static let quickViewTableStyle = "Dirnex.pref.quickViewTableStyle"
        static let quickViewJSONStyle = "Dirnex.pref.quickViewJSONStyle"
        static let quickViewXMLStyle = "Dirnex.pref.quickViewXMLStyle"
        static let quickViewRichTextStyle = "Dirnex.pref.quickViewRichTextStyle"
        /// A film, a song, a picture or a PDF as itself or as its metadata (PLAN.md §M46 ▸ Slice 12).
        static let quickViewDetailsStyle = "Dirnex.pref.quickViewDetailsStyle"
        static let quickViewJavaScriptEnabled = "Dirnex.pref.quickViewJavaScriptEnabled"
        static let syntaxTheme = "Dirnex.pref.syntaxTheme"
        static let quickViewFetchLimit = "Dirnex.pref.quickViewFetchLimit"
        /// A movie or a sound in Quick View starts playing once it is up (PLAN.md §M42). Absent
        /// means on.
        static let quickViewAutoplayMedia = "Dirnex.pref.quickViewAutoplayMedia"
        static let remoteRefreshFloor = "Dirnex.pref.remoteRefreshFloor"
        static let slideshowInterval = "Dirnex.pref.slideshowInterval"
        static let accentColorHex = "Dirnex.pref.accentColorHex"
        static let cursorColorHex = "Dirnex.pref.cursorColorHex"
        static let markColorHex = "Dirnex.pref.markColorHex"
        static let confirmTrash = "Dirnex.pref.confirmTrash"
        /// F5 and F6 ask, then show their progress in a dialog (PLAN.md §M41). Absent means on.
        static let confirmTransfers = "Dirnex.pref.confirmTransfers"
        static let showVaultsInFinder = "Dirnex.pref.showVaultsInFinder"
        static let diffToolIdentifier = "Dirnex.pref.diffToolIdentifier"
        static let textEditorIdentifier = "Dirnex.pref.textEditorIdentifier"
        static let focusOpenedSearchDirectory = "Dirnex.pref.focusOpenedSearchDirectory"
        static let receiveBetaUpdates = "Dirnex.pref.receiveBetaUpdates"
        static let hasSeenFullDiskAccessOnboarding = "Dirnex.pref.hasSeenFullDiskAccessOnboarding"
        static let hasOfferedFullDiskAccessForICloud = "Dirnex.pref.hasOfferedFullDiskAccessForICloud"
        static let hasReadICloudAppLibraries = "Dirnex.pref.hasReadICloudAppLibraries"
        static let hasSeenFirstRunTour = "Dirnex.pref.hasSeenFirstRunTour"
        /// The license key's text (PLAN.md §M29). Read and written by `LicenseStore` alone.
        static let licenseKey = "Dirnex.pref.licenseKey"
        /// When the license reminder's quiet period began, and when the reminder last appeared
        /// (PLAN.md §M29). Plain dates, so `defaults write … -date` can fake them on a beta.
        static let licenseGraceStart = "Dirnex.pref.licenseGraceStart"
        static let licenseReminderLastShown = "Dirnex.pref.licenseReminderLastShown"
        /// The reply email of the last bug report sent (PLAN.md §M30), offered in the next one.
        static let bugReportEmail = "Dirnex.pref.bugReportEmail"
    }
}
