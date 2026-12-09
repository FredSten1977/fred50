import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: Store
    @State private var code = ""
    @State private var wrong = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 20)
            Stamp(size: 96)
            Heading(text: "Hei! Skriv koden din", size: 28).multilineTextAlignment(.center)
            Text("Den 4-sifrede koden står i invitasjonen du fikk på SMS. Du trenger den bare denne ene gangen.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            HStack(spacing: 16) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().strokeBorder(Theme.ink, lineWidth: 1.5)
                        .background(Circle().fill(i < code.count ? Theme.ink : .clear))
                        .frame(width: 18, height: 18)
                }
            }
            .modifier(Shake(animatableData: wrong ? 1 : 0))
            if wrong { Text("Fant ingen gjest med den koden. Prøv igjen.").font(.footnote).foregroundStyle(Theme.red) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 22), count: 3), spacing: 14) {
                ForEach(["1","2","3","4","5","6","7","8","9","","0","⌫"], id: \.self) { k in
                    if k.isEmpty { Color.clear.frame(height: 64) } else {
                        Button { tap(k) } label: {
                            Text(k).font(.system(size: 26)).frame(width: 64, height: 64)
                                .background(k == "⌫" ? Color.clear : Theme.card)
                                .overlay(Circle().stroke(k == "⌫" ? .clear : Theme.line))
                                .clipShape(Circle())
                        }
                        .foregroundStyle(Theme.ink)
                        .accessibilityLabel(k == "⌫" ? "Slett" : k)
                    }
                }
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.cream.ignoresSafeArea())
    }

    private func tap(_ k: String) {
        wrong = false
        if k == "⌫" { if !code.isEmpty { code.removeLast() }; return }
        guard code.count < 4 else { return }
        code += k
        if code.count == 4 {
            let attempt = code
            Task {
                do {
                    if try await store.login(code: attempt) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } else {
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                        withAnimation(.default) { wrong = true }
                        code = ""
                    }
                } catch {
                    store.error = "Fikk ikke kontakt med serveren. Sjekk nettet og prøv igjen."
                    code = ""
                }
            }
        }
    }
}

struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 4), y: 0))
    }
}
