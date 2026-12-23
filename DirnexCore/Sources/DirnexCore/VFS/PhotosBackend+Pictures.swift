import Foundation

/// Which asset a row's picture is of (PLAN.md §M47 Slice 7). The picture itself is PhotoKit's, and the
/// app asks for it; all the core knows about a row is where it stands, and only the backend can turn
/// that back into an asset.
public extension PhotosBackend {
    /// The identifier of the asset whose original `path` names: a Live Photo's for its photo and for its
    /// movie alike.
    ///
    /// Read from the listing the row came from and not from the library as it is now, since pictures are
    /// asked for a row at a time, over a folder that has just been listed. Asked as every other verb asks,
    /// each change to the library in between would cost the folder's names again for every picture, at
    /// ~1.1 ms an asset, and iCloud bringing in new photos is a change every few seconds. The pane lists
    /// again by itself when the library changes, and that is what brings a new listing here.
    ///
    /// A folder nobody has listed is read, so this can block for as long as a listing does.
    func assetIdentifier(at path: VFSPath) throws -> String {
        try requireOwnBackend(path)
        return try asLastListed.original(at: path).assetIdentifier
    }
}

extension PhotosBackend {
    /// The same library, over the same cache, that takes what was read last for what is there.
    var asLastListed: PhotosBackend {
        var copy = self
        copy.trustsLastListing = true
        return copy
    }

    /// What a cached answer has to have been read under to be used, and what a new one is stored under:
    /// the library's own token, or for ``asLastListed`` the one the cache was filled under.
    ///
    /// An answer read now and stored under the older token is no trap for anybody else: they ask with the
    /// library's token, which no longer matches it, and read again.
    func readingToken() -> Data? {
        if trustsLastListing, let last = cache.lastToken { return last }
        return transport.changeToken()
    }
}
