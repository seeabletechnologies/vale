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
        return body.obj("result")
    }

    func create() async throws -> StremioCode {
        let reply = try await result(URLRequest(url: URL(string: Self.linkBase + "create?type=Create")!))
        let code = reply.str("code"), page = reply.str("link")
        guard !code.isEmpty, URL(string: page)?.scheme == "https" else {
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
            return try await result(request).rows("addons")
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
                : installed.contains { $0.name.caseInsensitiveCompare(addon.name) == .orderedSame } ? .sameName : .new
            return StremioCandidate(addon: addon, status: status)
        }
    }
}

/// Runs one import: get a code, wait for approval, read the add-ons and let the viewer choose.
@MainActor final class StremioImport: ObservableObject {
    enum Stage: Equatable {
        case starting, waiting(StremioCode), loading, choosing, done(Int), failed(String)
    }
    @Published private(set) var stage = Stage.starting
    @Published private(set) var found: [StremioCandidate] = []
    @Published private(set) var picked: Set<String> = []
    private var job: Task<Void, Never>?
    private let client: StremioClient
    private let interval: Duration
    private let lifetime: Duration

    /// `lifetime` is how long a code is shown before Vale quietly asks for a fresh one.
    init(client: StremioClient = StremioClient(), interval: Duration = .seconds(3), lifetime: Duration = .seconds(600)) {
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
        let client = client, interval = interval, lifetime = lifetime
        job = Task { [weak self] in
            do {
                var key: String?
                var codes = 0, misses = 0
                while key == nil {
                    codes += 1
                    if codes > 3 { throw Problem("The code expired. Try again.") }
                    let code = try await client.create()
                    self?.stage = .waiting(code)
                    let shown = ContinuousClock.now
                    while key == nil && ContinuousClock.now - shown < lifetime {
                        try await Task.sleep(for: interval)
                        do {
                            key = try await client.read(code.code)
                            misses = 0
                        } catch let error as URLError where error.code != .cancelled {
                            misses += 1
                            if misses > 5 { throw Problem("Vale can’t reach Stremio. Check your connection and try again.") }
                        }
                    }
                }
                guard let key, let self else { return }
                self.stage = .loading
                // The key is only used for this one read and isn't kept anywhere.
                let list = StremioClient.candidates(try await client.addons(key: key), installed: installed)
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
        return CIContext().createCGImage(output, from: output.extent)
    }
}
