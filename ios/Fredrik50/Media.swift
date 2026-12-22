import AVKit
import ImageIO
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
    /// Når bildet eller videoen ble tatt, lest fra filen før den komprimeres. Til minnefilmen.
    var takenAt: Date? = nil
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
        return PickedMedia(data: jpeg, contentType: "image/jpeg", preview: scaled, takenAt: photoDate(data))
    }

    /// Videoer fra iPhone er ofte 4K og flere hundre MB. Vi lager en MP4 i 720p, og prøver lavere
    /// kvalitet hvis den likevel blir for stor, så opplastingen alltid går under grensen.
    static func compressVideo(_ source: URL) async throws -> PickedMedia {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        var takenAt: Date?
        if let item = try? await asset.load(.creationDate) { takenAt = try? await item.load(.dateValue) }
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
            return PickedMedia(data: data, contentType: "video/mp4", preview: await thumbnail(asset), duration: duration, takenAt: takenAt)
        }
        throw MediaError.videoTooBig
    }

    /// Opptakstiden i bildets EXIF (DateTimeOriginal, med tidssone hvis den finnes).
    /// Uten tidssone tolkes den som telefonens egen.
    static func photoDate(_ data: Data) -> Date? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
            f.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let d = f.date(from: original + offset) { return d }
        }
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.timeZone = .current
        return f.date(from: original)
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
/// Med `zoomable` åpnes bildet i fullskjerm når gjesten trykker på det, der det kan knipes for å zoome.
struct RemoteMedia: View {
    let path: String?
    let type: String?
    var height: CGFloat = 240
    var zoomable = false
    @State private var showFull = false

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
                .onTapGesture { if zoomable { showFull = true } }
                .accessibilityAddTraits(zoomable ? .isButton : [])
                .accessibilityHint(zoomable ? "Åpner bildet i fullskjerm" : "")
                .fullScreenCover(isPresented: $showFull) { ZoomableImageViewer(url: url) }
            }
        }
    }
}

/// Fullskjermvisning av ett bilde. Knip for å zoome, dra for å flytte rundt,
/// dobbelttrykk for å zoome inn og ut. Lukkes med krysset eller ved å dra ned når bildet ikke er zoomet.
struct ZoomableImageViewer: View {
    let url: URL
    /// Valgfri tekst nederst, f.eks. navnet på gjesten når et profilbilde vises.
    var caption: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false
    @State private var zoomed = false
    @State private var dragDown: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(1 - min(Double(dragDown) / 400, 0.6)).ignoresSafeArea()
            Group {
                if let image {
                    ZoomScrollView(image: image, zoomed: $zoomed)
                        .ignoresSafeArea()
                        .offset(y: dragDown)
                        .simultaneousGesture(DragGesture(minimumDistance: 20)
                            .onChanged { v in dragDown = max(0, v.translation.height) }
                            .onEnded { v in
                                if v.translation.height > 120 || v.predictedEndTranslation.height > 300 { dismiss() }
                                else { withAnimation(.spring) { dragDown = 0 } }
                            }, including: zoomed ? .subviews : .all)
                } else if failed {
                    VStack(spacing: 8) {
                        Image(systemName: "photo").font(.system(size: 40))
                        Text("Klarte ikke å laste bildet")
                    }
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.5)))
            }
            .padding(.trailing, 16).padding(.top, 8)
            .accessibilityLabel("Lukk")
        }
        .overlay(alignment: .bottom) {
            if let caption, !caption.isEmpty, image != nil, !zoomed {
                Text(caption)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Capsule().fill(.black.opacity(0.5)))
                    .padding(.bottom, 24)
                    .offset(y: dragDown)
                    .allowsHitTesting(false)
            }
        }
        .statusBarHidden()
        .task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let img = UIImage(data: data) { image = img } else { failed = true }
            } catch { failed = true }
        }
    }
}

/// UIScrollView gir den samme knip-, dra- og sprett-følelsen som i Bilder-appen.
private struct ZoomScrollView: UIViewRepresentable {
    let image: UIImage
    @Binding var zoomed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(zoomed: $zoomed) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = CenteringScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.bouncesZoom = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .clear

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scroll.addSubview(imageView)
        scroll.imageView = imageView
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {}

    final class Coordinator: NSObject, UIScrollViewDelegate {
        @Binding var zoomed: Bool
        weak var imageView: UIImageView?
        init(zoomed: Binding<Bool>) { _zoomed = zoomed }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.centerImage()
            let isZoomed = scrollView.zoomScale > 1.01
            if isZoomed != zoomed { zoomed = isZoomed }
        }

        @objc func doubleTapped(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? UIScrollView, let imageView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = tap.location(in: imageView)
                let scale: CGFloat = 2.5
                let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// Holder bildet tilpasset skjermen og midtstilt, også mens det zoomes.
private final class CenteringScrollView: UIScrollView {
    weak var imageView: UIImageView?
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let imageView, let image = imageView.image, bounds.size != lastSize, bounds.width > 0 else { return }
        lastSize = bounds.size
        setZoomScale(1, animated: false)
        let ratio = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let fitted = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        imageView.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
        centerImage()
    }

    func centerImage() {
        guard let imageView else { return }
        imageView.center = CGPoint(x: max(contentSize.width, bounds.width) / 2,
                                   y: max(contentSize.height, bounds.height) / 2)
    }
}

private struct VideoBox: View {
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        InlinePlayer(player: player)
            .onAppear { if player == nil { player = AVPlayer(url: url) } }
            .onDisappear { if !OrientationLock.videoFullScreen { player?.pause() } }
    }
}

/// Avspilleren fra Apple (AVPlayerViewController) i stedet for SwiftUI sin VideoPlayer,
/// fordi den har fullskjermknappen (de to pilene øverst til venstre). I fullskjerm kan
/// telefonen snus til liggende, ellers står appen alltid stående.
private struct InlinePlayer: UIViewControllerRepresentable {
    let player: AVPlayer?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.delegate = context.coordinator
        vc.showsPlaybackControls = true
        vc.videoGravity = .resizeAspect
        vc.view.backgroundColor = .black
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }

    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coordinator) {
        if !OrientationLock.videoFullScreen { vc.player?.pause() }
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            OrientationLock.videoFullScreen = true
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            coordinator.animate(alongsideTransition: nil) { context in
                // Gjesten kan avbryte lukkingen ved å slippe dra-bevegelsen. Da er vi fortsatt i fullskjerm.
                guard !context.isCancelled else { return }
                OrientationLock.videoFullScreen = false
                OrientationLock.backToPortrait()
            }
        }
    }
}

/// Appen er stående, unntatt mens en video vises i fullskjerm.
enum OrientationLock {
    static var videoFullScreen = false

    static var allowed: UIInterfaceOrientationMask { videoFullScreen ? .allButUpsideDown : .portrait }

    static func backToPortrait() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }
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
