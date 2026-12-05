import Foundation

struct XDVDFSParser {
    private static let sectorSize: UInt64 = 2_048
    private static let descriptorSize = 2_048
    private static let descriptorHeaderOffset: UInt64 = 0x1_0000
    private static let magic = Data("MICROSOFT*XBOX*MEDIA".utf8)
    private static let maximumDirectorySize: UInt32 = 64 * 1_024 * 1_024
    private static let maximumEntryCount = 500_000
    private static let maximumDirectoryDepth = 96

    private struct Candidate {
        let partitionOffset: UInt64
        let descriptorOffset: UInt64
        let layoutName: String
    }

    func parse(fileURL: URL) throws -> ParsedXDVDFSImage {
        let reader = try FileDiscImageReader(url: fileURL)
        return try parse(reader: reader, sourceType: .discImage)
    }

    func parse(reader: DiscImageReader, sourceType: GameSourceType) throws -> ParsedXDVDFSImage {
        let candidates = makeCandidates(sourceType: sourceType)
        var match: (candidate: Candidate, rootSector: UInt32, rootSize: UInt32)?

        for candidate in candidates {
            guard candidate.descriptorOffset <= reader.logicalSize,
                  UInt64(Self.descriptorSize) <= reader.logicalSize - candidate.descriptorOffset else {
                continue
            }

            guard let descriptor = try? reader.read(at: candidate.descriptorOffset, count: Self.descriptorSize),
                  descriptor.prefix(Self.magic.count) == Self.magic,
                  descriptor.subdata(in: 0x7EC..<(0x7EC + Self.magic.count)) == Self.magic else {
                continue
            }

            let rootSector = descriptor.readUInt32LE(at: 0x14)
            let rootSize = descriptor.readUInt32LE(at: 0x18)
            guard rootSize <= Self.maximumDirectorySize else { continue }

            if rootSize > 0 {
                guard let rootOffset = checkedOffset(
                    base: candidate.partitionOffset,
                    sector: rootSector,
                    imageSize: reader.logicalSize
                ), rootOffset <= reader.logicalSize,
                   UInt64(rootSize) <= reader.logicalSize - rootOffset else {
                    continue
                }
            }

            match = (candidate, rootSector, rootSize)
            break
        }

        guard let match else {
            throw XDVDFSError.unsupportedImage(
                "No valid XDVDFS volume descriptor was found. This build supports raw XISO and the common XGD1, XGD2, and XGD3 game-partition layouts. CCI, CSO, and ZAR containers are not decoded by this dependency-free build."
            )
        }

        let descriptorEnd = match.candidate.descriptorOffset + UInt64(Self.descriptorSize)
        var entries: [XDVDFSEntry] = []
        var globalEntryCount = 0
        var visitedDirectoryOffsets = Set<UInt64>()
        var contentEnd = descriptorEnd

        if match.rootSize > 0 {
            guard let rootOffset = checkedOffset(
                base: match.candidate.partitionOffset,
                sector: match.rootSector,
                imageSize: reader.logicalSize
            ) else {
                throw XDVDFSError.invalidDirectory("The root directory sector is outside the image.")
            }
            contentEnd = max(contentEnd, rootOffset + UInt64(match.rootSize))
            try traverseDirectory(
                reader: reader,
                partitionOffset: match.candidate.partitionOffset,
                tableOffset: rootOffset,
                tableSize: match.rootSize,
                parentPath: "",
                depth: 0,
                entries: &entries,
                globalEntryCount: &globalEntryCount,
                visitedDirectoryOffsets: &visitedDirectoryOffsets,
                contentEnd: &contentEnd
            )
        }

        let alignedEnd = (contentEnd + Self.sectorSize - 1) / Self.sectorSize * Self.sectorSize
        let info = XDVDFSImageInfo(
            partitionOffset: match.candidate.partitionOffset,
            descriptorOffset: match.candidate.descriptorOffset,
            rootSector: match.rootSector,
            rootSize: match.rootSize,
            layoutName: match.candidate.layoutName,
            imageSize: reader.logicalSize,
            contentEndOffset: min(alignedEnd, reader.logicalSize)
        )

        return ParsedXDVDFSImage(
            info: info,
            entries: entries.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        )
    }

    private func makeCandidates(sourceType: GameSourceType) -> [Candidate] {
        if sourceType == .gamesOnDemand {
            return [Candidate(
                partitionOffset: 0,
                descriptorOffset: Self.descriptorHeaderOffset,
                layoutName: "Games on Demand / SVOD"
            )]
        }

        let layouts: [(UInt64, String)] = [
            (0, "Raw XISO"),
            (0x0208_0000, "XGD3"),
            (0x0FD9_0000, "XGD2"),
            (0x1830_0000, "XGD1"),
            (0x0209_0000, "XGD3 alternate")
        ]

        var candidates = layouts.map { base, name in
            Candidate(
                partitionOffset: base,
                descriptorOffset: base + Self.descriptorHeaderOffset,
                layoutName: name
            )
        }
        candidates.append(Candidate(
            partitionOffset: 0,
            descriptorOffset: 0,
            layoutName: "Rebuilt XISO"
        ))
        return candidates
    }

    private func traverseDirectory(
        reader: DiscImageReader,
        partitionOffset: UInt64,
        tableOffset: UInt64,
        tableSize: UInt32,
        parentPath: String,
        depth: Int,
        entries: inout [XDVDFSEntry],
        globalEntryCount: inout Int,
        visitedDirectoryOffsets: inout Set<UInt64>,
        contentEnd: inout UInt64
    ) throws {
        guard depth <= Self.maximumDirectoryDepth else {
            throw XDVDFSError.invalidDirectory("The directory nesting is too deep to parse safely.")
        }
        guard tableSize > 0, tableSize <= Self.maximumDirectorySize,
              tableOffset <= reader.logicalSize,
              UInt64(tableSize) <= reader.logicalSize - tableOffset else {
            throw XDVDFSError.invalidDirectory("A directory table points outside the image.")
        }
        guard visitedDirectoryOffsets.insert(tableOffset).inserted else {
            throw XDVDFSError.invalidDirectory("A directory points back to a directory table that was already visited.")
        }

        var stack: [Int] = [0]
        var visitedNodes = Set<Int>()
        while let nodeOffset = stack.popLast() {
            guard nodeOffset >= 0,
                  nodeOffset % 4 == 0,
                  nodeOffset <= Int(tableSize),
                  Int(tableSize) - nodeOffset >= 14 else {
                throw XDVDFSError.invalidDirectory("A directory tree pointer points outside its directory table.")
            }
            guard visitedNodes.insert(nodeOffset).inserted else {
                throw XDVDFSError.invalidDirectory("A directory table contains a circular entry reference.")
            }

            globalEntryCount += 1
            guard globalEntryCount <= Self.maximumEntryCount else {
                throw XDVDFSError.invalidDirectory("The image contains too many entries to process safely.")
            }

            let header = try reader.read(at: tableOffset + UInt64(nodeOffset), count: 14)
            if header.allSatisfy({ $0 == 0xFF }) {
                continue
            }

            let leftPointer = header.readUInt16LE(at: 0)
            let rightPointer = header.readUInt16LE(at: 2)
            // XDVDFS tables may contain 0xFFFF-marked unused/padding slots.
            if leftPointer == 0xFFFF { continue }
            let sector = header.readUInt32LE(at: 4)
            let size = header.readUInt32LE(at: 8)
            let attributes = header[12]
            let nameLength = Int(header[13])
            guard nameLength > 0,
                  nameLength <= 255,
                  nodeOffset + 14 + nameLength <= Int(tableSize) else {
                throw XDVDFSError.invalidDirectory("A directory entry contains an invalid filename length.")
            }

            let rawNameData = try reader.read(
                at: tableOffset + UInt64(nodeOffset + 14),
                count: nameLength
            )
            let rawName = Self.decodeName(rawNameData)
            guard let name = Self.safeComponent(rawName) else {
                throw XDVDFSError.invalidDirectory("A directory entry contains an unsafe or empty filename.")
            }

            let fullPath = parentPath.isEmpty ? name : "\(parentPath)/\(name)"
            let isDirectory = (attributes & 0x10) != 0
            let dataOffset = try checkedOffsetOrThrow(
                base: partitionOffset,
                sector: sector,
                imageSize: reader.logicalSize,
                path: fullPath
            )

            if size > 0 {
                guard dataOffset <= reader.logicalSize,
                      UInt64(size) <= reader.logicalSize - dataOffset else {
                    throw XDVDFSError.invalidDirectory("The entry '\(fullPath)' points outside the image.")
                }
                contentEnd = max(contentEnd, dataOffset + UInt64(size))
            }

            entries.append(XDVDFSEntry(
                path: fullPath,
                name: name,
                sector: sector,
                size: size,
                attributes: attributes,
                isDirectory: isDirectory,
                dataOffset: dataOffset
            ))

            if isDirectory, size > 0 {
                try traverseDirectory(
                    reader: reader,
                    partitionOffset: partitionOffset,
                    tableOffset: dataOffset,
                    tableSize: size,
                    parentPath: fullPath,
                    depth: depth + 1,
                    entries: &entries,
                    globalEntryCount: &globalEntryCount,
                    visitedDirectoryOffsets: &visitedDirectoryOffsets,
                    contentEnd: &contentEnd
                )
            }

            // Pointers are stored as offsets in four-byte units. Zero and
            // 0xFFFF are both treated as absent child markers for compatibility.
            if rightPointer != 0, rightPointer != 0xFFFF {
                let child = Int(rightPointer) * 4
                guard child < Int(tableSize) else {
                    throw XDVDFSError.invalidDirectory("A right-child pointer is outside the directory table.")
                }
                stack.append(child)
            }
            if leftPointer != 0, leftPointer != 0xFFFF {
                let child = Int(leftPointer) * 4
                guard child < Int(tableSize) else {
                    throw XDVDFSError.invalidDirectory("A left-child pointer is outside the directory table.")
                }
                stack.append(child)
            }
        }
    }

    private func checkedOffset(base: UInt64, sector: UInt32, imageSize: UInt64) -> UInt64? {
        let (sectorBytes, sectorOverflow) = UInt64(sector).multipliedReportingOverflow(by: Self.sectorSize)
        guard !sectorOverflow else { return nil }
        let (offset, additionOverflow) = base.addingReportingOverflow(sectorBytes)
        guard !additionOverflow, offset <= imageSize else { return nil }
        return offset
    }

    private func checkedOffsetOrThrow(base: UInt64, sector: UInt32, imageSize: UInt64, path: String) throws -> UInt64 {
        guard let offset = checkedOffset(base: base, sector: sector, imageSize: imageSize) else {
            throw XDVDFSError.invalidDirectory("The entry '\(path)' contains an invalid sector offset.")
        }
        return offset
    }

    private static func decodeName(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        return String(decoding: data, as: UTF8.self)
    }

    private static func safeComponent(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return nil }
        let forbidden = CharacterSet(charactersIn: "/\\:\0")
        guard !trimmed.unicodeScalars.contains(where: {
            forbidden.contains($0) || CharacterSet.controlCharacters.contains($0)
        }) else { return nil }
        return trimmed
    }
}

enum XDVDFSError: LocalizedError {
    case unsupportedImage(String)
    case invalidDirectory(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedImage(let message), .invalidDirectory(let message): return message
        }
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset]) |
        (UInt32(self[offset + 1]) << 8) |
        (UInt32(self[offset + 2]) << 16) |
        (UInt32(self[offset + 3]) << 24)
    }
}
