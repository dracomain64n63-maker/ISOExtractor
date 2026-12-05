import Foundation

protocol DiscImageReader: AnyObject {
    var logicalSize: UInt64 { get }
    func read(at offset: UInt64, count: Int) throws -> Data
}

enum DiscReaderError: LocalizedError {
    case outOfBounds
    case shortRead
    case invalidGodHeader
    case missingDataFolder
    case missingDataParts
    case nonSequentialDataParts
    case invalidDataPart(String)

    var errorDescription: String? {
        switch self {
        case .outOfBounds:
            return "The requested range is outside the image."
        case .shortRead:
            return "The image ended before the requested bytes were read."
        case .invalidGodHeader:
            return "This does not look like a valid Xbox 360 Games on Demand package header."
        case .missingDataFolder:
            return "The matching .data folder for this Games on Demand package was not found."
        case .missingDataParts:
            return "The Games on Demand data folder does not contain Data0000."
        case .nonSequentialDataParts:
            return "The Games on Demand data parts are incomplete or not numbered sequentially."
        case .invalidDataPart(let name):
            return "The Games on Demand data part \(name) is truncated or has an invalid size."
        }
    }
}

final class FileDiscImageReader: DiscImageReader {
    let logicalSize: UInt64
    private let handle: FileHandle

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        logicalSize = try handle.seekToEnd()
    }

    deinit {
        try? handle.close()
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0 else { throw DiscReaderError.outOfBounds }
        guard offset <= logicalSize,
              UInt64(count) <= logicalSize - offset else {
            throw DiscReaderError.outOfBounds
        }
        if count == 0 { return Data() }
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw DiscReaderError.shortRead
        }
        return data
    }
}

/// Random-access view of a multi-part Xbox 360 Games on Demand (SVOD) payload.
/// It removes the 0x1000-byte master/subpart hash-table gaps while reading.
final class GODDiscImageReader: DiscImageReader {
    private static let hashTableSize: UInt64 = 0x1000
    private static let payloadPerSubpart: UInt64 = 0xCC000
    private static let physicalSubpartSize: UInt64 = 0xCD000
    private static let subpartsPerDataFile: UInt64 = 203

    private struct Part {
        let url: URL
        let size: UInt64
        let payloadCapacity: UInt64
    }

    private let parts: [Part]
    private var handles: [Int: FileHandle] = [:]
    let logicalSize: UInt64

    init(headerURL: URL) throws {
        let headerData = try Data(contentsOf: headerURL, options: .mappedIfSafe)
        guard headerData.count >= 0x348 else { throw DiscReaderError.invalidGodHeader }
        let signature = String(data: headerData.prefix(4), encoding: .ascii) ?? ""
        guard ["LIVE", "PIRS", "CON "].contains(signature),
              headerData.readUInt32BE(at: 0x344) == 0x00007000 else {
            throw DiscReaderError.invalidGodHeader
        }

        let dataFolder = headerURL.appendingPathExtension("data")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dataFolder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw DiscReaderError.missingDataFolder
        }

        let children = try FileManager.default.contentsOfDirectory(
            at: dataFolder,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var indexed: [(Int, URL, UInt64)] = []
        for child in children {
            let name = child.lastPathComponent
            guard name.count == 8,
                  name.prefix(4).caseInsensitiveCompare("Data") == .orderedSame,
                  let index = Int(name.suffix(4)) else { continue }
            let values = try child.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let fileSize = values.fileSize, fileSize > 0 else { continue }
            indexed.append((index, child, UInt64(fileSize)))
        }

        indexed.sort { $0.0 < $1.0 }
        guard !indexed.isEmpty, indexed[0].0 == 0 else { throw DiscReaderError.missingDataParts }
        for (expected, actual) in indexed.enumerated() where expected != actual.0 {
            throw DiscReaderError.nonSequentialDataParts
        }

        var builtParts: [Part] = []
        var totalLogicalSize: UInt64 = 0
        for (partIndex, item) in indexed.enumerated() {
            let physicalSize = item.2
            guard physicalSize >= Self.hashTableSize + Self.hashTableSize else {
                throw DiscReaderError.invalidDataPart(item.1.lastPathComponent)
            }

            let afterMaster = physicalSize - Self.hashTableSize
            let fullSubparts = afterMaster / Self.physicalSubpartSize
            let trailingBytes = afterMaster % Self.physicalSubpartSize
            let trailingPayload = trailingBytes > Self.hashTableSize
                ? trailingBytes - Self.hashTableSize
                : 0
            let maximumSubparts = min(fullSubparts, Self.subpartsPerDataFile)
            let capacity = maximumSubparts * Self.payloadPerSubpart
                + min(trailingPayload, Self.payloadPerSubpart)

            if partIndex < indexed.count - 1,
               capacity != Self.subpartsPerDataFile * Self.payloadPerSubpart {
                throw DiscReaderError.invalidDataPart(item.1.lastPathComponent)
            }
            if physicalSize > Self.hashTableSize + Self.subpartsPerDataFile * Self.physicalSubpartSize {
                throw DiscReaderError.invalidDataPart(item.1.lastPathComponent)
            }

            builtParts.append(Part(url: item.1, size: physicalSize, payloadCapacity: capacity))
            let (newTotal, overflow) = totalLogicalSize.addingReportingOverflow(capacity)
            guard !overflow else { throw DiscReaderError.invalidDataPart(item.1.lastPathComponent) }
            totalLogicalSize = newTotal
        }

        guard totalLogicalSize >= 0x10000 + 2_048 else {
            throw DiscReaderError.invalidDataPart(indexed[0].1.lastPathComponent)
        }

        parts = builtParts
        logicalSize = totalLogicalSize
    }

    deinit {
        for handle in handles.values { try? handle.close() }
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= logicalSize,
              UInt64(count) <= logicalSize - offset else {
            throw DiscReaderError.outOfBounds
        }
        if count == 0 { return Data() }

        var output = Data()
        output.reserveCapacity(count)
        var cursor = offset
        var remaining = UInt64(count)

        while remaining > 0 {
            let globalSubpart = cursor / Self.payloadPerSubpart
            let innerOffset = cursor % Self.payloadPerSubpart
            let fileIndex = Int(globalSubpart / Self.subpartsPerDataFile)
            let localSubpart = globalSubpart % Self.subpartsPerDataFile
            guard fileIndex < parts.count else { throw DiscReaderError.outOfBounds }

            let part = parts[fileIndex]
            let availableInPart = part.payloadCapacity - min(
                part.payloadCapacity,
                localSubpart * Self.payloadPerSubpart + innerOffset
            )
            guard availableInPart > 0 else { throw DiscReaderError.outOfBounds }

            let chunkLength = min(remaining, min(Self.payloadPerSubpart - innerOffset, availableInPart))
            let physicalOffset = Self.hashTableSize
                + localSubpart * Self.physicalSubpartSize
                + Self.hashTableSize
                + innerOffset
            guard physicalOffset <= part.size,
                  chunkLength <= part.size - physicalOffset else {
                throw DiscReaderError.invalidDataPart(part.url.lastPathComponent)
            }

            let handle: FileHandle
            if let cached = handles[fileIndex] {
                handle = cached
            } else {
                let opened = try FileHandle(forReadingFrom: part.url)
                handles[fileIndex] = opened
                handle = opened
            }

            try handle.seek(toOffset: physicalOffset)
            guard let bytes = try handle.read(upToCount: Int(chunkLength)),
                  UInt64(bytes.count) == chunkLength else {
                throw DiscReaderError.shortRead
            }
            output.append(bytes)
            cursor += chunkLength
            remaining -= chunkLength
        }

        return output
    }
}

private extension Data {
    func readUInt32BE(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 24) |
        (UInt32(self[offset + 1]) << 16) |
        (UInt32(self[offset + 2]) << 8) |
        UInt32(self[offset + 3])
    }
}
