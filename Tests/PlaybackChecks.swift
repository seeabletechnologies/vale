import AVFoundation
import Foundation

private actor TestBlocks {
    var reads = [Int: Int]()
    func bytes(_ offset: Int, _ length: Int) async throws -> Data {
        let block = offset / Blocks.unit
        reads[block, default: 0] += 1
        try await Task.sleep(for: .milliseconds(15))
        return Data(repeating: UInt8(block), count: length)
    }
}

@MainActor func checkPlayback() async throws {
    check(PlaybackTuning.forwardBuffer(target: 3600, relayed: true) == 15, "avoid two hour-long buffers")
    check(
        PlaybackTuning.forwardBuffer(target: 900, relayed: false) == 900,
        "preserve native buffering without a relay")
    check(PlaybackTuning.prefetchWidth(ahead: 0, localReader: false) == 1, "startup prioritizes decoder reads")
    check(PlaybackTuning.prefetchWidth(ahead: 20, localReader: false) == 2, "increase concurrency after startup")
    check(PlaybackTuning.prefetchWidth(ahead: 40, localReader: false) == 3, "fill the long disk buffer once stable")
    check(PlaybackTuning.prefetchWidth(ahead: 60, localReader: true) == 1, "avoid competing TV peer reads")
    check(PlaybackTuning.rewindReserve(blocksPerSecond: 2, limit: 1000) == 40, "retain 20 seconds for rewinding")
    check(PlaybackTuning.rewindReserve(blocksPerSecond: 2, limit: 8) == 2, "bound rewind space on small caches")

    var clock = SeekCursor()
    check(clock.begin(30, duration: 0, now: 0) == nil, "ignore skips before the duration is known")
    check(clock.begin(30, duration: 90, now: 1) == 30, "first skip moves the timeline immediately")
    check(clock.observe(20.3, now: 1.2) == 30, "an old decoder tick cannot undo a skip")
    let next = clock.observe(20.5, now: 1.3) + 10
    check(clock.begin(next, duration: 90, now: 1.3) == 40, "rapid skips accumulate against the target")
    check(clock.observe(30, now: 1.7) == 40, "ignore an intermediate decoder position")
    check(clock.observe(40.25, now: 2) == 40.25 && clock.target == nil, "return to actual playback on arrival")
    check(clock.begin(-9, duration: 90, now: 3) == 0, "clamp backward skips")
    check(clock.begin(110, duration: 90, now: 4) == 90, "clamp forward skips")
    check(clock.observe(9, now: 7.1) == 9 && clock.target == nil, "recover if the decoder rejects a seek")
    let av = AVPlayer()
    var sent = [Int32]()
    let seeker = PlaybackSeeker()
    for destination in [10.0, 20, 30, 40] {
        _ = seeker.request(destination, duration: 100, jump: true, av: av, vlc: { sent.append($0) })
    }
    check(sent == [10000], "first VLC command has no debounce delay")
    try await Task.sleep(for: .milliseconds(220))
    check(sent == [10000, 40000], "coalesce only intermediate VLC seeks")
    seeker.reset()
    _ = seeker.request(50, duration: 100, jump: true, av: av, vlc: { sent.append($0) })
    _ = seeker.request(60, duration: 100, jump: true, av: av, vlc: { sent.append($0) })
    seeker.reset()
    try await Task.sleep(for: .milliseconds(170))
    check(sent.last == 50000 && !seeker.moving, "no delayed jump after the player closes")

    let reader = TestBlocks()
    let unit = Blocks.unit
    let store = try Blocks(url: URL(fileURLWithPath: "/fixture"), headers: [:], size: unit * 16, limit: 0) {
        try await reader.bytes($0, $1)
    }
    async let left = store.read(0)
    async let right = store.read(100)
    let same = try await (left, right)
    let reads = await reader.reads
    check(same.0 == same.1 && reads[0] == 1, "overlapping reads share a request")
    _ = try await store.read(unit)
    _ = try await store.read(2 * unit)
    let rewind = try await store.read(0)
    let totalReads = await reader.reads
    check(rewind == same.0 && totalReads[0] == 1, "short rewind uses memory even for the TV torrent reader")
    let ahead = await store.prefetch(time: 0, duration: 160, seconds: 120)
    check(ahead == 30, "count only consecutive verified blocks")
    for _ in 0..<100 {
        if await store.cached.count == 8 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let initial = await store.cached
    check(initial == Set(0..<8), "honour the cache cap")
    _ = await store.prefetch(time: 40, duration: 160, seconds: 120)
    for _ in 0..<100 {
        if await store.cached.contains(9) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let advanced = await store.cached
    check(advanced == Set(2..<10), "protect recent blocks while advancing through a full cache")
    await store.reposition(time: 140, duration: 160)
    _ = await store.prefetch(time: 140, duration: 160, seconds: 90, seeking: true)
    try await Task.sleep(for: .milliseconds(60))
    let before = await reader.reads
    check(before[14] == nil, "let the decoder locate the keyframe before speculating after a jump")
    let demand = try await store.read(14 * unit)
    check(demand.first == 14, "serve the new decoder position immediately")
    await store.finish()
    do {
        _ = try await store.read(0)
        throw Problem("Closed playback cache accepted a read")
    } catch is CancellationError {
        check(true, "no retained block is served after playback ends")
    }
}
