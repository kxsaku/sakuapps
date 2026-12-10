import PDFKit
import SwiftUI
import WebKit

/// Full-screen reader. Saves the spot 2 s after it settles, when the app goes to the background, and on close.
struct BookReader: View {
    @ObservedObject var store: BooksStore
    let book: BookFile
    let file: URL
    let start: BProgress?
    let close: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.appAccent) private var accent
    @AppStorage("books.fontSize") private var fontSize = 19.0
    @State private var epub: EpubBook?
    @State private var failure: String?
    // position
    @State private var page = 0
    @State private var pageCount = 0
    @State private var section = 0
    @State private var fraction = 0.0
    @State private var restoreFraction: Double?
    @State private var jump: Int?
    @State private var dirty = false
    @State private var saveTask: Task<Void, Never>?
    @State private var goToOpen = false
    @State private var goToText = ""

    init(store: BooksStore, book: BookFile, file: URL, start: BProgress?, close: @escaping () -> Void) {
        _store = ObservedObject(wrappedValue: store); self.book = book; self.file = file; self.start = start; self.close = close
        if book.kind == .pdf, let p = start?.page {
            _page = State(initialValue: max(0, start?.source == "kavita" ? p - 1 : p))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Group {
                if let failure {
                    VStack(spacing: Space.l) { Banner(tone: .bad, text: failure) }.padding(Space.xl)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if book.kind == .pdf {
                    PDFKitView(url: file, startPage: page, jump: $jump) { p, n in
                        pageCount = n
                        if p != page { page = p; moved() }
                    }
                } else if let epub {
                    EpubWebView(url: epub.spine[min(section, epub.spine.count - 1)], root: epub.dir,
                                restore: $restoreFraction, fontSize: fontSize) { f in
                        if abs(f - fraction) > 0.001 { fraction = f; moved() }
                    }
                } else {
                    ProgressView().tint(Palette.text3).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            bottomBar
        }
        .background(Palette.bg.ignoresSafeArea())
        .task { await setUp() }
        .onChange(of: phase) { _, p in if p != .active { flush() } }
        .alert("Go to page", isPresented: $goToOpen) {
            TextField("Page", text: $goToText).keyboardType(.numberPad)
            Button("Go") {
                if let n = Int(goToText), n >= 1, n <= max(pageCount, 1) { jump = n - 1 }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("1 to \(pageCount)") }
    }

    // MARK: chrome

    private var topBar: some View {
        HStack(spacing: Space.m) {
            Button { flush(); close() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close book")
            Text(book.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text2).lineLimit(1)
                .frame(maxWidth: .infinity)
            if book.kind == .epub {
                Menu {
                    Button { fontSize = max(14, fontSize - 1) } label: { Label("Smaller text", systemImage: "textformat.size.smaller") }
                    Button { fontSize = min(30, fontSize + 1) } label: { Label("Larger text", systemImage: "textformat.size.larger") }
                } label: {
                    Text("Aa").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Text size")
            } else {
                Button { goToText = ""; goToOpen = true } label: {
                    Image(systemName: "arrow.right.to.line").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Go to page")
                .disabled(pageCount == 0)
            }
        }
        .padding(.horizontal, Space.s)
        .background(Palette.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var bottomBar: some View {
        VStack(spacing: Space.s) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface3)
                    Capsule().fill(accent).frame(width: max(3, g.size.width * overall))
                }
            }
            .frame(height: 3)
            HStack {
                if book.kind == .epub, let epub {
                    Button { goSection(section - 1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 36) }
                        .disabled(section == 0)
                    Spacer()
                    Text("Section \(section + 1) of \(epub.spine.count) · \(Int((overall * 100).rounded()))%")
                    Spacer()
                    Button { goSection(section + 1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 36) }
                        .disabled(section >= epub.spine.count - 1)
                } else if pageCount > 0 {
                    Spacer()
                    Text("Page \(page + 1) of \(pageCount) · \(Int((overall * 100).rounded()))%")
                    Spacer()
                }
            }
            .font(Type_.caption.monospacedDigit())
            .foregroundStyle(Palette.text2)
            .tint(Palette.text)
            .frame(height: 36)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
        .background(Palette.bg)
    }

    // MARK: position

    private var overall: Double {
        if book.kind == .epub, let epub {
            return min(1, (Double(section) + fraction) / Double(max(epub.spine.count, 1)))
        }
        return pageCount > 0 ? Double(page + 1) / Double(pageCount) : 0
    }

    private func setUp() async {
        if book.kind == .pdf { return }
        do {
            let f = file, b = book
            let e = try await Task.detached(priority: .userInitiated) { try EpubBook.open(file: f, book: b) }.value
            var s = 0, fr = 0.0
            if let loc = start?.locator {
                for part in loc.split(separator: ";") {
                    let kv = part.split(separator: "=")
                    if kv.count == 2, kv[0] == "s" { s = Int(kv[1]) ?? 0 }
                    if kv.count == 2, kv[0] == "f" { fr = Double(kv[1]) ?? 0 }
                }
            } else if let p = start?.page, p > 0 {
                s = p - 1
            }
            section = max(0, min(s, e.spine.count - 1))
            fraction = fr
            restoreFraction = fr
            epub = e
        } catch {
            failure = error.localizedDescription
        }
    }

    private func goSection(_ s: Int) {
        guard let epub, s >= 0, s < epub.spine.count else { return }
        section = s
        fraction = 0
        restoreFraction = 0
        moved()
    }

    private func moved() {
        dirty = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    private func flush() {
        guard dirty, failure == nil else { return }
        dirty = false
        saveTask?.cancel()
        let finished: Bool, locator: String?, pg: Int?, total: Int?
        if book.kind == .epub, let epub {
            finished = section == epub.spine.count - 1 && fraction > 0.97
            locator = "s=\(section);f=\(String(format: "%.4f", fraction))"
            pg = section; total = epub.spine.count
        } else {
            guard pageCount > 0 else { return }
            finished = page >= pageCount - 1
            locator = nil; pg = page; total = pageCount
        }
        let prog = overall, b = book, st = store
        Task { await st.save(b, locator: locator, page: pg, total: total, progression: prog, finished: finished) }
    }
}

// MARK: - PDF

struct PDFKitView: UIViewRepresentable {
    let url: URL
    let startPage: Int
    @Binding var jump: Int?
    let onPage: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.backgroundColor = UIColor(Palette.bg)
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.displaysPageBreaks = true
        v.pageBreakMargins = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        v.autoScales = true
        if let doc = PDFDocument(url: url) {
            v.document = doc
            v.minScaleFactor = v.scaleFactorForSizeToFit
            if startPage > 0, let p = doc.page(at: min(startPage, doc.pageCount - 1)) {
                DispatchQueue.main.async { v.go(to: p) }
            }
            DispatchQueue.main.async { context.coordinator.report(v) }
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.changed(_:)),
                                               name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        context.coordinator.onPage = onPage
        if let j = jump, let p = v.document?.page(at: j) {
            v.go(to: p)
            DispatchQueue.main.async { jump = nil }
        }
    }

    final class Coordinator: NSObject {
        var onPage: (Int, Int) -> Void
        init(onPage: @escaping (Int, Int) -> Void) { self.onPage = onPage }
        @objc func changed(_ n: Notification) { if let v = n.object as? PDFView { report(v) } }
        func report(_ v: PDFView) {
            guard let doc = v.document, let p = v.currentPage else { return }
            onPage(doc.index(for: p), doc.pageCount)
        }
    }
}

// MARK: - EPUB

struct EpubWebView: UIViewRepresentable {
    let url: URL
    let root: URL
    @Binding var restore: Double?
    let fontSize: Double
    let onScroll: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScroll: onScroll) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        ucc.add(context.coordinator, name: "pos")
        cfg.userContentController = ucc
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.isOpaque = false
        v.backgroundColor = UIColor(Palette.bg)
        v.scrollView.backgroundColor = UIColor(Palette.bg)
        v.navigationDelegate = context.coordinator
        context.coordinator.root = root
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        let c = context.coordinator
        c.onScroll = onScroll
        c.fontSize = fontSize
        if c.loaded != url {
            c.loaded = url
            c.pendingRestore = restore ?? 0
            v.loadFileURL(url, allowingReadAccessTo: root)
            DispatchQueue.main.async { restore = nil }
        } else if let r = restore {
            v.evaluateJavaScript("window.__sakuGo(\(r))")
            DispatchQueue.main.async { restore = nil }
        }
        if c.appliedFont != fontSize, c.ready {
            c.appliedFont = fontSize
            v.evaluateJavaScript("window.__sakuFont(\(fontSize))")
        }
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "pos")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onScroll: (Double) -> Void
        var root: URL?
        var loaded: URL?
        var pendingRestore = 0.0
        var fontSize = 19.0
        var appliedFont = 0.0
        var ready = false
        init(onScroll: @escaping (Double) -> Void) { self.onScroll = onScroll }

        func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
            if let f = m.body as? Double { onScroll(min(1, max(0, f))) }
            else if let n = m.body as? NSNumber { onScroll(min(1, max(0, n.doubleValue))) }
        }

        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            appliedFont = fontSize
            w.evaluateJavaScript("window.__sakuFont(\(fontSize)); setTimeout(function(){ window.__sakuGo(\(pendingRestore)) }, 60)")
        }

        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Stay inside the book: no web pages, no other files.
            if let u = a.request.url, u.isFileURL, let root, u.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }

    static let script = """
    (function(){
      var head = document.head || document.documentElement;
      var m = document.querySelector('meta[name=viewport]');
      if (!m) { m = document.createElement('meta'); m.name = 'viewport'; head.appendChild(m); }
      m.content = 'width=device-width, initial-scale=1, maximum-scale=1';
      var st = document.createElement('style');
      st.textContent = "html{-webkit-text-size-adjust:100%;background:#0A0C11!important}" +
        "body{background:#0A0C11!important;color:#E4E5E9!important;font-family:ui-serif,Georgia,serif!important;" +
        "font-size:var(--saku-fs,19px)!important;line-height:1.62!important;margin:0!important;" +
        "padding:28px 22px 120px!important;overflow-wrap:break-word}" +
        "*{color:inherit!important;background-color:transparent!important;border-color:#2B2E34!important}" +
        "a{color:#CD90E0!important}img,svg,video{max-width:100%!important;height:auto!important}" +
        "pre{white-space:pre-wrap}h1,h2,h3{line-height:1.3!important}";
      head.appendChild(st);
      window.__sakuFont = function(px){ document.documentElement.style.setProperty('--saku-fs', px + 'px'); };
      window.__sakuGo = function(f){
        var h = document.documentElement.scrollHeight - window.innerHeight;
        window.scrollTo(0, Math.max(0, f * h));
      };
      var t = null;
      window.addEventListener('scroll', function(){
        if (t) clearTimeout(t);
        t = setTimeout(function(){
          var h = document.documentElement.scrollHeight - window.innerHeight;
          window.webkit.messageHandlers.pos.postMessage(h > 0 ? window.scrollY / h : 1);
        }, 250);
      }, {passive: true});
    })();
    """
}
