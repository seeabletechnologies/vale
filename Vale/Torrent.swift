import Foundation
import TorrServerKit

actor Torrent {
    static let shared = Torrent()
    let port = Int.random(in: 49152...61000)
    func stop() { if TorrserverkitIsRunning() { _ = TorrserverkitStopServer() } }
    private func settings(_ request: JSON) async throws -> Data {
        let endpoint = URL(string: "http://127.0.0.1:\(port)/settings")!
        var req = URLRequest(url: endpoint, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: request)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Problem("The torrent engine could not apply your speed limits.")
        }
        return data
    }
    private func applyLimits() async throws {
        let prefs = UserDefaults.standard
        guard prefs.object(forKey: "peerDown") != nil || prefs.object(forKey: "peerUp") != nil else { return }
        var data: Data
        do { data = try await settings(["action": "get"]) } catch {
            try await Task.sleep(for: .milliseconds(800))
            data = try await settings(["action": "get"])
        }
        guard var current = try JSONSerialization.jsonObject(with: data) as? JSON else {
            throw Problem("Could not load torrent settings.")
        }
        let limits = [
            "DownloadRateLimit": prefs.integer(forKey: "peerDown"),
            "UploadRateLimit": prefs.integer(forKey: "peerUp"),
        ]
        var change = false
        for (name, rate) in limits {
            let field = current.keys.first { $0.lowercased() == name.lowercased() } ?? name
            if current[field] as? Int != rate {
                current[field] = rate
                change = true
            }
        }
        if change { _ = try await settings(["action": "set", "sets": current]) }
    }
    func resolve(_ s: Stream) async throws -> URL {
        if !s.torrent {
            guard let u = s.url.web ?? (s.url.hasPrefix("file:") ? URL(string: s.url) : nil) else {
                throw Problem("Unsupported source.")
            }
            return u
        }
        guard
            URLComponents(string: s.url)?.queryItems?.contains(where: {
                $0.name == "xt" && $0.value?.lowercased().hasPrefix("urn:btih:") == true
            }) == true
        else { throw Problem("This magnet has no BitTorrent hash.") }
        if !TorrserverkitIsRunning() {
            let folder = URL.cachesDirectory.appending(path: "TorrServer", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let msg = TorrserverkitStartServer(port, folder.path)
            if !msg.isEmpty { throw Problem(msg) }
        }
        try await applyLimits()
        var parts = URLComponents(string: "http://127.0.0.1:\(port)/stream")!
        parts.queryItems = [URLQueryItem(name: "link", value: s.url), URLQueryItem(name: "m3u", value: nil)]
        var request = URLRequest(url: parts.url!, timeoutInterval: 65)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        do { (data, _) = try await URLSession.shared.data(for: request) } catch let error as URLError
            where error.code == .cannotConnectToHost
        {
            try await Task.sleep(for: .seconds(1))
            (data, _) = try await URLSession.shared.data(for: request)
        }
        let urls = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines).compactMap {
            $0.clean.web
        }.filter { $0.host == "127.0.0.1" && $0.port == port && $0.path.hasPrefix("/stream") }
        if let i = s.index, i >= 0, i < Int.max,
            let url = urls.first(where: {
                URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: {
                    $0.name == "index" && $0.value == String(i + 1)
                }) == true
            })
        {
            return url
        }
        if s.index != nil && urls.count > 1 {
            throw Problem("This stream points to an unavailable file in a torrent. Select another source.")
        }
        guard
            let url = urls.first(where: {
                ["mkv", "mp4", "m4v", "avi", "mov", "webm"].contains($0.pathExtension.lowercased())
            }) ?? urls.first
        else { throw Problem("No playable files yet. Check peers or choose another source.") }
        return url
    }
}
