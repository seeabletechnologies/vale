import Foundation
import ValeTorrent

// Keep the session and all cache I/O off the main actor, including shutdown.
actor TVTorrent {
    private let directory = URL.cachesDirectory.appending(path: "ValeTorrents/" + UUID().uuidString)
    private var handle: OpaquePointer?
    private var closed = false
    private var failure: Problem?
    private var lastSpaceCheck = Date.distantPast

    func close() {
        guard !closed else { return }
        closed = true
        if let handle { vt_close(handle) }
        handle = nil
        try? FileManager.default.removeItem(at: directory)
    }
    func check() throws {
        try Task.checkCancellation()
        if closed { throw CancellationError() }
        if let failure { throw failure }
    }
    func open(_ source: Stream, progress: @MainActor @Sendable (String) -> Void) async throws -> (Relay, URL) {
        try check()
        guard source.torrent, let index = Int32(exactly: source.index ?? -1), index >= -1 else {
            throw Problem("The torrent file index is invalid.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        handle = vt_open(source.url, directory.path, index)
        guard let handle else { throw Problem("This magnet link needs a valid BitTorrent v1 info hash.") }
        let deadline = ContinuousClock.now.advanced(by: .seconds(85))
        while true {
            try check()
            let count = vt_prepare(handle)
            if count == -2 { throw Problem("The selected video isn’t in this torrent. Try another source.") }
            guard count >= 0, count < 10_000_000_000_000 else {
                throw Problem("Unable to prepare the torrent. Check available storage or choose another source.")
            }
            if count > 0 {
                let ext = String(cString: vt_extension(handle))
                let mime =
                    [
                        "mkv": "video/x-matroska", "webm": "video/webm", "mov": "video/quicktime",
                        "avi": "video/x-msvideo", "ts": "video/mp2t", "m2ts": "video/mp2t",
                        "mpg": "video/mpeg", "mpeg": "video/mpeg", "wmv": "video/x-ms-wmv",
                    ][ext] ?? "video/mp4"
                let relay = try Relay(
                    url: directory.appending(path: "video." + ext),
                    source: Stream(url: "", provider: "Apple TV"), size: Int(count), mime: mime, cap: 3
                ) { [weak self] offset, length in
                    guard let self else { throw CancellationError() }
                    return try await self.read(offset, length)
                }
                let url = try await Relay.listen(relay)
                return (relay, url)
            }
            guard ContinuousClock.now < deadline else {
                throw Problem("No peer supplied the torrent details. Choose a source with more seeders.")
            }
            let peers = vt_peers(handle)
            await progress(peers == 0 ? "Finding torrent peers…" : "Getting video details from peers…")
            try await Task.sleep(for: .milliseconds(350))
        }
    }

    func progress() throws -> String {
        try check()
        let peers = vt_peers(handle)
        return peers == 0 ? "Waiting for peers…" : "Buffering from \(peers) \(peers == 1 ? "peer" : "peers")…"
    }

    private func read(_ offset: Int, _ count: Int) async throws -> Data {
        var data = Data(count: count)
        var written = 0
        var deadline = ContinuousClock.now.advanced(by: .seconds(65))
        while written < count {
            try check()
            if Date().timeIntervalSince(lastSpaceCheck) > 8 {
                lastSpaceCheck = Date()
                if let space = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
                    .volumeAvailableCapacity,
                    space < 200 * 1024 * 1024
                {
                    let error = Problem("Storage is low. Free up space or use a remote source.")
                    failure = error
                    throw error
                }
            }
            let n = data.withUnsafeMutableBytes { bytes in
                vt_read(
                    handle, Int64(offset + written), bytes.baseAddress?.advanced(by: written),
                    Int32(count - written))
            }
            if n > 0 {
                written += Int(n)
                deadline = .now.advanced(by: .seconds(65))
            } else if n == 0 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(75))
            } else {
                try check()
                let error = Problem(
                    n == 0 ? "Peers stopped sending video. Try another source." : "Unable to read this torrent.")
                failure = error
                throw error
            }
        }
        return data
    }
}
