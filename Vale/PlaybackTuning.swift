import AVFoundation
import Foundation

enum PlaybackTuning {
    // The long buffer lives in Blocks. Having AVFoundation independently read
    // another 15–60 minutes through the same relay competes with the decoder.
    static func forwardBuffer(target: Double, relayed: Bool) -> Double {
        relayed ? min(target, 15) : target
    }

    static func prefetchWidth(ahead: Double, localReader: Bool) -> Int {
        if localReader || ahead < 10 { return 1 }
        return ahead < 30 ? 2 : 3
    }

    // Reserve a small part of the configured cap for going back across a block boundary.
    static func rewindReserve(blocksPerSecond: Double, limit: Int) -> Int {
        min(limit / 4, max(2, Int(ceil(min(Double(limit), 20 * blocksPerSecond)))))
    }
}

/// While a decoder seeks, its old clock can still tick. Keep the user's target
/// until the new position arrives. A failed seek must never freeze the timeline.
struct SeekCursor {
    private(set) var target: Double?
    private var expires = 0.0

    mutating func begin(_ value: Double, duration: Double, now: Double) -> Double? {
        guard value.isFinite, duration.isFinite, duration > 0 else { return nil }
        let clamped = min(duration, max(0, value))
        target = clamped
        expires = now + 3
        return clamped
    }

    mutating func observe(_ clock: Double, now: Double) -> Double {
        guard let target else { return clock }
        if now < expires && abs(clock - target) > 1.25 { return target }
        self.target = nil
        return clock
    }
}

/// Both players share the same skip behaviour. Send the first tap immediately.
/// During an AV seek only the most recent destination needs a second decode.
/// VLC has no completion handler, so bound bursts to one command per 120 ms.
@MainActor final class PlaybackSeeker {
    private var cursor = SeekCursor()
    private var pending: (seconds: Double, jump: Bool)?
    private var task: Task<Void, Never>?
    private var lastVLC = -Double.infinity
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var moving: Bool { cursor.target != nil }

    func observe(_ time: Double) -> Double { cursor.observe(time, now: now) }

    func reset() {
        task?.cancel()
        task = nil
        pending = nil
        lastVLC = -.infinity
        cursor = SeekCursor()
    }

    func request(
        _ seconds: Double, duration: Double, jump: Bool, av: AVPlayer,
        vlc: ((Int32) -> Void)?
    ) -> Double? {
        guard let goal = cursor.begin(seconds, duration: duration, now: now) else { return nil }
        if let vlc {
            task?.cancel()
            let delay = lastVLC + 0.12 - now
            let millis = Int32(clamping: Int(min(goal * 1000, Double(Int32.max))))
            if jump && delay > 0 {
                task = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard let self, !Task.isCancelled else { return }
                    self.lastVLC = self.now
                    vlc(millis)
                    self.task = nil
                }
            } else {
                task = nil
                lastVLC = now
                vlc(millis)
            }
        } else {
            pending = (goal, jump)
            if task == nil {
                task = Task { [weak self] in
                    guard let self else { return }
                    while let command = pending {
                        pending = nil
                        let time = CMTime(seconds: command.seconds, preferredTimescale: 600)
                        if command.jump {
                            let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
                            _ = await av.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
                        } else {
                            _ = await av.seek(to: time)
                        }
                        guard !Task.isCancelled else { return }
                    }
                    task = nil
                }
            }
        }
        return goal
    }
}
