import SwiftUI

/// Gjestelisten som alle gjestene ser, med Fredriks egne ord om hver gjest.
/// Verten kan skrive eller endre 2–3 setninger om hver gjest rett i listen.
struct GuestListView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Screen(title: "Gjestelisten", eyebrow: eyebrow) {
            if store.isHost {
                Text("Skriv 2–3 setninger om hver gjest. Alle gjestene ser det du skriver.")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            if store.guestList.isEmpty {
                Text("Gjestelisten er ikke klar ennå.")
                    .font(.system(size: 15)).foregroundStyle(Theme.muted)
            }
            ForEach(store.guestList) { g in
                GuestListCard(guest: g)
            }
        }
        .task { await store.loadGuestList() }
        .refreshable { await store.loadGuestList() }
    }

    private var eyebrow: String {
        let coming = store.guestList.filter { $0.rsvp == "coming" && !$0.isHost }.count
        return coming == 1 ? "1 har sagt ja" : "\(coming) har sagt ja"
    }
}

struct GuestListCard: View {
    @EnvironmentObject var store: Store
    let guest: Guest
    @State private var writing = false
    @State private var text = ""
    @State private var saving = false

    private let maxLength = 500

    var body: some View {
        let g = guest
        let bio = (g.bio ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(initials(g.name))
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.cream)
                    .frame(width: 40, height: 40)
                    .background(LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.name + (g.plusOne ? " (+1)" : "")).font(.system(size: 16, weight: .semibold))
                    Text(status(g)).font(.system(size: 13)).foregroundStyle(Theme.muted)
                }
                Spacer()
            }

            if writing {
                TextField("Om \(g.firstName)", text: $text, prompt: fieldPrompt("Skriv 2–3 setninger om \(g.firstName) …"), axis: .vertical)
                    .lineLimit(3...8).field()
                Text("\(text.count)/\(maxLength)")
                    .font(.system(size: 12))
                    .foregroundStyle(text.count > maxLength ? Theme.red : Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                HStack {
                    Button("Lagre") {
                        saving = true
                        Task {
                            if await store.setBio(g, text) { writing = false; hideKeyboard() }
                            saving = false
                        }
                    }
                    .buttonStyle(PrimaryButton(color: Theme.red))
                    .disabled(saving || text.count > maxLength)
                    Button("Avbryt") { writing = false; text = "" }.buttonStyle(OutlineButton())
                }
            } else if !bio.isEmpty {
                Text(bio).font(Theme.title(16).italic()).lineSpacing(3)
            }

            if store.isHost && !writing {
                Button { text = g.bio ?? ""; writing = true } label: {
                    Label(bio.isEmpty ? "Skriv om \(g.firstName)" : "Endre teksten", systemImage: "pencil")
                }
                .buttonStyle(OutlineButton(color: Theme.red))
                .padding(.top, 2)
            }
        }
        .card()
    }

    private func status(_ g: Guest) -> String {
        if g.isHost { return "Jubilanten" }
        return g.rsvp == "coming" ? "Kommer" : "Har ikke svart ennå"
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}
