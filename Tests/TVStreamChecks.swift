import AVFoundation
import Foundation
import ImageIO

@main struct TVStreamChecks {
    static func main() async throws {
        let movie = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VALE_TEST_MOVIE"]!)
        let expected = try Data(contentsOf: movie)
        let session = TVTorrent()
        // The test adapter replaces this hash with the local fixture. DHT and public peers are disabled.
        let stream = Stream(
            url: "magnet:?xt=urn:btih:" + String(repeating: "3", count: 40), provider: "Local fixture", index: 1)
        let (cache, url) = try await session.open(stream) { _ in }
        do {
            guard url.host == "127.0.0.1" && url.pathExtension == "mov" else { throw Problem("Bad relay URL") }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("bytes=-4000", forHTTPHeaderField: "Range")
            let (bytes, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 206, bytes == expected.suffix(4000) else {
                throw Problem("Incorrect suffix range")
            }
            print("PASS verified torrent bytes through the player’s HTTP range interface")
            let (all, _) = try await URLSession.shared.data(from: url)
            guard all == expected else { throw Problem("Full video differs from source") }
            print("PASS video matches byte for byte through the TV relay")
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            guard duration > 19, try await asset.load(.isPlayable) else {
                throw Problem("Could not open video in AVFoundation")
            }
            print("PASS AVFoundation opened the 20-second stream")
            // The fixture is a QuickTime file of JPEG samples. Decode its first sample
            // directly so the command-line test also works with no video decoder service.
            guard let first = all.range(of: Data([0xff, 0xd8])),
                let end = all[first.upperBound...].range(of: Data([0xff, 0xd9])),
                let image = CGImageSourceCreateWithData(all[first.lowerBound..<end.upperBound] as CFData, nil),
                let frame = CGImageSourceCreateImageAtIndex(image, 0, nil), frame.width == 620, frame.height == 348
            else { throw Problem("Missing video frame") }
            print("PASS extracted a frame from the received QuickTime samples")
        } catch {
            cache.stop()
            await session.close()
            throw error
        }
        cache.stop()
        await session.close()
        do {
            _ = try await session.progress()
            throw Problem("Reader still active")
        } catch is CancellationError {}
        print("PASS stopped torrent session")
    }
}
