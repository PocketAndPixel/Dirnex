import Foundation

/// Reads a Matroska file's clusters one ahead of a player, on a queue of its own (PLAN.md §M42 ▸
/// Playback over a share).
///
/// A player's feed asks for a cluster when one of its tracks runs out, and its renderers wait while
/// the cluster is read: one queue feeds both, as the renderers ask. Over an SMB share on Wi-Fi a
/// cluster cost 60 to 145 ms, the picture's feed asked for nearly every one, since it runs further
/// ahead, and the sound, which buffers about a second, ran dry behind it. Read ahead, the next cluster
/// is in memory by the time it is asked for, and the feed waits only when the network is slower than
/// the file.
///
/// One cluster ahead is enough: a cluster lasts a second or more, and reading one took 30 ms over that
/// share. A cluster asked for that is not the one ahead, after a seek, is read there and then, and the
/// one ahead is let go.
///
/// `@unchecked Sendable`: `ahead` and `generation` are touched under `condition` alone.
public final class MatroskaClusterReadAhead: @unchecked Sendable {
    public let file: MatroskaFile
    private let condition = NSCondition()
    /// The cluster being read ahead: where it starts, and what came of reading it once that is done.
    private var ahead: (offset: UInt64, result: Result<MatroskaLoadedCluster?, any Error>?)?
    /// Counts the clusters sent to be read ahead, so the result of one let go is dropped.
    private var generation = 0

    public init(file: MatroskaFile) {
        self.file = file
    }

    /// The cluster at or after `offset`, as `MatroskaFile.loadCluster(from:)` reads it: the one read
    /// ahead, waiting for it while it is still being read, or else read now. Either way the cluster
    /// after it is then sent to be read ahead.
    public func cluster(from offset: UInt64) throws -> MatroskaLoadedCluster? {
        let result = take(offset) ?? Result { try file.loadCluster(from: offset) }
        if case let .success(loaded?) = result, let next = loaded.cluster.nextOffset {
            readAhead(from: next)
        }
        return try result.get()
    }

    /// Whether a cluster is being read ahead, or has been and is waiting. Internal, for the tests.
    var isReadingAhead: Bool {
        condition.withLock { ahead != nil }
    }

    /// The result of the cluster read ahead when it is the one at `offset`, waited for while it is
    /// being read; `nil` when none is, or another one is, which is then let go.
    private func take(_ offset: UInt64) -> Result<MatroskaLoadedCluster?, any Error>? {
        condition.lock()
        defer { condition.unlock() }
        guard let current = ahead, current.offset == offset else {
            ahead = nil
            generation += 1
            return nil
        }
        while let waiting = ahead, waiting.result == nil {
            condition.wait()
        }
        let result = ahead?.result
        ahead = nil
        return result
    }

    private func readAhead(from offset: UInt64) {
        let sent = condition.withLock {
            generation += 1
            ahead = (offset, nil)
            return generation
        }
        let file = file
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try file.loadCluster(from: offset) }
            self?.land(result, sent: sent)
        }
    }

    private func land(_ result: Result<MatroskaLoadedCluster?, any Error>, sent: Int) {
        condition.withLock {
            guard generation == sent, ahead != nil else { return }
            ahead?.result = result
            condition.broadcast()
        }
    }
}
