import Foundation

// A stand-in for link.stremio.com and api.strem.io.
final class FakeStremio: StremioTransport {
    var log = [URLRequest]()
    var approveOnRead = 2
    var reads = 0
    var creates = 0
    var readError: (Int, String)?
    var collection: [JSON] = []
    var malformed = false
    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        log.append(r)
        let url = r.url!
        func reply(_ body: Any, status: Int = 200) -> (Data, HTTPURLResponse) {
            (
                try! JSONSerialization.data(withJSONObject: body),
                HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
            )
        }
        switch (r.httpMethod ?? "GET") + " " + url.host! + url.path {
        case "GET link.stremio.com/api/v2/create":
            creates += 1
            let code = "AB\(creates)C"
            return reply([
                "result": [
                    "success": true, "code": code, "link": "https://link.stremio.com/" + code,
                    "qrcode": "https://link.stremio.com/qr?data=x",
                ]
            ])
        case "GET link.stremio.com/api/v2/read":
            reads += 1
            if let (code, message) = readError { return reply(["error": ["code": code, "message": message]]) }
            if reads >= approveOnRead { return reply(["result": ["authKey": "fake-auth-key"]]) }
            return reply(["error": ["code": 101, "message": "Invalid or expired token"]])
        case "POST api.strem.io/api/addonCollectionGet":
            if malformed { return reply(["result": ["unexpected": true]]) }
            return reply(["result": ["addons": collection, "lastModified": "2026-12-19T10:00:00.000Z"]])
        default:
            return reply(["error": ["code": 404, "message": "Not found"]], status: 404)
        }
    }
    func json(_ r: URLRequest) -> JSON {
        (try? JSONSerialization.jsonObject(with: r.httpBody ?? Data())) as? JSON ?? [:]
    }
    func query(_ r: URLRequest) -> [String: String] {
        let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}

private func descriptor(_ url: String, _ id: String, _ name: String, _ resources: [Any], catalogs: [JSON] = [])
    -> JSON
{
    [
        "transportUrl": url, "flags": ["official": false, "protected": false],
        "manifest": [
            "id": id, "name": name, "version": "1.0.0", "resources": resources, "types": ["movie", "series"],
            "catalogs": catalogs,
        ],
    ]
}

@MainActor private func settle(_ importer: StremioImport, until done: (StremioImport.Stage) -> Bool) async {
    for _ in 0..<300 where !done(importer.stage) { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor func checkStremioImport() async throws {
    let server = FakeStremio()
    let client = StremioClient(transport: server)

    // Sign in through link.stremio.com.
    let code = try await client.create()
    check(code == StremioCode(code: "AB1C", page: "https://link.stremio.com/AB1C"), "Stremio link code and page")
    check(
        server.log.last?.url?.absoluteString == "https://link.stremio.com/api/v2/create?type=Create",
        "Stremio code request matches Stremio's apps")
    let waiting = try await client.read(code.code)
    check(waiting == nil, "Stremio pending code reads as waiting")
    check(server.query(server.log.last!) == ["type": "Read", "code": "AB1C"], "Stremio read sends the code")
    let key = try await client.read(code.code)
    check(key == "fake-auth-key", "Stremio approved code returns the sign-in key")
    server.readError = (1, "Session does not exist")
    do {
        _ = try await client.read(code.code)
        check(false, "Stremio read error should throw")
    } catch let error as StremioError {
        check(
            error.code == 1 && error.localizedDescription == "Session does not exist",
            "Stremio read errors other than pending fail")
    }
    server.readError = nil

    server.malformed = true
    do {
        _ = try await client.addons(key: "test")
        check(false, "incorrect Stremio response failed to throw")
    } catch { check(true, "a malformed Stremio response is not an empty list") }
    server.malformed = false

    // Read the add-on collection once.
    server.collection = [
        descriptor(
            "https://v3-cinemeta.strem.io/manifest.json", "com.linvo.cinemeta", "Cinemeta", ["catalog", "meta"]),
        descriptor(
            "https://torrentio.strem.fun/realdebrid=FAKEKEY/manifest.json", "com.stremio.torrentio.addon",
            "Torrentio", [["name": "stream", "types": ["movie", "series"]]]),
        descriptor(
            "http://127.0.0.1:11470/local-addon/manifest.json", "org.stremio.local", "Local Files",
            ["meta", "stream"]),
        descriptor(
            "https://addons.example.com/collection/manifest.json", "community.list", "Add-on List",
            ["addon_catalog"]),
        descriptor(
            "https://torrentio.strem.fun/realdebrid=FAKEKEY/manifest.json", "com.stremio.torrentio.addon",
            "Torrentio", ["stream"]),
        descriptor(
            "stremio://anime.example.com/manifest.json", "anime.cat", "Anime Kitsu", ["catalog", "meta"],
            catalogs: [
                [
                    "type": "anime", "id": "trending", "name": "Trending Anime",
                    "extra": [["name": "search"]],
                ]
            ]),
        descriptor("https://subs.example.com/config/manifest.json", "subs", "Subtitles Plus", ["subtitles"]),
        ["transportUrl": "https://broken.example.com/manifest.json", "flags": [:]],
        descriptor("https://other.example.com/configure", "odd", "Odd Link", ["stream"]),
    ]
    let list = try await client.addons(key: "fake-auth-key")
    let body = server.json(server.log.last!)
    check(
        body["type"] as? String == "AddonCollectionGet" && body["authKey"] as? String == "fake-auth-key"
            && body["update"] as? Bool == true, "Stremio add-on request sends the key once")
    check(list.count == 9, "Stremio add-on collection parsed")

    let mine = Addon(
        manifest: "https://subs.example.com/other/manifest.json", name: "subtitles plus", resources: ["subtitles"])
    let found = StremioClient.candidates(list, installed: Addon.defaults + [mine])
    check(
        found.map(\.addon.name) == ["Cinemeta", "Torrentio", "Anime Kitsu", "Subtitles Plus"],
        "Stremio import keeps HTTPS manifests Vale can use, once each, in order")
    check(
        found.map(\.status) == [.installed, .new, .new, .sameName],
        "Stremio import marks installed and same-name add-ons")
    check(
        found[2].addon.manifest == "https://anime.example.com/manifest.json"
            && found[2].addon.catalogs == [
                Catalog(type: "anime", key: "trending", name: "Trending Anime", search: true)
            ],
        "Stremio import reads catalogues and converts stremio:// links")
    check(
        found[1].host == "torrentio.strem.fun" && found[1].kinds == "Streams",
        "Stremio import shows hosts, not private links")
    check(
        found[3].note == "You already have an add-on with this name" && found[0].note == "Already in Vale",
        "Stremio import explains why an add-on isn't selected")

    // The whole flow, as the screens run it.
    let fresh = FakeStremio()
    fresh.approveOnRead = 3
    fresh.collection = server.collection
    let importer = StremioImport(
        client: StremioClient(transport: fresh), interval: .milliseconds(20), lifetime: .seconds(5))
    importer.start(installed: Addon.defaults + [mine])
    await settle(importer) { if case .waiting = $0 { true } else { false } }
    check(
        importer.stage == .waiting(StremioCode(code: "AB1C", page: "https://link.stremio.com/AB1C")),
        "Stremio import shows a code")
    await settle(importer) { $0 == .choosing }
    check(importer.stage == .choosing && fresh.reads == 3, "Stremio import waits for approval, then loads add-ons")
    check(importer.picked == Set([found[1].id, found[2].id]), "Stremio import selects only new add-ons")
    check(importer.chosen.map(\.name) == ["Torrentio", "Anime Kitsu"], "Stremio import adds in Stremio's order")
    importer.toggle(found[0].id)
    importer.toggle(found[2].id)
    importer.toggle(found[3].id)
    check(
        importer.chosen.map(\.name) == ["Torrentio", "Subtitles Plus"],
        "Stremio import toggles, but not installed add-ons")
    let added = importer.finish()
    check(
        added.map(\.name) == ["Torrentio", "Subtitles Plus"] && importer.stage == .done(2),
        "Stremio import finishes")
    check(!fresh.log.contains { $0.url!.path.contains("logout") }, "Stremio import never changes the account")

    // A code nobody approves is replaced quietly, then the import gives up.
    let idle = FakeStremio()
    idle.approveOnRead = .max
    let waitingImport = StremioImport(
        client: StremioClient(transport: idle), interval: .milliseconds(5), lifetime: .milliseconds(40))
    waitingImport.start(installed: [])
    await settle(waitingImport) { if case .failed = $0 { true } else { false } }
    check(
        waitingImport.stage == .failed("The code expired. Try again.") && idle.creates == 3,
        "Stremio import renews an unused code twice, then stops")

    // Stopping cancels polling.
    let stopped = FakeStremio()
    stopped.approveOnRead = .max
    let quit = StremioImport(
        client: StremioClient(transport: stopped), interval: .milliseconds(5), lifetime: .seconds(5))
    quit.start(installed: [])
    await settle(quit) { if case .waiting = $0 { true } else { false } }
    quit.stop()
    try await Task.sleep(for: .milliseconds(40))
    let reads = stopped.reads
    try await Task.sleep(for: .milliseconds(40))
    check(stopped.reads == reads, "Stremio import stops polling when closed")

    // Known version 4-L reference symbols (byte mode, mask 0), excluding the quiet zone.
    for (url, digest) in [
        ("https://link.stremio.com/AB1C", "437a31a7414a5257751d0aa90cc6def86ac1c53f91ed261dfd6074fe9bab7588"),
        ("https://simkl.com/pin/WXYZ-1234", "96236e976756602de61ca2637d723a3417e15f1285310dd1ff010bc52cf62215"),
        ("https://auth.trakt.tv/activate", "fc16d20c58f7695369b8cd861a7470768387a797080f11385af04b8051111114"),
    ] {
        let image = QRImage.offlineImage(url)!
        let pixels = image.dataProvider!.data! as Data
        var pattern = ""
        for y in 4..<37 {
            for x in 4..<37 { pattern += pixels[y * image.width + x] == 0 ? "1" : "0" }
        }
        check(pattern.digest == digest, "offline QR matches independently encoded symbol")
    }
    check(QRImage.make("https://link.stremio.com/AB1C") != nil, "QR code for the Stremio sign-in page")
}
