import Foundation

func checkTV() throws {
    var profile = TVProfile()
    let first = Entry(show: .tide, ep: Show.tide.first)
    let second = first.next!
    check(profile.mode == "Forced Only" && !profile.options.skipIntro && profile.autoplay, "TV playback defaults")
    profile.record(first, at: 150, total: 300)
    check(
        profile.position(first.id) == 150 && profile.watching.first?.tileDetail == "S1 E1 · The Return",
        "resume an episode on TV")
    profile.record(first, at: 300, total: 300)
    check(
        profile.watching.isEmpty && profile.preferred(.tide).id == second.id,
        "completed episode selects the next one")
    profile.record(second, at: 88, total: 300)
    check(profile.watching.count == 1 && profile.preferred(.tide).id == second.id, "one TV tile per show")
    let packed = try profile.packed()
    let restored = try TVProfile.unpack(packed)
    check(
        restored.position(second.id) == 88 && restored.addons == profile.addons, "TV profile compression round trip"
    )
    profile.record(second, at: .nan, total: 1)
    check(profile.position(second.id) == 88, "invalid progress ignored")
    var big = Show.tide
    big.id = "tt1234567"
    big.episodes = Array(repeating: first.ep, count: 1000)
    check(TVProfile.bookmark(big).episodes.isEmpty, "bookmarks omit large episode catalogues")
    check((try? TVServer.endpoint("http://example.org:80")) == nil, "remote TorrServer requires HTTPS")
    check((try? TVServer.endpoint("http://user:pw@media.local")) == nil, "no credentials in server addresses")
    let server = try TVServer.endpoint("http://192.168.2.15:8090")
    check(server.port == 8090, "support private LAN servers")
    let stream = Stream(
        url: "magnet:?xt=urn:btih:0123456789012345678901234567890123456789&tr=https://example.org",
        provider: "Test", index: 1)
    let direct = Stream(url: "https://example.org/video.mp4", provider: "Direct", note: "720p")
    var high = stream
    high.note = "2160p"
    check(restored.route == .ask, "profiles without a server ask before using peers")
    check(try profile.bestSource([high, direct]) == direct, "automatic playback prefers direct while asking")
    check(try profile.bestSource([stream]) == stream, "a torrent can reach the consent screen without a server")
    profile.server = server.absoluteString
    check(profile.route == .remote, "existing server survives migration")
    profile.torrentMode = .local
    check(try profile.bestSource([high, direct]) == high, "local torrent ranks by requested quality")
    check(try TVProfile.unpack(profile.packed()).route == .local, "remember explicit on-device playback")
    profile.torrentMode = .off
    check((try? profile.bestSource([high])) == nil, "disabled torrents cannot play automatically")
    check(try profile.bestSource([high, direct]) == direct, "direct playback works when torrents are disabled")
    let pasted = try TVServer.magnetEntry(stream.url + "&dn=Our%20Video")
    check(
        pasted.show.name == "Our Video" && pasted.show.link.hasPrefix("magnet:?"),
        "input preserves the original magnet and title")
    check(!pasted.id.contains("example.org"), "magnet identifiers exclude private tracker links")
    check((try? TVServer.magnetEntry("magnet:?xt=urn:btih:abc")) == nil, "reject short hashes")
    check((try? TVServer.magnetEntry("https://example.org/not-a-magnet")) == nil, "require magnet scheme")
    check(
        (try? TVServer.magnetEntry("magnet:?xt=urn:btih:" + String(repeating: "B", count: 32))) != nil,
        "accept base32 hashes")
    let list = try TVServer.playlist(stream, server: server.absoluteString)
    check(
        URLComponents(url: list, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == stream.url,
        "encode magnet once")
    let data = Data("#EXTM3U\nhttp://other.local:8090/stream/a.mp4?index=1\n/stream/b.mkv?index=2\n".utf8)
    let match = try TVServer.select(data, base: server, index: stream.index)
    check(
        match.absoluteString == "http://192.168.2.15:8090/stream/b.mkv?index=2",
        "select the requested episode on the original server")
    check(
        (try? TVServer.select(data, base: server, index: 5)) == nil,
        "do not play a different episode on a file index mismatch")
    check(
        (try? TVServer.select(Data("https://example.org/settings".utf8), base: server, index: nil)) == nil,
        "ignore non-stream playlist URLs")
}
