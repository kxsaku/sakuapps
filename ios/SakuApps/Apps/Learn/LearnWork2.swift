import SwiftUI
import UIKit
import WebKit
import PhotosUI
import PDFKit
import AVKit
import AVFoundation
import QuickLook
import UniformTypeIdentifiers

// SakuLearn "Work" area, second half: discussions (DiscussionThread.jsx, DiscussionEntry.jsx, the graded-discussion
// section of AssignmentDetail.jsx), the rich text editors (CanvasTextEditor.jsx, RichTextEditor.jsx), the Canvas HTML
// view (CanvasContent.jsx), media (AudioPlayer.jsx), the page and file screens (PageView.jsx, FileViewer.jsx), and
// the demo fixtures for all of it.

// MARK: - Models

/// A Canvas discussion topic plus `view` (the full entry tree). `view` is empty when Canvas hides replies.
struct LWorkTopic: Decodable {
    struct Author: Decodable { let display_name: String? }
    struct Participant: Decodable {
        let id: Int
        let display_name: String?
        let avatar_image_url: String?
    }
    struct ViewTree: Decodable {
        let participants: [Participant]?
        let view: [LWorkEntry]?
        let forced_entries: [FlexInt]?
    }
    let id: Int
    let title: String?
    let message: String?
    let posted_at: String?
    let user_name: String?
    let author: Author?
    let require_initial_post: FlexBool?
    let view: ViewTree?
    let error: String?
}

struct LWorkEntry: Decodable {
    let id: Int
    let user_id: Int?
    let message: String?
    let created_at: String?
    let updated_at: String?
    let deleted: FlexBool?
    let attachment: LWorkFileAttachment?
    let replies: [LWorkEntry]?
}

struct LWorkFileAttachment: Decodable, Hashable {
    let id: Int?
    let display_name: String?
    let filename: String?
    let url: String?
    let content_type: String?
    let size: FlexInt?

    enum CodingKeys: String, CodingKey {
        case id, display_name, filename, url, size
        case content_type = "content-type"
    }

    var name: String { display_name ?? filename ?? "Attachment" }
    var isAudio: Bool {
        let n = name.lowercased()
        return [".m4a", ".mp3", ".ogg", ".wav", ".aac", ".flac", ".wma"].contains { n.hasSuffix($0) } || (content_type ?? "").hasPrefix("audio/")
    }
    var isVideo: Bool {
        let n = name.lowercased()
        return [".mp4", ".mov", ".m4v", ".webm"].contains { n.hasSuffix($0) } || (content_type ?? "").hasPrefix("video/")
    }
}

/// An entry ready to show: author resolved from the participants list, deleted/empty entries dropped.
struct LWorkEntryItem: Identifiable {
    let id: Int
    let name: String
    let time: String?
    let message: String?
    let attachment: LWorkFileAttachment?
    let replies: [LWorkEntryItem]

    var replyCount: Int { replies.reduce(0) { $0 + 1 + $1.replyCount } }

    /// DiscussionThread.jsx: valid entries, names from participants, newest first at the top level.
    static func build(_ topic: LWorkTopic) -> [LWorkEntryItem] {
        var names: [Int: String] = [:]
        for p in topic.view?.participants ?? [] { names[p.id] = p.display_name }
        func valid(_ e: LWorkEntry) -> Bool {
            if e.deleted?.value == true { return false }
            return !(e.message ?? "").isEmpty || e.attachment != nil
        }
        func convert(_ e: LWorkEntry) -> LWorkEntryItem {
            let name: String = e.user_id.flatMap { names[$0] } ?? "Unknown"
            let kids: [LWorkEntryItem] = (e.replies ?? []).filter(valid).map(convert)
            return LWorkEntryItem(id: e.id, name: name, time: e.created_at ?? e.updated_at,
                                  message: e.message, attachment: e.attachment, replies: kids)
        }
        let top: [LWorkEntryItem] = (topic.view?.view ?? []).filter(valid).map(convert)
        return Array(top.reversed())
    }

    static func mustReplyFirst(_ topic: LWorkTopic, _ entries: [LWorkEntryItem]) -> Bool {
        let posted = !entries.isEmpty || !(topic.view?.forced_entries ?? []).isEmpty
        return (topic.require_initial_post?.value ?? false) && !posted
    }
}

struct LWorkPage: Decodable {
    let title: String?
    let body: String?
    let url: String?
}

struct LWorkFileInfo: Decodable {
    let url: String?
    let filename: String?
    let content_type: String?
    let size: FlexInt?
}

// MARK: - Simple HTML to styled text (entry messages, Smart Study, Summary)

enum LWorkRichText {
    /// True when the HTML needs the web view (embeds, images, tables); everything else renders natively.
    static func needsWeb(_ html: String) -> Bool {
        html.range(of: "<(img|iframe|video|audio|table|object|embed)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Paragraphs, line breaks, headings, lists, bold/italic/underline/strike, code and links.
    static func attributed(_ html: String, size: CGFloat = 15) -> AttributedString {
        var out = AttributedString()
        var bold = 0, italic = 0, underline = 0, strike = 0, code = 0, quote = 0, heading = 0, pre = 0
        var links: [URL?] = []
        var listOrdered: [Bool] = []
        var listCount: [Int] = []
        var pending = 0
        var skip = 0

        func breakLine(_ n: Int) { if !out.characters.isEmpty { pending = max(pending, n) } }
        func flush() {
            if pending > 0 && !out.characters.isEmpty { out.append(AttributedString(String(repeating: "\n", count: pending))) }
            pending = 0
        }
        func piece(_ text: String) -> AttributedString {
            var a = AttributedString(text)
            let s: CGFloat = heading > 0 ? size + CGFloat(max(0, 5 - heading)) * 2 : size
            var f = Font.system(size: s, weight: (bold > 0 || heading > 0) ? .semibold : .regular,
                                design: (code > 0 || pre > 0) ? .monospaced : .default)
            if italic > 0 { f = f.italic() }
            a.font = f
            if underline > 0 { a.underlineStyle = Text.LineStyle.single }
            if strike > 0 { a.strikethroughStyle = Text.LineStyle.single }
            if quote > 0 || code > 0 { a.foregroundColor = Palette.text2 }
            if let l = links.last, let u = l { a.link = u }
            return a
        }

        guard let re = try? NSRegularExpression(pattern: "<[^>]*>|[^<]+") else { return AttributedString(LWorkText.plain(html)) }
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tok = ns.substring(with: m.range)
            if tok.hasPrefix("<") {
                let closing = tok.hasPrefix("</")
                let body = tok.dropFirst(closing ? 2 : 1)
                let name = String(body.prefix { $0.isLetter || $0.isNumber }).lowercased()
                switch name {
                case "script", "style": skip += closing ? -1 : 1; skip = max(0, skip)
                case "br": if !out.characters.isEmpty || pending > 0 { flush(); out.append(AttributedString("\n")) }
                case "p", "div", "section", "article", "header", "footer", "tr", "table": breakLine(2)
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    breakLine(2)
                    heading = closing ? 0 : (Int(name.dropFirst()) ?? 3)
                case "blockquote": breakLine(2); quote += closing ? -1 : 1
                case "pre": breakLine(2); pre += closing ? -1 : 1
                case "ul", "ol":
                    breakLine(listOrdered.isEmpty ? 2 : 1)
                    if closing { if !listOrdered.isEmpty { listOrdered.removeLast(); listCount.removeLast() } }
                    else { listOrdered.append(name == "ol"); listCount.append(0) }
                case "li":
                    if closing { breakLine(1) } else {
                        breakLine(1)
                        flush()
                        let depth = max(0, listOrdered.count - 1)
                        var mark = "\u{2022} "
                        if let o = listOrdered.last, o, !listCount.isEmpty {
                            listCount[listCount.count - 1] += 1
                            mark = "\(listCount[listCount.count - 1]). "
                        }
                        out.append(piece(String(repeating: "    ", count: depth) + mark))
                    }
                case "strong", "b": bold += closing ? -1 : 1
                case "em", "i": italic += closing ? -1 : 1
                case "u": underline += closing ? -1 : 1
                case "s", "strike", "del": strike += closing ? -1 : 1
                case "code": code += closing ? -1 : 1
                case "a":
                    if closing { if !links.isEmpty { links.removeLast() } }
                    else {
                        let href = LWorkRouter.match(#"href\s*=\s*["']([^"']*)["']"#, tok)?.first.map { LWorkText.decodeEntities($0) }
                        links.append(href.flatMap { URL(string: $0) })
                    }
                default: break
                }
                bold = max(0, bold); italic = max(0, italic); underline = max(0, underline); strike = max(0, strike)
                code = max(0, code); quote = max(0, quote); pre = max(0, pre)
            } else if skip == 0 {
                var text = LWorkText.decodeEntities(tok)
                if pre == 0 {
                    text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    if out.characters.isEmpty || pending > 0 || out.characters.last == "\n" {
                        text = String(text.drop { $0 == " " })
                    }
                }
                if text.isEmpty { continue }
                flush()
                out.append(piece(text))
            }
        }
        return out
    }
}

// MARK: - Canvas HTML view (components/CanvasContent.jsx)

/// Canvas HTML in a web view: no cookies kept, `<script>` and inline handlers stripped, our code runs in an isolated
/// JavaScript world the page cannot reach. Links come back through `onLink` (raw href); LTI tools become tap-to-open
/// cards, Instructure Media embeds become video players, Canvas media uploads show as labelled placeholders (the server
/// cannot stream them on page load), light backgrounds and dark text are adjusted for the dark theme.
struct LWorkCanvasContent: View {
    let store: LearnStore
    let html: String
    let courseId: Int?
    let base: URL?
    let onLink: (String) -> Void
    @State private var height: CGFloat = 24

    init(store: LearnStore, html: String, courseId: Int?, base: URL?, onLink: @escaping (String) -> Void) {
        self.store = store; self.html = html; self.courseId = courseId; self.base = base; self.onLink = onLink
    }

    var body: some View {
        LWorkCanvasWeb(html: html, courseId: courseId, base: base ?? store.canvasBase ?? store.api.base, height: $height,
                       onLink: onLink, onLTI: { cid, url in launchTool(cid, url) },
                       resolveMedia: { cid, url in (try? await store.workLTIMediaJSON(course: cid, url: url)) ?? nil })
            .frame(height: height)
            .frame(maxWidth: .infinity)
    }

    private func launchTool(_ cid: Int, _ url: String) {
        Task {
            do {
                if let u = try await store.workLTILaunch(course: cid, url: url) { onLink(u.absoluteString) }
                else { store.toaster.show("This media must be viewed in Canvas", tone: .warn) }
            } catch {
                store.toaster.show("This media must be viewed in Canvas", tone: .warn)
            }
        }
    }
}

/// Forwards script messages without the user content controller keeping the coordinator alive.
private final class LWorkWeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(u, didReceive: m)
    }
}

private struct LWorkCanvasWeb: UIViewRepresentable {
    let html: String
    let courseId: Int?
    let base: URL?
    @Binding var height: CGFloat
    let onLink: (String) -> Void
    let onLTI: (Int, String) -> Void
    let resolveMedia: (Int, String) async -> String?

    static var world: WKContentWorld { .world(name: "lworkContent") }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        let ucc = cfg.userContentController
        ucc.add(LWorkWeakHandler(context.coordinator), contentWorld: Self.world, name: "lwork")
        ucc.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        v.scrollView.bounces = false
        v.navigationDelegate = context.coordinator
        context.coordinator.web = v
        context.coordinator.load(html)
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loaded != html { context.coordinator.load(html) }
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "lwork", contentWorld: world)
        v.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: LWorkCanvasWeb
        weak var web: WKWebView?
        var loaded: String?
        var allowNext = false
        init(_ p: LWorkCanvasWeb) { parent = p }

        func load(_ html: String) {
            loaded = html
            allowNext = true
            web?.loadHTMLString(LWorkCanvasWeb.document(html), baseURL: parent.base)
        }

        func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let d = m.body as? [String: Any], let t = d["t"] as? String else { return }
            switch t {
            case "h":
                let h = (d["v"] as? NSNumber)?.doubleValue ?? 0
                let nh = max(20, CGFloat(h).rounded(.up))
                if abs(nh - parent.height) > 0.5 { parent.height = nh }
            case "link":
                if let href = d["href"] as? String { parent.onLink(href) }
            case "lti":
                let cid = (d["cid"] as? NSNumber)?.intValue ?? Int((d["cid"] as? String) ?? "") ?? parent.courseId ?? 0
                if cid > 0, let url = d["url"] as? String { parent.onLTI(cid, url) }
            case "media":
                guard let id = d["id"] as? String, let url = d["url"] as? String else { return }
                let cid = (d["cid"] as? NSNumber)?.intValue ?? Int((d["cid"] as? String) ?? "") ?? parent.courseId ?? 0
                let title = (d["title"] as? String) ?? "Embedded media"
                let resolve = parent.resolveMedia
                Task { @MainActor [weak self] in
                    let json = cid > 0 ? await resolve(cid, url) : nil
                    guard let self, let w = self.web else { return }
                    let js: String
                    if let json { js = "window.__slMedia(\(LWorkText.jsLiteral(id)), \(json))" }
                    else { js = "window.__slCard(\(LWorkText.jsLiteral(id)), \(LWorkText.jsLiteral(title)), 'Tap to open', true)" }
                    w.evaluateJavaScript(js, in: nil, in: LWorkCanvasWeb.world, completionHandler: nil)
                }
            default: break
            }
        }

        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Embedded frames may navigate on their own; the page itself never leaves this view.
            guard let frame = a.targetFrame else {
                if let u = a.request.url { parent.onLink(u.absoluteString) }
                decisionHandler(.cancel); return
            }
            if !frame.isMainFrame { decisionHandler(.allow); return }
            if allowNext { allowNext = false; decisionHandler(.allow); return }
            if a.navigationType == .linkActivated, let u = a.request.url { parent.onLink(u.absoluteString) }
            decisionHandler(.cancel)
        }
    }

    /// Canvas HTML wrapped in our page. Scripts and inline event handlers are removed before it is loaded.
    static func document(_ html: String) -> String {
        var h = html.replacingOccurrences(of: "<script\\b[^>]*>[\\s\\S]*?</script\\s*>", with: "", options: [.regularExpression, .caseInsensitive])
        h = h.replacingOccurrences(of: "<script\\b[^>]*/?>", with: "", options: [.regularExpression, .caseInsensitive])
        h = h.replacingOccurrences(of: "\\son[a-z]+\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", with: "", options: [.regularExpression, .caseInsensitive])
        h = h.replacingOccurrences(of: "javascript:", with: "", options: .caseInsensitive)
        return "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1,maximum-scale=1\">"
            + "<style>\(css)</style></head><body><div id=\"lw-root\">\(h)</div></body></html>"
    }

    static let css = """
    html,body{margin:0;padding:0;background:transparent;-webkit-text-size-adjust:100%}
    body{color:#EFF0F3;font:15px/1.65 -apple-system,system-ui,sans-serif;overflow-wrap:break-word;word-wrap:break-word}
    #lw-root{display:flow-root}
    #lw-root>:first-child{margin-top:0}#lw-root>:last-child{margin-bottom:0}
    a{color:#79B1E0;text-decoration:underline;text-underline-offset:2px}
    p{margin:0 0 10px}h1,h2,h3,h4,h5{line-height:1.3;margin:16px 0 8px;font-weight:600}
    h1{font-size:21px}h2{font-size:19px}h3{font-size:17px}h4,h5{font-size:15px}
    img{max-width:100%;height:auto;border-radius:8px}
    iframe{max-width:100%;border:1px solid #2B2E34;border-radius:8px}
    iframe.lw-embed{display:block;width:100%;margin:8px auto}
    table{display:block;overflow-x:auto;border-collapse:collapse;max-width:100%;margin:8px 0}
    td,th{border:1px solid #2B2E34;padding:6px 8px;vertical-align:top}
    pre{white-space:pre-wrap;background:#1B1D23;padding:10px;border-radius:8px;font-size:13px}
    code{font-family:ui-monospace,Menlo,monospace;font-size:13px}
    blockquote{margin:8px 0;padding-left:12px;border-left:3px solid #3F424A;color:#AFB3BB}
    ul,ol{padding-left:22px;margin:0 0 10px}hr{border:none;height:1px;background:#2B2E34;margin:16px 0}
    video{width:100%;border-radius:8px;background:#000;display:block}
    .lw-box{margin:12px 0;border-radius:12px;overflow:hidden;background:#12151A;border:1px solid #2B2E34}
    .lw-player{aspect-ratio:16/9;background:#1B1D23;display:flex;align-items:center;justify-content:center}
    .lw-dot{width:44px;height:44px;border-radius:50%;background:#24272D;display:flex;align-items:center;justify-content:center}
    .lw-meta{padding:10px 12px}.lw-title{font-size:13px;font-weight:600;color:#EFF0F3}
    .lw-sub{font-size:11px;color:#7C8089;margin-top:2px}
    .lw-card{display:flex;align-items:center;gap:12px;padding:12px;margin:12px 0;border-radius:12px;background:#12151A;border:1px solid #2B2E34}
    .lw-card.tap{cursor:pointer}.lw-card.tap:active{opacity:.7}
    .lw-icon{width:36px;height:36px;border-radius:10px;background:#24272D;display:flex;align-items:center;justify-content:center;flex:none}
    .lw-place{padding:10px 12px;font-size:13px;color:#7C8089;background:#1B1D23;border-radius:8px;margin:6px 0;display:flex;align-items:center;gap:8px}
    """

    static let script = """
    (function(){
      var root = document.getElementById('lw-root'); if (!root) return;
      function post(m){ try { window.webkit.messageHandlers.lwork.postMessage(m); } catch(e){} }
      var PLAY = '<svg width="16" height="16" viewBox="0 0 24 24" fill="#AFB3BB"><polygon points="6 4 20 12 6 20 6 4"/></svg>';
      var SPK = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/></svg>';
      var n = 0;
      function el(tag, cls, text){ var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
      function ltiUrl(src){ try { var u = new URL(src, 'https://placeholder.invalid'); return u.searchParams.get('url') || src; } catch(e){ return src; } }
      function courseOf(src){ var m = src.match(/\\/courses\\/(\\d+)\\//); return m ? m[1] : null; }
      function card(id, title, sub, tappable, cid, url){
        var c = el('div', 'lw-card' + (tappable ? ' tap' : ''));
        var i = el('div', 'lw-icon'); i.innerHTML = PLAY; c.appendChild(i);
        var t = el('div'); t.appendChild(el('div', 'lw-title', title)); t.appendChild(el('div', 'lw-sub', sub)); c.appendChild(t);
        if (tappable) { c.setAttribute('data-cid', cid || ''); c.setAttribute('data-url', url || ''); c.setAttribute('data-title', title); }
        c.id = id;
        return c;
      }
      window.__slCard = function(id, title, sub, tappable){
        var w = document.getElementById(id); if (!w) return;
        w.replaceWith(card(id, title, sub, tappable, w.getAttribute('data-cid'), w.getAttribute('data-url')));
        size();
      };
      window.__slMedia = function(id, data){
        var w = document.getElementById(id); if (!w) return;
        var box = el('div', 'lw-box');
        var v = document.createElement('video');
        v.controls = true; v.playsInline = true; v.setAttribute('playsinline', ''); v.preload = 'metadata';
        if (data.thumbnail) v.poster = data.thumbnail;
        var order = ['high', 'standard', 'low'];
        (data.sources || []).slice().sort(function(a, b){ return order.indexOf(a.definition) - order.indexOf(b.definition); }).forEach(function(s){
          var so = document.createElement('source'); so.src = s.url; so.type = s.mime_type || 'video/mp4'; v.appendChild(so);
        });
        (data.captions || []).forEach(function(c){
          if (!c.url) return;
          var tr = document.createElement('track'); tr.kind = 'captions'; tr.src = c.url; tr.srclang = c.srclang || 'en'; tr.label = c.label || c.srclang || 'English'; v.appendChild(tr);
        });
        box.appendChild(v);
        if (data.title) { var m = el('div', 'lw-meta'); m.appendChild(el('div', 'lw-title', data.title)); box.appendChild(m); }
        v.addEventListener('loadedmetadata', size);
        w.replaceWith(box);
        size();
      };
      Array.prototype.slice.call(root.querySelectorAll('iframe')).forEach(function(f){
        var src = f.getAttribute('src') || '';
        var isLti = f.classList.contains('lti-embed') || src.indexOf('external_tools') >= 0 || src.indexOf('instructuremedia') >= 0 || src.indexOf('lti/launch') >= 0;
        var isAtt = src.indexOf('media_attachments_iframe') >= 0;
        if (!isLti && !isAtt) {
          if (src.indexOf('//') === 0) src = 'https:' + src; else if (src.indexOf('http://') === 0) src = 'https://' + src.slice(7);
          if (src) f.setAttribute('src', src);
          f.setAttribute('referrerpolicy', 'strict-origin-when-cross-origin');
          var w = parseInt(f.getAttribute('width')), h = parseInt(f.getAttribute('height'));
          if (w > 0 && h > 0) { f.style.aspectRatio = w + ' / ' + h; f.style.height = 'auto'; }
          f.style.width = '100%'; f.classList.add('lw-embed');
          return;
        }
        if (isAtt) {
          var type = f.getAttribute('data-media-type') || (src.indexOf('type=audio') >= 0 ? 'audio' : 'video');
          var t = (f.getAttribute('title') || '').replace(/^(Audio|Video) player for /, '');
          var p = el('div', 'lw-place');
          p.innerHTML = type === 'audio' ? SPK : PLAY;
          p.appendChild(document.createTextNode(' ' + (t || (type === 'audio' ? 'Audio attachment' : 'Video attachment'))));
          f.replaceWith(p);
          return;
        }
        var title = f.getAttribute('title') || 'Embedded media';
        var id = 'lw-m-' + (n++);
        var cid = courseOf(src); var tool = ltiUrl(src);
        var wrap = el('div', 'lw-box'); wrap.id = id;
        wrap.setAttribute('data-cid', cid || ''); wrap.setAttribute('data-url', tool || '');
        var pl = el('div', 'lw-player'); var dot = el('div', 'lw-dot'); dot.innerHTML = PLAY; pl.appendChild(dot); wrap.appendChild(pl);
        var meta = el('div', 'lw-meta'); meta.appendChild(el('div', 'lw-title', title)); meta.appendChild(el('div', 'lw-sub', 'Loading media')); wrap.appendChild(meta);
        f.replaceWith(wrap);
        if (!tool) { window.__slCard(id, title, 'This media must be viewed in Canvas', false); return; }
        if (tool.indexOf('custom_arc_media_id') >= 0) post({t: 'media', id: id, cid: cid || '', url: tool, title: title});
        else window.__slCard(id, title, 'Tap to open', true);
      });
      Array.prototype.slice.call(root.querySelectorAll('img[data-decorative="true"]')).forEach(function(img){
        var w = img.getAttribute('width');
        if (w === '100%' || (w && parseInt(w) > 600)) {
          var hr = document.createElement('hr'); var p = img.parentElement;
          if (p && p.children.length === 1 && (p.tagName === 'P' || p.tagName === 'DIV')) p.replaceWith(hr); else img.replaceWith(hr);
        }
      });
      var cx = document.createElement('canvas').getContext('2d');
      function rgb(c){
        if (!c) return null;
        var m = c.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)/); if (m) return {r: +m[1], g: +m[2], b: +m[3]};
        try { cx.fillStyle = '#fff'; cx.fillStyle = c; var h = cx.fillStyle;
          if (h === '#ffffff' && !/^(#fff|#ffffff|white)$/i.test(c.trim())) return null;
          if (h.charAt(0) !== '#') { var mm = h.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)/); return mm ? {r: +mm[1], g: +mm[2], b: +mm[3]} : null; }
          return {r: parseInt(h.slice(1,3),16), g: parseInt(h.slice(3,5),16), b: parseInt(h.slice(5,7),16)};
        } catch(e){ return null; }
      }
      function lum(c){ return (0.299*c.r + 0.587*c.g + 0.114*c.b) / 255; }
      function lighten(c, a){ return 'rgb(' + Math.round(c.r + (255-c.r)*a) + ', ' + Math.round(c.g + (255-c.g)*a) + ', ' + Math.round(c.b + (255-c.b)*a) + ')'; }
      Array.prototype.slice.call(root.querySelectorAll('[style]')).forEach(function(e){
        var w = e.style.width; if (w && /px$/.test(w) && parseInt(w) > 400) e.style.width = '100%';
        var fs = e.style.fontSize, px = 0;
        if (fs) { if (/px$/.test(fs)) px = parseFloat(fs); else if (/pt$/.test(fs)) px = parseFloat(fs) * 1.333;
          if (px > 0) { if (px < 11) e.style.fontSize = '11px'; else if (px > 32) e.style.fontSize = '32px'; } }
        var bg = rgb(e.style.backgroundColor);
        if (bg) { var l = lum(bg); if (l > 0.9) e.style.backgroundColor = ''; else if (l > 0.5) e.style.backgroundColor = 'rgba(' + bg.r + ', ' + bg.g + ', ' + bg.b + ', 0.12)'; }
        var co = rgb(e.style.color); if (co && lum(co) < 0.3) e.style.color = lighten(co, 0.5);
      });
      Array.prototype.slice.call(root.querySelectorAll('font[color]')).forEach(function(e){
        var co = rgb(e.getAttribute('color')); if (co && lum(co) < 0.3) { e.setAttribute('color', ''); e.style.color = lighten(co, 0.5); }
      });
      document.addEventListener('click', function(ev){
        var c = ev.target.closest ? ev.target.closest('.lw-card.tap') : null;
        if (c) { ev.preventDefault(); post({t: 'lti', cid: c.getAttribute('data-cid') || '', url: c.getAttribute('data-url') || '', title: c.getAttribute('data-title') || ''}); return; }
        var a = ev.target.closest ? ev.target.closest('a') : null;
        if (!a) return;
        var href = a.getAttribute('href'); if (!href) return;
        ev.preventDefault();
        post({t: 'link', href: href});
      }, true);
      var last = 0;
      function size(){ var h = Math.ceil(root.getBoundingClientRect().height); if (h !== last) { last = h; post({t: 'h', v: h}); } }
      if (window.ResizeObserver) new ResizeObserver(size).observe(root);
      Array.prototype.slice.call(root.querySelectorAll('img')).forEach(function(i){ i.addEventListener('load', size); i.addEventListener('error', size); });
      size(); setTimeout(size, 300); setTimeout(size, 1200);
    })();
    """
}

// MARK: - Rich text editor (CanvasTextEditor.jsx and RichTextEditor.jsx)

/// A contenteditable editor in a web view with a native toolbar. `.canvas` is the full Canvas-style toolbar used for
/// text submissions (blocks, fonts, colours, alignment, lists, links, images, media, tables, equations, symbols,
/// HTML source, full screen, word count); `.basic` is the compact one used for discussion replies. Page JavaScript
/// is off; the editor's own script runs in an isolated world. Emits "" while there is no content.
struct LWorkRichEditor: View {
    enum Mode { case basic, canvas }

    @ObservedObject var store: LearnStore
    @Binding var html: String
    let mode: Mode
    let placeholder: String
    let minHeight: CGFloat
    let canvasURL: String?
    var fullscreen = false

    @StateObject private var ed = LWorkEditorController()
    @State private var linkOpen = false
    @State private var linkText = "https://"
    @State private var mediaOpen = false
    @State private var mediaText = ""
    @State private var equationOpen = false
    @State private var sourceOpen = false
    @State private var fullOpen = false
    @State private var photosOpen = false
    @State private var filesOpen = false
    @State private var uploading = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    init(store: LearnStore, html: Binding<String>, mode: Mode, placeholder: String, minHeight: CGFloat,
         canvasURL: String? = nil, fullscreen: Bool = false) {
        self.store = store
        self._html = html
        self.mode = mode
        self.placeholder = placeholder
        self.minHeight = minHeight
        self.canvasURL = canvasURL
        self.fullscreen = fullscreen
    }

    private var canvasHost: String? {
        let s = (canvasURL ?? store.canvasBase?.absoluteString ?? "").replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        return s.isEmpty ? nil : s
    }

    private var editorHeight: CGFloat { max(minHeight, min(ed.contentHeight + 8, max(minHeight, 560))) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(Palette.line).frame(height: 1)
            LWorkEditorWeb(html: html, placeholder: placeholder, controller: ed)
                .frame(height: fullscreen ? nil : editorHeight)
                .frame(maxHeight: fullscreen ? .infinity : nil)
                .animation(Motion.quick, value: editorHeight)
            if mode == .canvas {
                Rectangle().fill(Palette.line).frame(height: 1)
                HStack {
                    if uploading {
                        ProgressView().controlSize(.mini).tint(Palette.text3)
                        Text("Uploading image...").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Text("\(ed.words) word\(ed.words == 1 ? "" : "s")").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
                .padding(.horizontal, Space.m)
                .frame(height: 28)
            } else if uploading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).tint(Palette.text3)
                    Text("Uploading image...").font(Type_.caption).foregroundStyle(Palette.text3)
                    Spacer()
                }
                .padding(.horizontal, Space.m)
                .frame(height: 26)
            }
        }
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .onAppear {
            ed.onChange = { h in if h != html { html = h } }
            ed.onPasteImage = { file in Task { await insertImages([file]) } }
        }
        .alert("Insert link", isPresented: $linkOpen) {
            TextField("Enter URL:", text: $linkText)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Insert") {
                let u = linkText.trimmingCharacters(in: .whitespaces)
                if !u.isEmpty && u != "https://" { ed.link(u) }
            }
        }
        .alert("Insert media", isPresented: $mediaOpen) {
            TextField("Video URL (YouTube, Vimeo, ...)", text: $mediaText)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Insert") { insertMedia(mediaText) }
        }
        .sheet(isPresented: $equationOpen) {
            LWorkEquationSheet(host: canvasHost) { ed.insert($0) }
        }
        .sheet(isPresented: $sourceOpen) {
            LWorkSourceSheet(html: html) { new in
                html = new
                ed.set(new)
            }
        }
        .fullScreenCover(isPresented: $fullOpen) {
            NavigationStack {
                LWorkRichEditor(store: store, html: $html, mode: mode, placeholder: placeholder, minHeight: minHeight,
                                canvasURL: canvasURL, fullscreen: true)
                    .padding(Space.m)
                    .background(Palette.bg)
                    .navigationTitle("Editor")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button("Done") { fullOpen = false } }
                    }
            }
        }
        .onChange(of: fullOpen) { _, isOn in if !isOn { ed.set(html) } }
        .modifier(LWorkPickers(photos: $photosOpen, files: $filesOpen, imagesOnly: true, enabled: mode == .canvas, onPick: { files in
            Task { await insertImages(files) }
        }))
    }

    // MARK: toolbar

    @ViewBuilder private var toolbar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                if mode == .canvas {
                    blockMenu
                    divider
                }
                fontMenu
                sizeMenu
                divider
                tool("bold", "bold", "Bold")
                tool("italic", "italic", "Italic")
                tool("underline", "underline", "Underline")
                tool("strikethrough", "strikeThrough", "Strikethrough")
                if mode == .canvas {
                    divider
                    colorMenu(highlight: false)
                    colorMenu(highlight: true)
                    tool("textformat.superscript", "superscript", "Superscript")
                    tool("textformat.subscript", "subscript", "Subscript")
                    divider
                    alignMenu
                }
                divider
                tool("list.number", "insertOrderedList", "Numbered list")
                tool("list.bullet", "insertUnorderedList", "Bulleted list")
                if mode == .canvas {
                    tool("decrease.indent", "outdent", "Decrease indent")
                    tool("increase.indent", "indent", "Increase indent")
                    Menu {
                        Button("Left to right") { ed.dir("ltr") }
                        Button("Right to left") { ed.dir("rtl") }
                    } label: { glyph("arrow.left.arrow.right", on: false) }
                    .accessibilityLabel("Text direction")
                }
                divider
                button("link", "Insert link") { linkText = "https://"; linkOpen = true }
                if mode == .canvas {
                    Menu {
                        Button("Photo Library", systemImage: "photo.on.rectangle") { photosOpen = true }
                        Button("Files", systemImage: "folder") { filesOpen = true }
                    } label: { glyph("photo", on: false) }
                    .disabled(uploading)
                    .accessibilityLabel("Insert image")
                    button("play.rectangle", "Insert media") { mediaText = ""; mediaOpen = true }
                    tableMenu
                    button("function", "Insert equation") { equationOpen = true }
                        .disabled(canvasHost == nil)
                    charMenu
                }
                divider
                button("eraser", "Clear formatting") { ed.exec("removeFormat") }
                if mode == .canvas {
                    button("chevron.left.forwardslash.chevron.right", "HTML source") { sourceOpen = true }
                    if !fullscreen {
                        button("arrow.up.left.and.arrow.down.right", "Full screen") { fullOpen = true }
                    }
                }
            }
            .padding(.horizontal, 6)
        }
        .scrollIndicators(.hidden)
        .frame(height: 42)
        .background(Palette.surface3.opacity(0.5))
    }

    private var divider: some View {
        Rectangle().fill(Palette.line).frame(width: 1, height: 20).padding(.horizontal, 4)
    }

    private func glyph(_ symbol: String, on: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(on ? accent : Palette.text2)
            .frame(width: 34, height: 34)
            .background(on ? accent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            .contentShape(Rectangle())
    }

    private func tool(_ symbol: String, _ command: String, _ label: String) -> some View {
        Button { ed.exec(command) } label: { glyph(symbol, on: ed.state[command] ?? false) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(symbol, on: false) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func textLabel(_ s: String) -> some View {
        HStack(spacing: 3) {
            Text(s).font(Type_.caption.weight(.semibold)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .foregroundStyle(Palette.text2)
        .padding(.horizontal, 8)
        .frame(height: 34)
        .contentShape(Rectangle())
    }

    private var blockMenu: some View {
        Menu {
            Button("Paragraph") { ed.exec("formatBlock", "<p>") }
            Button("Heading 2") { ed.exec("formatBlock", "<h2>") }
            Button("Heading 3") { ed.exec("formatBlock", "<h3>") }
            Button("Heading 4") { ed.exec("formatBlock", "<h4>") }
            Button("Preformatted") { ed.exec("formatBlock", "<pre>") }
        } label: { textLabel("Format") }
        .accessibilityLabel("Block format")
    }

    private static let fonts = ["Arial", "Georgia", "Times New Roman", "Courier New", "Verdana", "Trebuchet MS", "Garamond", "Palatino"]

    private var fontMenu: some View {
        Menu {
            Button("Default") { ed.exec("fontName", "inherit") }
            ForEach(Self.fonts, id: \.self) { f in Button(f) { ed.exec("fontName", f) } }
        } label: { textLabel("Font") }
        .accessibilityLabel("Font")
    }

    private var sizeMenu: some View {
        Menu {
            if mode == .canvas {
                ForEach(Array(["8pt", "10pt", "12pt", "14pt", "18pt", "24pt", "36pt"].enumerated()), id: \.offset) { i, s in
                    Button(s) { ed.exec("fontSize", String(i + 1)) }
                }
            } else {
                Button("Small") { ed.exec("fontSize", "2") }
                Button("Normal") { ed.exec("fontSize", "3") }
                Button("Large") { ed.exec("fontSize", "5") }
                Button("Huge") { ed.exec("fontSize", "7") }
            }
        } label: { textLabel("Size") }
        .accessibilityLabel("Text size")
    }

    private static let textColors: [(String, String)] = [("Red", "#D64541"), ("Orange", "#E67E22"), ("Green", "#2E9D5A"),
                                                         ("Blue", "#2F6DB5"), ("Purple", "#8E44AD"), ("Gray", "#7F8C8D")]
    private static let highlightColors: [(String, String)] = [("Yellow", "#FFF176"), ("Green", "#C8E6C9"), ("Blue", "#BBDEFB"), ("Pink", "#F8BBD0")]

    private func colorMenu(highlight: Bool) -> some View {
        let list = highlight ? Self.highlightColors : Self.textColors
        return Menu {
            ForEach(list.indices, id: \.self) { i in
                Button(list[i].0) { ed.color(highlight ? "hiliteColor" : "foreColor", list[i].1) }
            }
            Divider()
            Button(highlight ? "No highlight" : "Default color") { ed.color(highlight ? "hiliteColor" : "foreColor", highlight ? "transparent" : "inherit") }
        } label: { glyph(highlight ? "highlighter" : "paintpalette", on: false) }
        .accessibilityLabel(highlight ? "Highlight color" : "Text color")
    }

    private var alignMenu: some View {
        Menu {
            Button("Left", systemImage: "text.alignleft") { ed.exec("justifyLeft") }
            Button("Center", systemImage: "text.aligncenter") { ed.exec("justifyCenter") }
            Button("Right", systemImage: "text.alignright") { ed.exec("justifyRight") }
            Button("Justify", systemImage: "text.justify") { ed.exec("justifyFull") }
        } label: { glyph("text.alignleft", on: false) }
        .accessibilityLabel("Alignment")
    }

    private var tableMenu: some View {
        Menu {
            ForEach(["2 x 2", "3 x 3", "4 x 3", "3 x 5"], id: \.self) { s in
                Button(s) {
                    let p = s.components(separatedBy: " x ")
                    ed.insert(Self.table(cols: Int(p[0]) ?? 2, rows: Int(p[1]) ?? 2))
                }
            }
        } label: { glyph("tablecells", on: false) }
        .accessibilityLabel("Insert table")
    }

    private static let chars = ["\u{00A9}", "\u{00AE}", "\u{2122}", "\u{00B0}", "\u{00B1}", "\u{00D7}", "\u{00F7}", "\u{2260}", "\u{2264}", "\u{2265}",
                                "\u{03C0}", "\u{2211}", "\u{221A}", "\u{221E}", "\u{00B5}", "\u{20AC}", "\u{00A3}", "\u{00A5}", "\u{00A7}", "\u{00B6}",
                                "\u{2022}", "\u{2013}", "\u{2014}", "\u{2026}", "\u{201C}", "\u{201D}"]

    private var charMenu: some View {
        Menu {
            ForEach(Self.chars, id: \.self) { c in Button(c) { ed.insert(c) } }
        } label: { glyph("character", on: false) }
        .accessibilityLabel("Special character")
    }

    static func table(cols: Int, rows: Int) -> String {
        let cell = "<td style=\"border:1px solid #999;padding:4px;\">&nbsp;</td>"
        let row = "<tr>" + String(repeating: cell, count: max(1, cols)) + "</tr>"
        return "<table style=\"border-collapse:collapse;width:100%;\" border=\"1\"><tbody>" + String(repeating: row, count: max(1, rows)) + "</tbody></table><p><br></p>"
    }

    private func insertMedia(_ raw: String) {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return }
        if let m = LWorkRouter.match(#"(?:youtube\.com/watch\?v=|youtu\.be/)([A-Za-z0-9_-]{6,})"#, u) { u = "https://www.youtube.com/embed/\(m[0])" }
        else if let m = LWorkRouter.match(#"vimeo\.com/(\d+)"#, u) { u = "https://player.vimeo.com/video/\(m[0])" }
        ed.insert("<iframe src=\"\(LWorkText.attr(u))\" width=\"560\" height=\"315\" allowfullscreen=\"allowfullscreen\"></iframe><p><br></p>")
    }

    private func insertImages(_ files: [LWorkPickedFile]) async {
        uploading = true
        defer { uploading = false }
        for f in files {
            do {
                let loc = try await store.workRCEUpload(f)
                ed.insert("<img src=\"\(LWorkText.attr(loc))\" alt=\"\(LWorkText.attr(f.name))\" style=\"max-width:100%;height:auto;\">")
            } catch {
                store.report(error)
            }
        }
    }
}

@MainActor final class LWorkEditorController: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    @Published var state: [String: Bool] = [:]
    @Published var words = 0
    @Published var contentHeight: CGFloat = 0
    weak var web: WKWebView?
    var onChange: ((String) -> Void)?
    var onPasteImage: ((LWorkPickedFile) -> Void)?
    var lastHTML = ""
    var ready = false
    private var queued: [String] = []

    static var world: WKContentWorld { .world(name: "lworkEditor") }

    func run(_ js: String) {
        guard ready, let web else { queued.append(js); return }
        web.evaluateJavaScript(js, in: nil, in: Self.world, completionHandler: nil)
    }

    func set(_ html: String) {
        lastHTML = html
        run("window.__ed && window.__ed.set(\(LWorkText.jsLiteral(html)))")
    }
    func exec(_ cmd: String, _ value: String? = nil) {
        run("window.__ed.exec(\(LWorkText.jsLiteral(cmd)), \(value.map { LWorkText.jsLiteral($0) } ?? "null"))")
    }
    func color(_ cmd: String, _ value: String) {
        run("window.__ed.color(\(LWorkText.jsLiteral(cmd)), \(LWorkText.jsLiteral(value)))")
    }
    func insert(_ html: String) { run("window.__ed.insert(\(LWorkText.jsLiteral(html)))") }
    func link(_ url: String) { run("window.__ed.link(\(LWorkText.jsLiteral(url)))") }
    func dir(_ d: String) { run("window.__ed.dir(\(LWorkText.jsLiteral(d)))") }

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let d = m.body as? [String: Any], let t = d["t"] as? String else { return }
        if let s = d["state"] as? [String: Any] {
            var out: [String: Bool] = [:]
            for (k, v) in s { out[k] = (v as? NSNumber)?.boolValue ?? false }
            if out != state { state = out }
        }
        if let h = (d["h"] as? NSNumber)?.doubleValue, abs(CGFloat(h) - contentHeight) > 1 { contentHeight = CGFloat(h) }
        if let w = (d["words"] as? NSNumber)?.intValue, w != words { words = w }
        switch t {
        case "change":
            let html = (d["html"] as? String) ?? ""
            if html != lastHTML {
                lastHTML = html
                onChange?(html)
            }
        case "pasteImage":
            guard let dataURL = d["data"] as? String, let comma = dataURL.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else { return }
            let mime = (d["type"] as? String) ?? "image/png"
            let ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? "png"
            let name = ((d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? "pasted-image.\(ext)"
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lwork-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            guard (try? data.write(to: url)) != nil else { return }
            onPasteImage?(LWorkPickedFile(id: UUID(), name: name, url: url, size: data.count, mime: mime))
        default: break
        }
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        let pending = queued
        queued = []
        for js in pending { w.evaluateJavaScript(js, in: nil, in: Self.world, completionHandler: nil) }
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // The editor never navigates (links inside it are edited, not followed).
        decisionHandler(a.navigationType == .other ? .allow : .cancel)
    }
}

private struct LWorkEditorWeb: UIViewRepresentable {
    let html: String
    let placeholder: String
    let controller: LWorkEditorController

    func makeCoordinator() -> LWorkEditorController { controller }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let ucc = cfg.userContentController
        ucc.add(LWorkWeakHandler(controller), contentWorld: LWorkEditorController.world, name: "lwed")
        ucc.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: LWorkEditorController.world))
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.keyboardDismissMode = .interactive
        v.navigationDelegate = controller
        controller.web = v
        let ph = LWorkText.attr(placeholder)
        v.loadHTMLString("<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1,maximum-scale=1\"><style>\(Self.css)</style></head>"
                         + "<body><div id=\"ed\" class=\"empty\" contenteditable=\"true\" data-ph=\"\(ph)\"></div></body></html>", baseURL: nil)
        controller.set(html)
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        if html != controller.lastHTML { controller.set(html) }
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: LWorkEditorController) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "lwed", contentWorld: LWorkEditorController.world)
    }

    static let css = """
    html,body{margin:0;padding:0;background:transparent;height:100%;-webkit-text-size-adjust:100%}
    body{color:#EFF0F3;font:16px/1.6 -apple-system,system-ui,sans-serif}
    #ed{min-height:100%;box-sizing:border-box;padding:12px 14px;outline:none;overflow-wrap:break-word;caret-color:#79B1E0}
    #ed.empty:before{content:attr(data-ph);color:#7C8089;position:absolute;pointer-events:none}
    #ed a{color:#79B1E0}#ed img{max-width:100%;height:auto;border-radius:6px}
    #ed iframe{max-width:100%;border:1px solid #3F424A;border-radius:6px}
    #ed table{border-collapse:collapse;max-width:100%}#ed td,#ed th{border:1px solid #3F424A;padding:4px 6px}
    #ed pre{white-space:pre-wrap;background:#24272D;padding:8px;border-radius:6px}
    #ed blockquote{border-left:3px solid #3F424A;margin:6px 0;padding-left:10px;color:#AFB3BB}
    #ed span[style*="background-color"]{color:#111}
    #ed p{margin:0 0 8px}#ed ul,#ed ol{padding-left:22px}
    """

    static let script = """
    (function(){
      var ed = document.getElementById('ed'); if (!ed) return;
      var saved = null;
      function post(m){ try { window.webkit.messageHandlers.lwed.postMessage(m); } catch(e){} }
      var CMDS = ['bold','italic','underline','strikeThrough','superscript','subscript','insertOrderedList','insertUnorderedList','justifyLeft','justifyCenter','justifyRight','justifyFull'];
      function state(){ var s = {}; CMDS.forEach(function(c){ try { s[c] = document.queryCommandState(c); } catch(e){ s[c] = false; } }); return s; }
      function empty(){ var t = (ed.innerText || '').replace(/[\\u200B\\u00A0]/g, ' ').trim(); return !t && !ed.querySelector('img,iframe,video,audio,table'); }
      function words(){ var t = (ed.innerText || '').trim(); return t ? t.split(/\\s+/).length : 0; }
      function height(){ return Math.ceil(ed.scrollHeight); }
      function emit(){ var e = empty(); ed.classList.toggle('empty', e); post({t: 'change', html: e ? '' : ed.innerHTML, words: words(), state: state(), h: height()}); }
      function save(){ var s = window.getSelection(); if (s && s.rangeCount && ed.contains(s.anchorNode)) saved = s.getRangeAt(0).cloneRange(); }
      function restore(){ ed.focus(); if (saved) { var s = window.getSelection(); s.removeAllRanges(); s.addRange(saved); } }
      function esc(s){ return String(s).replace(/&/g,'&amp;').replace(/"/g,'&quot;').replace(/</g,'&lt;').replace(/>/g,'&gt;'); }
      function blockOf(n){ while (n && n !== ed) { if (n.nodeType === 1 && /^(P|DIV|H[1-6]|LI|PRE|BLOCKQUOTE|TD|TH)$/.test(n.tagName)) return n; n = n.parentNode; } return null; }
      function sanitize(html){
        var t = document.createElement('template'); t.innerHTML = html;
        Array.prototype.slice.call(t.content.querySelectorAll('script,style,meta,link,title,head,object,embed')).forEach(function(n){ n.remove(); });
        Array.prototype.slice.call(t.content.querySelectorAll('*')).forEach(function(n){
          Array.prototype.slice.call(n.attributes).forEach(function(a){
            var k = a.name.toLowerCase();
            if (k === 'class' || k === 'style' || k.indexOf('data-') === 0 || k.indexOf('on') === 0 || k === 'id') n.removeAttribute(a.name);
            else if ((k === 'href' || k === 'src') && /^\\s*javascript:/i.test(a.value)) n.removeAttribute(a.name);
          });
        });
        return t.innerHTML;
      }
      document.addEventListener('selectionchange', function(){ save(); post({t: 'state', state: state()}); });
      ed.addEventListener('input', emit);
      ed.addEventListener('paste', function(e){
        var cd = e.clipboardData; if (!cd) return;
        var files = cd.files ? Array.prototype.slice.call(cd.files) : [];
        var img = files.filter(function(f){ return /^image\\//.test(f.type); })[0];
        if (img) {
          e.preventDefault();
          var r = new FileReader();
          r.onload = function(){ post({t: 'pasteImage', data: r.result, type: img.type, name: img.name || ''}); };
          r.readAsDataURL(img);
          return;
        }
        var html = cd.getData('text/html');
        e.preventDefault();
        if (html) document.execCommand('insertHTML', false, sanitize(html));
        else document.execCommand('insertText', false, cd.getData('text/plain'));
        save(); emit();
      });
      window.__ed = {
        set: function(h){ ed.innerHTML = h || ''; ed.classList.toggle('empty', empty()); post({t: 'state', state: state(), h: height()}); post({t: 'words', words: words(), h: height()}); },
        exec: function(c, v){ restore(); document.execCommand('styleWithCSS', false, false); document.execCommand(c, false, v == null ? null : v); save(); emit(); },
        color: function(c, v){ restore(); document.execCommand('styleWithCSS', false, true); document.execCommand(c, false, v); document.execCommand('styleWithCSS', false, false); save(); emit(); },
        insert: function(h){ restore(); document.execCommand('insertHTML', false, h); save(); emit(); },
        link: function(u){
          restore(); var s = window.getSelection();
          if (!s || s.isCollapsed) document.execCommand('insertHTML', false, '<a href="' + esc(u) + '" target="_blank">' + esc(u) + '</a>');
          else document.execCommand('createLink', false, u);
          save(); emit();
        },
        dir: function(d){ restore(); var s = window.getSelection(); var b = blockOf(s && s.anchorNode); if (b) b.setAttribute('dir', d); else ed.setAttribute('dir', d); save(); emit(); }
      };
      new ResizeObserver(function(){ post({t: 'size', h: height()}); }).observe(ed);
    })();
    """
}

/// Canvas equation_images, the same markup Canvas's own editor inserts.
struct LWorkEquationSheet: View {
    let host: String?
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var latex = ""
    @State private var preview = ""

    init(host: String?, insert: @escaping (String) -> Void) {
        self.host = host; self.insert = insert
    }

    static func html(host: String, latex: String) -> String {
        let enc = LWorkText.uri(LWorkText.uri(latex))
        let safe = LWorkText.attr(latex)
        return "<img class=\"equation_image\" src=\"\(host)/equation_images/\(enc)?scale=1\" alt=\"LaTeX: \(safe)\" title=\"\(safe)\" data-equation-content=\"\(safe)\" />"
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionLabel(text: "LaTeX")
                TextField("e.g. \\frac{a}{b}", text: $latex, axis: .vertical)
                    .font(.system(size: 15, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(2...6)
                    .padding(Space.m)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                SectionLabel(text: "Preview")
                Group {
                    if let host, !preview.isEmpty,
                       let u = URL(string: "\(host)/equation_images/\(LWorkText.uri(LWorkText.uri(preview)))?scale=2") {
                        CachedAsyncImage(url: u) { phase in
                            if let i = phase.image { i.resizable().scaledToFit().colorInvert() }
                            else if phase.error != nil { Text("Preview unavailable").font(Type_.caption).foregroundStyle(Palette.text3) }
                            else { ProgressView().tint(Palette.text3) }
                        }
                        .frame(maxHeight: 80)
                    } else {
                        Text("Type an equation to preview it").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 90)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                Spacer()
            }
            .padding(Space.l)
            .background(Palette.bg)
            .navigationTitle("Equation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Insert") {
                        if let host { insert(Self.html(host: host, latex: latex.trimmingCharacters(in: .whitespacesAndNewlines))) }
                        dismiss()
                    }
                    .disabled(host == nil || latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task(id: latex) {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { preview = latex.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The editor's HTML, editable as text (TinyMCE "code" button).
struct LWorkSourceSheet: View {
    let apply: (String) -> Void
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(html: String, apply: @escaping (String) -> Void) {
        self.apply = apply
        _text = State(initialValue: html)
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(Palette.text)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(Space.m)
                .background(Palette.bg)
                .navigationTitle("HTML Source")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { Button("Apply") { apply(text); dismiss() } }
                }
        }
    }
}

// MARK: - File and photo pickers

private struct LWorkTransfer: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
        FileRepresentation(importedContentType: .item) { try copy($0.file) }
    }
    static func copy(_ src: URL) throws -> LWorkTransfer {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lwork-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(src.lastPathComponent.isEmpty ? "file" : src.lastPathComponent)
        try FileManager.default.copyItem(at: src, to: dest)
        return LWorkTransfer(url: dest)
    }
}

/// Photo Library and Files pickers that hand back local copies (name, size, MIME type) ready to upload.
struct LWorkPickers: ViewModifier {
    @Binding var photos: Bool
    @Binding var files: Bool
    var imagesOnly = false
    var enabled = true
    let onPick: ([LWorkPickedFile]) -> Void
    @State private var picks: [PhotosPickerItem] = []

    init(photos: Binding<Bool>, files: Binding<Bool>, imagesOnly: Bool = false, enabled: Bool = true,
         onPick: @escaping ([LWorkPickedFile]) -> Void) {
        self._photos = photos
        self._files = files
        self.imagesOnly = imagesOnly
        self.enabled = enabled
        self.onPick = onPick
    }

    static func picked(_ url: URL) -> LWorkPickedFile {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return LWorkPickedFile(id: UUID(), name: url.lastPathComponent, url: url, size: size, mime: mime)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { pickers(content) } else { content }
    }

    private func pickers(_ content: Content) -> some View {
        content
            .photosPicker(isPresented: $photos, selection: $picks, maxSelectionCount: 10,
                          matching: imagesOnly ? .images : .any(of: [.images, .videos]), preferredItemEncoding: .compatible)   // JPEG, not HEIC (Canvas previews)
            .onChange(of: picks) { _, p in
                guard !p.isEmpty else { return }
                Task { @MainActor in
                    var out: [LWorkPickedFile] = []
                    for item in p {
                        if let f = try? await item.loadTransferable(type: LWorkTransfer.self) { out.append(Self.picked(f.url)) }
                    }
                    picks = []
                    if !out.isEmpty { onPick(out) }
                }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: imagesOnly ? [.image] : [.item], allowsMultipleSelection: true) { r in
                guard case .success(let urls) = r else { return }
                let out: [LWorkPickedFile] = urls.compactMap { u in
                    let ok = u.startAccessingSecurityScopedResource()
                    defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    return (try? LWorkTransfer.copy(u)).map { Self.picked($0.url) }
                }
                if !out.isEmpty { onPick(out) }
            }
    }
}

// MARK: - Reply composer (shared by the thread, the graded discussion and entry replies)

struct LWorkReplyComposer: View {
    @ObservedObject var store: LearnStore
    let placeholder: String
    let minHeight: CGFloat
    let postLabel: String
    let compact: Bool
    let post: (String, [Int]) async throws -> Void
    var onCancel: (() -> Void)? = nil

    @State private var html = ""
    @State private var attachments: [LWorkAttachmentRef] = []
    @State private var uploading = false
    @State private var posting = false
    @State private var photosOpen = false
    @State private var filesOpen = false

    init(store: LearnStore, placeholder: String, minHeight: CGFloat, postLabel: String, compact: Bool = false,
         post: @escaping (String, [Int]) async throws -> Void, onCancel: (() -> Void)? = nil) {
        self.store = store; self.placeholder = placeholder; self.minHeight = minHeight
        self.postLabel = postLabel; self.compact = compact; self.post = post; self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            LWorkRichEditor(store: store, html: $html, mode: .basic, placeholder: placeholder, minHeight: minHeight)
            HStack(spacing: Space.s) {
                Button(posting ? "Posting..." : postLabel) { Task { await send() } }
                    .buttonStyle(LWorkCompactPrimaryStyle())
                    .disabled(posting || html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let onCancel {
                    Button("Cancel") { html = ""; attachments = []; onCancel() }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                Spacer(minLength: 0)
                Menu {
                    Button("Photo Library", systemImage: "photo.on.rectangle") { photosOpen = true }
                    Button("Files", systemImage: "folder") { filesOpen = true }
                } label: {
                    HStack(spacing: 5) {
                        if uploading { ProgressView().controlSize(.mini).tint(Palette.text3) }
                        else { Image(systemName: "paperclip").font(.system(size: 13, weight: .semibold)) }
                        Text(uploading ? "Uploading..." : (compact ? "Attach" : "Attach file")).font(Type_.callout.weight(.medium))
                    }
                    .foregroundStyle(Palette.text2)
                    .padding(.horizontal, compact ? Space.s : Space.m)
                    .frame(minHeight: 36)
                    .overlay {
                        if !compact {
                            RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .disabled(uploading)
            }
            if !attachments.isEmpty {
                LWorkFlow(spacing: 6, rowSpacing: 6) {
                    ForEach(attachments) { a in chip(a) }
                }
            }
        }
        .modifier(LWorkPickers(photos: $photosOpen, files: $filesOpen, onPick: { files in Task { await upload(files) } }))
    }

    private func chip(_ a: LWorkAttachmentRef) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "doc").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.info)
            Text(a.display_name ?? "File").font(Type_.caption).foregroundStyle(Palette.text2)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .leading)
            if let s = a.size?.value, s > 0 {
                Text(LWorkFmt.size(s)).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Button { withAnimation(Motion.quick) { attachments.removeAll { $0.id == a.id } } } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.text3)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(a.display_name ?? "file")")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func upload(_ files: [LWorkPickedFile]) async {
        uploading = true
        for f in files {
            do {
                let r = try await store.workInboxUpload(f)
                withAnimation(Motion.quick) { attachments.append(r) }
            } catch {
                store.toaster.show("Could not attach \(f.name)", tone: .bad)
            }
        }
        uploading = false
    }

    private func send() async {
        let body = html
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        posting = true
        defer { posting = false }
        do {
            try await post(body, attachments.map { $0.id })
            store.toaster.show("Reply posted", tone: .ok)
            html = ""
            attachments = []
        } catch {
            store.report(error)
        }
    }
}

// MARK: - Discussion entries (components/DiscussionEntry.jsx)

struct LWorkEntryView: View {
    @ObservedObject var store: LearnStore
    let entry: LWorkEntryItem
    let courseId: Int
    let topicId: Int
    let depth: Int
    let assignmentId: Int?
    let base: URL?
    let onLink: (String) -> Void
    let onPosted: () -> Void
    let onSubmitted: (() -> Void)?

    @State private var replying = false
    @State private var repliesOpen = false

    init(store: LearnStore, entry: LWorkEntryItem, courseId: Int, topicId: Int, depth: Int, assignmentId: Int?, base: URL?,
         onLink: @escaping (String) -> Void, onPosted: @escaping () -> Void, onSubmitted: (() -> Void)?) {
        self.store = store; self.entry = entry; self.courseId = courseId; self.topicId = topicId; self.depth = depth
        self.assignmentId = assignmentId; self.base = base; self.onLink = onLink; self.onPosted = onPosted; self.onSubmitted = onSubmitted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            card
            if repliesOpen && !entry.replies.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(entry.replies) { r in
                        LWorkEntryView(store: store, entry: r, courseId: courseId, topicId: topicId, depth: depth + 1,
                                       assignmentId: assignmentId, base: base, onLink: onLink, onPosted: onPosted, onSubmitted: onSubmitted)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, CGFloat(min(depth * 16, 48)))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(String(entry.name.prefix(1)).uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(LColor.of(entry.name.unicodeScalars.reduce(0) { $0 + Int($1.value) }))
                    .frame(width: 24, height: 24)
                    .background(Palette.surface3, in: Circle())
                Text(entry.name).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Space.s)
                Text(LWorkFmt.ago(entry.time)).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            if let m = entry.message, !m.isEmpty {
                LWorkEntryMessage(store: store, html: m, courseId: courseId, base: base, onLink: onLink)
            }
            if let a = entry.attachment {
                LWorkAttachmentView(store: store, attachment: a, courseId: courseId, onLink: onLink)
            }
            HStack(spacing: Space.m) {
                Button { withAnimation(Motion.standard) { replying.toggle() } } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                        .font(Type_.caption.weight(.semibold))
                        .foregroundStyle(Palette.text2)
                }
                .buttonStyle(.plain)
                if entry.replyCount > 0 {
                    Button { withAnimation(Motion.standard) { repliesOpen.toggle() } } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                                .rotationEffect(.degrees(repliesOpen ? 90 : 0))
                            Text("\(entry.replyCount) \(entry.replyCount == 1 ? "reply" : "replies")")
                        }
                        .font(Type_.caption.weight(.semibold))
                        .foregroundStyle(Palette.info)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 2)
            if replying {
                Rectangle().fill(Palette.line).frame(height: 1)
                LWorkReplyComposer(store: store, placeholder: "Write a reply...", minHeight: 80, postLabel: "Post", compact: true,
                                   post: { html, ids in
                                       try await store.workReply(course: courseId, topic: topicId, entry: entry.id, html: html,
                                                                 assignmentId: assignmentId, attachmentIds: ids)
                                       withAnimation(Motion.standard) { replying = false; repliesOpen = true }
                                       onSubmitted?()
                                       onPosted()
                                   },
                                   onCancel: { withAnimation(Motion.standard) { replying = false } })
                .transition(.opacity)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// Entry text natively when it is simple; the Canvas web view when it embeds images, media or tables.
struct LWorkEntryMessage: View {
    let store: LearnStore
    let html: String
    let courseId: Int
    let base: URL?
    let onLink: (String) -> Void

    var body: some View {
        if LWorkRichText.needsWeb(html) {
            LWorkCanvasContent(store: store, html: html, courseId: courseId, base: base, onLink: onLink)
        } else {
            Text(LWorkRichText.attributed(html, size: 14))
                .foregroundStyle(Palette.text2)
                .tint(Palette.info)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .environment(\.openURL, OpenURLAction { u in onLink(u.absoluteString); return .handled })
        }
    }
}

/// An entry's attachment. Audio and video load only when tapped (the server joins Canvas DASH media on request);
/// other files open in the file screen.
struct LWorkAttachmentView: View {
    let store: LearnStore
    let attachment: LWorkFileAttachment
    let courseId: Int
    let onLink: (String) -> Void

    var body: some View {
        if attachment.isAudio, let u = attachment.url {
            LWorkAudioPlayer(store: store, source: u, title: attachment.name)
        } else if attachment.isVideo, let u = attachment.url {
            LWorkVideoAttachment(store: store, source: u, title: attachment.name)
        } else {
            Button {
                if let id = attachment.id { onLink("/courses/\(courseId)/files/\(id)") }
                else if let u = attachment.url { onLink(u) }
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "doc").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.info)
                    Text(attachment.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                    if let s = attachment.size?.value, s > 0 {
                        Text(LWorkFmt.size(s)).font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                }
                .padding(.horizontal, Space.m)
                .frame(height: 40)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Audio (components/AudioPlayer.jsx)

struct LWorkAudioPlayer: View {
    let store: LearnStore
    let source: String
    let title: String

    @State private var player: AVAudioPlayer?
    @State private var loading = false
    @State private var failed = false
    @State private var playing = false
    @State private var progress: Double = 0
    @State private var duration: Double = 0
    @Environment(\.appAccent) private var accent

    init(store: LearnStore, source: String, title: String) {
        self.store = store; self.source = source; self.title = title
    }

    private var bars: [CGFloat] {
        var seed: UInt64 = 5381
        for b in title.utf8 { seed = (seed &* 33) &+ UInt64(b) }
        var out: [CGFloat] = []
        for _ in 0..<40 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            out.append(0.25 + CGFloat((seed >> 33) % 1000) / 1000 * 0.75)
        }
        return out
    }

    var body: some View {
        HStack(spacing: Space.m) {
            Button { Task { await toggle() } } label: {
                ZStack {
                    Circle().fill(failed ? Palette.surface3 : accent.opacity(0.18))
                    if loading { ProgressView().controlSize(.small).tint(accent) }
                    else {
                        Image(systemName: failed ? "exclamationmark" : (playing ? "pause.fill" : "play.fill"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(failed ? Palette.bad : accent)
                    }
                }
                .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(loading)
            .accessibilityLabel(playing ? "Pause" : "Play")
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { g in
                    let b = bars
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(b.indices, id: \.self) { i in
                            let lit = Double(i) / Double(b.count) < progress
                            Capsule()
                                .fill(lit ? accent : Palette.lineStrong)
                                .frame(height: max(3, b[i] * 24))
                        }
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        guard let p = player, duration > 0 else { return }
                        let f = min(1, max(0, v.location.x / max(1, g.size.width)))
                        p.currentTime = Double(f) * duration
                        progress = Double(f)
                    })
                }
                .frame(height: 26)
                HStack {
                    Text(title).lineLimit(1)
                    Spacer()
                    Text(failed ? "Could not load" : (player == nil ? "Tap to load" : time(progress * duration) + " / " + time(duration)))
                        .monospacedDigit()
                }
                .font(Type_.caption)
                .foregroundStyle(Palette.text3)
            }
        }
        .padding(Space.m)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let p = player else { break }
                if !p.isPlaying {
                    playing = false
                    if p.currentTime < 0.05 || p.currentTime >= duration - 0.1 { progress = 0 }
                    break
                }
                progress = duration > 0 ? p.currentTime / duration : 0
            }
        }
        .onDisappear { player?.stop(); playing = false }
    }

    private func time(_ s: Double) -> String {
        let t = Int(s.rounded())
        return "\(t / 60):" + String(format: "%02d", t % 60)
    }

    private func toggle() async {
        if failed { failed = false }
        if let p = player {
            if p.isPlaying { p.pause(); playing = false } else { p.play(); playing = true }
            return
        }
        loading = true
        defer { loading = false }
        do {
            let ext = (title as NSString).pathExtension
            let url = try await store.workMediaStream(source, name: "audio." + (ext.isEmpty ? "m4a" : ext))
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            player = p
            duration = p.duration
            p.play()
            playing = true
        } catch {
            failed = true
        }
    }
}

struct LWorkVideoAttachment: View {
    let store: LearnStore
    let source: String
    let title: String
    @State private var poster: UIImage?
    @State private var loading = false
    @State private var failed = false
    @State private var file: URL?
    @State private var playing: AVPlayer?

    init(store: LearnStore, source: String, title: String) {
        self.store = store; self.source = source; self.title = title
    }

    var body: some View {
        Button { Task { await start() } } label: {
            ZStack {
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                } else {
                    Palette.surface3
                }
                Circle().fill(.black.opacity(0.55)).frame(width: 48, height: 48)
                if loading { ProgressView().tint(.white) }
                else {
                    Image(systemName: failed ? "exclamationmark" : "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text(failed ? "Could not load video" : (file == nil && !loading ? "\(title) - tap to load" : title))
                    .font(Type_.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(8)
            }
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .fullScreenCover(isPresented: Binding(get: { playing != nil }, set: { if !$0 { playing?.pause(); playing = nil } })) {
            if let p = playing {
                VideoPlayer(player: p)
                    .ignoresSafeArea()
                    .overlay(alignment: .topLeading) {
                        Button { playing?.pause(); playing = nil } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(.black.opacity(0.5), in: Circle())
                        }
                        .padding(Space.l)
                        .accessibilityLabel("Close")
                    }
                    .onAppear { p.play() }
            }
        }
    }

    private func start() async {
        if let file { playing = AVPlayer(url: file); return }
        loading = true
        failed = false
        defer { loading = false }
        async let thumb = store.workMediaThumbnail(source)
        do {
            let ext = (title as NSString).pathExtension
            let url = try await store.workMediaStream(source, name: "video." + (ext.isEmpty ? "mp4" : ext))
            poster = await thumb
            file = url
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            playing = AVPlayer(url: url)
        } catch {
            poster = await thumb
            failed = true
        }
    }
}

// MARK: - Graded discussion inside the assignment page (AssignmentDetail.jsx DiscussionSection)

struct LWorkDiscussionSection: View {
    @ObservedObject var store: LearnStore
    let assignmentId: Int
    let courseId: Int
    let base: URL?
    let onSubmitted: () -> Void
    let onLink: (String) -> Void

    @State private var topic: LWorkTopic?
    @State private var loading = true
    @State private var error: String?

    init(store: LearnStore, assignmentId: Int, courseId: Int, base: URL?, onSubmitted: @escaping () -> Void, onLink: @escaping (String) -> Void) {
        self.store = store; self.assignmentId = assignmentId; self.courseId = courseId; self.base = base
        self.onSubmitted = onSubmitted; self.onLink = onLink
    }

    var body: some View {
        Group {
            if loading && topic == nil {
                VStack(alignment: .leading, spacing: Space.s) {
                    Placeholder(width: 90, height: 12)
                    ForEach(1...3, id: \.self) { i in
                        Card(padding: Space.m) {
                            Placeholder(width: 100, height: 12)
                            GeometryReader { g in Placeholder(width: g.size.width * CGFloat(85 - i * 10) / 100, height: 12) }.frame(height: 12)
                            GeometryReader { g in Placeholder(width: g.size.width * CGFloat(60 - i * 5) / 100, height: 12) }.frame(height: 12)
                        }
                    }
                }
            } else if let error {
                Card { Text("Could not load discussion: \(error)").font(Type_.callout).foregroundStyle(Palette.text3) }
            } else if let topic {
                content(topic)
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            let t = try await store.workAssignmentDiscussion(assignmentId)
            if let e = t.error { error = e } else {
                withAnimation(Motion.standard) { topic = t }
                error = nil
            }
        } catch is CancellationError {
        } catch {
            if topic == nil { self.error = LFmt.clean(error) }
        }
        loading = false
    }

    /// Canvas needs a moment to process a new entry (otherwise it comes back as "Unknown" with no text).
    private func delayedReload() {
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await load()
        }
    }

    private func content(_ t: LWorkTopic) -> some View {
        let entries = LWorkEntryItem.build(t)
        let mustReply = LWorkEntryItem.mustReplyFirst(t, entries)
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Discussion (\(entries.count) \(entries.count == 1 ? "reply" : "replies"))")
            if mustReply { LWorkReplyFirstBanner() }
            Card {
                Text("Post a Reply").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                LWorkReplyComposer(store: store, placeholder: "Write your reply...", minHeight: 100, postLabel: "Post Reply",
                                   post: { html, ids in
                                       try await store.workReply(course: courseId, topic: t.id, entry: nil, html: html,
                                                                 assignmentId: assignmentId, attachmentIds: ids)
                                       onSubmitted()
                                       delayedReload()
                                   })
            }
            if !mustReply {
                ForEach(entries) { e in
                    LWorkEntryView(store: store, entry: e, courseId: courseId, topicId: t.id, depth: 0, assignmentId: assignmentId,
                                   base: base, onLink: onLink, onPosted: delayedReload, onSubmitted: onSubmitted)
                }
                if entries.isEmpty {
                    Text("No replies yet. Be the first to respond.").font(Type_.callout).foregroundStyle(Palette.text3)
                        .frame(maxWidth: .infinity).padding(Space.l)
                }
            }
        }
    }
}

struct LWorkReplyFirstBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: "lock").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.info).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Reply required").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text("You must post a reply before you can see other responses.").font(Type_.caption).foregroundStyle(Palette.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .background(Palette.info.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.info.opacity(0.3), lineWidth: 1))
    }
}

// MARK: - Discussion thread screen (pages/DiscussionThread.jsx)

struct LWorkDiscussionScreen: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    let topicId: Int
    let onCanvasLink: (LWorkLink) -> Void

    @State private var topic: LWorkTopic?
    @State private var error: String?
    @State private var web: IdentifiedURL?
    @Environment(\.openURL) private var openURL

    init(store: LearnStore, courseId: Int, topicId: Int, onCanvasLink: @escaping (LWorkLink) -> Void) {
        self.store = store; self.courseId = courseId; self.topicId = topicId; self.onCanvasLink = onCanvasLink
    }

    private var base: URL? { store.canvasBase }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let topic { content(topic) }
                else if let error {
                    Banner(tone: .bad, text: error)
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                } else { skeleton }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle(topic?.title ?? "Discussion")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }

    private func load() async {
        do {
            let t = try await store.workDiscussion(course: courseId, topic: topicId)
            if topic == nil { withAnimation(Motion.standard) { topic = t } } else { topic = t }
            error = nil
        } catch is CancellationError {
        } catch {
            if topic == nil { self.error = LFmt.clean(error) }
        }
    }

    private func follow(_ href: String) {
        guard let l = LWorkRouter.resolve(href, base: base) else { return }
        if case .external(let u) = l {
            if u.scheme == "http" || u.scheme == "https" { web = IdentifiedURL(url: u) } else { openURL(u) }
        } else {
            onCanvasLink(l)
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Card {
                Placeholder(width: 220, height: 17)
                Placeholder(width: 120, height: 11)
                ForEach([1.0, 0.85, 0.6], id: \.self) { w in
                    GeometryReader { g in Placeholder(width: g.size.width * w, height: 12) }.frame(height: 12)
                }
            }
            Placeholder(width: 70, height: 12)
            ForEach(1...3, id: \.self) { i in
                Card(padding: Space.m) {
                    Placeholder(width: 90, height: 12)
                    GeometryReader { g in Placeholder(width: g.size.width * CGFloat(85 - i * 10) / 100, height: 12) }.frame(height: 12)
                }
            }
        }
    }

    private func content(_ t: LWorkTopic) -> some View {
        let entries = LWorkEntryItem.build(t)
        let mustReply = LWorkEntryItem.mustReplyFirst(t, entries)
        let author = t.author?.display_name ?? t.user_name ?? "Unknown"
        return VStack(alignment: .leading, spacing: Space.l) {
            Card {
                Text(t.title ?? "Discussion").font(Type_.headline).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(author) \u{00B7} \(LWorkFmt.dateTime(t.posted_at))").font(Type_.caption).foregroundStyle(Palette.text3)
                if let m = t.message, !m.isEmpty {
                    LWorkCanvasContent(store: store, html: m, courseId: courseId, base: base, onLink: follow)
                }
            }
            if mustReply { LWorkReplyFirstBanner() }
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "\(entries.count) \(entries.count == 1 ? "Reply" : "Replies")")
                if !mustReply {
                    ForEach(entries) { e in
                        LWorkEntryView(store: store, entry: e, courseId: courseId, topicId: topicId, depth: 0, assignmentId: nil,
                                       base: base, onLink: follow, onPosted: { Task { await load() } }, onSubmitted: nil)
                    }
                    if entries.isEmpty { EmptyNote(text: "No replies yet") }
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Post a Reply")
                Card {
                    LWorkReplyComposer(store: store, placeholder: "Write your reply...", minHeight: 100, postLabel: "Post Reply",
                                       post: { html, ids in
                                           try await store.workReply(course: courseId, topic: topicId, entry: nil, html: html,
                                                                     assignmentId: nil, attachmentIds: ids)
                                           await load()
                                       })
                }
            }
        }
    }
}

// MARK: - Page screen (pages/PageView.jsx)

struct LWorkPageScreen: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    let pageURL: String
    let onCanvasLink: (LWorkLink) -> Void

    @State private var page: LWorkPage?
    @State private var error: String?
    @State private var loaded = false
    @State private var web: IdentifiedURL?
    @State private var summaryOpen = false
    @State private var summaryCache: LWorkSummary?
    @Environment(\.openURL) private var openURL

    init(store: LearnStore, courseId: Int, pageURL: String, onCanvasLink: @escaping (LWorkLink) -> Void) {
        self.store = store; self.courseId = courseId; self.pageURL = pageURL; self.onCanvasLink = onCanvasLink
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if let page {
                    HStack(alignment: .center, spacing: Space.s) {
                        Text(page.title ?? "Page").font(Type_.headline).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        LWorkSummarizeButton(cached: summaryCache != nil) { summaryOpen = true }
                    }
                    Card {
                        if let b = page.body, !b.isEmpty {
                            LWorkCanvasContent(store: store, html: b, courseId: courseId, base: store.canvasBase, onLink: follow)
                        } else {
                            Text("This page is empty.").font(Type_.callout).foregroundStyle(Palette.text3)
                        }
                    }
                    .transition(.opacity)
                } else if loaded {
                    EmptyNote(text: error ?? "Page not found")
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Placeholder(width: 220, height: 17)
                    Card {
                        ForEach([1.0, 0.92, 0.85, 0.78, 0.95, 0.6, 0.88, 0.45], id: \.self) { w in
                            GeometryReader { g in Placeholder(width: g.size.width * w, height: 12) }.frame(height: 12)
                        }
                    }
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle(page?.title ?? "Page")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
        .sheet(isPresented: $summaryOpen) {
            LWorkSummarySheet(store: store, request: LWorkSummaryRequest(type: "page", contentId: pageURL, courseId: courseId,
                                                                        text: nil, title: page?.title),
                              cache: $summaryCache)
        }
    }

    private func load() async {
        do {
            let p = try await store.workPage(course: courseId, url: pageURL)
            withAnimation(Motion.standard) { page = p }
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if page == nil { self.error = LFmt.clean(error) }
        }
        loaded = true
        if Demo.isOn && Demo.screen == "learn.work.page-summary" && !summaryOpen && summaryCache == nil { summaryOpen = true }
    }

    private func follow(_ href: String) {
        guard let l = LWorkRouter.resolve(href, base: store.canvasBase) else { return }
        if case .external(let u) = l {
            if u.scheme == "http" || u.scheme == "https" { web = IdentifiedURL(url: u) } else { openURL(u) }
        } else {
            onCanvasLink(l)
        }
    }
}

// MARK: - File screen (components/FileViewer.jsx)

struct LWorkFileScreen: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    let fileId: Int

    @State private var info: LWorkFileInfo?
    @State private var loaded = false
    @State private var local: URL?
    @State private var image: UIImage?
    @State private var pdf: PDFDocument?
    @State private var downloading = false
    @State private var quickLook: URL?

    init(store: LearnStore, courseId: Int, fileId: Int) {
        self.store = store; self.courseId = courseId; self.fileId = fileId
    }

    private var name: String { info?.filename ?? "file" }
    private var isImage: Bool { (info?.content_type ?? "").hasPrefix("image/") }
    private var isPDF: Bool { info?.content_type == "application/pdf" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if let info { content(info) }
                else if loaded { EmptyNote(text: "Could not load file") }
                else { ProgressView().tint(Palette.text3).frame(maxWidth: .infinity).padding(Space.xl) }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle(info?.filename ?? "File")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .quickLookPreview($quickLook)
    }

    private func load() async {
        do {
            let i = try await store.workFileInfo(course: courseId, file: fileId)
            withAnimation(Motion.standard) { info = i }
            loaded = true
            let ct = i.content_type ?? ""
            if ct.hasPrefix("image/") || ct == "application/pdf" {
                let url = try await store.workFileDownload(fileId, name: i.filename ?? "file")
                local = url
                if ct.hasPrefix("image/") {
                    let img = UIImage(contentsOfFile: url.path)
                    withAnimation(Motion.standard) { image = img }
                } else {
                    let doc = PDFDocument(url: url)
                    withAnimation(Motion.standard) { pdf = doc }
                }
            }
        } catch is CancellationError {
        } catch {
            loaded = true
            if info != nil { store.report(error) }
        }
    }

    private func content(_ i: LWorkFileInfo) -> some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text(i.filename ?? "File").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let s = i.size?.value, s > 0 {
                    Text(String(format: "%.0f KB", Double(s) / 1024)).font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            if isImage {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                            .onTapGesture { quickLook = local }
                            .transition(.opacity)
                    } else {
                        RoundedRectangle(cornerRadius: Radius.s, style: .continuous).fill(Palette.surface2)
                            .frame(height: 220)
                            .overlay(ProgressView().tint(Palette.text3))
                    }
                }
            }
            if isPDF {
                Group {
                    if let pdf {
                        LWorkPDFView(document: pdf)
                            .frame(height: 500)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                            .transition(.opacity)
                    } else {
                        RoundedRectangle(cornerRadius: Radius.s, style: .continuous).fill(Palette.surface2)
                            .frame(height: 500)
                            .overlay(ProgressView().tint(Palette.text3))
                    }
                }
            }
            Button { Task { await download() } } label: {
                Text(downloading ? "Downloading..." : "Download \(name)").lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(downloading)
        }
    }

    /// Opens the file in Quick Look (share, save to Files, print from there).
    private func download() async {
        if let local { quickLook = local; return }
        downloading = true
        defer { downloading = false }
        do {
            let url = try await store.workFileDownload(fileId, name: name)
            local = url
            quickLook = url
        } catch {
            store.report(error)
        }
    }
}

private struct LWorkPDFView: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = UIColor(Palette.surface2)
        v.document = document
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {
        if v.document !== document { v.document = document }
    }
}

// MARK: - Demo fixtures (invented data only)

enum LearnDemoWork {
    private static let host = "https://canvas.example.edu"

    private static func at(_ hours: Double) -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: Demo.fixedNow.addingTimeInterval(hours * 3600))
    }

    private static func n(_ v: Any?) -> Any { v ?? NSNull() }

    private static func assignment(_ id: Int, _ course: Int, _ courseName: String, _ name: String, _ dueH: Double?, _ pts: Double,
                                   types: [String], description: String, state: String = "unsubmitted", score: Double? = nil,
                                   quiz: Int? = nil, topic: Int? = nil, tool: String? = nil, locked: Bool = false,
                                   lockText: String? = nil, unlockH: Double? = nil, rubric: [[String: Any]] = [],
                                   comments: [[String: Any]] = [], extensions: [String] = []) -> [String: Any] {
        let typesJSON = String(data: (try? JSONSerialization.data(withJSONObject: types)) ?? Data(), encoding: .utf8) ?? "[]"
        let extJSON = String(data: (try? JSONSerialization.data(withJSONObject: extensions)) ?? Data(), encoding: .utf8) ?? "[]"
        let rubricJSON = String(data: (try? JSONSerialization.data(withJSONObject: rubric)) ?? Data(), encoding: .utf8) ?? "[]"
        let commentsJSON = String(data: (try? JSONSerialization.data(withJSONObject: comments)) ?? Data(), encoding: .utf8) ?? "[]"
        var d: [String: Any] = [:]
        d["id"] = id; d["course_id"] = course; d["name"] = name; d["description"] = description
        d["due_at"] = n(dueH.map { at($0) }); d["unlock_at"] = n(unlockH.map { at($0) }); d["lock_at"] = NSNull()
        d["points_possible"] = pts
        d["submission_types_json"] = typesJSON
        d["allowed_extensions_json"] = extJSON
        d["html_url"] = "\(host)/courses/\(course)/assignments/\(id)"
        d["quiz_id"] = n(quiz); d["discussion_topic_id"] = n(topic)
        if let tool {
            let tag: [String: Any] = ["url": "https://tools.example.edu/launch", "resource_title": tool, "new_tab": false]
            d["external_tool_tag_json"] = String(data: (try? JSONSerialization.data(withJSONObject: tag)) ?? Data(), encoding: .utf8) ?? "{}"
        } else {
            d["external_tool_tag_json"] = NSNull()
        }
        d["rubric_json"] = rubric.isEmpty ? NSNull() : rubricJSON
        d["submission_comments_json"] = comments.isEmpty ? NSNull() : commentsJSON
        d["locked_for_user"] = locked ? 1 : 0
        d["lock_explanation"] = n(lockText)
        d["manually_locked"] = 0
        d["sub_state"] = state
        d["score"] = n(score)
        d["sub_grade"] = n(score.map { LWorkFmt.num($0) })
        d["submitted_at"] = state == "unsubmitted" ? NSNull() : at(-40)
        d["graded_at"] = score == nil ? NSNull() : at(-30)
        d["attempt"] = state == "unsubmitted" ? NSNull() : 1
        d["late"] = 0; d["missing"] = 0; d["excused"] = 0
        d["course_name"] = courseName
        d["canvas_url"] = host
        return d
    }

    private static let essayDescription = """
    <p>Write a 1,200 to 1,500 word essay about a place you know well. Show how the place has changed, or how you have changed in it.</p>
    <h3>Before you start</h3>
    <ul><li>Re-read <a href="/courses/501/pages/reading-the-art-of-noticing">Reading: The Art of Noticing</a>.</li>
    <li>Look at the <a href="/courses/501/files/7310">field map</a> from week 9.</li>
    <li>Bring questions to <a href="/courses/501/discussion_topics/31">the peer review thread</a>.</li></ul>
    <p style="background-color:#fff4c2;color:#222222"><strong>Format:</strong> double spaced, 12 pt, MLA heading.</p>
    <p>Optional reading: <a href="https://writing.example.org/place-essays">a short guide to place essays</a>.</p>
    """

    private static let journalDescription = """
    <p>Listen to the excerpt below twice. In 200 to 300 words, describe how the composer builds tension.</p>
    <iframe class="lti-embed" title="Listening example: Bolero excerpt" width="640" height="360" src="\(host)/courses/504/external_tools/retrieve?display=borderless&amp;url=https%3A%2F%2Fmedia.example.edu%2Flti%2Flaunch%3Fcustom_arc_media_id%3Ddemo-bolero"></iframe>
    <p>Prof. Fenn recorded a short prompt for this week:</p>
    <iframe src="/media_attachments_iframe/m-demo?type=audio" data-media-type="audio" title="Audio player for Prompt week 14.m4a"></iframe>
    <p>Mention at least two instruments by name.</p>
    """

    private static let rubricRows: [[String: Any]] = [
        ["description": "Sense of place", "long_description": "Concrete detail a reader can see, hear and smell.", "points": 40],
        ["description": "Change over time", "long_description": "A clear before and after.", "points": 30],
        ["description": "Mechanics", "long_description": "Clean sentences, MLA format.", "points": 30],
    ]

    private static let gradedComment: [[String: Any]] = [
        ["author_name": "Prof. Alder", "comment": "Strong opening image. The middle section could be tighter, but the ending lands.", "created_at": at(-29)],
    ]

    private static func assignments() -> [Int: [String: Any]] {
        let essay = assignment(9101, 501, "WRIT 110 : Writing About Places", "Essay 3: A Place You Know", 12.6, 100,
                               types: ["online_upload"], description: essayDescription, rubric: rubricRows, extensions: ["docx", "pdf"])
        let quiz = assignment(9102, 502, "DATA 140 : Statistics in Practice", "Quiz 9: Confidence Intervals", 10.0, 20,
                              types: ["online_quiz"], description: "<p>Twelve questions on confidence intervals. Calculator allowed.</p>", quiz: 77)
        let journal = assignment(9104, 504, "MUS 120 : Listening to Music", "Listening Journal 6", 60.6, 10,
                                 types: ["online_text_entry"], description: journalDescription)
        let review = assignment(9106, 501, "WRIT 110 : Writing About Places", "Peer Review: Essay 3", 108.6, 15,
                                types: ["discussion_topic"], description: "<p>Post your draft opening, then reply to two classmates.</p>", topic: 31)
        let lockedQuiz = assignment(9111, 502, "DATA 140 : Statistics in Practice", "Quiz 7: Sampling", -100, 20,
                                    types: ["online_quiz"], description: "<p>Sampling methods.</p>", quiz: 70, locked: true,
                                    lockText: "This assignment is locked until you complete <a href=\"\(host)/courses/502/modules\">Module 6</a>.", unlockH: 20)
        let graded = assignment(9120, 501, "WRIT 110 : Writing About Places", "Essay 2: Small Objects", -200, 100,
                                types: ["online_upload"], description: "<p>An essay built around one small object.</p>", state: "graded", score: 94,
                                rubric: rubricRows, comments: gradedComment)
        let tool = assignment(9140, 503, "GEOL 101 : Earth Systems", "Lab 9: Virtual Seismograph", 40.6, 25,
                              types: ["external_tool"], description: "<p>Complete the simulator lab. Your score syncs back automatically.</p>",
                              tool: "Seismic Lab Simulator")
        return [9101: essay, 9102: quiz, 9104: journal, 9106: review, 9111: lockedQuiz, 9120: graded, 9140: tool]
    }

    private static func quizInfo(_ id: Int) -> [String: Any] {
        let q: [String: Any] = ["title": id == 9102 ? "Quiz 9: Confidence Intervals" : "Quiz 7: Sampling", "time_limit": 30, "question_count": 12,
                                "points_possible": 20, "allowed_attempts": 2, "scoring_policy": "keep_highest", "quiz_type": "assignment",
                                "one_question_at_a_time": false, "html_url": "\(host)/courses/502/quizzes/\(id == 9102 ? 77 : 70)"]
        let attempts: [[String: Any]] = id == 9102 ? [["attempt": 1, "score": 15, "kept_score": 15, "started_at": at(-30), "finished_at": at(-29.6)]] : []
        return ["quiz": q, "attempts": attempts, "can_retake": true, "attempts_used": attempts.count,
                "attempts_remaining": 2 - attempts.count, "needs_browser": false]
    }

    private static func entry(_ id: Int, _ user: Int, _ h: Double, _ msg: String, replies: [[String: Any]] = [],
                              attachment: [String: Any]? = nil) -> [String: Any] {
        var e: [String: Any] = ["id": id, "user_id": user, "parent_id": NSNull(), "created_at": at(h), "updated_at": at(h),
                                "message": msg, "replies": replies]
        if let attachment { e["attachment"] = attachment }
        return e
    }

    private static func topic() -> [String: Any] {
        let audio: [String: Any] = ["id": 7320, "display_name": "Feedback for Maya.m4a", "url": "\(host)/files/7320/download?download_frd=1",
                                    "content-type": "audio/mp4", "size": 412_000]
        let notes: [String: Any] = ["id": 7311, "display_name": "Draft notes.pdf", "url": "\(host)/files/7311/download?download_frd=1",
                                    "content-type": "application/pdf", "size": 96_400]
        let r1 = entry(4103, 13, -5, "<p>Agree with Jonah. The <em>smell</em> detail in paragraph two is the strongest moment.</p>")
        let e1 = entry(4101, 12, -20, "<p>My opening: <strong>The laundromat on 9th Street hums like it is thinking.</strong></p><p>I am not sure the second sentence earns its place yet.</p>",
                       replies: [entry(4102, 11, -8, "<p>Recorded a quick note for you.</p>", attachment: audio), r1])
        let e2 = entry(4104, 13, -3, "<p>Here is my draft opening and the notes I used:</p><ol><li>Bus stop at dawn</li><li>The bakery line</li></ol>",
                       attachment: notes)
        let parts: [[String: Any]] = [["id": 11, "display_name": "Prof. Alder"], ["id": 12, "display_name": "Maya Ortiz"],
                                      ["id": 13, "display_name": "Jonah Reyes"]]
        let view: [String: Any] = ["participants": parts, "view": [e1, e2], "forced_entries": [] as [Any]]
        return ["id": 31, "title": "Peer Review: Essay 3", "posted_at": at(-72), "user_name": "Prof. Alder",
                "author": ["display_name": "Prof. Alder"] as [String: Any],
                "message": "<p>Post the first paragraph of your Essay 3 draft. Then reply to <strong>two</strong> classmates with one thing that works and one question.</p>",
                "require_initial_post": false, "assignment_id": 9106, "html_url": "\(host)/courses/501/discussion_topics/31",
                "view": view]
    }

    private static let studyGuide = """
    ## Key ideas
    - A **confidence interval** gives a range of plausible values for a population parameter.
    - Wider intervals mean more confidence but less precision.

    ## Formulas
    1. Mean, known spread: `x̄ ± z* · σ/√n`
    2. Proportion: `p̂ ± z* · √(p̂(1−p̂)/n)`

    ## Watch out for
    - *Interpretation*: the method captures the true value 95% of the time, not "95% chance this interval is right".
    """

    private static let summaryText = """
    ## Overview
    The reading argues that good place writing starts with **noticing** small, specific details before drawing any conclusions.

    ## Key points
    - Spend time in one spot and record only what the senses report.
    - Change is easiest to show through one detail seen twice.
    - Avoid summary words like *beautiful* or *busy*.

    ## Takeaways
    1. Gather details first, meaning later.
    2. Use one detail as the spine of the essay.
    """

    private static let pageBody = """
    <p>Most first drafts about places say what the writer <em>feels</em>. Strong drafts show what the writer <strong>noticed</strong>.</p>
    <h3>An exercise</h3>
    <ol><li>Sit in one place for ten minutes.</li><li>Write down twenty things you hear, see or smell.</li><li>Circle the one nobody else would notice.</li></ol>
    <table><tr><th>Sense</th><th>Example</th></tr><tr><td>Sound</td><td>The dryer buzzer two rooms away</td></tr><tr><td>Smell</td><td>Warm lint and lemon soap</td></tr></table>
    <p>Back to <a href="/courses/501/assignments/9101">Essay 3</a>.</p>
    """

    private static let png: Data = {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 400))
        return r.pngData { ctx in
            UIColor(red: 0.11, green: 0.16, blue: 0.22, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
            UIColor(red: 0.47, green: 0.69, blue: 0.88, alpha: 0.6).setStroke()
            for i in 0..<8 {
                let p = UIBezierPath()
                p.lineWidth = 2
                p.move(to: CGPoint(x: 0, y: 60 + i * 40))
                p.addCurve(to: CGPoint(x: 640, y: 40 + i * 42), controlPoint1: CGPoint(x: 200, y: 20 + i * 45), controlPoint2: CGPoint(x: 420, y: 90 + i * 38))
                p.stroke()
            }
        }
    }()

    private static let pdf: Data = {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return r.pdfData { ctx in
            ctx.beginPage()
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22)]
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13)]
            ("Draft notes" as NSString).draw(at: CGPoint(x: 60, y: 70), withAttributes: title)
            ("1. Bus stop at dawn\n2. The bakery line\n3. Rain on the awning" as NSString)
                .draw(in: CGRect(x: 60, y: 120, width: 490, height: 400), withAttributes: body)
        }
    }()

    /// Two seconds of a soft tone as 16-bit mono WAV.
    private static let wav: Data = {
        let rate = 22050, seconds = 2
        let count = rate * seconds
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(UInt32(36 + count * 2)); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(UInt32(count * 2))
        for i in 0..<count {
            let t = Double(i) / Double(rate)
            let env = min(1, min(t * 8, (Double(seconds) - t) * 8))
            let s = Int16(sin(2 * Double.pi * 440 * t) * 6000 * env)
            u16(UInt16(bitPattern: s))
        }
        return d
    }()

    static func handle(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)? {
        let p = path.split(separator: "/").map(String.init)      // ["api", ...]
        guard p.first == "api", p.count >= 2 else { return nil }
        let ok: [String: Any] = ["success": true]

        if p[1] == "assignments", p.count >= 3, let id = Int(p[2]) {
            if p.count == 3 && method == "GET" {
                guard let a = assignments()[id] else { return nil }
                return (200, a)
            }
            guard p.count == 4 else { return nil }
            switch (method, p[3]) {
            case ("GET", "quiz-info"):
                if id == 9102 || id == 9111 { return (200, quizInfo(id)) }
                return (404, ["error": "Not a quiz"])
            case ("GET", "ai-type"):
                return (200, ["type": id == 9104 ? "essay" : "other", "confidence": 0.8] as [String: Any])
            case ("GET", "launch-url"):
                return (200, ["url": "\(host)/courses/503/external_tools/sessionless_launch?verifier=demo-\(id)"])
            case ("POST", "lock"): return (200, ["success": true, "locked": true] as [String: Any])
            case ("DELETE", "lock"): return (200, ["success": true, "locked": false] as [String: Any])
            case ("GET", "discussion"):
                if id == 9106 { return (200, topic()) }
                return (404, ["error": "No discussion"])
            default: return nil
            }
        }

        if p[1] == "courses", p.count >= 5, let cid = Int(p[2]) {
            switch p[3] {
            case "discussions":
                guard let tid = Int(p[4]) else { return nil }
                if p.count == 5 && method == "GET" {
                    if tid == 31 { return (200, topic()) }
                    return (404, ["error": "Not found"])
                }
                if method == "POST" && (p.last == "reply") { return (200, ["success": true, "id": 4200] as [String: Any]) }
                return nil
            case "assignments":
                guard p.count == 6 else { return nil }
                switch (method, p[5]) {
                case ("POST", "upload"): return (200, ["file_id": 7401, "filename": "essay-draft.docx"] as [String: Any])
                case ("POST", "submit"): return (200, ["success": true, "workflow_state": "submitted"] as [String: Any])
                case ("POST", "study"):
                    let regen = ((body as? [String: Any])?["regenerate"] as? Bool) ?? false
                    return (200, ["guide": studyGuide, "cached": !regen, "items_processed": 14, "items_failed": 1,
                                  "modules_included": 3] as [String: Any])
                default: return nil
                }
            case "pages":
                guard method == "GET", cid == 501 else { return nil }
                let slug = p[4...].joined(separator: "/")
                if slug == "reading-the-art-of-noticing" {
                    return (200, ["title": "Reading: The Art of Noticing", "url": slug, "body": pageBody] as [String: Any])
                }
                return (404, ["error": "Page not found"])
            case "files":
                guard method == "GET", p.count == 6, p[5] == "url", let fid = Int(p[4]) else { return nil }
                if fid == 7311 {
                    return (200, ["url": "\(host)/files/7311/download", "filename": "Draft notes.pdf", "content_type": "application/pdf",
                                  "size": pdf.count] as [String: Any])
                }
                return (200, ["url": "\(host)/files/\(fid)/download", "filename": "Field map.png", "content_type": "image/png",
                              "size": png.count] as [String: Any])
            default:
                return nil
            }
        }

        switch (method, path) {
        case ("POST", "/api/inbox/upload"):
            return (200, ["id": 7400, "display_name": "notes.pdf", "size": 48_213, "content_type": "application/pdf"] as [String: Any])
        case ("POST", "/api/canvas/rce-upload"):
            return (200, ["location": "\(host)/files/7402/preview?verifier=demo", "file_id": 7402, "filename": "photo.jpg",
                          "content_type": "image/jpeg", "mime_class": "image"] as [String: Any])
        case ("POST", "/api/content/summarize"):
            let title = ((body as? [String: Any])?["title"] as? String) ?? "Content"
            return (200, ["summary": summaryText, "title": title, "usage": ["total_tokens": 1284] as [String: Any]] as [String: Any])
        case ("GET", "/api/lti/media"):
            let src: [[String: Any]] = [["url": "https://media.example.edu/demo/bolero-720.mp4", "definition": "high", "mime_type": "video/mp4"],
                                        ["url": "https://media.example.edu/demo/bolero-360.mp4", "definition": "low", "mime_type": "video/mp4"]]
            return (200, ["title": "Listening example: Bolero excerpt", "duration": 94, "thumbnail": NSNull(), "sources": src,
                          "captions": [] as [Any], "has_captions": false] as [String: Any])
        case ("GET", "/api/lti/launch"):
            return (200, ["url": "\(host)/courses/\(query["course_id"] ?? "504")/external_tools/sessionless_launch?verifier=demo-embed"])
        case ("GET", "/api/media/stream"):
            return (200, wav)
        case ("GET", "/api/media/thumbnail"):
            return (200, png)
        default:
            break
        }

        if method == "GET", p.count == 4, p[1] == "files", p[3] == "proxy", let fid = Int(p[2]) {
            let file: Data = fid == 7311 ? pdf : png
            return (200, file)
        }
        return nil
    }
}
