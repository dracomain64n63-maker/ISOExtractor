import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: GameLibraryStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            XboxBrandMark(size: 36)
                            Text("Xbox ISO Extractor")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                        }
                        Text("An offline Xbox disc library, XDVDFS browser and extraction tool. It inspects game files; it does not run games.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.xboxMuted)
                    }
                    .padding(15)
                    .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        XboxSectionHeading(title: "Library")
                        settingsLine("Imported games", value: "\(store.games.count)")
                        settingsLine("Stored image data", value: ByteCountFormatter.string(fromByteCount: Int64(clamping: store.totalLibraryBytes), countStyle: .file))
                        settingsLine("Extraction folder", value: "On My iPhone / Extracted Games")
                    }
                    .padding(14)
                    .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 15))

                    VStack(alignment: .leading, spacing: 10) {
                        XboxSectionHeading(title: "Supported in this build")
                        supportRow("Raw XISO / ISO XDVDFS", yes: true)
                        supportRow("Common XGD1, XGD2 and XGD3 layouts", yes: true)
                        supportRow("Xbox 360 Games on Demand (SVOD) read and extract", yes: true)
                        supportRow("Full filesystem extraction", yes: true)
                        supportRow("Game-folder extraction using default.xex", yes: true)
                        supportRow("Selective file and folder extraction", yes: true)
                        supportRow("XEX execution metadata / Title ID", yes: true)
                        supportRow("XISO game-partition export", yes: true)
                    }
                    .padding(14)
                    .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 15))

                    VStack(alignment: .leading, spacing: 10) {
                        XboxSectionHeading(title: "Not included yet")
                        supportRow("ISO → GoD authoring", yes: false)
                        supportRow("GoD package writing / rebuilding", yes: false)
                        supportRow("CCI / CSO / ZAR containers", yes: false)
                        supportRow("Extracted folder → XISO authoring", yes: false)
                        supportRow("Online title database / downloaded artwork", yes: false)
                    }
                    .padding(14)
                    .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 15))

                    Text("All file reading and extraction is performed on the iPhone. No analytics, telemetry, online artwork requests or game execution are included. Only Apple system frameworks are used by the app.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.xboxMuted)
                        .padding(.horizontal, 2)
                }
                .padding(18)
                .padding(.bottom, 24)
            }
            .xboxPageBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func settingsLine(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.xboxMuted)
            Spacer()
            Text(value).foregroundStyle(.white).fontWeight(.semibold)
        }
        .font(.system(size: 11))
    }

    private func supportRow(_ title: String, yes: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: yes ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(yes ? Color.xboxBright : Color.xboxMuted)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(yes ? .white : Color.xboxMuted)
            Spacer(minLength: 0)
        }
    }
}
