import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)
    var description: String {
        switch self { case .assertion(let message): return message }
    }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure.assertion(message) }
}

private func putUInt16LE(_ value: UInt16, into data: inout Data, at offset: Int) {
    data[offset] = UInt8(value & 0xFF)
    data[offset + 1] = UInt8((value >> 8) & 0xFF)
}

private func putUInt32LE(_ value: UInt32, into data: inout Data, at offset: Int) {
    for index in 0..<4 { data[offset + index] = UInt8((value >> (8 * index)) & 0xFF) }
}

private func putUInt32BE(_ value: UInt32, into data: inout Data, at offset: Int) {
    for index in 0..<4 { data[offset + index] = UInt8((value >> (8 * (3 - index))) & 0xFF) }
}

private func makeEntry(
    name: String,
    sector: UInt32,
    size: UInt32,
    attributes: UInt8 = 0,
    left: UInt16 = 0,
    right: UInt16 = 0
) -> Data {
    let nameData = Data(name.utf8)
    var entry = Data(repeating: 0, count: 14 + nameData.count)
    putUInt16LE(left, into: &entry, at: 0)
    putUInt16LE(right, into: &entry, at: 2)
    putUInt32LE(sector, into: &entry, at: 4)
    putUInt32LE(size, into: &entry, at: 8)
    entry[12] = attributes
    entry[13] = UInt8(nameData.count)
    entry.replaceSubrange(14..<(14 + nameData.count), with: nameData)
    return entry
}

private func makeSyntheticXISO(partitionBase: Int = 0) -> Data {
    let sectorSize = 2_048
    var image = Data(repeating: 0, count: partitionBase + 80 * sectorSize)
    let descriptorOffset = partitionBase + 0x1_0000
    let magic = Data("MICROSOFT*XBOX*MEDIA".utf8)
    image.replaceSubrange(descriptorOffset..<(descriptorOffset + magic.count), with: magic)
    image.replaceSubrange((descriptorOffset + 0x7EC)..<(descriptorOffset + 0x7EC + magic.count), with: magic)
    putUInt32LE(64, into: &image, at: descriptorOffset + 0x14)

    let executable = makeXEX()
    let readme = Data("INFO".utf8)
    let nestedDirectory = makeEntry(name: "default.xex", sector: 73, size: UInt32(executable.count))
    let paddedNested = nestedDirectory + Data(repeating: 0, count: 28 - nestedDirectory.count)
    let gameEntry = makeEntry(name: "game", sector: 70, size: UInt32(paddedNested.count), attributes: 0x10, right: 5)
    let readmeEntry = makeEntry(name: "readme.txt", sector: 72, size: UInt32(readme.count))
    let rootTable = gameEntry + Data(repeating: 0, count: 20 - gameEntry.count) + readmeEntry
    putUInt32LE(UInt32(rootTable.count), into: &image, at: descriptorOffset + 0x18)

    let rootOffset = partitionBase + 64 * sectorSize
    let gameDirectoryOffset = partitionBase + 70 * sectorSize
    let readmeOffset = partitionBase + 72 * sectorSize
    let executableOffset = partitionBase + 73 * sectorSize
    image.replaceSubrange(rootOffset..<(rootOffset + rootTable.count), with: rootTable)
    image.replaceSubrange(gameDirectoryOffset..<(gameDirectoryOffset + paddedNested.count), with: paddedNested)
    image.replaceSubrange(readmeOffset..<(readmeOffset + readme.count), with: readme)
    image.replaceSubrange(executableOffset..<(executableOffset + executable.count), with: executable)
    return image
}

private func makeOnePixelPNG() -> Data {
    Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pV8AAAAASUVORK5CYII=")!
}

private func makeSyntheticXDBF(icon: Data) -> Data {
    var xdbf = Data(repeating: 0, count: 24 + 18)
    xdbf.replaceSubrange(0..<4, with: Data("XDBF".utf8))
    putUInt32BE(0x0001_0000, into: &xdbf, at: 4)
    putUInt32BE(1, into: &xdbf, at: 8)   // Entry table capacity
    putUInt32BE(1, into: &xdbf, at: 12)  // Entries used
    putUInt32BE(0, into: &xdbf, at: 16)  // Free table capacity
    putUInt32BE(0, into: &xdbf, at: 20)  // Free entries used
    xdbf[24] = 0
    xdbf[25] = 2 // Image namespace
    for index in 0..<8 { xdbf[26 + index] = index == 6 ? 0x80 : 0 }
    putUInt32BE(0, into: &xdbf, at: 34)
    putUInt32BE(UInt32(icon.count), into: &xdbf, at: 38)
    xdbf.append(icon)
    return xdbf
}

private func makeXEX() -> Data {
    var xex = Data(repeating: 0, count: 0x60)
    xex.replaceSubrange(0..<4, with: Data("XEX2".utf8))
    putUInt32BE(1, into: &xex, at: 0x14)
    putUInt32BE(0x0004_0006, into: &xex, at: 0x18)
    putUInt32BE(0x40, into: &xex, at: 0x1C)
    putUInt32BE(0x1234_5678, into: &xex, at: 0x44)
    putUInt32BE(0x8765_4321, into: &xex, at: 0x48)
    putUInt32BE(0x4D53_07E6, into: &xex, at: 0x4C)
    xex.append(makeSyntheticXDBF(icon: makeOnePixelPNG()))
    return xex
}

private func write(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
}

private func testDiscImageParsingAndExtraction(root: URL) throws -> (URL, ParsedXDVDFSImage) {
    let imageURL = root.appendingPathComponent("test-disc.iso")
    let imageData = makeSyntheticXISO()
    try write(imageData, to: imageURL)

    let reader = try FileDiscImageReader(url: imageURL)
    let parsed = try XDVDFSParser().parse(reader: reader, sourceType: .discImage)
    try expect(parsed.info.layoutName == "Raw XISO", "Raw XISO layout detection failed")
    try expect(parsed.entries.count == 3, "Expected three directory entries (game, default.xex, readme.txt)")
    try expect(parsed.hasDefaultXEX, "default.xex was not discovered")
    try expect(parsed.fileEntries.contains(where: { $0.path == "readme.txt" }), "Root file was not discovered")

    let xexEntry = try parsed.fileEntries.first(where: \.isExecutable).unwrap("default.xex entry missing")
    let metadata = try XEXMetadataParser().parse(reader: reader, offset: xexEntry.dataOffset, size: xexEntry.size)
    try expect(metadata?.formattedTitleID == "4D5307E6", "XEX title ID parsing failed")
    try expect(metadata?.formattedVersion == "1.2.13398.120", "XEX version parsing failed")
    let artwork = GameArtworkExtractor().extract(reader: reader, parsedImage: parsed)
    try expect(artwork == makeOnePixelPNG(), "XEX XDBF title icon extraction failed")

    let outputRoot = root.appendingPathComponent("exports", isDirectory: true)
    let extracted = try ExtractionService.extract(
        reader: reader,
        parsedImage: parsed,
        gameName: "Test Game",
        mode: .everything,
        exportsDirectory: outputRoot,
        progress: { _ in }
    )
    let extractedXEX = extracted.appendingPathComponent("game/default.xex")
    let extractedReadme = extracted.appendingPathComponent("readme.txt")
    try expect(FileManager.default.fileExists(atPath: extractedXEX.path), "Nested default.xex was not extracted")
    let extractedReadmeData = try Data(contentsOf: extractedReadme)
    try expect(extractedReadmeData == Data("INFO".utf8), "Root file bytes were not preserved")

    let gameOnly = try ExtractionService.extract(
        reader: reader,
        parsedImage: parsed,
        gameName: "Game Only",
        mode: .gameFiles,
        exportsDirectory: outputRoot,
        progress: { _ in }
    )
    try expect(FileManager.default.fileExists(atPath: gameOnly.appendingPathComponent("game/default.xex").path), "Game-files mode omitted the executable")
    try expect(!FileManager.default.fileExists(atPath: gameOnly.appendingPathComponent("readme.txt").path), "Game-files mode included a root-level unrelated file")

    let xisoURL = try ExtractionService.exportXISO(
        reader: reader,
        parsedImage: parsed,
        gameName: "Round Trip",
        outputDirectory: outputRoot,
        progress: { _ in }
    )
    let roundTripReader = try FileDiscImageReader(url: xisoURL)
    let roundTrip = try XDVDFSParser().parse(reader: roundTripReader, sourceType: .discImage)
    try expect(roundTrip.hasDefaultXEX, "XISO export could not be parsed again")
    return (imageURL, parsed)
}


private func testXGD3PartitionLayout(root: URL) throws {
    let partitionBase = 0x0208_0000
    let imageURL = root.appendingPathComponent("test-xgd3.iso")
    try write(makeSyntheticXISO(partitionBase: partitionBase), to: imageURL)
    let reader = try FileDiscImageReader(url: imageURL)
    let parsed = try XDVDFSParser().parse(reader: reader, sourceType: .discImage)
    try expect(parsed.info.layoutName == "XGD3", "XGD3 game-partition offset detection failed")
    try expect(parsed.info.partitionOffset == UInt64(partitionBase), "XGD3 partition base was not preserved")

    let exported = try ExtractionService.exportXISO(
        reader: reader,
        parsedImage: parsed,
        gameName: "XGD3 Export",
        outputDirectory: root.appendingPathComponent("xgd3-exports"),
        progress: { _ in }
    )
    let exportedReader = try FileDiscImageReader(url: exported)
    let exportedImage = try XDVDFSParser().parse(reader: exportedReader, sourceType: .discImage)
    try expect(exportedImage.info.layoutName == "Raw XISO", "XGD3-to-XISO export did not rebase the partition")
    try expect(exportedImage.hasDefaultXEX, "XGD3-to-XISO export lost the game executable")
}

private func testLegacyGameRecordDecoding() throws {
    let legacy = GameRecord(
        displayName: "Compatibility Test",
        sourceFileName: "compatibility.iso",
        sourceRelativePath: "ISO/compatibility.iso",
        sourceType: .discImage,
        fileSize: 1_024,
        fileCount: 1,
        directoryCount: 0,
        hasDefaultXEX: true,
        layoutName: "Raw XISO"
    )
    let encoded = try JSONEncoder().encode(legacy)
    var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    object.removeValue(forKey: "artworkFileName")
    let oldFormat = try JSONSerialization.data(withJSONObject: object)
    let decoded = try JSONDecoder().decode(GameRecord.self, from: oldFormat)
    try expect(decoded.artworkFileName == nil, "Legacy library records did not decode without artwork metadata")
}

private func testGODPackageThumbnail(root: URL) throws {
    let png = makeOnePixelPNG()
    var header = Data(repeating: 0, count: 0x971A)
    header.replaceSubrange(0..<4, with: Data("LIVE".utf8))
    putUInt32BE(UInt32(png.count), into: &header, at: 0x1712)
    putUInt32BE(UInt32(png.count), into: &header, at: 0x1716)
    header.replaceSubrange(0x571A..<(0x571A + png.count), with: png)
    let headerURL = root.appendingPathComponent("thumbnail-package")
    try write(header, to: headerURL)

    let extracted = GameArtworkExtractor().extractPackageThumbnail(from: headerURL)
    try expect(extracted == png, "GOD title thumbnail extraction failed")
}

private func testGODReader(imageData: Data, root: URL) throws {
    let packageDirectory = root.appendingPathComponent("god-package", isDirectory: true)
    try FileManager.default.createDirectory(at: packageDirectory, withIntermediateDirectories: true)
    let headerURL = packageDirectory.appendingPathComponent("4D5307E6")
    let dataFolder = headerURL.appendingPathExtension("data")
    try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)

    var header = Data(repeating: 0, count: 0x400)
    header.replaceSubrange(0..<4, with: Data("LIVE".utf8))
    putUInt32BE(0x0000_7000, into: &header, at: 0x344)
    try write(header, to: headerURL)

    let marker = Data("SECOND-SUBPART".utf8)
    var logicalImage = imageData
    logicalImage.append(Data(repeating: 0xA5, count: Int(0xCC000) - logicalImage.count))
    logicalImage.append(marker)
    let secondSubpartHash = Data(repeating: 0x00, count: 0x1000)
    var dataPart = Data(repeating: 0x00, count: 0x2000) // master table + first subpart hash table
    dataPart.append(logicalImage.prefix(0xCC000))
    dataPart.append(secondSubpartHash)
    dataPart.append(logicalImage.suffix(from: 0xCC000))
    try write(dataPart, to: dataFolder.appendingPathComponent("Data0000"))

    let reader = try GODDiscImageReader(headerURL: headerURL)
    try expect(reader.logicalSize == UInt64(logicalImage.count), "GOD logical stream size is incorrect")
    let signature = try reader.read(at: 0x1_0000, count: 20)
    try expect(signature == Data("MICROSOFT*XBOX*MEDIA".utf8), "GOD logical offset mapping failed")
    let secondSubpart = try reader.read(at: 0xCC000, count: marker.count)
    try expect(secondSubpart == marker, "GOD subpart hash-gap mapping failed")
    let parsed = try XDVDFSParser().parse(reader: reader, sourceType: .gamesOnDemand)
    try expect(parsed.info.layoutName == "Games on Demand / SVOD", "GOD layout detection failed")
    try expect(parsed.hasDefaultXEX, "GOD XDVDFS listing did not find default.xex")
}


private final class PatternDiscImageReader: DiscImageReader {
    let logicalSize: UInt64

    init(logicalSize: UInt64) {
        self.logicalSize = logicalSize
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= logicalSize,
              UInt64(count) <= logicalSize - offset else {
            throw DiscReaderError.outOfBounds
        }
        return Data(repeating: 0xA7, count: count)
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValues: [Double] = []

    func append(_ value: Double) {
        lock.lock()
        storedValues.append(value)
        lock.unlock()
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return storedValues
    }
}

private func testLargeStreamingExtraction(root: URL) throws {
    let byteCount = UInt64(32 * 1_024 * 1_024)
    let reader = PatternDiscImageReader(logicalSize: byteCount)
    let image = ParsedXDVDFSImage(
        info: XDVDFSImageInfo(
            partitionOffset: 0,
            descriptorOffset: 0,
            rootSector: 0,
            rootSize: 0,
            layoutName: "Synthetic streaming image",
            imageSize: byteCount,
            contentEndOffset: byteCount
        ),
        entries: [XDVDFSEntry(
            path: "large-game-file.bin",
            name: "large-game-file.bin",
            sector: 0,
            size: UInt32(byteCount),
            attributes: 0,
            isDirectory: false,
            dataOffset: 0
        )]
    )
    let recorder = ProgressRecorder()
    let output = try ExtractionService.extract(
        reader: reader,
        parsedImage: image,
        gameName: "Streaming Test",
        mode: .everything,
        exportsDirectory: root.appendingPathComponent("streaming-exports"),
        progress: { recorder.append($0) }
    )

    let fileURL = output.appendingPathComponent("large-game-file.bin")
    let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
    try expect((attributes[.size] as? NSNumber)?.uint64Value == byteCount, "Large streaming extraction wrote an incorrect file size")

    let handle = try FileHandle(forReadingFrom: fileURL)
    defer { try? handle.close() }
    let firstBytes = try handle.read(upToCount: 16) ?? Data()
    try handle.seek(toOffset: byteCount - 16)
    let lastBytes = try handle.read(upToCount: 16) ?? Data()
    let expected = Data(repeating: 0xA7, count: 16)
    try expect(firstBytes == expected && lastBytes == expected, "Large streaming extraction corrupted file contents")

    let progress = recorder.values
    try expect(progress.first == 0 && progress.last == 1, "Extraction progress did not report its start and completion")
    try expect(progress.count < 20, "Extraction progress updates were not sufficiently throttled")
    try expect(zip(progress, progress.dropFirst()).allSatisfy { $0 <= $1 }, "Extraction progress moved backwards")
}

private func testMalformedImageRejected(root: URL) throws {
    let invalidURL = root.appendingPathComponent("invalid.iso")
    try write(Data(repeating: 0, count: 128 * 1_024), to: invalidURL)
    let reader = try FileDiscImageReader(url: invalidURL)
    do {
        _ = try XDVDFSParser().parse(reader: reader, sourceType: .discImage)
        throw TestFailure.assertion("Malformed image was unexpectedly accepted")
    } catch is XDVDFSError {
        // Expected.
    }
}


private func testUnsafePathRejected(root: URL) throws {
    let imageURL = root.appendingPathComponent("unsafe-path.iso")
    var image = makeSyntheticXISO()
    let descriptorOffset = 0x1_0000
    let rootOffset = 64 * 2_048
    let unsafe = makeEntry(name: "../outside", sector: 72, size: 4)
    image.replaceSubrange(rootOffset..<(rootOffset + unsafe.count), with: unsafe)
    putUInt32LE(UInt32(unsafe.count), into: &image, at: descriptorOffset + 0x18)
    try write(image, to: imageURL)
    let reader = try FileDiscImageReader(url: imageURL)
    do {
        _ = try XDVDFSParser().parse(reader: reader, sourceType: .discImage)
        throw TestFailure.assertion("Directory traversal path was unexpectedly accepted")
    } catch is XDVDFSError {
        // Expected: path sanitization rejects dot-dot path components.
    }
}

private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped {
        guard let value = self else { throw TestFailure.assertion(message) }
        return value
    }
}

@main
private struct CoreParserSmokeTests {
    static func main() throws {
        let testRoot = FileManager.default.temporaryDirectory.appendingPathComponent("XboxISOExtractor-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: testRoot) }

        let (isoURL, _) = try testDiscImageParsingAndExtraction(root: testRoot)
        let rawImage = try Data(contentsOf: isoURL)
        try testXGD3PartitionLayout(root: testRoot)
        try testGODReader(imageData: rawImage, root: testRoot)
        try testGODPackageThumbnail(root: testRoot)
        try testLegacyGameRecordDecoding()
        try testLargeStreamingExtraction(root: testRoot)
        try testMalformedImageRejected(root: testRoot)
        try testUnsafePathRejected(root: testRoot)
        print("PASS: raw XISO and XGD3 detection, nested XDVDFS listing, XEX metadata, full extraction, game-files extraction, XISO export/re-import, GOD hash-gap mapping, XEX XDBF title icon extraction, GOD package title thumbnail extraction, backward-compatible library decoding, 32 MiB bounded-memory streaming extraction, throttled monotonic progress, malformed-image rejection, and unsafe-path rejection")
    }
}
