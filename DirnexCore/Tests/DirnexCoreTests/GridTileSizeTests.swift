import Foundation
import Testing

@testable import DirnexCore

/// The sizes a grid's tiles come in, and the way from one to the next (PLAN.md §M47 Slice 6).
@Suite("Grid tile size")
struct GridTileSizeTests {
    @Test("the steps go from smallest to largest, and back again through the same sizes")
    func steps() {
        let sizes = GridTileSize.allCases
        #expect(sizes.first?.next(.smaller) == nil)
        #expect(sizes.last?.next(.larger) == nil)
        for (size, larger) in zip(sizes, sizes.dropFirst()) {
            #expect(size.next(.larger) == larger)
            #expect(larger.next(.smaller) == size)
            #expect(size.side < larger.side)
        }
    }

    @Test("a grid starts in the middle, with steps to take both ways")
    func standard() {
        #expect(GridTileSize.standard.side == 128)
        #expect(GridTileSize.standard.next(.larger) != nil)
        #expect(GridTileSize.standard.next(.smaller) != nil)
    }

    /// Smaller, and half a folder's files would turn from pages into icons at one step.
    @Test("every size is one at which a text file is asked for a picture")
    func everySizeShowsPages() {
        for size in GridTileSize.allCases {
            #expect(RowIcon.isPreviewed(.plainText, byteSize: 100, pictureSide: size.side))
        }
    }

    @Test("a saved size comes back, and none or an unknown one is the standard")
    func saved() {
        for size in GridTileSize.allCases {
            #expect(GridTileSize(saved: size.rawValue) == size)
        }
        #expect(GridTileSize(saved: nil) == .standard)
        #expect(GridTileSize(saved: "enormous") == .standard)
    }

    /// What is on disk outlives the names here.
    @Test("the saved names do not change")
    func savedNames() {
        #expect(
            GridTileSize.allCases.map(\.rawValue)
                == ["extraSmall", "small", "medium", "large", "extraLarge"]
        )
    }
}
