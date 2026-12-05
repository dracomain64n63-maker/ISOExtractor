import SwiftUI
import UIKit

extension Color {
    static let xboxGreen = Color(red: 0.20, green: 0.82, blue: 0.34)
    static let xboxBright = Color(red: 0.31, green: 0.96, blue: 0.43)
    static let xboxBackground = Color(red: 0.035, green: 0.047, blue: 0.047)
    static let xboxPanel = Color(red: 0.075, green: 0.09, blue: 0.09)
    static let xboxPanelRaised = Color(red: 0.105, green: 0.125, blue: 0.12)
    static let xboxMuted = Color(red: 0.55, green: 0.61, blue: 0.58)
    static let xboxLine = Color.white.opacity(0.08)
}

struct XboxPageBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.xboxBackground.ignoresSafeArea())
    }
}

extension View {
    func xboxPageBackground() -> some View { modifier(XboxPageBackground()) }
}

struct XboxPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(Color.black)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(
                configuration.isPressed ? Color.xboxGreen.opacity(0.78) : Color.xboxBright,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

struct XboxSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(
                configuration.isPressed ? Color.xboxPanelRaised : Color.xboxPanel,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.xboxLine, lineWidth: 1))
    }
}

struct XboxBrandMark: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle().fill(Color.xboxBright)
            Text("X")
                .font(.system(size: size * 0.62, weight: .black, design: .rounded))
                .foregroundStyle(Color.black)
                .offset(y: -1)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Xbox themed app mark")
    }
}

struct XboxGameArtwork: View {
    let title: String
    let seed: Int
    var artworkURL: URL? = nil
    @State private var loadedArtwork: UIImage?

    private var colors: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.05, green: 0.28, blue: 0.16), Color(red: 0.06, green: 0.12, blue: 0.12)],
            [Color(red: 0.13, green: 0.24, blue: 0.32), Color(red: 0.05, green: 0.08, blue: 0.12)],
            [Color(red: 0.28, green: 0.20, blue: 0.09), Color(red: 0.10, green: 0.08, blue: 0.07)],
            [Color(red: 0.22, green: 0.12, blue: 0.20), Color(red: 0.07, green: 0.07, blue: 0.11)]
        ]
        return palettes[Int(seed.magnitude % UInt(palettes.count))]
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                if let loadedArtwork {
                    Image(uiImage: loadedArtwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.58)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                } else {
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle()
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        .frame(width: geometry.size.width * 0.82)
                        .offset(x: geometry.size.width * 0.34, y: -geometry.size.height * 0.25)
                    Circle()
                        .fill(Color.xboxBright.opacity(0.10))
                        .frame(width: geometry.size.width * 0.55)
                        .blur(radius: 12)
                        .offset(x: geometry.size.width * 0.48, y: -geometry.size.height * 0.32)
                }
                if loadedArtwork == nil {
                    XboxBrandMark(size: min(geometry.size.width * 0.23, 44))
                        .padding(12)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Spacer(minLength: 4)
                    if loadedArtwork == nil {
                        Text("XBOX 360")
                            .font(.system(size: 8, weight: .black, design: .rounded))
                            .tracking(2.1)
                            .foregroundStyle(Color.xboxBright)
                    }
                    Text(title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                }
                .padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .task(id: artworkURL) {
                guard let artworkURL else {
                    loadedArtwork = nil
                    return
                }
                let data = try? Data(contentsOf: artworkURL, options: .mappedIfSafe)
                loadedArtwork = data.flatMap(UIImage.init(data:))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Game artwork for \(title)")
    }
}

struct XboxSectionHeading: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .tracking(1.5)
                .foregroundStyle(Color.xboxMuted)
            Spacer()
            if let detail {
                Text(detail.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.7)
                    .foregroundStyle(Color.xboxGreen)
            }
        }
    }
}

struct XboxStatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(Color.xboxMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.xboxPanel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.xboxLine, lineWidth: 1))
    }
}
