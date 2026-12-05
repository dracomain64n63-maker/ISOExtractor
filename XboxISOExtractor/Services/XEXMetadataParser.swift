import Foundation

struct XEXMetadataParser {
    func parse(reader: DiscImageReader, offset: UInt64, size: UInt32) throws -> XEXMetadata? {
        guard size >= 0x20, offset <= reader.logicalSize,
              UInt64(size) <= reader.logicalSize - offset else { return nil }

        let headerLength = min(Int(size), 1_048_576)
        let header = try reader.read(at: offset, count: headerLength)
        guard header.prefix(4) == Data("XEX2".utf8), header.count >= 0x18 else { return nil }

        let optionalHeaderCount = Int(header.readUInt32BE(at: 0x14))
        guard optionalHeaderCount > 0, optionalHeaderCount <= 4_096,
              0x18 + optionalHeaderCount * 8 <= header.count else { return nil }

        for index in 0..<optionalHeaderCount {
            let pairOffset = 0x18 + index * 8
            let key = header.readUInt32BE(at: pairOffset)
            guard key == 0x0004_0006 else { continue }

            let executionInfoOffset = Int(header.readUInt32BE(at: pairOffset + 4))
            guard executionInfoOffset >= 0,
                  executionInfoOffset <= header.count,
                  header.count - executionInfoOffset >= 24 else { return nil }

            return XEXMetadata(
                titleID: header.readUInt32BE(at: executionInfoOffset + 12),
                version: header.readUInt32BE(at: executionInfoOffset + 4),
                baseVersion: header.readUInt32BE(at: executionInfoOffset + 8)
            )
        }
        return nil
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


/// Extracts dashboard artwork without loading an entire disc image into memory.
/// Xbox 360 title icons are PNG entries in the XDBF resource embedded in default.xex.
struct GameArtworkExtractor: Sendable {
    private let scanLimit: UInt64 = 96 * 1_024 * 1_024
    private let chunkSize = 512 * 1_024
    private let maximumArtworkSize = 16 * 1_024 * 1_024

    func extract(reader: DiscImageReader, parsedImage: ParsedXDVDFSImage) -> Data? {
        if let executable = parsedImage.fileEntries.first(where: \.isExecutable),
           let icon = extractXDBFIcon(reader: reader, executable: executable) {
            return icon
        }

        return extractNamedImage(reader: reader, entries: parsedImage.fileEntries)
    }

    /// Some Games on Demand headers contain a directly decodable PNG/JPEG thumbnail.
    /// XPR texture payloads are ignored safely and the XEX/filesystem path remains available.
    func extractPackageThumbnail(from headerURL: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: headerURL) else { return nil }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        let thumbnailFields: [(sizeOffset: UInt64, imageOffset: UInt64)] = [
            (0x1716, 0x571A), // title thumbnail
            (0x1712, 0x171A)  // general package thumbnail
        ]

        for fields in thumbnailFields {
            guard fileSize >= fields.imageOffset,
                  fields.sizeOffset + 4 <= fileSize,
                  (try? handle.seek(toOffset: fields.sizeOffset)) != nil,
                  let sizeData = try? handle.read(upToCount: 4),
                  sizeData.count == 4 else { continue }

            let imageSize = UInt64(readUInt32BE(sizeData, 0))
            guard imageSize >= 8, imageSize <= 0x4000,
                  fields.imageOffset <= fileSize,
                  imageSize <= fileSize - fields.imageOffset,
                  (try? handle.seek(toOffset: fields.imageOffset)) != nil,
                  let imageData = try? handle.read(upToCount: Int(imageSize)),
                  UInt64(imageData.count) == imageSize,
                  isPNG(imageData) || isJPEG(imageData) else { continue }
            return imageData
        }
        return nil
    }

    private func extractXDBFIcon(reader: DiscImageReader, executable: XDVDFSEntry) -> Data? {
        let limit = min(UInt64(executable.size), scanLimit)
        guard limit >= 28 else { return nil }

        let signature = Array("XDBF".utf8)
        var cursor: UInt64 = 0
        var carry = Data()

        while cursor < limit {
            let length = Int(min(UInt64(chunkSize), limit - cursor))
            guard let chunk = try? reader.read(at: executable.dataOffset + cursor, count: length) else { return nil }
            var window = carry
            window.append(chunk)
            let windowBase = cursor - UInt64(carry.count)

            if window.count >= 4 {
                for index in 0...(window.count - 4) {
                    guard window[index] == signature[0],
                          window[index + 1] == signature[1],
                          window[index + 2] == signature[2],
                          window[index + 3] == signature[3] else { continue }

                    let candidateOffset = windowBase + UInt64(index)
                    if let icon = readTitleIcon(
                        reader: reader,
                        xdbfOffset: executable.dataOffset + candidateOffset,
                        availableBytes: UInt64(executable.size) - candidateOffset
                    ) {
                        return icon
                    }
                }
            }

            carry = Data(window.suffix(3))
            cursor += UInt64(length)
        }
        return nil
    }

    private func readTitleIcon(
        reader: DiscImageReader,
        xdbfOffset: UInt64,
        availableBytes: UInt64
    ) -> Data? {
        guard availableBytes >= 24,
              let header = try? reader.read(at: xdbfOffset, count: 24),
              header.prefix(4) == Data("XDBF".utf8) else { return nil }

        let entryCapacity = Int(readUInt32BE(header, 8))
        let entryCount = Int(readUInt32BE(header, 12))
        let freeCapacity = Int(readUInt32BE(header, 16))
        let freeCount = Int(readUInt32BE(header, 20))
        guard entryCapacity >= entryCount, entryCount > 0,
              entryCapacity <= 100_000, freeCapacity <= 100_000,
              freeCount <= freeCapacity else { return nil }

        let (entryBytes, entryOverflow) = entryCapacity.multipliedReportingOverflow(by: 18)
        let (freeBytes, freeOverflow) = freeCapacity.multipliedReportingOverflow(by: 8)
        guard !entryOverflow, !freeOverflow else { return nil }
        let (tablesSize, tablesOverflow) = entryBytes.addingReportingOverflow(freeBytes)
        guard !tablesOverflow else { return nil }
        let (tableEnd, tableOverflow) = 24.addingReportingOverflow(tablesSize)
        guard !tableOverflow, UInt64(tableEnd) <= availableBytes else { return nil }

        let usedEntryBytes = entryCount * 18
        guard let entries = try? reader.read(at: xdbfOffset + 24, count: usedEntryBytes) else { return nil }
        let dataBase = UInt64(tableEnd)
        var fallback: Data?

        for index in 0..<entryCount {
            let offset = index * 18
            let namespace = readUInt16BE(entries, offset)
            guard namespace == 2 else { continue }
            let imageID = readUInt64BE(entries, offset + 2)
            let relativeOffset = UInt64(readUInt32BE(entries, offset + 10))
            let imageSize = UInt64(readUInt32BE(entries, offset + 14))
            guard imageSize >= 8, imageSize <= UInt64(maximumArtworkSize),
                  relativeOffset <= availableBytes - dataBase,
                  imageSize <= availableBytes - dataBase - relativeOffset else { continue }

            guard let image = try? reader.read(
                at: xdbfOffset + dataBase + relativeOffset,
                count: Int(imageSize)
            ), isPNG(image) else { continue }

            if imageID == 0x8000 { return image }
            if fallback == nil { fallback = image }
        }
        return fallback
    }

    private func extractNamedImage(reader: DiscImageReader, entries: [XDVDFSEntry]) -> Data? {
        let candidates = entries.compactMap { entry -> (XDVDFSEntry, Int)? in
            guard ["png", "jpg", "jpeg"].contains(entry.fileExtension),
                  entry.size > 8, entry.size <= maximumArtworkSize else { return nil }
            let name = entry.path.lowercased()
            let score: Int
            if name.contains("boxart") || name.contains("box-art") || name.contains("cover") { score = 500 }
            else if name.contains("title") { score = 400 }
            else if name.contains("icon") { score = 350 }
            else if name.contains("thumbnail") || name.contains("thumb") { score = 300 }
            else if name.contains("banner") || name.contains("logo") { score = 200 }
            else { return nil }
            return (entry, score)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.size > $1.0.size
        }

        for (entry, _) in candidates.prefix(12) {
            guard let data = try? reader.read(at: entry.dataOffset, count: Int(entry.size)) else { continue }
            if isPNG(data) || isJPEG(data) { return data }
        }
        return nil
    }

    private func isPNG(_ data: Data) -> Bool {
        data.count >= 8 && data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    private func isJPEG(_ data: Data) -> Bool {
        data.count >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF
    }

    private func readUInt16BE(_ data: Data, _ offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private func readUInt32BE(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }

    private func readUInt64BE(_ data: Data, _ offset: Int) -> UInt64 {
        (UInt64(readUInt32BE(data, offset)) << 32) | UInt64(readUInt32BE(data, offset + 4))
    }
}
