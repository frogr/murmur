import CryptoKit
import Foundation
import GRDB

public enum ClipType: String, Codable, Sendable {
    case text
    case image
    case link
    case fileRef
}

/// One clipboard history entry.
public struct ClipItem: Codable, Equatable, Identifiable, Sendable {
    public var id: Int64?
    public var type: ClipType
    /// text/link: the string. fileRef: the file path.
    public var textContent: String?
    /// image: PNG data.
    public var imageData: Data?
    public var sourceBundleID: String?
    public var createdAt: Date
    public var isPinned: Bool
    /// SHA-256 of the content, used to bump duplicates instead of re-adding.
    public var contentHash: String

    public init(
        id: Int64? = nil,
        type: ClipType,
        textContent: String? = nil,
        imageData: Data? = nil,
        sourceBundleID: String? = nil,
        createdAt: Date = Date(),
        isPinned: Bool = false
    ) {
        self.id = id
        self.type = type
        self.textContent = textContent
        self.imageData = imageData
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.contentHash = Self.hash(text: textContent, image: imageData)
    }

    public static func hash(text: String?, image: Data?) -> String {
        var hasher = SHA256()
        if let text {
            hasher.update(data: Data(text.utf8))
        }
        if let image {
            hasher.update(data: image)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension ClipItem: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "clip"

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        static let id = Column(CodingKeys.id)
        static let type = Column(CodingKeys.type)
        static let textContent = Column(CodingKeys.textContent)
        static let imageData = Column(CodingKeys.imageData)
        static let sourceBundleID = Column(CodingKeys.sourceBundleID)
        static let createdAt = Column(CodingKeys.createdAt)
        static let isPinned = Column(CodingKeys.isPinned)
        static let contentHash = Column(CodingKeys.contentHash)
    }
}
