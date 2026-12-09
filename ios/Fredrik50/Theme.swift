import SwiftUI

enum Theme {
    static let cream = Color(red: 0.957, green: 0.941, blue: 0.910)   // #f4f0e8
    static let card = Color(red: 0.984, green: 0.976, blue: 0.961)    // #fbf9f5
    static let line = Color(red: 0.878, green: 0.835, blue: 0.765)    // #e0d5c3
    static let ink = Color(red: 0.184, green: 0.227, blue: 0.173)     // #2f3a2c
    static let muted = Color(red: 0.435, green: 0.416, blue: 0.361)   // #6f6a5c
    static let sand = Color(red: 0.804, green: 0.733, blue: 0.627)    // #cdbba0
    static let red = Color(red: 0.561, green: 0.055, blue: 0.055)     // #8f0e0e

    // Toner til 3D-flatene på Hjem (lys/skygge av de samme fargene).
    static let brown = Color(red: 0.420, green: 0.353, blue: 0.243)      // #6b5a3e
    static let paper = Color(red: 0.925, green: 0.898, blue: 0.847)      // #ece5d8
    static let paperDark = Color(red: 0.839, green: 0.784, blue: 0.686)  // #d6c8af
    static let oliveLight = Color(red: 0.239, green: 0.290, blue: 0.224) // #3d4a39
    static let oliveTile = Color(red: 0.290, green: 0.341, blue: 0.271)  // #4a5745
    static let oliveDark = Color(red: 0.145, green: 0.180, blue: 0.137)  // #252e23
    static let oliveDeep = Color(red: 0.114, green: 0.141, blue: 0.106)  // #1d241b
    static let redLight = Color(red: 0.659, green: 0.094, blue: 0.094)   // #a81818
    static let redDark = Color(red: 0.392, green: 0.035, blue: 0.035)    // #640909
    static let blush = Color(red: 0.941, green: 0.788, blue: 0.788)      // #f0c9c9

    static func title(_ size: CGFloat = 32) -> Font { .system(size: size, weight: .regular, design: .serif) }
}

struct Heading: View {
    let text: String
    var size: CGFloat = 32
    var body: some View {
        Text(text.uppercased())
            .font(Theme.title(size))
            .tracking(1)
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
    }
}
extension View { func card() -> some View { modifier(CardStyle()) } }

struct PrimaryButton: ButtonStyle {
    var color: Color = Theme.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.cream)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(color.opacity(configuration.isPressed ? 0.8 : 1))
    }
}

struct OutlineButton: ButtonStyle {
    var color: Color = Theme.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(Rectangle().stroke(color, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Screen<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Heading(text: title)
                content
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.cream.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
    }
}

/// Hver fane får én egen NavigationStack, og tastaturet får en «Ferdig»-knapp,
/// så tastaturet aldri blir liggende over fanemenyen.
struct TabRoot<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            content
                .toolbar(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Ferdig") { hideKeyboard() }
                    }
                }
        }
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct Stamp: View {
    var size: CGFloat = 92
    var body: some View {
        ZStack {
            Circle().stroke(Theme.ink, lineWidth: 1)
            Circle().stroke(Theme.ink, lineWidth: 0.8).padding(size * 0.2)
            Text("50").font(Theme.title(size * 0.3)).foregroundStyle(Theme.red)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Fredrik 50")
    }
}

/// Sepia "photo" placeholder in the café's black-and-white spirit.
struct PhotoTile: View {
    var seed: Int
    var body: some View {
        let tones: [Color] = [Theme.sand, Theme.muted, Theme.ink, Theme.red.opacity(0.7)]
        LinearGradient(colors: [Theme.line, tones[seed % tones.count]], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
