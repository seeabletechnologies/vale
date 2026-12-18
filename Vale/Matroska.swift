import Foundation

/// Read only the EBML Tracks header. Never infer forced status from a default flag.
/// We match on track order only if VLC exposes the same count as the header.
enum Matroska {
    struct Subtitle {
        var language = "eng"
        var name = ""
        var forced = false
    }
    static func subtitles(_ data: Data) -> [Subtitle] {
        let bytes = Array(data.prefix(2 * 1024 * 1024))
        guard bytes.starts(with: [0x1a, 0x45, 0xdf, 0xa3]) else { return [] }
        var result = [Subtitle]()
        func vint(_ i: inout Int, _ end: Int, identifier: Bool) -> Int? {
            guard i < end, bytes[i] != 0 else { return nil }
            let length = bytes[i].leadingZeroBitCount + 1
            guard i + length <= end, length <= (identifier ? 4 : 8) else { return nil }
            var n = Int(bytes[i])
            if !identifier { n &= (1 << (8 - length)) - 1 }
            i += 1
            for _ in 1..<length {
                n = (n << 8) | Int(bytes[i])
                i += 1
            }
            return n
        }
        func parse(_ range: Range<Int>, level: Int) {
            var i = range.lowerBound
            var track = Subtitle()
            var isSubtitle = false
            while i < range.upperBound {
                guard let key = vint(&i, range.upperBound, identifier: true),
                    let length = vint(&i, range.upperBound, identifier: false)
                else { return }
                let end = min(range.upperBound, i + length)
                let section = i..<end
                switch (level, key) {
                case (0, 0x1853_8067), (1, 0x1654_ae6b), (2, 0xae): parse(section, level: level + 1)
                case (1, 0x1f43_b675): return
                case (3, 0x83): isSubtitle = length == 1 && i < end && bytes[i] == 17
                case (3, 0x55aa): track.forced = length <= 8 && bytes[section].contains(1)
                case (3, 0x22b59c), (3, 0x22b59d):
                    track.language = String(decoding: bytes[section].prefix(48), as: UTF8.self)
                case (3, 0x536e): track.name = String(decoding: bytes[section].prefix(256), as: UTF8.self)
                default: break
                }
                i = end
            }
            if level == 3 && isSubtitle && result.count < 512 { result.append(track) }
        }
        parse(0..<bytes.count, level: 0)
        return result
    }
    static func read(_ url: URL) async -> [Subtitle] {
        guard url.isFileURL, let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        return subtitles((try? file.read(upToCount: 2 * 1024 * 1024)) ?? Data())
    }
}
