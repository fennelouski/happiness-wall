import CloudKit
import Foundation

/// Append-only private CloudKit mirror. The local store remains authoritative offline.
@MainActor final class WallCloud {
    private static let containerID = "iCloud.com.nathanfennel.happinesswall"
    private static let kind = "WallMoment"
    private static let ownerKey = "wall.cloud.owner.v1"
    private static let pushedKey = "wall.cloud.pushed.v1"
    private var active = false
    private lazy var container = CKContainer(identifier: Self.containerID)

    func exchange(_ notes: [WallNote], whileEnabled: @escaping @MainActor () -> Bool) async throws -> [WallNote] {
        guard !active, whileEnabled() else { return [] }
        active = true
        defer { active = false }
        try Task.checkCancellation()
        guard try await container.accountStatus() == .available else { throw Failure.accountUnavailable }
        let userID = try await container.userRecordID().recordName
        try Task.checkCancellation()
        guard whileEnabled() else { return [] }
        let settings = UserDefaults.standard
        if let previousOwner = settings.string(forKey: Self.ownerKey), previousOwner != userID {
            // Never push that household's local memories to a different signed-in Apple ID.
            throw Failure.accountChanged
        }
        settings.set(userID, forKey: Self.ownerKey)

        let db = container.privateCloudDatabase
        var pushed = Set(settings.stringArray(forKey: Self.pushedKey) ?? [])
        let pending = notes.filter { !pushed.contains($0.id.uuidString) }
        for start in stride(from: 0, to: pending.count, by: 100) {
            try Task.checkCancellation()
            guard whileEnabled() else { return [] }
            let records = try pending[start..<min(start + 100, pending.count)].map { note in
                let payload = try JSONEncoder().encode(note)
                guard payload.count <= 48_000 else { throw Failure.oversizeNote }
                let record = CKRecord(recordType: Self.kind, recordID: CKRecord.ID(recordName: note.id.uuidString))
                record["payload"] = payload as NSData
                return record
            }
            let outcome = try await db.modifyRecords(saving: records, deleting: [], savePolicy: .changedKeys, atomically: false)
            var firstFailure: Error?
            for (id, result) in outcome.saveResults {
                switch result {
                case .success: pushed.insert(id.recordName)
                case .failure(let error):
                    if firstFailure == nil { firstFailure = error }
                }
            }
            settings.set(Array(pushed), forKey: Self.pushedKey)
            if let firstFailure { throw firstFailure }
        }
        guard whileEnabled() else { return [] }
        let query = CKQuery(recordType: Self.kind, predicate: NSPredicate(value: true))
        var page = try await db.records(matching: query, desiredKeys: ["payload"], resultsLimit: 100)
        var received: [WallNote] = []
        while true {
            try Task.checkCancellation()
            guard whileEnabled() else { return [] }
            for (_, result) in page.matchResults {
                let record = try result.get()
                guard let payload = record["payload"] as? Data,
                      payload.count <= 48_000,
                      let note = try? JSONDecoder().decode(WallNote.self, from: payload),
                      record.recordID.recordName == note.id.uuidString else { continue }
                received.append(note)
                pushed.insert(note.id.uuidString)
            }
            guard let cursor = page.queryCursor else { break }
            page = try await db.records(continuingMatchFrom: cursor, desiredKeys: ["payload"], resultsLimit: 100)
        }
        settings.set(Array(pushed), forKey: Self.pushedKey)
        return received
    }

    enum Failure: Error { case accountUnavailable, accountChanged, oversizeNote }
}
