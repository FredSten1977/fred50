import PhotosUI
import SwiftUI

/// Rundt profilbilde av en gjest. Uten bilde vises initialene på rød bunn.
/// Har gjesten et bilde, åpnes det stort i fullskjerm når man trykker på det,
/// uansett hvor avataren vises (Wall, kommentarer, Minner, Gjestelisten).
/// Sett `zoomable: false` der trykket skal brukes til noe annet.
struct GuestAvatar: View {
    let name: String
    let photoUrl: String?
    var size: CGFloat = 40
    var zoomable = true
    @State private var showFull = false

    var body: some View {
        Group {
            if let url = API.shared.url(photoUrl) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img): img.resizable().scaledToFill()
                    case .failure: initialsView
                    default: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.line)
                    }
                }
                .contentShape(Circle())
                .onTapGesture { if zoomable { showFull = true } }
                .accessibilityAddTraits(zoomable ? .isButton : [])
                .accessibilityHint(zoomable ? "Åpner bildet i fullskjerm" : "")
                .fullScreenCover(isPresented: $showFull) { ZoomableImageViewer(url: url, caption: name) }
            } else {
                initialsView
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Theme.cream.opacity(0.7), lineWidth: size >= 40 ? 2 : 1))
        .accessibilityLabel("Profilbilde av \(name)")
    }

    private var initialsView: some View {
        Text(initials(name))
            .font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(Theme.cream)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// Kort der gjesten laster opp, bytter eller fjerner sitt eget profilbilde.
/// Vises øverst i Gjestelisten, og på Hjem så lenge gjesten ikke har lagt inn bilde.
struct MyPhotoCard: View {
    @EnvironmentObject var store: Store
    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let me = store.guest
        let hasPhoto = me?.photoUrl != nil
        HStack(spacing: 14) {
            GuestAvatar(name: me?.name ?? "", photoUrl: me?.photoUrl, size: 72, zoomable: hasPhoto)
                .overlay { if busy { ProgressView().tint(Theme.cream).frame(width: 72, height: 72).background(.black.opacity(0.35), in: Circle()) } }
            VStack(alignment: .leading, spacing: 8) {
                Text(hasPhoto ? "Ditt profilbilde" : "Legg til et bilde av deg")
                    .font(Theme.title(18).weight(.semibold))
                Text(hasPhoto ? "Vises i gjestelisten og ved navnet ditt i Wall og Minner."
                              : "Så de andre gjestene ser hvem du er, i gjestelisten og ved navnet ditt i Wall og Minner.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(busy ? "Laster opp …" : (hasPhoto ? "Bytt bilde" : "Velg bilde"), systemImage: "person.crop.circle.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .softButtonFace(color: Theme.red, minHeight: 38)
                    }
                    .disabled(busy)
                    if hasPhoto {
                        Button("Fjern") {
                            busy = true
                            Task { await store.removePhoto(); busy = false }
                        }
                        .font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .disabled(busy)
                    }
                }
                if let error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .card()
        .onChange(of: item) {
            guard let item else { return }
            busy = true
            error = nil
            Task {
                do {
                    let picked = try await MediaLoader.loadProfilePhoto(item)
                    if !(await store.setPhoto(picked)) { error = store.error; store.error = nil }
                } catch {
                    self.error = error.localizedDescription
                }
                self.item = nil
                busy = false
            }
        }
    }
}

extension MediaLoader {
    /// Profilbilder beskjæres til et kvadrat fra midten og lagres som JPEG på maks 1024 px.
    static func loadProfilePhoto(_ item: PhotosPickerItem) async throws -> PickedMedia {
        guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw MediaError.failed }
        let square = image.squareCropped(side: 1024)
        guard let jpeg = square.jpegData(compressionQuality: 0.85) else { throw MediaError.failed }
        return PickedMedia(data: jpeg, contentType: "image/jpeg", preview: square)
    }
}

extension UIImage {
    /// Kvadrat fra midten av bildet, skalert ned til maks `side` px (riktig vei opp).
    func squareCropped(side: CGFloat) -> UIImage {
        let shortest = min(size.width, size.height)
        let target = min(side, shortest)
        let factor = target / shortest
        let drawSize = CGSize(width: size.width * factor, height: size.height * factor)
        let origin = CGPoint(x: (target - drawSize.width) / 2, y: (target - drawSize.height) / 2)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: target, height: target), format: format).image { _ in
            draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}

/// Spørsmålet om profilbilde som gjester uten bilde får én gang, rett etter innlogging.
/// «Velg bilde» åpner bildevelgeren og laster opp med en gang; «Senere» lukker.
/// Kortet på Hjem og kameraikonet på egen avatar står der fortsatt etterpå.
struct PhotoPromptSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let me = store.guest
        VStack(spacing: 16) {
            GuestAvatar(name: me?.name ?? "", photoUrl: me?.photoUrl, size: 96, zoomable: false)
                .overlay { if busy { ProgressView().tint(Theme.cream).frame(width: 96, height: 96).background(.black.opacity(0.35), in: Circle()) } }
                .overlay(alignment: .bottomTrailing) { CameraBadge(size: 30).offset(x: 4, y: 4) }
                .padding(.top, 8)
            Text("Legg til et bilde av deg")
                .font(Theme.title(24).weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Så de andre gjestene ser hvem du er. Bildet vises i gjestelisten og ved navnet ditt i Wall og Minner.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            PhotosPicker(selection: $item, matching: .images) {
                Label(busy ? "Laster opp …" : "Velg bilde", systemImage: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(RaisedButton(color: Theme.red))
            .disabled(busy)
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(Theme.red)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Button("Senere") { dismiss() }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.muted)
                .disabled(busy)
            Text("Du kan alltid trykke på bildet ditt øverst på Hjem.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
        }
        .padding(24)
        .foregroundStyle(Theme.ink)
        .background(Theme.cream.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .onChange(of: item) {
            guard let item else { return }
            busy = true
            error = nil
            Task {
                do {
                    let picked = try await MediaLoader.loadProfilePhoto(item)
                    if await store.setPhoto(picked) {
                        busy = false
                        dismiss()
                        return
                    }
                    error = store.error; store.error = nil
                } catch {
                    self.error = error.localizedDescription
                }
                self.item = nil
                busy = false
            }
        }
    }
}

/// Lite kameramerke som viser at man kan trykke på avataren for å legge inn eller bytte bilde.
struct CameraBadge: View {
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: "camera.fill")
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Theme.cream)
            .frame(width: size, height: size)
            .background(Theme.red, in: Circle())
            .overlay(Circle().stroke(Theme.cream, lineWidth: 2))
            .accessibilityHidden(true)
    }
}
