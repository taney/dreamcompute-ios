import SwiftUI
import WebKit

struct HorizonView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var url = URL(string: AuthEndpoint.horizonLogin)!

    var body: some View {
        NavigationStack {
            HorizonBrowser(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Horizon")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            url = URL(string: AuthEndpoint.horizonLogin)!
                        } label: {
                            Image(systemName: "house")
                        }
                    }
                }
        }
    }
}

private struct HorizonBrowser: UIViewRepresentable {
    var url: URL

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
    }
}
