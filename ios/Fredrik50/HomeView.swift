import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var declineText = ""
    @State private var askDecline = false
    @State private var writing = false

    var body: some View {
        Screen(title: "Fredrik fyller 50") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Lørdag 24. april kl. 17 · Møllefossen Café").font(.system(size: 15))
                Text("Hei \(store.guest?.firstName ?? "")\(store.guest?.plusOne == true ? " (+1)" : "")! Kommer du?")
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
                        Task {
                            if await store.setRSVP(.declined, message: declineText) {
                                askDecline = false
                                declineText = ""
                            }
                        }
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

            if !store.isHost {
                MessageHostCard(writing: $writing)
            }

            SpeechLiveCard()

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

            if !store.isHost {
                NavigationLink { SpeechSignupView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "mic").font(.title2).foregroundStyle(Theme.red)
                        VStack(alignment: .leading) {
                            Text("Hold en tale").font(.system(size: 15, weight: .semibold))
                            Text(speechSubtitle).font(.system(size: 13)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                    }
                    .foregroundStyle(Theme.ink).card()
                }
            }

            if let latest = store.broadcasts.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Siste beskjed fra Fredrik · \(relativeTime(latest.createdAt))").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.red)
                    Text(latest.body).font(.system(size: 15))
                }.card()
            }

            let photos = store.posts.filter { $0.mediaType == "image" }.prefix(6)
            if !photos.isEmpty {
                Button { store.selectedTab = .wall } label: { Heading(text: "Bildeveggen", size: 18) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Array(photos)) { p in
                        RemoteMedia(path: p.mediaUrl, type: p.mediaType, height: 110)
                    }
                }
            }
            Button("Logg ut") { store.logout() }
                .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 10)
        }
        .task {
            await store.loadPosts()
            await store.loadBroadcasts()
        }
        .speechPolling()
        .refreshable {
            await store.loadSpeeches()
            await store.refreshMe()
            await store.loadPosts()
            await store.loadBroadcasts()
        }
    }

    private var speechSubtitle: String {
        guard let mine = store.speeches?.myActive else { return "Meld deg på hos toastmaster" }
        return mine.status == "approved" ? "Du står på kjøreplanen" : "Påmeldt, venter på toastmaster"
    }

    private func rsvpButton(_ label: String, _ value: RSVP) -> some View {
        let on = store.rsvp == value && !(value == .declined && askDecline)
        return Button(label) {
            if value == .declined {
                if store.rsvp != .declined { askDecline = true }
            } else {
                askDecline = false
                Task { await store.setRSVP(value) }
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(on ? Theme.cream : Theme.cream.opacity(0.14))
        .foregroundStyle(on ? Theme.ink : Theme.cream)
    }
}

/// Gjesten skriver en melding som bare Fredrik ser.
struct MessageHostCard: View {
    @EnvironmentObject var store: Store
    @Binding var writing: Bool
    @State private var text = ""
    @State private var sent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if writing {
                Text("MELDING TIL FREDRIK").font(Theme.title(18)).tracking(1)
                TextField("Skriv til Fredrik …", text: $text, axis: .vertical)
                    .lineLimit(3...6).padding(10).background(Color.white).overlay(Rectangle().stroke(Theme.line))
                HStack {
                    Button("Send") {
                        Task {
                            if await store.sendMessage(text) {
                                text = ""; writing = false; sent = true; hideKeyboard()
                            }
                        }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Avbryt") { writing = false }.buttonStyle(OutlineButton())
                }
            } else {
                Button { writing = true; sent = false } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "envelope").font(.title2).foregroundStyle(Theme.red)
                        VStack(alignment: .leading) {
                            Text("Send melding til Fredrik").font(.system(size: 15, weight: .semibold))
                            Text(sent ? "Sendt! Fredrik har fått meldingen." : "Bare han ser den").font(.system(size: 13)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                    }
                    .foregroundStyle(Theme.ink)
                }
            }
        }
        .card()
    }
}
