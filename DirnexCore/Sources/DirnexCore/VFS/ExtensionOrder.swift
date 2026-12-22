import Foundation

/// The order ``FileSort/Key/fileExtension`` gives: grouped by extension, and by name inside a group.
///
/// Three rules, from what a listing really holds (probed 2026-12-22):
///
/// - **Case does not matter.** `localizedStandardCompare` tells `JPG` from `jpg`, which put a camera's
///   `a.JPG` after the last `.jpg`.
/// - **A folder has no extension, whatever its name says.** Read as one, the dot in `2024.02.10` sorted
///   dated folders by the day of the month.
/// - **A package does**: it is a folder on the disk and a file to look at, and Applications ordered by
///   extension should keep its `.app`s together.
///
/// The groups are made first and each is sorted by name, rather than comparing extensions inside the
/// sort. Reading two extensions at every comparison made 100 000 files take twice as long as sorting
/// them by name.
enum ExtensionOrder {
    private struct Group: Hashable {
        let isFolder: Bool
        /// Lowercased, and empty for an item without one.
        let fileExtension: String
    }

    static func sorted(_ entries: [FileEntry], by sort: FileSort) -> [FileEntry] {
        var packages: [String: Bool] = [:]
        let groups = Dictionary(grouping: entries) { entry in
            let isFolder = entry.isDirectoryLike
            var fileExtension = entry.fileExtension.lowercased()
            if isFolder, !fileExtension.isEmpty {
                let isPackage = packages[fileExtension] ?? (
                    RowIcon.packageType(of: entry.name) != nil
                )
                packages[fileExtension] = isPackage
                if !isPackage { fileExtension = "" }
            }
            return Group(isFolder: sort.directoriesFirst && isFolder, fileExtension: fileExtension)
        }
        let byName = DirectoryModel.comparator(
            for: FileSort(key: .name, ascending: sort.ascending, directoriesFirst: false)
        )
        return groups.keys
            .sorted { precedes($0, $1, ascending: sort.ascending) }
            .flatMap { (groups[$0] ?? []).sorted(by: byName) }
    }

    private static func precedes(_ lhs: Group, _ rhs: Group, ascending: Bool) -> Bool {
        if lhs.isFolder != rhs.isFolder { return lhs.isFolder }
        let order = lhs.fileExtension.localizedStandardCompare(rhs.fileExtension)
        return order == (ascending ? .orderedAscending : .orderedDescending)
    }
}
