import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var store: GameLibraryStore
    @State private var showDiscImporter = false
    @State private var showGODImporter = false
    @State private var searchText = ""
    @State private var importError: String?

    private var discTypes: [UTType] {
        [UTType(filenameExtension: "iso") ?? .data, UTType(filenameExtension: "xiso") ?? .data]
    }

    private var visibleGames: [GameRecord] {
        guard !searchText.isEmpty else { return store.games }
        return store.games.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText) ||
            ($0.titleID?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if store.isBusy {
                        HStack(spacing: 10) {
                            ProgressView().tint(Color.xboxBright)
                            Text("Importing and scanning files…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.xboxMuted)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if let status = store.statusMessage {
                        Text(status)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.xboxMuted)
                            .padding(.horizontal, 2)
                    }
                    if store.games.isEmpty {
                        emptyState
                    } else {
                        stats
                        XboxSectionHeading(title: "Your collection", detail: "\(visibleGames.count) games")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                            ForEach(Array(visibleGames.enumerated()), id: \.element.id) { index, game in
                                NavigationLink {
                                    GameDetailView(game: game, store: store)
                                } label: {
                                    gameCard(game, index: index)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.delete(game)
                                    } label: {
                                        Label("Remove from library", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .xboxPageBackground()
            .navigationBarHidden(true)
            .searchable(text: $searchText, prompt: "Search games or Title ID")
            .fileImporter(
                isPresented: $showDiscImporter,
                allowedContentTypes: discTypes,
                allowsMultipleSelection: true
            ) { result in
                handleDiscImport(result)
            }
            .fileImporter(
                isPresented: $showGODImporter,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let selectedFolder = urls.first else {
                        importError = "No folder was selected."
                        return
                    }
                    Task {
                        do { _ = try await store.importGODFolder(from: selectedFolder) }
                        catch { importError = error.localizedDescription }
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .alert("Import problem", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "The selected files could not be imported.")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            XboxBrandMark(size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text("XBOX DISC MANAGER")
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(1.8)
                    .foregroundStyle(Color.xboxBright)
                Text("My Games")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Browse, inspect and extract your game files")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.xboxMuted)
            }
            Spacer(minLength: 0)
            Menu {
                Button {
                    showDiscImporter = true
                } label: {
                    Label("Import ISO / XISO", systemImage: "opticaldisc")
                }
                Button {
                    showGODImporter = true
                } label: {
                    Label("Import Games on Demand folder", systemImage: "folder.badge.plus")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Color.xboxBright, in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(store.isBusy)
            .accessibilityLabel("Import a game")
        }
        .padding(.top, 8)
    }

    private var stats: some View {
        HStack(spacing: 9) {
            XboxStatTile(value: "\(store.games.count)", label: "Games")
            XboxStatTile(value: ByteCountFormatter.string(fromByteCount: Int64(clamping: store.totalLibraryBytes), countStyle: .file), label: "Library")
            XboxStatTile(value: "\(store.games.filter(\.hasDefaultXEX).count)", label: "XEX found")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(Color.xboxPanel).frame(width: 86, height: 86)
                Image(systemName: "opticaldisc.fill")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Color.xboxBright)
            }
            Text("Your library is empty")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("Import an Xbox ISO / XISO image or a Games on Demand folder. The app will scan its XDVDFS files and show the game contents.")
                .font(.system(size: 12))
                .foregroundStyle(Color.xboxMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Menu {
                Button("Import ISO / XISO") { showDiscImporter = true }
                Button("Import Games on Demand folder") { showGODImporter = true }
            } label: {
                Label("Import Game", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(XboxPrimaryButtonStyle())
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.xboxLine, lineWidth: 1))
        .padding(.top, 24)
    }

    private func gameCard(_ game: GameRecord, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            XboxGameArtwork(title: game.displayName, seed: index, artworkURL: store.artworkURL(for: game))
                .aspectRatio(1.12, contentMode: .fit)
            Text(game.displayName)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
            HStack(spacing: 4) {
                Circle().fill(Color.xboxBright).frame(width: 5, height: 5)
                Text(game.sourceType.displayName)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.xboxMuted)
                Spacer(minLength: 0)
                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: game.fileSize), countStyle: .file))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.xboxMuted)
            }
        }
        .padding(9)
        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.xboxLine, lineWidth: 1))
    }

    private func handleDiscImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            Task {
                for url in urls {
                    do { try await store.importDiscImage(from: url) }
                    catch {
                        importError = "\(url.lastPathComponent): \(error.localizedDescription)"
                        break
                    }
                }
            }
        }
    }
}
