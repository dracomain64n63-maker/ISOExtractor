import Foundation
#if canImport(ObjectiveC)
import ObjectiveC
#endif

private func withChunkMemoryPool<T>(_ body: () throws -> T) rethrows -> T {
    #if canImport(ObjectiveC)
    return try autoreleasepool(invoking: body)
    #else
    return try body()
    #endif
}

struct ExtractionService {
    private static let chunkSize = 1_048_576

    static func extract(
        reader: DiscImageReader,
        parsedImage: ParsedXDVDFSImage,
        gameName: String,
        mode: ExtractionMode,
        selectedPaths: Set<String> = [],
        exportsDirectory: URL,
        progress: @Sendable (Double) -> Void
    ) throws -> URL {
        let selectedEntries = selectedPaths.isEmpty
            ? entriesToExtract(from: parsedImage, mode: mode)
            : selectedEntries(from: parsedImage, paths: selectedPaths)
        guard !selectedEntries.isEmpty else { throw ExtractionError.nothingToExtract }

        let outputURL = uniqueDirectoryURL(in: exportsDirectory, name: gameName)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

        do {
            for entry in selectedEntries where entry.isDirectory {
                let directoryURL = destinationURL(for: entry.path, root: outputURL)
                try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            }

            let files = selectedEntries.filter { !$0.isDirectory }
            let totalBytes = files.reduce(UInt64(0)) { $0 + UInt64($1.size) }
            var completedBytes: UInt64 = 0
            var completedFiles = 0
            var lastProgressUpdate = ProcessInfo.processInfo.systemUptime

            func reportProgress(_ value: Double, force: Bool = false) {
                let now = ProcessInfo.processInfo.systemUptime
                guard force || now - lastProgressUpdate >= 0.25 else { return }
                lastProgressUpdate = now
                progress(value)
            }

            progress(0)
            for entry in files {
                let destination = destinationURL(for: entry.path, root: outputURL)
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                    throw ExtractionError.cannotCreateFile(entry.path)
                }

                let outputHandle = try FileHandle(forWritingTo: destination)
                do {
                    var remaining = UInt64(entry.size)
                    var sourceOffset = entry.dataOffset
                    while remaining > 0 {
                        let amount = Int(min(UInt64(Self.chunkSize), remaining))
                        let copied = try withChunkMemoryPool { () throws -> UInt64 in
                            let bytes = try reader.read(at: sourceOffset, count: amount)
                            guard !bytes.isEmpty else {
                                throw ExtractionError.sourceEndedEarly(entry.path)
                            }
                            try outputHandle.write(contentsOf: bytes)
                            return UInt64(bytes.count)
                        }
                        sourceOffset += copied
                        remaining -= copied
                        completedBytes += copied
                        reportProgress(totalBytes > 0 ? Double(completedBytes) / Double(totalBytes) : 0)
                    }
                    try outputHandle.close()
                } catch {
                    try? outputHandle.close()
                    throw error
                }

                completedFiles += 1
                if totalBytes == 0 {
                    reportProgress(Double(completedFiles) / Double(max(1, files.count)))
                }
            }

            reportProgress(1, force: true)
            return outputURL
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    static func exportXISO(
        reader: DiscImageReader,
        parsedImage: ParsedXDVDFSImage,
        gameName: String,
        outputDirectory: URL,
        progress: @Sendable (Double) -> Void
    ) throws -> URL {
        let start = parsedImage.info.partitionOffset
        let end = parsedImage.info.contentEndOffset
        guard end > start, end <= reader.logicalSize else {
            throw ExtractionError.invalidExportRange
        }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputURL = uniqueFileURL(
            in: outputDirectory,
            name: safeComponent(gameName),
            extension: "xiso"
        )
        guard FileManager.default.createFile(atPath: outputURL.path, contents: nil) else {
            throw ExtractionError.cannotCreateFile(outputURL.lastPathComponent)
        }

        let outputHandle = try FileHandle(forWritingTo: outputURL)
        do {
            var cursor = start
            let length = end - start
            var lastProgressUpdate = ProcessInfo.processInfo.systemUptime
            progress(0)
            while cursor < end {
                let amount = Int(min(UInt64(Self.chunkSize), end - cursor))
                let copied = try withChunkMemoryPool { () throws -> UInt64 in
                    let chunk = try reader.read(at: cursor, count: amount)
                    guard !chunk.isEmpty else {
                        throw ExtractionError.sourceEndedEarly("XISO export")
                    }
                    try outputHandle.write(contentsOf: chunk)
                    return UInt64(chunk.count)
                }
                cursor += copied
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastProgressUpdate >= 0.25 {
                    lastProgressUpdate = now
                    progress(Double(cursor - start) / Double(length))
                }
            }
            try outputHandle.close()
        } catch {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        progress(1)
        return outputURL
    }

    static func entriesToExtract(
        from image: ParsedXDVDFSImage,
        mode: ExtractionMode,
        selectedPaths: Set<String> = []
    ) -> [XDVDFSEntry] {
        switch mode {
        case .everything:
            return image.entries
        case .gameFiles:
            guard let executable = image.fileEntries.first(where: \.isExecutable) else {
                return image.entries
            }
            let parent = (executable.path as NSString).deletingLastPathComponent
            guard !parent.isEmpty else { return image.entries }
            let prefix = parent + "/"
            return image.entries.filter { $0.path == parent || $0.path.hasPrefix(prefix) }
        }
    }

    static func selectedEntries(
        from image: ParsedXDVDFSImage,
        paths: Set<String>
    ) -> [XDVDFSEntry] {
        guard !paths.isEmpty else { return [] }
        return image.entries.filter { entry in
            paths.contains(entry.path) || paths.contains(where: { path in
                entry.path.hasPrefix(path + "/")
            })
        }
    }

    private static func uniqueDirectoryURL(in directory: URL, name: String) -> URL {
        let base = safeComponent(name)
        var candidate = directory.appendingPathComponent(base, isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    private static func uniqueFileURL(in directory: URL, name: String, extension fileExtension: String) -> URL {
        let base = safeComponent(name)
        var candidate = directory.appendingPathComponent("\(base).\(fileExtension)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base)-\(suffix).\(fileExtension)")
            suffix += 1
        }
        return candidate
    }

    private static func destinationURL(for relativePath: String, root: URL) -> URL {
        let components = relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { safeComponent(String($0)) }
        return components.reduce(root) { $0.appendingPathComponent($1, isDirectory: false) }
    }

    private static func safeComponent(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:\0")
        let cleaned = value.unicodeScalars.map {
            forbidden.contains($0) || CharacterSet.controlCharacters.contains($0) ? "_" : String($0)
        }.joined()
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "." || trimmed == ".." ? "_" : trimmed
    }
}

enum ExtractionError: LocalizedError {
    case nothingToExtract
    case cannotCreateFile(String)
    case sourceEndedEarly(String)
    case invalidExportRange

    var errorDescription: String? {
        switch self {
        case .nothingToExtract:
            return "There are no files selected for extraction."
        case .cannotCreateFile(let name):
            return "Could not create '\(name)' in the output folder."
        case .sourceEndedEarly(let path):
            return "The source ended unexpectedly while reading '\(path)'."
        case .invalidExportRange:
            return "The image's game-partition range is invalid, so an XISO could not be created."
        }
    }
}
