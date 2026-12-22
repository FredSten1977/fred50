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

/// Overskrift i samme stil som Hjem: fet serif i vanlig skrift, ikke versaler.
struct Heading: View {
    let text: String
    var size: CGFloat = 32
    var body: some View {
        Text(text)
            .font(Theme.title(size).weight(size >= 24 ? .bold : .semibold))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Toppen av hver fane, som på Hjem: liten brun linje over, stor tittel og en preget «50».
struct ScreenHeader: View {
    let title: String
    var eyebrow: String?
    var eyebrowColor: Color = Theme.brown
    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                if let eyebrow {
                    Text(eyebrow.uppercased())
                        .font(.system(size: 12, weight: .semibold)).tracking(3)
                        .foregroundStyle(eyebrowColor)
                }
                Text(title).font(Theme.title(32).weight(.bold)).foregroundStyle(Theme.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            EmbossedFifty(size: 60)
        }
        .padding(.bottom, 6)
    }
}

// MARK: - 3D-flater (samme som på Hjem)

extension View {
    /// Lys kant øverst og mørk kant nederst, så flaten ser hevet ut.
    func bevel(cornerRadius: CGFloat, light: Double = 0.2, dark: Color = .black.opacity(0.3)) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(light), .clear, .clear, dark],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    /// Lyst, hevet kort i papirfarge.
    func bevelCard(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Theme.card, Theme.paper], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .bevel(cornerRadius: radius, light: 1, dark: Theme.paperDark)
            .shadow(color: Theme.ink.opacity(0.22), radius: 10, y: 8)
    }

    /// Mørkt, hevet kort i oliven, som invitasjonen på Hjem.
    func oliveCard(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Theme.cream)
            .background(LinearGradient(colors: [Theme.oliveLight, Theme.ink, Theme.oliveDark],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .bevel(cornerRadius: radius, light: 0.22, dark: .black.opacity(0.3))
            .shadow(color: Theme.oliveDark.opacity(0.55), radius: 12, y: 10)
    }

    /// Rødt, hevet kort, som Festlista-kortet på Hjem.
    func redCard(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Theme.cream)
            .background(LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .bevel(cornerRadius: radius, light: 0.25)
            .shadow(color: Theme.red.opacity(0.45), radius: 12, y: 10)
    }

    /// Tekstfelt: hvit flate med myke hjørner, som på Hjem.
    /// Bruk `fieldPrompt(_:)` som hjelpetekst, ellers blir den nesten usynlig.
    func field(padding: CGFloat = 12) -> some View {
        self.padding(padding)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
    }

    /// Lys, hevet knappeflate (for etiketter som ikke er en vanlig knapp, f.eks. bildevelgeren).
    func softButtonFace(color: Color = Theme.ink, minHeight: CGFloat = 44, radius: CGFloat = 14) -> some View {
        self.foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(LinearGradient(colors: [.white, Theme.paper], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .bevel(cornerRadius: radius, light: 1, dark: Theme.paperDark)
            .shadow(color: Theme.ink.opacity(0.18), radius: 5, y: 4)
    }

    func card() -> some View { bevelCard() }
}

/// Hevet, fylt knapp med bevel og skygge.
struct RaisedButton: ButtonStyle {
    var color: Color = Theme.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.cream)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .bevel(cornerRadius: 14, light: 0.25)
            .shadow(color: color.opacity(0.5), radius: configuration.isPressed ? 2 : 8,
                    y: configuration.isPressed ? 1 : 6)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

typealias PrimaryButton = RaisedButton

/// Lys, hevet knapp med farget tekst.
struct OutlineButton: ButtonStyle {
    var color: Color = Theme.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .softButtonFace(color: color)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// Valgknapp (år, liste, filter): hevet papir når den er av, oliven når den er valgt.
struct ChipButton: ButtonStyle {
    var on: Bool
    var minHeight: CGFloat = 40
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: minHeight)
            .foregroundStyle(on ? Theme.cream : Theme.ink)
            .background {
                Capsule().fill(on
                    ? LinearGradient(colors: [Theme.oliveTile, Theme.oliveLight], startPoint: .top, endPoint: .bottom)
                    : LinearGradient(colors: [.white, Theme.paper], startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: on ? [.white.opacity(0.18), .black.opacity(0.3)] : [.white, Theme.paperDark],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            }
            .shadow(color: Theme.ink.opacity(on ? 0.35 : 0.18), radius: 4, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Bryter med flere valg der en hevet «pute» glir mellom valgene, som Kommer/Kan ikke på Hjem.
struct SlidingPicker<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let o = options[i]
                let on = o.value == selection
                Button { selection = o.value } label: {
                    Text(o.label)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(on ? Theme.ink : Theme.sand)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if on {
                                Capsule()
                                    .fill(LinearGradient(colors: [.white, Theme.paper], startPoint: .top, endPoint: .bottom))
                                    .shadow(color: .black.opacity(0.5), radius: 5, y: 4)
                                    .matchedGeometryEffect(id: "pute", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(height: 50)
        .background {
            Capsule().fill(LinearGradient(colors: [Theme.oliveDeep, Theme.oliveDark], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().stroke(Color.black.opacity(0.45), lineWidth: 3).blur(radius: 3).offset(y: 2).mask(Capsule()))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .shadow(color: Theme.ink.opacity(0.2), radius: 6, y: 4)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selection)
    }
}

struct Screen<Content: View>: View {
    let title: String
    var eyebrow: String? = nil
    /// Golf-repair har egne farger (se Clinic i Golf.swift). Alle andre skjermer bruker standardverdiene.
    var background: Color = Theme.cream
    var eyebrowColor: Color = Theme.brown
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: title, eyebrow: eyebrow, eyebrowColor: eyebrowColor)
                content
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(background.ignoresSafeArea())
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

/// Hjelpetekst (placeholder) i tekstfelt. Systemets standardgrå er for svak på
/// den hvite flaten, særlig når telefonen står i mørk modus.
func fieldPrompt(_ text: String) -> Text {
    Text(text).foregroundStyle(Theme.muted)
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
