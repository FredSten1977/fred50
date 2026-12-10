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
    var duration: Double? = nil
    var isVideo: Bool { contentType.hasPrefix("video/") }
}

enum MediaError: LocalizedError {
    case videoTooLong(Double)
    case videoTooBig
    case failed

    var errorDescription: String? {
        switch self {
        case .videoTooLong(let s):
            return "Videoen er \(formatDuration(s)) lang. Maks er \(Int(MediaLoader.maxVideoSeconds / 60)) minutter. Klipp den kortere i Bilder-appen (Rediger) og prøv igjen."
        case .videoTooBig: return "Videoen ble for stor til å lastes opp. Prøv en kortere video."
        case .failed: return "Fikk ikke hentet filen. Prøv igjen."
        }
    }
}

/// «1:05» for 65 sekunder.
func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Video fra bildebiblioteket som fil, så en lang 4K-video ikke må ligge i minnet.
private struct PickedMovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("valgt-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}

enum MediaLoader {
    /// Lengste video en gjest kan laste opp.
    static let maxVideoSeconds: Double = 120
    /// Backend tar imot video opp til 95 MB (Cloudflare-grensen er 100 MB per forespørsel).
    static let maxVideoBytes = 90 * 1024 * 1024

    /// Bilder gjøres om til JPEG (maks 2048 px). Video komprimeres til MP4 (720p) før opplasting.
    static func load(_ item: PhotosPickerItem) async throws -> PickedMedia {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let movie = try await item.loadTransferable(type: PickedMovieFile.self) else { throw MediaError.failed }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            return try await compressVideo(movie.url)
        }
        guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw MediaError.failed }
        let scaled = image.scaled(maxSide: 2048)
        guard let jpeg = scaled.jpegData(compressionQuality: 0.82) else { throw MediaError.failed }
        return PickedMedia(data: jpeg, contentType: "image/jpeg", preview: scaled)
    }

    /// Videoer fra iPhone er ofte 4K og flere hundre MB. Vi lager en MP4 i 720p, og prøver lavere
    /// kvalitet hvis den likevel blir for stor, så opplastingen alltid går under grensen.
    static func compressVideo(_ source: URL) async throws -> PickedMedia {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration <= maxVideoSeconds + 0.5 else { throw MediaError.videoTooLong(duration) }

        let presets = [AVAssetExportPreset1280x720, AVAssetExportPreset960x540, AVAssetExportPresetMediumQuality]
        for preset in presets {
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("video-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: out) }
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            session.shouldOptimizeForNetworkUse = true
            if #available(iOS 18, *) {
                try await session.export(to: out, as: .mp4)
            } else {
                session.outputURL = out
                session.outputFileType = .mp4
                await session.export()
                guard session.status == .completed else { throw session.error ?? MediaError.failed }
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? .max
            guard size <= maxVideoBytes else { continue }
            let data = try Data(contentsOf: out)
            return PickedMedia(data: data, contentType: "video/mp4", preview: await thumbnail(asset), duration: duration)
        }
        throw MediaError.videoTooBig
    }

    private static func thumbnail(_ asset: AVAsset) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1024, height: 1024)
        guard let cg = try? await gen.image(at: .zero).image else { return nil }
        return UIImage(cgImage: cg)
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
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let media {
                ZStack(alignment: .topTrailing) {
                    if let img = media.preview {
                        Image(uiImage: img).resizable().scaledToFill().frame(height: 180).frame(maxWidth: .infinity).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(alignment: .bottomLeading) {
                                if media.isVideo {
                                    Label(media.duration.map(formatDuration) ?? "Video", systemImage: "play.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .foregroundStyle(.white).padding(8)
                                }
                            }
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
                Label(loading ? (allowVideo ? "Gjør klar …" : "Henter …") : (media == nil ? (allowVideo ? "Legg til bilde eller video" : "Legg til bilde") : "Bytt"),
                      systemImage: "photo.on.rectangle.angled")
                    .font(.system(size: 14, weight: .semibold))
                    .softButtonFace(minHeight: 40)
            }
            .disabled(loading)
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
            } else if allowVideo && media == nil {
                Text("Video kan være opptil \(Int(MediaLoader.maxVideoSeconds / 60)) minutter.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .onChange(of: item) {
            guard let item else { return }
            loading = true
            error = nil
            Task {
                do {
                    media = try await MediaLoader.load(item)
                } catch {
                    media = nil
                    self.item = nil
                    self.error = error.localizedDescription
                }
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

/// Bare for verten: lagrer originalbildet eller -videoen fra serveren i Bilder.
/// Årstallet på kortet er bare tegnet oppå i appen, så filen som lagres har ikke vannmerke.
struct OriginalDownloadButton: View {
    let path: String
    var isVideo = false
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
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                state = .failed("Gi tilgang til Bilder i Innstillinger"); return
            }
            if isVideo {
                // Video lastes ned som fil, ikke i minnet. Bilder vil ha riktig filendelse.
                let (tmp, response) = try await URLSession.shared.download(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { state = .failed("Fant ikke videoen"); return }
                let file = FileManager.default.temporaryDirectory
                    .appendingPathComponent("original-\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mp4" : url.pathExtension)")
                try FileManager.default.moveItem(at: tmp, to: file)
                defer { try? FileManager.default.removeItem(at: file) }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: nil)
                }
            } else {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { state = .failed("Fant ikke bildet"); return }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
            }
            state = .saved
        } catch {
            state = .failed("Kunne ikke lagre. Prøv igjen.")
        }
    }
}
