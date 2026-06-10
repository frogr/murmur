import Foundation
import GRDB
import MurmurCore

public extension SettingKey where Value == Int {
    static let clipRetentionMaxItems = SettingKey<Int>("clipRetentionMaxItems", default: 500)
    static let clipRetentionMaxDays = SettingKey<Int>("clipRetentionMaxDays", default: 30)
}

public extension SettingKey where Value == Bool {
    static let clipCaptureEnabled = SettingKey<Bool>("clipCaptureEnabled", default: true)
    static let saveTranscriptsToHistory = SettingKey<Bool>("saveTranscriptsToHistory", default: true)
}

/// SQLite-backed clipboard history (GRDB).
public final class ClipStore: @unchecked Sendable {
    private let dbQueue: DatabaseQueue

    public convenience init() throws {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        let dir = support.appendingPathComponent("Murmur", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try self.init(path: dir.appendingPathComponent("clips.sqlite").path)
    }

    public init(path: String) throws {
        dbQueue = try DatabaseQueue(path: path)
        try migrate()
    }

    /// In-memory store for tests.
    public static func inMemory() throws -> ClipStore {
        try ClipStore(dbQueue: DatabaseQueue())
    }

    private init(dbQueue: DatabaseQueue) throws {
        self.dbQueue = dbQueue
        try migrate()
    }

    private func migrate() throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: ClipItem.databaseTableName) { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("type", .text).notNull()
                table.column("textContent", .text)
                table.column("imageData", .blob)
                table.column("sourceBundleID", .text)
                table.column("createdAt", .datetime).notNull().indexed()
                table.column("isPinned", .boolean).notNull().defaults(to: false)
                table.column("contentHash", .text).notNull().indexed()
            }
        }
        try migrator.migrate(dbQueue)
    }

    /// Inserts a new item. A duplicate (same content hash) is bumped to the
    /// top instead of being re-added. Returns the stored item.
    @discardableResult
    public func insert(_ item: ClipItem) throws -> ClipItem {
        try dbQueue.write { db in
            if var existing = try ClipItem
                .filter(ClipItem.Columns.contentHash == item.contentHash)
                .fetchOne(db) {
                existing.createdAt = item.createdAt
                existing.sourceBundleID = item.sourceBundleID ?? existing.sourceBundleID
                try existing.update(db)
                return existing
            }
            var inserted = item
            try inserted.insert(db)
            return inserted
        }
    }

    /// Pinned first, newest first; optional case-insensitive substring
    /// search over text content and file paths.
    public func items(matching query: String? = nil, limit: Int = 200) throws -> [ClipItem] {
        try dbQueue.read { db in
            var request = ClipItem
                .order(ClipItem.Columns.isPinned.desc, ClipItem.Columns.createdAt.desc)
                .limit(limit)
            if let query, !query.isEmpty {
                let pattern = "%\(query.replacingOccurrences(of: "%", with: "\\%"))%"
                request = request.filter(ClipItem.Columns.textContent.like(pattern))
            }
            return try request.fetchAll(db)
        }
    }

    public func togglePin(id: Int64) throws {
        try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return }
            item.isPinned.toggle()
            try item.update(db)
        }
    }

    public func delete(id: Int64) throws {
        _ = try dbQueue.write { db in
            try ClipItem.deleteOne(db, key: id)
        }
    }

    public func deleteAll(keepPinned: Bool = true) throws {
        _ = try dbQueue.write { db in
            if keepPinned {
                try ClipItem.filter(ClipItem.Columns.isPinned == false).deleteAll(db)
            } else {
                try ClipItem.deleteAll(db)
            }
        }
    }

    /// Enforces the configurable retention policy. Pinned items are exempt.
    public func applyRetention(maxItems: Int, maxAgeDays: Int, now: Date = Date()) throws {
        try dbQueue.write { db in
            let cutoff = now.addingTimeInterval(-TimeInterval(maxAgeDays) * 86_400)
            try ClipItem
                .filter(ClipItem.Columns.isPinned == false)
                .filter(ClipItem.Columns.createdAt < cutoff)
                .deleteAll(db)

            let unpinned = ClipItem.filter(ClipItem.Columns.isPinned == false)
            let count = try unpinned.fetchCount(db)
            if count > maxItems {
                let victims = try unpinned
                    .order(ClipItem.Columns.createdAt.asc)
                    .limit(count - maxItems)
                    .fetchAll(db)
                for victim in victims {
                    try victim.delete(db)
                }
            }
        }
    }

    public func count() throws -> Int {
        try dbQueue.read { db in
            try ClipItem.fetchCount(db)
        }
    }
}
