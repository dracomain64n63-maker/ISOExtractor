import SwiftUI

struct ConversionView: View {
    @ObservedObject var store: GameLibraryStore
    @State private var selectedGameID: UUID?
    @State private var isConverting = false
    @State private var progress = 0.0
    @State private var outputURL: URL?
    @State private var showingFileExporter = false
    @State private var conversionError: String?

    private var selectedGame: GameRecord? {
        store.games.first { $0.id == selectedGameID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("XBOX FORMAT TOOLS")
                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                            .tracking(1.7)
                            .foregroundStyle(Color.xboxBright)
                        Text("Convert")
                            .font(.system(size: 29, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Create a clean XISO game-partition image from an imported ISO or Games on Demand package.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.xboxMuted)
                    }
                    .padding(.top, 8)

                    if store.games.isEmpty {
                        Text("Import a supported game in the Library tab to use conversion tools.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.xboxMuted)
                            .padding(15)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 14))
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

                        VStack(alignment: .leading, spacing: 12) {
                            XboxSectionHeading(title: "Available conversion")
                            HStack(spacing: 12) {
                                Image(systemName: "opticaldisc.fill")
                                    .font(.system(size: 23))
                                    .foregroundStyle(Color.xboxBright)
                                    .frame(width: 48, height: 48)
                                    .background(Color.xboxPanelRaised, in: RoundedRectangle(cornerRadius: 13))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Export as XISO")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                    Text("ISO / XISO → XISO game partition  •  GoD → XISO")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.xboxMuted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.xboxBright)
                            }
                            .padding(13)
                            .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.xboxGreen.opacity(0.45), lineWidth: 1))
                            Text("The exporter streams the game partition and trims trailing unused image space. It does not modify or run the game.")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.xboxMuted)
                        }

                        if isConverting {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Creating XISO")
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
                                beginConversion()
                            } label: {
                                Label("Create XISO", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(XboxPrimaryButtonStyle())
                            .disabled(selectedGame == nil)
                        }

                        if let outputURL {
                            VStack(alignment: .leading, spacing: 9) {
                                Label("XISO created", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Color.xboxBright)
                                Text(outputURL.lastPathComponent)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color.xboxMuted)
                                    .lineLimit(2)
                                Button {
                                    showingFileExporter = true
                                } label: {
                                    Label("Export XISO to Files", systemImage: "square.and.arrow.up")
                                }
                                .buttonStyle(XboxSecondaryButtonStyle())
                            }
                            .padding(14)
                            .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 15))
                        }
                    }

                    unsupportedFormats
                }
                .padding(18)
                .padding(.bottom, 24)
            }
            .xboxPageBackground()
            .navigationTitle("Convert")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if selectedGameID == nil { selectedGameID = store.games.first?.id }
            }
            .onChange(of: store.games) { _, games in
                if selectedGameID == nil || !games.contains(where: { $0.id == selectedGameID }) {
                    selectedGameID = games.first?.id
                }
            }
            .sheet(isPresented: $showingFileExporter) {
                if let outputURL {
                    FileExportPicker(fileURL: outputURL)
                        .ignoresSafeArea()
                }
            }
            .alert("Conversion failed", isPresented: Binding(
                get: { conversionError != nil },
                set: { if !$0 { conversionError = nil } }
            )) {
                Button("OK", role: .cancel) { conversionError = nil }
            } message: {
                Text(conversionError ?? "The selected image could not be converted.")
            }
        }
    }

    private var unsupportedFormats: some View {
        VStack(alignment: .leading, spacing: 10) {
            XboxSectionHeading(title: "Other XGDTool formats", detail: "Not yet implemented")
            Text("CCI, CSO, ZAR, ISO-to-GoD authoring, and extracted-folder-to-XISO authoring are not included in this dependency-free Swift build. They are shown here for clarity, not as working actions.")
                .font(.system(size: 10))
                .foregroundStyle(Color.xboxMuted)
            HStack(spacing: 7) {
                formatPill("CCI")
                formatPill("CSO")
                formatPill("ZAR")
                formatPill("ISO → GoD")
            }
        }
        .padding(14)
        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 15))
    }

    private func formatPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(Color.xboxMuted)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.xboxPanelRaised, in: Capsule())
    }

    private func beginConversion() {
        guard let game = selectedGame else { return }
        isConverting = true
        progress = 0
        outputURL = nil
        conversionError = nil
        Task {
            do {
                outputURL = try await store.createXISO(from: game) { value in
                    Task { @MainActor in progress = value }
                }
            } catch {
                conversionError = error.localizedDescription
            }
            isConverting = false
        }
    }
}
