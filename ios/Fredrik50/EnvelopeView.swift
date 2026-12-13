import SwiftUI

struct EnvelopeView: View {
    @EnvironmentObject var store: Store
    @State private var open = false

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(spacing: 22) {
                Text("Du har fått post").font(.system(size: 14)).foregroundStyle(Theme.sand)
                Text("TIL \((store.guest?.name.components(separatedBy: " ").first ?? "deg").uppercased()), FRA FREDRIK")
                    .font(Theme.title(30)).tracking(1).foregroundStyle(Theme.cream).multilineTextAlignment(.center)
                if open { card.transition(.move(edge: .bottom).combined(with: .opacity)) } else { envelope }
            }
            .padding(24)
        }
    }

    private var envelope: some View {
        VStack(spacing: 18) {
            ZStack {
                Rectangle().fill(Theme.cream).frame(width: 320, height: 220)
                Path { p in p.move(to: .init(x: 0, y: 0)); p.addLine(to: .init(x: 160, y: 125)); p.addLine(to: .init(x: 320, y: 0)) }
                    .stroke(Theme.sand, lineWidth: 1).frame(width: 320, height: 220)
                Button {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { open = true }
                } label: {
                    Text("50").font(Theme.title(32)).foregroundStyle(Theme.cream)
                        .frame(width: 80, height: 80).background(Circle().fill(Theme.red)).shadow(radius: 6, y: 4)
                }
                .accessibilityLabel("Bryt seglet")
                .offset(y: 10)
            }
            Text("Trykk på seglet for å åpne").font(.system(size: 15)).foregroundStyle(Theme.sand)
        }
        .padding(.top, 30)
    }

    private var card: some View {
        VStack(spacing: 12) {
            Text("Velkommen til").font(.system(size: 13)).foregroundStyle(Theme.muted)
            Text("50").font(Theme.title(96)).foregroundStyle(Theme.red)
            Text("FREDRIKS JUBILEUMSFEST").font(Theme.title(22)).tracking(1)
            Rectangle().fill(Theme.line).frame(height: 1)
            Text("Lørdag 24. april kl. 17.00\nMøllefossen Café, Lilleakerveien 2 E\nAntrekk: mørk dress")
                .font(.system(size: 15)).multilineTextAlignment(.center).lineSpacing(4)
            Button("Åpne festen") { withAnimation { store.envelopeOpened = true } }
                .buttonStyle(PrimaryButton()).padding(.top, 6)
        }
        .foregroundStyle(Theme.ink)
        .padding(26)
        .background(Theme.cream)
    }
}
