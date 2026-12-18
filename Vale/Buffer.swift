import Foundation
import Network

// Only bind loopback. Each playback has an unguessable URL and a separate, disposable cache.
final class Relay: @unchecked Sendable {
    let store: Blocks
    let listener: NWListener
    let path: String
    let queue = DispatchQueue(label: "vale.relay")
    let count: Int
    let mime: String
    init(
        url: URL, direct: URL? = nil, source: Stream, size: Int, mime: String, cap: Int,
        reader: Blocks.Reader? = nil
    ) throws {
        self.mime = mime
        count = size
        path =
            "/" + UUID().uuidString + "."
            + url.pathExtension.lowercased().filter { $0.isLetter || $0.isNumber }.or("mp4")
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16.random(in: 49152...65534))!)
        listener = try NWListener(using: params)
        store = try Blocks(
            url: url, direct: direct, headers: source.headers, size: size, limit: cap, reader: reader)
    }
    static func start(_ u: URL, source: Stream, cap: Int) async -> (Relay?, URL) {
        guard !u.isFileURL, !["m3u8", "mpd", "m3u"].contains(u.pathExtension.lowercased()) else { return (nil, u) }
        var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        req.allHTTPHeaderFields = source.headers
        req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        do {
            let (bytes, r) = try await URLSession.shared.bytes(for: req)
            defer { bytes.task.cancel() }
            guard let h = r as? HTTPURLResponse, h.statusCode == 206,
                let n = h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }
                ), n > 0, n < 10_000_000_000_000
            else { return (nil, u) }
            let mime = h.mimeType ?? "video/mp4"
            guard !mime.lowercased().contains("mpegurl") else { return (nil, u) }
            let proxy = try Relay(url: u, direct: h.url, source: source, size: n, mime: mime, cap: cap)
            return (proxy, try await listen(proxy))
        } catch {}
        return (nil, u)
    }
    static func listen(_ proxy: Relay) async throws -> URL {
        do {
            proxy.listener.newConnectionHandler = { [weak proxy] connection in
                guard let proxy else {
                    connection.cancel()
                    return
                }
                connection.start(queue: proxy.queue)
                Task { await proxy.serve(connection) }
            }
            proxy.listener.start(queue: proxy.queue)
            for _ in 0..<100 {
                if case .ready = proxy.listener.state, let port = proxy.listener.port, port.rawValue > 0,
                    let local = URL(string: "http://127.0.0.1:\(port.rawValue)" + proxy.path)
                {
                    return local
                }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw URLError(.cannotConnectToHost)
        } catch {
            proxy.stop()
            throw error
        }
    }
    func stop() {
        listener.cancel()
        Task { await store.finish() }
    }
    private func send(_ data: Data, _ c: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                })
        }
    }
    func serve(_ c: NWConnection) async {
        defer { c.cancel() }
        do {
            var request = ""
            while !request.contains("\r\n\r\n") && request.utf8.count < 16384 {
                let part: Data = try await withCheckedThrowingContinuation { cont in
                    c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { d, _, _, _ in
                        if let d, !d.isEmpty {
                            cont.resume(returning: d)
                        } else {
                            cont.resume(throwing: URLError(.cancelled))
                        }
                    }
                }
                request += String(decoding: part, as: UTF8.self)
            }
            let rows = request.components(separatedBy: "\r\n")
            guard request.hasPrefix("GET \(path) ") || request.hasPrefix("HEAD \(path) ") else { return }
            let range = rows.first { $0.lowercased().hasPrefix("range:") }
            var start = 0
            var end = count - 1
            if let r = range?.split(separator: "=").last {
                let bounds = r.split(separator: "-", omittingEmptySubsequences: false)
                guard bounds.count == 2 else { return }
                if bounds[0].isEmpty {
                    start = max(0, count - min(count, max(0, Int(bounds[1]) ?? 0)))
                } else {
                    start = Int(bounds[0]) ?? 0
                    end = min(end, Int(bounds[1]) ?? end)
                }
            }
            guard start >= 0, start <= end, start < count else {
                try await send(
                    Data(
                        "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(count)\r\nConnection: close\r\n\r\n"
                            .utf8), c)
                return
            }
            let status = range == nil ? "200 OK" : "206 Partial Content"
            let content = range == nil ? "" : "Content-Range: bytes \(start)-\(end)/\(count)\r\n"
            let header =
                "HTTP/1.1 \(status)\r\nAccept-Ranges: bytes\r\n\(content)Content-Type: \(mime)\r\nContent-Length: \(end-start+1)\r\nConnection: close\r\n\r\n"
            try await send(Data(header.utf8), c)
            if request.hasPrefix("HEAD") { return }
            while start <= end {
                let data = try await store.read(start)
                let bytes = data.dropFirst(start % Blocks.unit).prefix(end - start + 1)
                guard !bytes.isEmpty else { return }
                try await send(Data(bytes), c)
                start += bytes.count
            }
        } catch {}
    }
}
actor Blocks {
    typealias Reader = @Sendable (_ offset: Int, _ count: Int) async throws -> Data
    private let reader: Reader?
    static let unit = 2 * 1024 * 1024
    let url: URL, headers: [String: String], size: Int, limit: Int, dir: URL
    // Where the link finally leads. Asking a redirecting add-on for every block soon gets "too many requests".
    private var direct: URL?
    var cached = Set<Int>()
    var pending = [Int: Task<Data, Error>]()
    var pivot = 0, goal = 0
    private var worker: Task<Void, Never>?
    private var generation = 0
    private var width = 1
    private var hot = [Int: Data]()
    private var hotOrder = [Int]()
    private var downloaded = 0
    private var measurement = Date()
    private var rate = 0.0
    func statistics() -> (Int64, Double) {
        let duration = Date().timeIntervalSince(measurement)
        if duration >= 1 {
            rate = Double(downloaded) / duration
            downloaded = 0
            measurement = Date()
        }
        let remainder = size % Self.unit
        let excess = remainder > 0 && cached.contains(size / Self.unit) ? Self.unit - remainder : 0
        return (Int64(cached.count * Self.unit - excess), rate)
    }
    var closed = false
    init(
        url: URL, direct: URL? = nil, headers: [String: String], size: Int, limit: Int, reader: Reader? = nil
    ) throws {
        self.reader = reader
        self.url = url
        self.direct = Self.reusable(direct, from: url, headers: headers)
        self.headers = headers
        self.size = size
        self.limit = max(8, limit * 1024 * 1024 * 1024 / Self.unit)
        dir = URL.cachesDirectory.appending(path: "Playback/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    // Keep following the redirect if that would hand a private header to another server.
    static func reusable(_ direct: URL?, from url: URL, headers: [String: String]) -> URL? {
        guard let direct, direct != url, direct.scheme == url.scheme, let host = direct.host, !host.isEmpty
        else { return nil }
        let secret = headers.keys.contains { ["authorization", "cookie"].contains($0.lowercased()) }
        return secret && host != url.host ? nil : direct
    }
    func finish() {
        closed = true
        hot.removeAll()
        hotOrder.removeAll()
        worker?.cancel()
        pending.values.forEach { $0.cancel() }
        try? FileManager.default.removeItem(at: dir)
    }
    func block(_ i: Int) -> URL { dir.appending(path: String(i)) }
    // Keep a bounded 12 MiB window of recent decoder reads. Background scans
    // and full-file exports must not evict the blocks used for short rewinds.
    private func remember(_ data: Data, _ index: Int) {
        hotOrder.removeAll { $0 == index }
        hotOrder.append(index)
        hot[index] = data
        if hotOrder.count > 6 { hot[hotOrder.removeFirst()] = nil }
    }

    func read(_ byte: Int, background: Bool = false) async throws -> Data {
        guard !closed else { throw CancellationError() }
        guard byte >= 0 && byte < size else { throw URLError(.badServerResponse) }
        let index = byte / Self.unit
        if let bytes = hot[index] { return bytes }
        let first = index * Self.unit
        let last = min(size, first + Self.unit) - 1
        if reader == nil, cached.contains(index), let data = try? Data(contentsOf: block(index)),
            data.count == last - first + 1
        {
            if !background { remember(data, index) }
            return data
        }
        if let job = pending[index] {
            let bytes = try await job.value
            guard !closed else { throw CancellationError() }
            if !background { remember(bytes, index) }
            return bytes
        }
        var base = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        base.allHTTPHeaderFields = headers
        base.setValue("bytes=\(first)-\(last)", forHTTPHeaderField: "Range")
        base.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let request = base
        let job = Task<Data, Error> { [reader] in
            if let reader {
                let data = try await reader(first, last - first + 1)
                guard data.count == last - first + 1 else { throw URLError(.badServerResponse) }
                return data
            }
            var retries = 0
            while true {
                var req = request
                if let direct = self.direct { req.url = direct }
                do {
                    let (data, r) = try await URLSession.shared.data(for: req)
                    guard let h = r as? HTTPURLResponse, h.statusCode == 206, data.count == last - first + 1,
                        h.value(forHTTPHeaderField: "Content-Range") == "bytes \(first)-\(last)/\(size)"
                    else { throw URLError(.badServerResponse) }
                    if self.direct == nil {
                        self.direct = Self.reusable(h.url, from: self.url, headers: self.headers)
                    }
                    return data
                } catch {
                    // The final address can expire, so start again from the original link.
                    if self.direct == req.url { self.direct = nil }
                    retries += 1
                    if retries > 3 { throw error }
                    try await Task.sleep(for: .seconds(retries))
                }
            }
        }
        pending[index] = job
        defer { pending[index] = nil }
        let bytes = try await job.value
        downloaded += bytes.count
        guard !closed else { throw CancellationError() }
        if cached.count >= limit, let victim = cached.min().flatMap({ $0 < pivot ? $0 : cached.max() }) {
            try? FileManager.default.removeItem(at: block(victim))
            cached.remove(victim)
            hot[victim] = nil
            hotOrder.removeAll { $0 == victim }
        }
        do {
            // An injected reader already owns the verified piece cache.
            if reader == nil { try bytes.write(to: block(index), options: .atomic) }
            cached.insert(index)
        } catch { cached.remove(index) }
        if !background { remember(bytes, index) }
        return bytes
    }
    // Stop issuing requests for an obsolete playhead without cancelling a
    // shared request which the player (or an offline export) may still need.
    func reposition(time: Double, duration: Double) {
        guard !closed, duration.isFinite, duration > 0, time.isFinite else { return }
        generation &+= 1
        worker?.cancel()
        worker = nil
        pivot = Int(min(1, max(0, time / duration)) * Double(size)) / Self.unit
        goal = pivot
        width = 1
    }

    // Variable-bitrate sources make the time derived from cached bytes an estimate.
    func prefetch(time: Double, duration: Double, seconds: Double, seeking: Bool = false) -> Double {
        guard duration.isFinite, duration > 0, time.isFinite, seconds.isFinite, !closed else { return 0 }
        let offset = Int(min(1, max(0, time / duration)) * Double(size))
        pivot = offset / Self.unit
        var next = pivot
        while cached.contains(next) { next += 1 }
        let ahead = Double(max(0, min(size, next * Self.unit) - offset)) / Double(size) * duration
        // While seeking, let the decoder ask for the real keyframe first.
        guard !seeking else { return ahead }
        let reserve = PlaybackTuning.rewindReserve(
            blocksPerSecond: Double(size) / Double(Self.unit) / duration, limit: limit)
        let target = max(0, min(1, (time + seconds) / duration)) * Double(size)
        goal = min(pivot + limit - min(pivot, reserve), Int(ceil(target / Double(Self.unit))))
        width = PlaybackTuning.prefetchWidth(ahead: ahead, localReader: reader != nil)
        if worker == nil && next < goal {
            let token = generation
            worker = Task(priority: .utility) { await fill(from: next, generation: token) }
        }
        return ahead
    }

    private func fill(from first: Int, generation token: Int) async {
        defer { if token == generation { worker = nil } }
        var i = first
        await withTaskGroup(of: Bool.self) { group in
            var active = 0
            while i < goal && token == generation && !closed && !Task.isCancelled {
                if active >= width {
                    guard await group.next() == true else { return }
                    active -= 1
                    continue
                }
                i = max(i, pivot)
                guard i < goal else { break }
                let index = i
                i += 1
                if !cached.contains(index) {
                    group.addTask { await self.load(index, generation: token) }
                    active += 1
                }
            }
        }
    }

    private func load(_ index: Int, generation token: Int) async -> Bool {
        guard !Task.isCancelled, generation == token, index >= pivot && index < goal else { return false }
        do { _ = try await read(index * Self.unit, background: true) } catch { return false }
        return cached.contains(index)
    }
    func export(_ destination: URL, progress: @escaping (Double) -> Void) async throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw Problem("Cannot create download.")
        }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        for pos in stride(from: 0, to: size, by: Self.unit) {
            try Task.checkCancellation()
            let data = try await read(pos, background: true)
            try file.write(contentsOf: data)
            progress(Double(pos + data.count) / Double(size))
        }
    }
}
