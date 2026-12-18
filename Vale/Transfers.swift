import Foundation
import UIKit

final class BackgroundEvents: NSObject, UIApplicationDelegate {
    static var completed: (() -> Void)?
    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) { Self.completed = completionHandler }
}
final class TransferDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var owner: Transfers?
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            BackgroundEvents.completed?()
            BackgroundEvents.completed = nil
        }
    }
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let name = downloadTask.taskDescription else { return }
        Task { @MainActor in owner?.progress(name, written: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        guard let name = downloadTask.taskDescription else { return }
        do {
            guard let r = downloadTask.response as? HTTPURLResponse, (200...299).contains(r.statusCode),
                !(r.mimeType ?? "").contains("mpegurl"), !(r.mimeType ?? "").contains("text/"),
                r.mimeType != "application/json"
            else { throw Problem("This source is not a downloadable video file.") }
            try FileManager.default.moveItem(at: location, to: Disk.folder.appending(path: name))
            Task { @MainActor in owner?.complete(name) }
        } catch { Task { @MainActor in owner?.fail(name, error) } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let name = task.taskDescription, let error, (error as NSError).code != NSURLErrorCancelled else {
            return
        }
        Task { @MainActor in owner?.fail(name, error) }
    }
}
@MainActor final class Transfers {
    unowned let app: Store
    let delegate = TransferDelegate()
    var active: URLSessionDownloadTask?
    var job: Task<Void, Never>?
    var ready = false
    lazy var remote: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: "com.seeableapps.Vale.files")
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        return URLSession(configuration: c, delegate: delegate, delegateQueue: .main)
    }()
    lazy var local = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: .main)
    init(owner: Store) {
        app = owner
        delegate.owner = self
    }
    func restore() {
        Task {
            let tasks = await remote.allTasks
            for task in tasks {
                guard let id = task.taskDescription, app.prefs.downloads.contains(where: { $0.name == id }) else {
                    task.cancel()
                    continue
                }
                active = task as? URLSessionDownloadTask
            }
            for d in app.prefs.downloads where d.name != active?.taskDescription {
                if ["Downloading", "Preparing"].contains(d.state) {
                    if d.state == "Downloading" && FileManager.default.fileExists(atPath: d.file.path) {
                        complete(d.name)
                    } else {
                        change(d.id) { $0.state = "Queued" }
                    }
                } else if d.state == "Ready" && !d.ready {
                    change(d.id) {
                        $0.state = "Failed"
                        $0.failure = "File missing"
                    }
                }
            }
            ready = true
            pump()
        }
    }
    func change(_ id: String, _ edit: (inout Download) -> Void) {
        if let i = app.prefs.downloads.firstIndex(where: { $0.id == id }) { edit(&app.prefs.downloads[i]) }
    }
    func pump() {
        guard ready, active == nil, job == nil,
            let item = app.prefs.downloads.first(where: { $0.state == "Queued" })
        else { return }
        if !item.entry.show.sample && (!app.online || app.cellular && app.prefs.wifiOnly) { return }
        change(item.id) {
            $0.state = "Preparing"
            $0.failure = nil
        }
        job = Task {
            do {
                let source: Stream
                if let chosen = item.chosen {
                    source = chosen
                } else {
                    source = try await app.automatic(item.entry, download: true, resolution: item.resolution)
                }
                if source.torrent && !app.prefs.peerAllowed { throw Problem("Enable peer-to-peer playback first.") }
                try Task.checkCancellation()
                let u = try await Torrent.shared.resolve(source)
                try Task.checkCancellation()
                guard u.pathExtension.lowercased() != "m3u8" else {
                    throw Problem("Choose a direct video file instead of HLS to download.")
                }
                let ext = u.pathExtension.lowercased()
                let suffix = ["mp4", "m4v", "mov", "webm", "mkv", "avi", "ts"].contains(ext) ? ext : "mp4"
                let name = UUID().uuidString + "." + suffix
                change(item.id) {
                    $0.name = name
                    $0.state = "Downloading"
                }
                app.flush()
                let resume = Disk.folder.appending(path: item.id.digest + ".resume")
                if u.isFileURL {
                    try FileManager.default.copyItem(at: u, to: Disk.folder.appending(path: name))
                    complete(name)
                    Task { await saveTiming(item.entry) }
                    return
                }
                var req = URLRequest(url: u, timeoutInterval: 100)
                req.allHTTPHeaderFields = source.headers
                req.allowsCellularAccess = !app.prefs.wifiOnly
                req.allowsExpensiveNetworkAccess = !app.prefs.wifiOnly
                let session = source.torrent ? local : remote
                let task: URLSessionDownloadTask
                if !source.torrent, let data = try? Data(contentsOf: resume) {
                    task = session.downloadTask(withResumeData: data)
                    try? FileManager.default.removeItem(at: resume)
                } else {
                    task = session.downloadTask(with: req)
                }
                task.taskDescription = name
                active = task
                job = nil
                task.resume()
                Task { await saveExtras(item.entry, source) }
            } catch {
                if Task.isCancelled { return }
                change(item.id) {
                    $0.state = "Failed"
                    $0.failure = error.localizedDescription
                }
                job = nil
                pump()
            }
        }
    }
    func saveTiming(_ entry: Entry) async {
        guard app.prefs.episodeOptions.useIntroDB,
              let timing = await EpisodeTiming.lookup(entry) else { return }
        change(entry.id) { $0.timing = timing }
    }
    func saveExtras(_ entry: Entry, _ source: Stream) async {
        async let timing: Void = saveTiming(entry)
        for s in [entry.show.poster, entry.show.background, entry.ep.image] {
            if let url = s.web, !FileManager.default.fileExists(atPath: Disk.cover(s).path),
                let (data, _) = try? await API.session.data(from: url), data.count < 8_000_000
            {
                try? data.write(to: Disk.cover(s), options: .atomic)
            }
        }
        let available = app.prefs.findSubs ? await API.captions(entry, app.prefs.addons) : []
        let all = (source.subs + available).filter { SubtitlePolicy.matches($0.lang, app.prefs.language) }
        var results = [OfflineCaption]()
        for forced in [true, false] {
            if let track = all.first(where: { $0.forced == forced }), let url = track.url.web,
                let (data, _) = try? await API.session.data(from: url), data.count < 5_000_000
            {
                let cues = Cue.parse(data)
                if !cues.isEmpty { results.append(OfflineCaption(track: track, cues: cues)) }
            }
        }
        if !results.isEmpty, app.prefs.downloads.contains(where: { $0.id == entry.id }) {
            Disk.put(entry.id.digest + ".captions", results)
        }
        await timing
    }
    func progress(_ name: String, written: Int64, total: Int64) {
        guard let d = app.prefs.downloads.first(where: { $0.name == name && $0.state == "Downloading" }) else {
            return
        }
        let p = total > 0 ? min(1, Double(written) / Double(total)) : 0
        if p - d.progress > 0.005 || written - d.bytes > 4_000_000 {
            change(d.id) {
                $0.progress = p
                $0.bytes = written
            }
        }
    }
    func complete(_ name: String) {
        guard let d = app.prefs.downloads.first(where: { $0.name == name }) else {
            try? FileManager.default.removeItem(at: Disk.folder.appending(path: name))
            return
        }
        let size = (try? d.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        change(d.id) {
            $0.state = "Ready"
            $0.progress = 1
            $0.bytes = Int64(size)
            $0.chosen = nil
        }
        app.flush()
        if active?.taskDescription == name || active == nil {
            active = nil
            job = nil
            pump()
        }
    }
    func fail(_ name: String, _ error: Error) {
        if let d = app.prefs.downloads.first(where: { $0.name == name && $0.state == "Downloading" }) {
            change(d.id) {
                $0.failure = error.localizedDescription
                $0.state = "Failed"
            }
        }
        if active?.taskDescription == name {
            active = nil
            pump()
        }
    }
    func enforceWiFi() {
        if let d = app.prefs.downloads.first(where: { ["Downloading", "Preparing"].contains($0.state) }) {
            pause(d, wait: true)
        }
    }
    func pause(_ item: Download, wait: Bool = false) {
        change(item.id) { $0.state = wait ? "Queued" : "Paused" }
        if item.state == "Preparing" {
            job?.cancel()
            job = nil
        }
        if let task = active, task.taskDescription == item.name {
            active = nil
            task.cancel { data in
                if let data {
                    Task { @MainActor in
                        if self.app.prefs.downloads.contains(where: {
                            $0.id == item.id && ["Paused", "Queued"].contains($0.state)
                        }) {
                            try? data.write(
                                to: Disk.folder.appending(path: item.id.digest + ".resume"), options: .atomic)
                        }
                    }
                }
            }
        }
        pump()
    }
    func resume(_ d: Download) {
        change(d.id) {
            $0.state = "Queued"
            $0.failure = nil
        }
        pump()
    }
    func remove(_ d: Download) {
        if d.state == "Downloading" || d.state == "Preparing" { pause(d) }
        if !d.name.isEmpty { try? FileManager.default.removeItem(at: d.file) }
        try? FileManager.default.removeItem(at: Disk.subs(d.entry))
        if !app.prefs.downloads.contains(where: { $0.id != d.id && $0.entry.show.id == d.entry.show.id }) {
            for key in [d.entry.ep.image, d.entry.show.poster, d.entry.show.background] where !key.isEmpty {
                try? FileManager.default.removeItem(at: Disk.cover(key))
            }
        }
        try? FileManager.default.removeItem(at: Disk.folder.appending(path: d.id.digest + ".resume"))
        app.prefs.downloads.removeAll { $0.id == d.id }
        if d.id.hasPrefix("vale:") && d.entry.show.link.isEmpty && !d.entry.show.sample {
            app.prefs.imports.removeAll { $0.id == d.id }
        }
    }
}
struct OfflineCaption: Codable {
    let track: Track
    let cues: [Cue]
}
