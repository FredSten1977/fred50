import PhotosUI
import SwiftUI

/// Gjestelisten som alle gjestene ser, med Fredriks egne ord om hver gjest.
/// Verten kan skrive eller endre 2–3 setninger om hver gjest rett i listen,
/// og laste opp profilbilde for gjester som ikke har gjort det selv.
struct GuestListView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Screen(title: "Gjestelisten", eyebrow: eyebrow) {
            MyPhotoCard()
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
    @State private var photoItem: PhotosPickerItem?
    @State private var photoBusy = false
    @State private var photoError: String?

    private let maxLength = 500

    var body: some View {
        let g = guest
        let bio = (g.bio ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GuestAvatar(name: g.name, photoUrl: g.photoUrl, size: 56, zoomable: true)
                    .overlay { if photoBusy { ProgressView().tint(Theme.cream).frame(width: 56, height: 56).background(.black.opacity(0.35), in: Circle()) } }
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

            // Verten kan legge inn bilde for andre gjester (sitt eget bytter verten øverst i listen).
            if store.isHost && !writing && g.id != store.guest?.id {
                HStack(spacing: 12) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photoBusy ? "Laster opp …" : (g.photoUrl == nil ? "Last opp bilde" : "Bytt bilde"),
                              systemImage: "person.crop.circle.badge.plus")
                            .font(.system(size: 15, weight: .semibold))
                            .softButtonFace(color: Theme.red)
                    }
                    .disabled(photoBusy)
                    if g.photoUrl != nil {
                        Button("Fjern bilde") {
                            photoBusy = true
                            Task { await store.removePhoto(for: g); photoBusy = false }
                        }
                        .font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .disabled(photoBusy)
                    }
                }
                if let photoError {
                    Text(photoError).font(.system(size: 13)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .card()
        .onChange(of: photoItem) {
            guard let photoItem else { return }
            photoBusy = true
            photoError = nil
            Task {
                do {
                    let picked = try await MediaLoader.loadProfilePhoto(photoItem)
                    if !(await store.setPhoto(picked, for: guest)) { photoError = store.error; store.error = nil }
                } catch {
                    photoError = error.localizedDescription
                }
                self.photoItem = nil
                photoBusy = false
            }
        }
    }

    private func status(_ g: Guest) -> String {
        if g.isHost { return "Jubilanten" }
        return g.rsvp == "coming" ? "Kommer" : "Har ikke svart ennå"
    }
}
