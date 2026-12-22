import Testing

@testable import DirnexCore

/// What each Sort By command does to a list's order (PLAN.md §M47 ▸ Slice 2).
@Suite("Sort commands")
struct SortCommandTests {
    @Test("every key a list can be sorted by has one command, and every command is in the catalog")
    func everyKeyHasACommand() throws {
        let keys = SortCommand.allCases.compactMap(\.key)
        #expect(keys.count == FileSort.Key.allCases.count)
        #expect(Set(keys) == Set(FileSort.Key.allCases))
        #expect(CommandCatalog.sorting.map(\.id) == SortCommand.allCases.map(\.rawValue))
        for command in SortCommand.allCases {
            let entry = try #require(CommandCatalog.command(for: command.rawValue))
            #expect(entry.category == .view)
            #expect(entry.shortcut == nil)
        }
    }

    @Test("a key sorts ascending, and the key a list is in already turns it around")
    func pickingAKey() {
        let byName = FileSort(key: .name, ascending: false)
        let bySize = SortCommand.size.applied(to: byName)
        #expect(bySize == FileSort(key: .size, ascending: true))
        let turned = SortCommand.size.applied(to: bySize)
        #expect(turned == FileSort(key: .size, ascending: false))
        #expect(SortCommand.size.applied(to: turned) == bySize)
    }

    @Test("a direction keeps the key, and changes nothing the second time")
    func pickingADirection() {
        let byDate = FileSort(key: .modified, ascending: true)
        let newestFirst = SortCommand.descending.applied(to: byDate)
        #expect(newestFirst == FileSort(key: .modified, ascending: false))
        #expect(SortCommand.descending.applied(to: newestFirst) == newestFirst)
        #expect(SortCommand.ascending.applied(to: newestFirst) == byDate)
    }

    @Test("no command changes where the folders go", arguments: SortCommand.allCases)
    func foldersStay(command: SortCommand) {
        #expect(command.applied(to: FileSort(directoriesFirst: false)).directoriesFirst == false)
        #expect(command.applied(to: FileSort(directoriesFirst: true)).directoriesFirst)
    }

    @Test("a list's key and its direction are current, and nothing else is")
    func whatIsCurrent() {
        for key in FileSort.Key.allCases {
            for ascending in [true, false] {
                let current = SortCommand.allCases.filter {
                    $0.isCurrent(in: FileSort(key: key, ascending: ascending))
                }
                #expect(current.compactMap(\.key) == [key])
                #expect(current.last == (ascending ? .ascending : .descending))
                #expect(current.count == 2)
            }
        }
    }
}
