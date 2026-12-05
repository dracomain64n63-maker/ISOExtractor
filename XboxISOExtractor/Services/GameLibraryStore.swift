import Foundation
import Combine
import UIKit

@MainActor
final class GameLibraryStore: ObservableObject {
    @Published private(set) var games: [GameRecord] = []
    @Published var isBusy = false
    @Published var statusMessage: String?

    private let fileManager = FileManager.default
    private let rootDirectory: URL
    private let sourceDirectory: URL
    private let isoDirectory: URL
    private let godDirectory: URL
    private let exportsDirectory: URL
    private let artworkDirectory: URL
    private let indexURL: URL

    init() {
        let manager = FileManager.default
        let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        rootDirectory = support.appendingPathComponent("XboxISOExtractor", isDirectory: true)
        sourceDirectory = rootDirectory.appendingPathComponent("Sources", isDirectory: true)
        isoDirectory = sourceDirectory.appendingPathComponent("ISO", isDirectory: true)
        godDirectory = sourceDirectory.appendingPathComponent("GOD", isDirectory: true)
        exportsDirectory = manager.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Extracted Games", isDirectory: true)
        artworkDirectory = rootDirectory.appendingPathComponent("Artwork", isDirectory: true)
        indexURL = rootDirectory.appendingPathComponent("library.json")

        do {
            try manager.createDirectory(at: isoDirectory, withIntermediateDirectories: true)
            try manager.createDirectory(at: godDirectory, withIntermediateDirectories: true)
            try manager.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
            try manager.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
            loadIndex()
            removeMissingRecords()
            Task { await populateMissingArtwork() }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func importDiscImage(from sourceURL: URL) async throws {
        let access = sourceURL.startAccessingSecurityScopedResource()
        defer { if access { sourceURL.stopAccessingSecurityScopedResource() } }
        isBusy = true
        defer { isBusy = false }

        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "iso" || ext == "xiso" else {
            throw LibraryError.unsupportedExtension(sourceURL.pathExtension)
        }

        let destination = uniqueDestination(in: isoDirectory, originalName: sourceURL.lastPathComponent)
        do {
            try fileManager.copyItem(at: sourceURL, to: destination)
            let (parsed, artworkData) = try await Task.detached(priority: .userInitiated) {
                let reader = try FileDiscImageReader(url: destination)
                let parsed = try XDVDFSParser().parse(reader: reader, sourceType: .discImage)
                let artwork = GameArtworkExtractor().extract(reader: reader, parsedImage: parsed)
                return (parsed, artwork)
            }.value
            let reader = try FileDiscImageReader(url: destination)
            let record = try makeRecord(
                sourceURL: destination,
                sourceRelativePath: "ISO/\(destination.lastPathComponent)",
                sourceType: .discImage,
                displayName: sourceURL.deletingPathExtension().lastPathComponent,
                parsedImage: parsed,
                reader: reader,
                artworkData: artworkData
            )
            games.insert(record, at: 0)
            try saveIndex()
            statusMessage = "Imported \(record.displayName)."
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    func importGODFolder(from selectedFolder: URL) async throws -> Int {
        let access = selectedFolder.startAccessingSecurityScopedResource()
        defer { if access { selectedFolder.stopAccessingSecurityScopedResource() } }
        isBusy = true
        defer { isBusy = false }

        let packages = try Self.findGODPackages(in: selectedFolder)
        guard !packages.isEmpty else { throw LibraryError.noGODPackages }

        var importedCount = 0
        var failures: [String] = []
        for package in packages {
            let idFolder = godDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try fileManager.createDirectory(at: idFolder, withIntermediateDirectories: true)
                let headerDestination = idFolder.appendingPathComponent(package.header.lastPathComponent)
                let dataDestination = idFolder.appendingPathComponent(package.dataFolder.lastPathComponent)
                try fileManager.copyItem(at: package.header, to: headerDestination)
                try fileManager.copyItem(at: package.dataFolder, to: dataDestination)

                let (parsed, xexArtworkData) = try await Task.detached(priority: .utility) {
                    let reader = try GODDiscImageReader(headerURL: headerDestination)
                    let parsed = try XDVDFSParser().parse(reader: reader, sourceType: .gamesOnDemand)
                    let artwork = GameArtworkExtractor().extract(reader: reader, parsedImage: parsed)
                    return (parsed, artwork)
                }.value
                let artworkData = GameArtworkExtractor().extractPackageThumbnail(from: headerDestination) ?? xexArtworkData
                let reader = try GODDiscImageReader(headerURL: headerDestination)
                let record = try makeRecord(
                    sourceURL: headerDestination,
                    sourceRelativePath: "GOD/\(idFolder.lastPathComponent)/\(headerDestination.lastPathComponent)",
                    sourceType: .gamesOnDemand,
                    displayName: package.header.lastPathComponent,
                    parsedImage: parsed,
                    reader: reader,
                    artworkData: artworkData
                )
                games.insert(record, at: 0)
                importedCount += 1
            } catch {
                try? fileManager.removeItem(at: idFolder)
                failures.append("\(package.header.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if importedCount > 0 { try saveIndex() }
        if importedCount == 0 {
            throw LibraryError.godImportFailed(failures.joined(separator: "\n"))
        }
        statusMessage = failures.isEmpty
            ? "Imported \(importedCount) Games on Demand package(s)."
            : "Imported \(importedCount) package(s). Some packages were skipped: \(failures.joined(separator: "; "))"
        return importedCount
    }

    func loadImage(for game: GameRecord) async throws -> ParsedXDVDFSImage {
        let sourceRoot = sourceDirectory
        return try await Task.detached(priority: .userInitiated) {
            let reader = try Self.makeReader(for: game, sourceRoot: sourceRoot)
            return try XDVDFSParser().parse(reader: reader, sourceType: game.sourceType)
        }.value
    }

    func extract(
        game: GameRecord,
        mode: ExtractionMode,
        selectedPaths: Set<String> = [],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let sourceRoot = sourceDirectory
        let destination = exportsDirectory
        return try await Task.detached(priority: .userInitiated) {
            let reader = try Self.makeReader(for: game, sourceRoot: sourceRoot)
            let parsed = try XDVDFSParser().parse(reader: reader, sourceType: game.sourceType)
            return try ExtractionService.extract(
                reader: reader,
                parsedImage: parsed,
                gameName: game.displayName,
                mode: mode,
                selectedPaths: selectedPaths,
                exportsDirectory: destination,
                progress: progress
            )
        }.value
    }

    func createXISO(
        from game: GameRecord,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let sourceRoot = sourceDirectory
        let destination = exportsDirectory
        return try await Task.detached(priority: .userInitiated) {
            let reader = try Self.makeReader(for: game, sourceRoot: sourceRoot)
            let parsed = try XDVDFSParser().parse(reader: reader, sourceType: game.sourceType)
            return try ExtractionService.exportXISO(
                reader: reader,
                parsedImage: parsed,
                gameName: game.displayName,
                outputDirectory: destination,
                progress: progress
            )
        }.value
    }

    func delete(_ game: GameRecord) {
        let sourceURL = sourceURL(for: game)
        if let artworkFileName = game.artworkFileName {
            try? fileManager.removeItem(at: artworkDirectory.appendingPathComponent(artworkFileName))
        }
        try? fileManager.removeItem(at: sourceURL)
        if game.sourceType == .gamesOnDemand {
            try? fileManager.removeItem(at: sourceURL.appendingPathExtension("data"))
            try? fileManager.removeItem(at: sourceURL.deletingLastPathComponent())
        }
        games.removeAll { $0.id == game.id }
        try? saveIndex()
    }

    var totalLibraryBytes: UInt64 {
        games.reduce(UInt64(0)) { $0 + $1.fileSize }
    }

    var extractedGamesDirectory: URL { exportsDirectory }

    func artworkURL(for game: GameRecord) -> URL? {
        guard let name = game.artworkFileName else { return nil }
        let url = artworkDirectory.appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    private func makeRecord(
        sourceURL: URL,
        sourceRelativePath: String,
        sourceType: GameSourceType,
        displayName: String,
        parsedImage: ParsedXDVDFSImage,
        reader: DiscImageReader,
        artworkData: Data?
    ) throws -> GameRecord {
        let executable = parsedImage.fileEntries.first(where: \.isExecutable)
        let metadata: XEXMetadata?
        if let executable {
            metadata = try? XEXMetadataParser().parse(
                reader: reader,
                offset: executable.dataOffset,
                size: executable.size
            )
        } else {
            metadata = nil
        }

        let fileSize: UInt64
        if sourceType == .discImage {
            fileSize = reader.logicalSize
        } else {
            let headerSize = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init) ?? 0
            let dataFolder = sourceURL.appendingPathExtension("data")
            let dataSize = Self.directorySize(at: dataFolder)
            fileSize = headerSize + dataSize
        }

        let recordID = UUID()
        let artworkFileName = cacheArtwork(artworkData, for: recordID)

        return GameRecord(
            id: recordID,
            displayName: Self.cleanedDisplayName(displayName),
            sourceFileName: sourceURL.lastPathComponent,
            sourceRelativePath: sourceRelativePath,
            sourceType: sourceType,
            fileSize: fileSize,
            titleID: metadata?.formattedTitleID,
            version: metadata?.formattedVersion,
            fileCount: parsedImage.fileEntries.count,
            directoryCount: parsedImage.directoryEntries.count,
            hasDefaultXEX: parsedImage.hasDefaultXEX,
            layoutName: parsedImage.info.layoutName,
            artworkFileName: artworkFileName
        )
    }

    private func cacheArtwork(_ data: Data?, for id: UUID) -> String? {
        guard let data, data.count <= 8 * 1_024 * 1_024,
              let image = UIImage(data: data),
              image.size.width >= 48, image.size.height >= 48,
              let pngData = image.pngData() else { return nil }
        let fileName = "\(id.uuidString).png"
        let destination = artworkDirectory.appendingPathComponent(fileName)
        do {
            try pngData.write(to: destination, options: .atomic)
            return fileName
        } catch {
            return nil
        }
    }

    private func populateMissingArtwork() async {
        let pending = games.filter { $0.artworkFileName == nil }
        guard !pending.isEmpty else { return }

        var changed = false
        for game in pending {
            let sourceRoot = sourceDirectory
            let artworkData: Data?
            do {
                artworkData = try await Task.detached(priority: .utility) {
                    let gameURL = sourceRoot.appendingPathComponent(game.sourceRelativePath)
                    if game.sourceType == .gamesOnDemand,
                       let packageArtwork = GameArtworkExtractor().extractPackageThumbnail(from: gameURL) {
                        return packageArtwork
                    }
                    let reader = try Self.makeReader(for: game, sourceRoot: sourceRoot)
                    let parsed = try XDVDFSParser().parse(reader: reader, sourceType: game.sourceType)
                    return GameArtworkExtractor().extract(reader: reader, parsedImage: parsed)
                }.value
            } catch {
                artworkData = nil
            }

            guard let fileName = cacheArtwork(artworkData, for: game.id),
                  let index = games.firstIndex(where: { $0.id == game.id }) else { continue }
            games[index].artworkFileName = fileName
            changed = true
        }
        if changed { try? saveIndex() }
    }

    private func sourceURL(for game: GameRecord) -> URL {
        sourceDirectory.appendingPathComponent(game.sourceRelativePath)
    }

    nonisolated private static func makeReader(for game: GameRecord, sourceRoot: URL) throws -> DiscImageReader {
        let url = sourceRoot.appendingPathComponent(game.sourceRelativePath)
        switch game.sourceType {
        case .discImage:
            return try FileDiscImageReader(url: url)
        case .gamesOnDemand:
            return try GODDiscImageReader(headerURL: url)
        }
    }

    private func uniqueDestination(in directory: URL, originalName: String) -> URL {
        let cleaned = Self.safeFilename(originalName)
        let base = (cleaned as NSString).deletingPathExtension
        let ext = (cleaned as NSString).pathExtension
        var candidate = directory.appendingPathComponent(cleaned)
        var index = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        do {
            games = try JSONDecoder().decode([GameRecord].self, from: data)
        } catch {
            games = []
            statusMessage = "The saved game library index could not be read and was reset. Source files were left untouched."
        }
    }

    private func removeMissingRecords() {
        let valid = games.filter { fileManager.fileExists(atPath: sourceURL(for: $0).path) }
        if valid.count != games.count {
            games = valid
            try? saveIndex()
        }
    }

    private func saveIndex() throws {
        let data = try JSONEncoder().encode(games)
        try data.write(to: indexURL, options: .atomic)
    }

    private static func findGODPackages(in root: URL) throws -> [(header: URL, dataFolder: URL)] {
        var candidates: [URL] = []
        if root.lastPathComponent.lowercased().hasSuffix(".data") {
            candidates.append(root)
        } else {
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            while let url = enumerator?.nextObject() as? URL {
                if url.lastPathComponent.lowercased().hasSuffix(".data") {
                    candidates.append(url)
                    enumerator?.skipDescendants()
                }
            }
        }

        var output: [(header: URL, dataFolder: URL)] = []
        var seen = Set<String>()
        for dataFolder in candidates {
            let stem = String(dataFolder.lastPathComponent.dropLast(5))
            let header = dataFolder.deletingLastPathComponent().appendingPathComponent(stem)
            guard FileManager.default.fileExists(atPath: header.path) else { continue }
            let key = header.standardizedFileURL.path
            guard seen.insert(key).inserted else { continue }
            // Validate the pair and the package header before copying it into the library.
            _ = try GODDiscImageReader(headerURL: header)
            output.append((header, dataFolder))
        }
        return output
    }

    private static func directorySize(at directory: URL) -> UInt64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: UInt64 = 0
        while let url = enumerator.nextObject() as? URL {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += UInt64(size)
            }
        }
        return total
    }

    private static func cleanedDisplayName(_ value: String) -> String {
        let stripped = value.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Xbox Game" : stripped
    }

    private static func safeFilename(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:\0")
        let cleaned = value.unicodeScalars.map {
            forbidden.contains($0) || CharacterSet.controlCharacters.contains($0) ? "_" : String($0)
        }.joined()
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "." || trimmed == ".." ? "Xbox-Game.iso" : trimmed
    }
}

enum LibraryError: LocalizedError {
    case unsupportedExtension(String)
    case noGODPackages
    case godImportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedExtension(let ext):
            return "Unsupported file extension '.\(ext)'. Choose an .iso or .xiso file."
        case .noGODPackages:
            return "No valid Games on Demand packages were found. Select the 00007000 folder or a parent folder containing the game package and its matching .data folder."
        case .godImportFailed(let details):
            return "No Games on Demand packages could be imported.\n\(details)"
        }
    }
}
