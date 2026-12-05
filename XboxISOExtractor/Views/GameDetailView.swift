import SwiftUI

struct GameDetailView: View {
    let game: GameRecord
    @ObservedObject var store: GameLibraryStore

    @State private var image: ParsedXDVDFSImage?
    @State private var loadError: String?
    @State private var searchText = ""
    @State private var filesOnly = false
    @State private var selectionMode = false
    @State private var selectedPaths = Set<String>()
    @State private var progress = 0.0
    @State private var isExtractingSelection = false
    @State private var exportedFolder: URL?
    @State private var showingFolderExporter = false
    @State private var extractionError: String?

    private var visibleEntries: [XDVDFSEntry] {
        guard let image else { return [] }
        return image.entries.filter { entry in
            (!filesOnly || !entry.isDirectory) &&
            (searchText.isEmpty || entry.path.localizedCaseInsensitiveContains(searchText))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                metadataPanel
                if let image {
                    browserHeader(image: image)
                    if selectionMode {
                        selectionToolbar
                    }
                    if visibleEntries.isEmpty {
                        Text("No matching files or folders.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.xboxMuted)
                            .frame(maxWidth: .infinity, minHeight: 90)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(visibleEntries) { entry in
                                entryRow(entry)
                                if entry.id != visibleEntries.last?.id {
                                    Divider().overlay(Color.xboxLine).padding(.leading, 44)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.xboxLine, lineWidth: 1))
                    }
                } else if let loadError {
                    Label(loadError, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 14))
                } else {
                    ProgressView("Scanning game filesystem…")
                        .tint(Color.xboxBright)
                        .foregroundStyle(Color.xboxMuted)
                        .frame(maxWidth: .infinity, minHeight: 140)
                }
            }
            .padding(18)
            .padding(.bottom, 24)
        }
        .xboxPageBackground()
        .navigationTitle("Game Explorer")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search game files")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selectionMode ? "Done" : "Select") {
                    selectionMode.toggle()
                    if !selectionMode { selectedPaths.removeAll() }
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.xboxBright)
                .disabled(image == nil)
            }
        }
        .task { await loadContents() }
        .sheet(isPresented: $showingFolderExporter) {
            if let exportedFolder {
                FolderExportPicker(folderURL: exportedFolder)
                    .ignoresSafeArea()
            }
        }
        .alert("Extraction failed", isPresented: Binding(
            get: { extractionError != nil },
            set: { if !$0 { extractionError = nil } }
        )) {
            Button("OK", role: .cancel) { extractionError = nil }
        } message: {
            Text(extractionError ?? "The selected files could not be extracted.")
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 11) {
            XboxGameArtwork(title: game.displayName, seed: game.displayName.hashValue, artworkURL: store.artworkURL(for: game))
                .frame(height: 168)
            Text(game.displayName)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            HStack(spacing: 7) {
                Label(game.sourceType.displayName, systemImage: game.sourceType == .discImage ? "opticaldisc" : "square.stack.3d.up")
                Text("•")
                Text(game.layoutName)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.xboxMuted)
        }
    }

    private var metadataPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                detailStat("\(game.fileCount)", label: "Files")
                detailStat("\(game.directoryCount)", label: "Folders")
                detailStat(ByteCountFormatter.string(fromByteCount: Int64(clamping: game.fileSize), countStyle: .file), label: "Image size")
            }
            Divider().overlay(Color.xboxLine)
            metadataLine("Title ID", value: game.titleID ?? "Not found")
            metadataLine("XEX version", value: game.version ?? "Not found")
            metadataLine("default.xex", value: game.hasDefaultXEX ? "Found" : "Not found")
        }
        .padding(14)
        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.xboxLine, lineWidth: 1))
    }

    private func browserHeader(image: ParsedXDVDFSImage) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            XboxSectionHeading(title: "Game files", detail: "\(image.fileEntries.count) files · \(image.directoryEntries.count) folders")
            HStack(spacing: 12) {
                Toggle("Files only", isOn: $filesOnly)
                    .font(.system(size: 11, weight: .medium))
                    .tint(Color.xboxBright)
                Spacer()
                Text(image.info.layoutName.uppercased())
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .tracking(0.7)
                    .foregroundStyle(Color.xboxBright)
            }
        }
    }

    private var selectionToolbar: some View {
        VStack(spacing: 10) {
            HStack {
                Text("\(selectedPaths.count) selected")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button("Clear") { selectedPaths.removeAll() }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.xboxBright)
            }
            if isExtractingSelection {
                ProgressView(value: progress)
                    .tint(Color.xboxBright)
                Text("Extracting selected items… \(Int(progress * 100))%")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.xboxMuted)
            } else {
                Button {
                    extractSelection()
                } label: {
                    Label("Extract Selected Items", systemImage: "arrow.down.to.line")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(XboxPrimaryButtonStyle())
                .disabled(selectedPaths.isEmpty)
            }
        }
        .padding(13)
        .background(Color.xboxPanelRaised, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.xboxLine, lineWidth: 1))
    }

    private func entryRow(_ entry: XDVDFSEntry) -> some View {
        Button {
            guard selectionMode else { return }
            if selectedPaths.contains(entry.path) {
                selectedPaths.remove(entry.path)
            } else {
                selectedPaths.insert(entry.path)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: entry))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(entry.isDirectory ? Color.xboxBright : Color.xboxMuted)
                    .frame(width: 30, height: 30)
                    .background(Color.xboxPanelRaised, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(entry.path)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color.xboxMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 3)
                if selectionMode {
                    Image(systemName: selectedPaths.contains(entry.path) ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(selectedPaths.contains(entry.path) ? Color.xboxBright : Color.xboxMuted)
                } else {
                    Text(entry.isDirectory ? "FOLDER" : ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.xboxMuted)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detailStat(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.xboxMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metadataLine(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.xboxMuted)
            Spacer()
            Text(value).foregroundStyle(.white).fontWeight(.semibold)
        }
        .font(.system(size: 11))
    }

    private func iconName(for entry: XDVDFSEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        if entry.isExecutable { return "app.fill" }
        switch entry.fileExtension {
        case "xbe", "xex": return "cpu.fill"
        case "png", "jpg", "jpeg", "dds", "tga": return "photo"
        case "wav", "mp3", "wma", "xma": return "waveform"
        case "xml", "ini", "cfg", "txt": return "doc.text"
        default: return "doc.fill"
        }
    }

    private func loadContents() async {
        do {
            image = try await store.loadImage(for: game)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func extractSelection() {
        guard !selectedPaths.isEmpty else { return }
        isExtractingSelection = true
        progress = 0
        extractionError = nil
        Task {
            do {
                let folder = try await store.extract(
                    game: game,
                    mode: .everything,
                    selectedPaths: selectedPaths
                ) { value in
                    Task { @MainActor in progress = value }
                }
                exportedFolder = folder
                showingFolderExporter = true
            } catch {
                extractionError = error.localizedDescription
            }
            isExtractingSelection = false
        }
    }
}
