import SwiftUI

struct ContentView: View {
    @StateObject private var store = GameLibraryStore()

    var body: some View {
        TabView {
            LibraryView(store: store)
                .tabItem { Label("Library", systemImage: "gamecontroller.fill") }
            ExtractionView(store: store)
                .tabItem { Label("Extract", systemImage: "archivebox.fill") }
            ConversionView(store: store)
                .tabItem { Label("Convert", systemImage: "arrow.triangle.2.circlepath") }
            SettingsView(store: store)
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
        }
        .tint(Color.xboxBright)
    }
}
