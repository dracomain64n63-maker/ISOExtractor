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
