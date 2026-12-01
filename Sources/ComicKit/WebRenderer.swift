import AppKit
import WebKit

/// Ładuje stronę w ukrytym WKWebView, przewija ją (lazy-load) i zbiera adresy obrazów z DOM.
@MainActor
public final class WebRenderer: NSObject, WKNavigationDelegate {
    public struct Result { public var urls: [URL]; public var cookies: [HTTPCookie] }

    var webView: WKWebView!
    var window: NSWindow!
    var cont: CheckedContinuation<Void, Error>?

    static let scrollJS = """
    const maxSteps = 500;
    let y = 0, steps = 0, lastH = 0, still = 0;
    await new Promise(resolve => {
      const step = () => {
        window.scrollTo(0, y);
        y += Math.max(window.innerHeight * 0.7, 300);
        steps++;
        const h = document.documentElement.scrollHeight;
        if (y >= h + window.innerHeight) { if (h === lastH) still++; else still = 0; lastH = h; if (still >= 3) return resolve(); }
        if (steps >= maxSteps) return resolve();
        setTimeout(step, 380);
      };
      step();
    });
    // poczekaj aż leniwe obrazy się doładują (maks. ok. 10 s), potem drugie przewinięcie dla opornych
    for (let k = 0; k < 20; k++) {
      const pending = [...document.images].filter(i => !i.complete && (i.currentSrc || i.src)).length;
      if (pending === 0) break;
      await new Promise(r => setTimeout(r, 500));
    }
    for (const im of document.images) { try { im.scrollIntoView({block: 'center'}); } catch (e) {} await new Promise(r => setTimeout(r, 60)); }
    window.scrollTo(0, 0);
    return true;
    """

    static let extractJS = """
    const out = [], seen = new Set();
    const add = (u, w, h) => { if (!u || seen.has(u)) return; seen.add(u); out.push({u: u, w: w, h: h}); };
    for (const im of document.images) {
      let u = im.currentSrc || im.getAttribute('data-src') || im.getAttribute('data-lazy-src') || im.getAttribute('data-original') || im.src;
      if (!u) continue;
      const w = im.naturalWidth, h = im.naturalHeight;
      if (u.startsWith('blob:') || (u.startsWith('data:') && w >= 300 && h >= 300)) {
        try { const c = document.createElement('canvas'); c.width = w; c.height = h;
              c.getContext('2d').drawImage(im, 0, 0); u = c.toDataURL('image/jpeg', 0.92); } catch (e) { continue; }
      } else if (u.startsWith('data:')) continue;
      add(u, w, h);
    }
    for (const cv of document.querySelectorAll('canvas')) {
      if (cv.width >= 300 && cv.height >= 500) { try { add(cv.toDataURL('image/png'), cv.width, cv.height); } catch (e) {} }
    }
    return out;
    """

    public func render(_ url: URL, progress: @escaping (String) -> Void) async throws -> Result {
        _ = NSApplication.shared
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()     // bez ciasteczek/cache na dysku
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 1600), configuration: cfg)
        webView.customUserAgent = ComicDownloader.ua
        webView.navigationDelegate = self
        // okno poza ekranem – bez niego IntersectionObserver (lazy-load) się nie uruchamia
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1200, height: 1600),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        window.alphaValue = 0.01; window.ignoresMouseEvents = true; window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil; webView = nil }

        progress("Renderuję stronę w przeglądarce…")
        try await load(url)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        progress("Przewijam stronę, żeby załadować obrazy…")
        _ = try await webView.callAsyncJavaScript(Self.scrollJS, contentWorld: .page)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let raw = try await webView.callAsyncJavaScript(Self.extractJS, contentWorld: .page) as? [[String: Any]] ?? []
        let urls = raw.compactMap { ($0["u"] as? String).flatMap { URL(string: $0, relativeTo: webView.url ?? url)?.absoluteURL } }
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        return Result(urls: urls, cookies: cookies)
    }

    func load(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            cont = c
            webView.load(URLRequest(url: url))
            Task { [weak self] in   // limit czasu ładowania
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                self?.finish(.failure(URLError(.timedOut)))
            }
        }
    }

    func finish(_ r: Swift.Result<Void, Error>) {
        guard let c = cont else { return }
        cont = nil
        c.resume(with: r)
    }

    public func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    public func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    public func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
}
