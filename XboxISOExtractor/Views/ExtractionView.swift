import SwiftUI

struct ExtractionView: View {
    @ObservedObject var store: GameLibraryStore
    @State private var selectedGameID: UUID?
    @State private var mode: ExtractionMode = .everything
    @State private var isExtracting = false
    @State private var progress = 0.0
    @State private var exportedFolder: URL?
    @State private var showingFolderExporter = false
    @State private var extractionError: String?

    private var selectedGame: GameRecord? {
        store.games.first { $0.id == selectedGameID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    titleBlock
                    if store.games.isEmpty {
                        emptyState
                    } else {
                        VStack(alignment: .leading, spacing: 9) {
                            XboxSectionHeading(title: "Source game")
                            Picker("Game", selection: $selectedGameID) {
                                ForEach(store.games) { game in
                                    Text(game.displayName).tag(Optional(game.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(.white)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 13))
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            XboxSectionHeading(title: "Extraction mode")
                            ForEach(ExtractionMode.allCases) { option in
                                Button {
                                    mode = option
                                } label: {
                                    HStack(spacing: 11) {
                                        Image(systemName: mode == option ? "largecircle.fill.circle" : "circle")
                                            .font(.system(size: 18))
                                            .foregroundStyle(mode == option ? Color.xboxBright : Color.xboxMuted)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(option.title)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(.white)
                                            Text(option.subtitle)
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.xboxMuted)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer()
                                    }
                                    .padding(13)
                                    .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 13))
                                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(mode == option ? Color.xboxGreen.opacity(0.65) : Color.xboxLine, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if isExtracting {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Extracting game files")
                                    Spacer()
                                    Text("\(Int(progress * 100))%")
                                        .monospacedDigit()
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                ProgressView(value: progress).tint(Color.xboxBright)
                            }
                            .padding(14)
                            .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 14))
                        } else {
                            Button {
                                beginExtraction()
                            } label: {
                                Label("Start Extraction", systemImage: "arrow.down.to.line")
                            }
                            .buttonStyle(XboxPrimaryButtonStyle())
                            .disabled(selectedGame == nil)
                        }
                        if let exportedFolder {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Extraction complete", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Color.xboxBright)
                                Text(exportedFolder.lastPathComponent)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.xboxMuted)
                                Button {
                                    showingFolderExporter = true
                                } label: {
                                    Label("Export Folder to Files", systemImage: "folder.badge.plus")
                                }
                                .buttonStyle(XboxSecondaryButtonStyle())
                            }
                            .padding(14)
                            .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 15))
                        }
                    }
                }
                .padding(18)
                .padding(.bottom, 24)
            }
            .xboxPageBackground()
            .navigationTitle("Extract")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if selectedGameID == nil { selectedGameID = store.games.first?.id }
            }
            .onChange(of: store.games) { _, games in
                if selectedGameID == nil || !games.contains(where: { $0.id == selectedGameID }) {
                    selectedGameID = games.first?.id
                }
            }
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
                Text(extractionError ?? "The selected game could not be extracted.")
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("XBOX FILE EXTRACTION")
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .tracking(1.7)
                .foregroundStyle(Color.xboxBright)
            Text("Extract Games")
                .font(.system(size: 29, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("Copy the complete XDVDFS filesystem or focus on the folder containing default.xex.")
                .font(.system(size: 12))
                .foregroundStyle(Color.xboxMuted)
        }
        .padding(.top, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "archivebox")
                .font(.system(size: 33))
                .foregroundStyle(Color.xboxBright)
            Text("Nothing to extract yet")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("Import an ISO, XISO or Games on Demand folder in the Library tab first.")
                .font(.system(size: 11))
                .foregroundStyle(Color.xboxMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 18))
    }

    private func beginExtraction() {
        guard let game = selectedGame else { return }
        isExtracting = true
        progress = 0
        exportedFolder = nil
        extractionError = nil
        Task {
            do {
                let folder = try await store.extract(game: game, mode: mode) { value in
                    Task { @MainActor in progress = value }
                }
                exportedFolder = folder
            } catch {
                extractionError = error.localizedDescription
            }
            isExtracting = false
        }
    }
}
