import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

// Imports the add-ons from a Stremio account. Stremio's own TV apps sign in through
// link.stremio.com: the app shows a short code, the viewer approves it on their phone, and the
// app receives a sign-in key. Vale uses that key once to read the add-on list, then drops it.
// These are the endpoints Stremio's apps use (see stremio-core), not a published API.

/// A link.stremio.com sign-in code and the page that approves it.
struct StremioCode: Equatable {
    var code: String
    var page: String
}

/// An add-on found in the Stremio account, compared with what Vale already has.
struct StremioCandidate: Identifiable, Equatable {
    enum Status: Equatable { case new, installed, sameName }
    var addon: Addon
    var status: Status
    var id: String { addon.id }
    /// Only the host is shown: add-on links can hold private keys.
    var host: String { URL(string: addon.manifest)?.host ?? "" }
    var kinds: String {
        let names = ["stream": "Streams", "subtitles": "Subtitles", "catalog": "Catalogues", "meta": "Details"]
        var seen = Set<String>()
        return addon.resources.compactMap { names[$0] }.filter { seen.insert($0).inserted }.joined(separator: ", ")
    }
    var note: String {
        switch status {
        case .new: ""
        case .installed: "Already in Vale"
        case .sameName: "You already have an add-on with this name"
        }
    }
}

struct StremioError: LocalizedError, Equatable {
    var code: Int
    var message: String
    var errorDescription: String? { message.isEmpty ? "Stremio returned an error." : message }
}

protocol StremioTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct StremioHTTP: StremioTransport {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

struct StremioClient {
    var transport: StremioTransport = StremioHTTP()
    static let linkBase = "https://link.stremio.com/api/v2/"
    static let apiBase = "https://api.strem.io/api/"
    /// Stremio answers "Invalid or expired token" until the code is approved.
    static let pending = 101
    /// Resources Vale can use. Add-ons with none of these (add-on lists, for example) are left out.
    static let supported: Set<String> = ["catalog", "meta", "stream", "subtitles"]

    private func result(_ request: URLRequest) async throws -> JSON {
        let (data, http) = try await transport.send(request)
        guard (200...299).contains(http.statusCode), data.count < 8_000_000,
            let body = (try? JSONSerialization.jsonObject(with: data)) as? JSON
        else { throw Problem("Stremio didn’t respond properly. Try again in a moment.") }
        if let error = body["error"] as? JSON {
            throw StremioError(code: Int(error.str("code")) ?? 0, message: error.str("message"))
        }
        guard let result = body["result"] as? JSON else {
            throw Problem("Stremio sent an unexpected reply. Try again.")
        }
        return result
    }

    func create() async throws -> StremioCode {
        let reply = try await result(URLRequest(url: URL(string: Self.linkBase + "create?type=Create")!))
        let code = reply.str("code")
        let page = reply.str("link")
        guard !code.isEmpty, let url = URL(string: page), url.scheme == "https", url.host == "link.stremio.com"
        else {
            throw Problem("Stremio didn’t send a sign-in code. Try again.")
        }
        return StremioCode(code: code, page: page)
    }

    /// The sign-in key once the code is approved, or nil while it waits.
    func read(_ code: String) async throws -> String? {
        var parts = URLComponents(string: Self.linkBase + "read")!
        parts.queryItems = [URLQueryItem(name: "type", value: "Read"), URLQueryItem(name: "code", value: code)]
        do {
            let key = try await result(URLRequest(url: parts.url!)).str("authKey")
            return key.isEmpty ? nil : key
        } catch let error as StremioError where error.code == Self.pending {
            return nil
        }
    }

    /// The account's installed add-ons, as Stremio stores them: transport URL, manifest and flags.
    func addons(key: String) async throws -> [JSON] {
        var request = URLRequest(url: URL(string: Self.apiBase + "addonCollectionGet")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "AddonCollectionGet", "authKey": key, "update": true,
        ])
        do {
            guard let addons = try await result(request)["addons"] as? [JSON] else {
                throw Problem("Stremio returned an invalid add-on list. Try again.")
            }
            return addons
        } catch is StremioError {
            throw Problem("Stremio couldn’t load your add-ons. Try signing in again.")
        }
    }

    /// The add-ons Vale can use, in Stremio's order. Stremio's built-in local add-on and anything
    /// that isn't an HTTPS manifest are left out.
    static func candidates(_ descriptors: [JSON], installed: [Addon]) -> [StremioCandidate] {
        var seen = Set<String>()
        return descriptors.compactMap { item in
            let link = item.str("transportUrl").clean.replacingOccurrences(of: "stremio://", with: "https://")
            guard let url = link.web, url.scheme == "https", url.lastPathComponent == "manifest.json",
                let addon = try? Addon.decode(item.obj("manifest"), url: link),
                !supported.isDisjoint(with: addon.resources), seen.insert(addon.id).inserted
            else { return nil }
            let status: StremioCandidate.Status =
                installed.contains { $0.id == addon.id }
                ? .installed
                : installed.contains { $0.name.caseInsensitiveCompare(addon.name) == .orderedSame }
                    ? .sameName : .new
            return StremioCandidate(addon: addon, status: status)
        }
    }
}

/// Runs one import: get a code, wait for approval, read the add-ons and let the viewer choose.
@MainActor final class StremioImport: ObservableObject {
    enum Stage: Equatable {
        case starting
        case waiting(StremioCode)
        case loading, choosing
        case done(Int)
        case failed(String)
    }
    @Published private(set) var stage = Stage.starting
    @Published private(set) var found: [StremioCandidate] = []
    @Published private(set) var picked: Set<String> = []
    private var job: Task<Void, Never>?
    private let client: StremioClient
    private let interval: Duration
    private let lifetime: Duration

    /// `lifetime` is how long a code is shown before Vale quietly asks for a fresh one.
    init(
        client: StremioClient = StremioClient(), interval: Duration = .seconds(3),
        lifetime: Duration = .seconds(600)
    ) {
        self.client = client
        self.interval = interval
        self.lifetime = lifetime
    }

    /// The add-ons that will be added, in Stremio's order.
    var chosen: [Addon] { found.filter { $0.status != .installed && picked.contains($0.id) }.map(\.addon) }
    var importable: Bool { found.contains { $0.status != .installed } }

    func start(installed: [Addon]) {
        job?.cancel()
        found = []
        picked = []
        stage = .starting
        let client = client
        let interval = interval
        let lifetime = lifetime
        job = Task { [weak self] in
            do {
                var key: String?
                var codes = 0
                var misses = 0
                while key == nil {
                    codes += 1
                    if codes > 3 { throw Problem("The code expired. Try again.") }
                    let code = try await client.create()
                    try Task.checkCancellation()
                    self?.stage = .waiting(code)
                    let shown = ContinuousClock.now
                    while key == nil && ContinuousClock.now - shown < lifetime {
                        try await Task.sleep(for: interval)
                        do {
                            key = try await client.read(code.code)
                            misses = 0
                        } catch let error as URLError where error.code != .cancelled {
                            misses += 1
                            if misses > 5 {
                                throw Problem("Vale can’t reach Stremio. Check your connection and try again.")
                            }
                        }
                    }
                }
                try Task.checkCancellation()
                guard let key, let self else { return }
                self.stage = .loading
                // The key is only used for this one read and isn't kept anywhere.
                let list = StremioClient.candidates(try await client.addons(key: key), installed: installed)
                try Task.checkCancellation()
                self.found = list
                self.picked = Set(list.filter { $0.status == .new }.map(\.id))
                self.stage = .choosing
            } catch {
                if !Task.isCancelled && !(error is CancellationError) {
                    self?.stage = .failed(error.localizedDescription)
                }
            }
        }
    }

    func toggle(_ id: String) {
        guard found.contains(where: { $0.id == id && $0.status != .installed }) else { return }
        if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
    }

    /// Hands back the chosen add-ons and shows how many were added.
    func finish() -> [Addon] {
        let list = chosen
        stage = .done(list.count)
        return list
    }

    func stop() {
        job?.cancel()
        job = nil
    }
}

enum QRImage {
    static func make(_ text: String, scale: CGFloat = 12) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else {
            return nil
        }
        // On headless systems Core Image can return a nil context despite the nonoptional API.
        let context: CIContext? = CIContext()
        if let rendered = context?.createCGImage(output, from: output.extent) { return rendered }
        return offlineImage(text)
    }

    /// Fixed version 4-L, byte mode, mask 0. Covers the short device links without sending a
    /// sign-in URL to an external renderer. Larger links still have the manual code on screen.
    static func offlineImage(_ text: String) -> CGImage? {
        let bytes = Array(text.utf8)
        guard (1...78).contains(bytes.count) else { return nil }
        var data = [0x40 | bytes.count >> 4, (bytes.count & 15) << 4]
        for byte in bytes {
            data[data.count - 1] |= Int(byte >> 4)
            data.append(Int(byte & 15) << 4)
        }
        while data.count < 80 { data.append((data.count - bytes.count).isMultiple(of: 2) ? 0xec : 0x11) }

        // The symbol has one 80-byte block and 20 Reed-Solomon check bytes.
        func multiply(_ a: Int, _ b: Int) -> Int {
            var x = a
            var y = b
            var result = 0
            while y != 0 {
                if y & 1 == 1 { result ^= x }
                x = (x << 1) ^ (x & 128 == 0 ? 0 : 0x11d)
                y >>= 1
            }
            return result
        }
        var generator = [1]
        var root = 1
        for _ in 0..<20 {
            generator.append(0)
            for i in (1..<generator.count).reversed() { generator[i] ^= multiply(generator[i - 1], root) }
            root = multiply(root, 2)
        }
        var parity = [Int](repeating: 0, count: 20)
        for byte in data {
            let factor = parity.removeFirst() ^ byte
            parity.append(0)
            for i in parity.indices { parity[i] ^= multiply(generator[i + 1], factor) }
        }
        data += parity + [0]

        let size = 33
        var grid = [Bool?](repeating: nil, count: size * size)
        func put(_ x: Int, _ y: Int, _ black: Bool) {
            if (0..<size).contains(x) && (0..<size).contains(y) { grid[y * size + x] = black }
        }
        for i in 0..<size {
            put(6, i, i % 2 == 0)
            put(i, 6, i % 2 == 0)
        }
        for (x, y) in [(3, 3), (29, 3), (3, 29), (26, 26)] {
            let alignment = x == 26
            let radius = alignment ? 2 : 4
            for dx in -radius...radius {
                for dy in -radius...radius {
                    let r = max(abs(dx), abs(dy))
                    put(x + dx, y + dy, alignment ? r != 1 : r != 2 && r != 4)
                }
            }
        }
        for bit in 0..<15 {
            let black = (0x77c4 >> bit) & 1 == 1
            if bit < 8 { put(8, bit < 6 ? bit : bit + 1, black) } else { put(bit == 8 ? 7 : 14 - bit, 8, black) }
            if bit < 8 { put(32 - bit, 8, black) } else { put(8, 18 + bit, black) }
        }
        put(8, 25, true)
        var bit = 0
        var up = true
        var right = 32
        while right > 0 {
            if right == 6 { right -= 1 }
            for row in 0..<size {
                let y = up ? 32 - row : row
                for x in [right, right - 1] where grid[y * size + x] == nil {
                    let black = (data[bit / 8] >> (7 - bit % 8)) & 1 == 1
                    put(x, y, black != ((x + y) % 2 == 0))
                    bit += 1
                }
            }
            right -= 2
            up.toggle()
        }
        let width = size + 8
        var pixels = [UInt8](repeating: 255, count: width * width)
        for i in grid.indices where grid[i] == true { pixels[(i / size + 4) * width + i % size + 4] = 0 }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent)
    }
}
