import SwiftUI
import UIKit
import WebKit

/// Lytt på en Spotify-låt: forhåndsvisning rett i appen (Spotify sin innebygde spiller)
/// og en knapp som åpner låten i Spotify-appen.
struct SpotifyPreviewSheet: View {
    let spotifyId: String
    let title: String
    let artist: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 20, weight: .semibold)).lineLimit(2)
                    Text(artist).font(.system(size: 15)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                SpotifyEmbedView(spotifyId: spotifyId)
                    .frame(height: 352)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("Trykk play for å høre et utdrag. Vil du høre hele låten, åpne den i Spotify.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
                Button {
                    SpotifyLink.open(trackId: spotifyId)
                } label: {
                    Label("Åpne i Spotify-appen", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(PrimaryButton())
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(Theme.cream.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Lukk") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}

enum SpotifyLink {
    /// Prøver Spotify-appen først (spotify:track:…), og faller tilbake til open.spotify.com.
    static func open(trackId: String) {
        let web = URL(string: "https://open.spotify.com/track/\(trackId)")!
        guard let app = URL(string: "spotify:track:\(trackId)") else { UIApplication.shared.open(web); return }
        UIApplication.shared.open(app, options: [:]) { ok in
            if !ok { UIApplication.shared.open(web) }
        }
    }
}

/// Spotify sin offisielle innebygde spiller. Uten innlogging spiller den et utdrag av låten.
struct SpotifyEmbedView: UIViewRepresentable {
    let spotifyId: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        load(web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func load(_ web: WKWebView) {
        if let url = URL(string: "https://open.spotify.com/embed/track/\(spotifyId)?utm_source=generator") {
            web.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// Lenker i spilleren (f.eks. «Åpne i Spotify») sendes til Spotify-appen i stedet for å åpnes i webvisningen.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        /// Lenker som vil åpne nytt vindu (target=_blank) åpnes utenfor appen.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { UIApplication.shared.open(url) }
            return nil
        }
    }
}
