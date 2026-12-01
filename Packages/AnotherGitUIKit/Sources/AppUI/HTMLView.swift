import AppKit
import SwiftUI
import WebKit

/// GitHub's rendered (sanitized) HTML in a WebView: page JavaScript off, links open in the default
/// browser, and the view sized to its content so it sits inside a scroll view.
struct HTMLView: View {
    let html: String
    /// Where relative links point: the pull request's page, on github.com, GHES or GHE.com.
    let baseURL: URL
    @State private var page: WebPage
    @State private var height: CGFloat = 24

    init(html: String, baseURL: URL) {
        self.html = html
        self.baseURL = baseURL
        var configuration = WebPage.Configuration()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        _page = State(initialValue: WebPage(configuration: configuration, navigationDecider: ExternalLinks()))
    }

    var body: some View {
        WebView(page)
            .scrollDisabled(true)
            .webViewContentBackground(.hidden)
            .frame(height: height)
            .task(id: html) {
                do {
                    for try await _ in page.load(html: Self.document(html), baseURL: baseURL) {}
                } catch {
                    return
                }
                // Measure again after images load.
                for delay in [0, 600] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    let script = "return document.documentElement.scrollHeight"
                    if let value = try? await page.callJavaScript(script, contentWorld: .defaultClient) as? NSNumber {
                        height = CGFloat(value.doubleValue)
                    }
                }
            }
    }

    /// CR-01 styling for GitHub markdown.
    static func document(_ body: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; }
        body { margin: 0; font: 13px -apple-system, system-ui, sans-serif; line-height: 1.55; color: #141413; overflow-wrap: anywhere; }
        h1, h2, h3, h4 { font-family: "New York", ui-serif, Georgia, serif; font-weight: 500; margin: 1.1em 0 .4em; line-height: 1.25; }
        h1 { font-size: 20px; } h2 { font-size: 17px; } h3 { font-size: 15px; } h4 { font-size: 13px; }
        a { color: #C6613F; text-decoration: none; }
        code { font: 12px ui-monospace, "SF Mono", Menlo, monospace; background: #F0EEE6; padding: 1px 4px; border-radius: 4px; }
        pre { background: #F0EEE6; padding: 10px 12px; border-radius: 8px; overflow-x: auto; }
        pre code { background: none; padding: 0; }
        blockquote { margin: 0; padding-left: 12px; border-left: 3px solid #E8E6DC; color: #5E5D59; }
        img { max-width: 100%; border-radius: 6px; }
        table { border-collapse: collapse; } th, td { border: 1px solid #E8E6DC; padding: 4px 8px; }
        ul, ol { padding-left: 22px; }
        hr { border: 0; border-top: 1px solid #E8E6DC; }
        body > :first-child { margin-top: 0; } body > :last-child { margin-bottom: 0; }
        @media (prefers-color-scheme: dark) {
          body { color: #FAF9F5; } a { color: #E08A6D; }
          code, pre { background: #1F1E1D; }
          blockquote { color: #C2C0B6; border-color: #3E3E3A; }
          th, td, hr { border-color: #3E3E3A; }
        }
        </style></head><body>\(body)</body></html>
        """
    }
}

/// Lets the initial HTML load, and sends every clicked link to the default browser.
private struct ExternalLinks: WebPage.NavigationDeciding {
    mutating func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            return .allow
        }
        NSWorkspace.shared.open(url)
        return .cancel
    }
}
