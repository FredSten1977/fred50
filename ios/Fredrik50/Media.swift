import AVKit
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Et bilde eller en video valgt fra bildebiblioteket, klar til opplasting.
struct PickedMedia {
    let data: Data
    let contentType: String
    let preview: UIImage?
    var isVideo: Bool { contentType.hasPrefix("video/") }
}

enum MediaLoader {
    /// Bilder gjøres om til JPEG (maks 2048 px). Video sendes som den er.
    static func load(_ item: PhotosPickerItem) async -> PickedMedia? {
        if let movie = item.supportedContentTypes.first(where: { $0.conforms(to: .movie) }) {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
            let mime = movie.conforms(to: .mpeg4Movie) ? "video/mp4" : "video/quicktime"
            return PickedMedia(data: data, contentType: mime, preview: nil)
        }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return nil }
        let scaled = image.scaled(maxSide: 2048)
        guard let jpeg = scaled.jpegData(compressionQuality: 0.82) else { return nil }
        return PickedMedia(data: jpeg, contentType: "image/jpeg", preview: scaled)
    }
}

extension UIImage {
    func scaled(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let factor = maxSide / longest
        let newSize = CGSize(width: size.width * factor, height: size.height * factor)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}

/// Knapp som velger bilde eller video, og viser det som er valgt.
struct MediaPickerField: View {
    @Binding var media: PickedMedia?
    var allowVideo = true
    @State private var item: PhotosPickerItem?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let media {
                ZStack(alignment: .topTrailing) {
                    if let img = media.preview {
                        Image(uiImage: img).resizable().scaledToFill().frame(height: 180).frame(maxWidth: .infinity).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        Label("Video valgt (\(ByteCountFormatter.string(fromByteCount: Int64(media.data.count), countStyle: .file)))", systemImage: "video")
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
                    }
                    Button { self.media = nil; item = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.cream, Theme.ink)
                    }.padding(6).accessibilityLabel("Fjern")
                }
            }
            PhotosPicker(selection: $item, matching: allowVideo ? .any(of: [.images, .videos]) : .images) {
                Label(loading ? "Henter …" : (media == nil ? (allowVideo ? "Legg til bilde eller video" : "Legg til bilde") : "Bytt"),
                      systemImage: "photo.on.rectangle.angled")
                    .font(.system(size: 14, weight: .semibold))
                    .softButtonFace(minHeight: 40)
            }
            .disabled(loading)
        }
        .onChange(of: item) {
            guard let item else { return }
            loading = true
            Task {
                media = await MediaLoader.load(item)
                loading = false
            }
        }
    }
}

/// Bilde eller video fra serveren.
struct RemoteMedia: View {
    let path: String?
    let type: String?
    var height: CGFloat = 240

    var body: some View {
        if let url = API.shared.url(path) {
            if type == "video" {
                VideoBox(url: url).frame(height: height)
            } else {
                AsyncImage(url: url) { phase in
                    switch phase {
                    // Et utfylt bilde er ofte større enn rammen. clipped() skjuler bare det som
                    // stikker ut, så uten allowsHitTesting/contentShape stjal bildet trykk fra
                    // knappene over (f.eks. årstallfilteret i Minner).
                    case .success(let img): img.resizable().scaledToFill().allowsHitTesting(false)
                    case .failure: Image(systemName: "photo").foregroundStyle(Theme.muted)
                    default: ProgressView()
                    }
                }
                .frame(maxWidth: .infinity).frame(height: height).clipped().contentShape(Rectangle()).background(Theme.line)
            }
        }
    }
}

private struct VideoBox: View {
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player)
            .onAppear { if player == nil { player = AVPlayer(url: url) } }
            .onDisappear { player?.pause() }
    }
}

/// Bare for verten: lagrer originalbildet fra serveren i Bilder.
/// Årstallet på kortet er bare tegnet oppå i appen, så filen som lagres har ikke vannmerke.
struct OriginalDownloadButton: View {
    let path: String
    @State private var state: SaveState = .idle
    enum SaveState { case idle, saving, saved, failed(String) }

    var body: some View {
        Button {
            Task { await save() }
        } label: {
            Label(label, systemImage: icon)
                .font(.system(size: 14, weight: .semibold))
                .softButtonFace(minHeight: 40)
        }
        .disabled({ if case .saving = state { return true }; return false }())
    }

    private var label: String {
        switch state {
        case .idle: "Last ned original"
        case .saving: "Lagrer …"
        case .saved: "Lagret i Bilder"
        case .failed(let msg): msg
        }
    }

    private var icon: String {
        switch state {
        case .saved: "checkmark"
        case .failed: "exclamationmark.triangle"
        default: "square.and.arrow.down"
        }
    }

    private func save() async {
        guard let url = API.shared.url(path) else { return }
        state = .saving
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { state = .failed("Fant ikke bildet"); return }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                state = .failed("Gi tilgang til Bilder i Innstillinger"); return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            state = .saved
        } catch {
            state = .failed("Kunne ikke lagre. Prøv igjen.")
        }
    }
}
