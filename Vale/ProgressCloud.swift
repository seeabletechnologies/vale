import CloudKit
import Foundation

// Optional capability. Keep unsigned builds and Personal Team installs local-only.
actor ProgressCloud {
    static let shared = ProgressCloud()
    static var configured: Bool {
        #if VALE_CLOUDKIT
            return true
        #else
            return false
        #endif
    }
    private struct Marker: Codable, Identifiable {
        let showID: String
        let title: String
        let type: String
        let ep: Episode
        let time: Double
        let length: Double
        let date: Date
        var id: String { ep.id }
        init(_ h: History) {
            showID = h.entry.show.id
            title = h.entry.show.name
            type = h.entry.show.type
            var copy = h.entry.ep
            copy.image = ""
            ep = copy
            time = h.elapsed
            length = h.length
            date = h.date
        }
        var history: History {
            let s = Show(id: showID, name: title, type: type)
            return History(entry: Entry(show: s, ep: ep), elapsed: time, length: length, date: date)
        }
    }
    func merge(_ history: [History]) async throws -> [History] {
        guard Self.configured else { throw Problem("CloudKit is not configured.") }
        let database = CKContainer.default().privateCloudDatabase
        let id = CKRecord.ID(recordName: "Playback")
        let local = history.filter { $0.entry.show.id.hasPrefix("tt") && $0.entry.show.link.isEmpty }.map(
            Marker.init)
        for _ in 0..<3 {
            try Task.checkCancellation()
            let record: CKRecord
            do { record = try await database.record(for: id) } catch let e as CKError where e.code == .unknownItem {
                record = CKRecord(recordType: "Playback", recordID: id)
            }
            var remote = [Marker]()
            if let data = record["progress"] as? Data {
                remote = try JSONDecoder().decode([Marker].self, from: data)
            }
            let merged = Array((local + remote).sorted { $0.date > $1.date }.unique().prefix(100))
            let bytes = try JSONEncoder().encode(merged)
            guard bytes.count < 900000 else { throw Problem("Progress data too large.") }
            record["progress"] = bytes
            try Task.checkCancellation()
            do {
                _ = try await database.save(record)
                return merged.map(\.history)
            } catch let e as CKError where e.code == .serverRecordChanged { continue }
        }
        throw Problem("Playback changed during sync.")
    }
}
