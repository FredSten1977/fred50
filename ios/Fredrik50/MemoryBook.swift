import SwiftUI
import WebKit

/// Minneboken: alt gjestene har fylt inn i appen (festen og golf-repair), også det som er
/// slettet underveis. Bare for verten. «Last ned alt» lagrer boken med alle bilder og videoer
/// som en zip-fil som kan åpnes uten appen (TestFlight-bygg slutter å virke etter 90 dager).
struct MemoryBookView: View {
    @State private var html: String?
    @State private var error: String?
    @State private var exporting = false
    @State private var progress: (done: Int, total: Int)?
    @State private var zip: URL?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                ScreenHeader(title: "Minnebok", eyebrow: "Bare for Fredrik")
                if let zip {
                    ShareLink(item: zip) {
                        Label("Lagre eller del zip-filen", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PrimaryButton(color: Theme.red))
                    Text("Velg «Arkiver i Filer» eller send den til Macen. Pakk ut og åpne index.html.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                } else {
                    Button {
                        Task { await export() }
                    } label: {
                        if let progress {
                            Text("Laster ned \(progress.done) av \(progress.total) bilder og videoer …")
                        } else if exporting {
                            Text("Pakker minneboken …")
                        } else {
                            Label("Last ned alt med bilder og video", systemImage: "arrow.down.circle")
                        }
                    }
                    .buttonStyle(OutlineButton())
                    .disabled(exporting)
                }
                if let error {
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.red)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 10)

            if let html {
                MemoryBookWeb(html: html)
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .background(Theme.cream.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .task { await load() }
    }

    private func load() async {
        do {
            let data = try await API.shared.data("/host/minnebok/side")
            html = String(decoding: data, as: UTF8.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func export() async {
        exporting = true
        error = nil
        defer { exporting = false; progress = nil }
        do {
            zip = try await MemoryBookExport.run { done, total in progress = (done, total) }
        } catch {
            self.error = "Fikk ikke lastet ned alt: \(error.localizedDescription)"
        }
    }
}

/// Kort opplysning til gjestene der de deler og sletter: alt havner i Fredriks minnebok.
struct MemoryBookNotice: View {
    var body: some View {
        Label("Det du deler, blir tatt vare på i Fredriks minnebok, også hvis du sletter det.", systemImage: "books.vertical")
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
    }
}

/// Viser minneboken. Bilder og video hentes fra /media/ på serveren.
private struct MemoryBookWeb: UIViewRepresentable {
    let html: String
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.loadHTMLString(html, baseURL: URL(string: API.baseURL))
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
}

/// Laster ned minneboken (index.html, data.json og media/) og pakker den som zip.
enum MemoryBookExport {
    private struct Index: Decodable { let media: [String] }

    static func run(progress: @escaping @MainActor (Int, Int) -> Void) async throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("minnebok-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("Fredrik 50 minnebok", isDirectory: true)
        let mediaDir = dir.appendingPathComponent("media", isDirectory: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        let json = try await API.shared.data("/host/minnebok")
        try json.write(to: dir.appendingPathComponent("data.json"))
        let html = try await API.shared.data("/host/minnebok/side?offline=1")
        try html.write(to: dir.appendingPathComponent("index.html"))

        let keys = try JSONDecoder().decode(Index.self, from: json).media
        for (i, key) in keys.enumerated() {
            await progress(i, keys.count)
            guard let url = API.shared.url("/media/\(key)") else { continue }
            let (tmp, res) = try await URLSession.shared.download(from: url)
            let status = (res as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { continue } // filen finnes ikke lenger; resten tas med
            guard (200..<300).contains(status) else { throw APIError.status(status) }
            try fm.moveItem(at: tmp, to: mediaDir.appendingPathComponent(key))
        }
        await progress(keys.count, keys.count)

        // NSFileCoordinator med .forUploading lager en zip av mappen.
        let dest = root.appendingPathComponent("Fredrik 50 minnebok.zip")
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: .forUploading, error: &coordError) { zipped in
            do { try fm.copyItem(at: zipped, to: dest) } catch { copyError = error }
        }
        if let e = coordError ?? copyError { throw e }
        try? fm.removeItem(at: dir)
        return dest
    }
}
