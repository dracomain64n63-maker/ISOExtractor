import Foundation

enum GameSourceType: String, Codable, Sendable {
    case discImage
    case gamesOnDemand

    var displayName: String {
        switch self {
        case .discImage: return "ISO / XISO"
        case .gamesOnDemand: return "Games on Demand"
        }
    }
}

struct XDVDFSImageInfo: Sendable {
    let partitionOffset: UInt64
    let descriptorOffset: UInt64
    let rootSector: UInt32
    let rootSize: UInt32
    let layoutName: String
    let imageSize: UInt64
    let contentEndOffset: UInt64
}

struct XDVDFSEntry: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let sector: UInt32
    let size: UInt32
    let attributes: UInt8
    let isDirectory: Bool
    let dataOffset: UInt64

    var id: String { path }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    var isExecutable: Bool { name.caseInsensitiveCompare("default.xex") == .orderedSame }
}

struct ParsedXDVDFSImage: Sendable {
    let info: XDVDFSImageInfo
    let entries: [XDVDFSEntry]

    var fileEntries: [XDVDFSEntry] { entries.filter { !$0.isDirectory } }
    var directoryEntries: [XDVDFSEntry] { entries.filter { $0.isDirectory } }
    var hasDefaultXEX: Bool { fileEntries.contains(where: \.isExecutable) }
    var totalFileBytes: UInt64 {
        fileEntries.reduce(UInt64(0)) { $0 + UInt64($1.size) }
    }
}

struct XEXMetadata: Sendable {
    let titleID: UInt32
    let version: UInt32
    let baseVersion: UInt32

    var formattedTitleID: String { String(format: "%08X", titleID) }
    var formattedVersion: String {
        let major = (version >> 28) & 0xF
        let minor = (version >> 24) & 0xF
        let build = (version >> 8) & 0xFFFF
        let revision = version & 0xFF
        return "\(major).\(minor).\(build).\(revision)"
    }
}

struct GameRecord: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var displayName: String
    var sourceFileName: String
    var sourceRelativePath: String
    var sourceType: GameSourceType
    var fileSize: UInt64
    var importedAt: Date
    var titleID: String?
    var version: String?
    var fileCount: Int
    var directoryCount: Int
    var hasDefaultXEX: Bool
    var layoutName: String
    var artworkFileName: String?

    init(
        id: UUID = UUID(),
        displayName: String,
        sourceFileName: String,
        sourceRelativePath: String,
        sourceType: GameSourceType,
        fileSize: UInt64,
        importedAt: Date = Date(),
        titleID: String? = nil,
        version: String? = nil,
        fileCount: Int,
        directoryCount: Int,
        hasDefaultXEX: Bool,
        layoutName: String,
        artworkFileName: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.sourceFileName = sourceFileName
        self.sourceRelativePath = sourceRelativePath
        self.sourceType = sourceType
        self.fileSize = fileSize
        self.importedAt = importedAt
        self.titleID = titleID
        self.version = version
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.hasDefaultXEX = hasDefaultXEX
        self.layoutName = layoutName
        self.artworkFileName = artworkFileName
    }
}

enum ExtractionMode: String, CaseIterable, Identifiable, Sendable {
    case everything
    case gameFiles

    var id: String { rawValue }
    var title: String {
        switch self {
        case .everything: return "Everything"
        case .gameFiles: return "Game files"
        }
    }
    var subtitle: String {
        switch self {
        case .everything: return "Every file and folder in the image"
        case .gameFiles: return "The directory containing default.xex; falls back to everything when uncertain"
        }
    }
}
