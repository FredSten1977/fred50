import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var declineText = ""
    @State private var askDecline = false

    var body: some View {
        Screen(title: "Fredrik fyller 50") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Lørdag 24. april kl. 17 · Møllefossen Café").font(.system(size: 15))
                Text("Hei \(store.guest?.name ?? "")\(store.guest?.plusOne == true ? " (+1)" : "")! Kommer du?")
                    .font(.system(size: 14)).opacity(0.85)
                HStack(spacing: 8) {
                    rsvpButton("Jeg kommer!", .coming)
                    rsvpButton("Kanskje", .maybe)
                    rsvpButton("Kan ikke", .declined)
                }
            }
            .padding(18)
            .foregroundStyle(Theme.cream)
            .background(Theme.ink)

            if askDecline {
                VStack(alignment: .leading, spacing: 10) {
                    Text("SYND DU IKKE KAN KOMME").font(Theme.title(20)).tracking(1)
                    Text("For å melde deg av må du sende Fredrik en melding. Den går bare til ham.")
                        .font(.system(size: 14)).foregroundStyle(Theme.muted)
                    TextField("Melding til Fredrik (påkrevd)", text: $declineText, axis: .vertical)
                        .lineLimit(3...6).padding(10).background(Color.white).overlay(Rectangle().stroke(Theme.line))
                    Button("Send og meld meg av") {
                        store.decline(message: declineText)
                        askDecline = false
                    }
                    .buttonStyle(PrimaryButton(color: Theme.red))
                    .disabled(declineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(declineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                    Button("Avbryt") { askDecline = false }.font(.system(size: 14)).foregroundStyle(Theme.muted)
                }
                .card()
            } else if store.rsvp == .declined {
                Text("Du er meldt av, og Fredrik har fått meldingen din. Ombestemmer du deg, trykker du «Jeg kommer!».")
                    .font(.system(size: 15)).card()
            }

            HStack(spacing: 10) {
                Text("38 kommer · 6 kanskje").font(.system(size: 14, weight: .semibold))
                Spacer()
            }

            Button { store.selectedTab = .songs } label: {
                HStack(spacing: 12) {
                    Image(systemName: "music.note").font(.title2)
                    VStack(alignment: .leading) {
                        Text("Festlista").font(.system(size: 13)).opacity(0.85)
                        Text("Ønsk deg en sang til festen").font(.system(size: 15, weight: .semibold))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .padding(14).foregroundStyle(Theme.cream).background(Theme.red)
            }

            Heading(text: "Bildeveggen", size: 18)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(0..<6, id: \.self) { i in PhotoTile(seed: i).aspectRatio(1, contentMode: .fit) }
            }
            Button("Logg ut (kun for testing)") { store.logout() }
                .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 10)
        }
    }

    private func rsvpButton(_ label: String, _ value: RSVP) -> some View {
        let on = store.rsvp == value && !(value == .declined && askDecline)
        return Button(label) {
            if value == .declined { if store.rsvp != .declined { askDecline = true } }
            else { askDecline = false; store.rsvp = value }
        }
        .font(.system(size: 14, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(on ? Theme.cream : Theme.cream.opacity(0.14))
        .foregroundStyle(on ? Theme.ink : Theme.cream)
    }
}
