import Compression
import Foundation

/// An unpacked EPUB: its folder on the phone and the reading order (spine) as file URLs.
struct EpubBook {
    let dir: URL
    let spine: [URL]
    let title: String?

    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("EPUB", isDirectory: true)
    }
    static func unpackDir(for b: BookFile) -> URL { root.appendingPathComponent(b.cacheName, isDirectory: true) }

    /// Unpacks (once) and reads container.xml -> OPF -> spine.
    static func open(file: URL, book: BookFile) throws -> EpubBook {
        let dir = unpackDir(for: book)
        let marker = dir.appendingPathComponent(".unpacked")
        if !FileManager.default.fileExists(atPath: marker.path) {
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try MiniZip.extract(file, to: dir)
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
        let container = try XMLScan(url: dir.appendingPathComponent("META-INF/container.xml"))
        guard let opfPath = container.first("rootfile")?["full-path"] else { throw EpubError.bad("no rootfile") }
        let opfURL = dir.appendingPathComponent(opfPath)
        let opf = try XMLScan(url: opfURL)
        var items: [String: String] = [:]
        for e in opf.all("item") { if let id = e["id"], let href = e["href"] { items[id] = href } }
        let base = opfURL.deletingLastPathComponent()
        let spine: [URL] = opf.all("itemref").compactMap { e in
            guard e["linear"] != "no", let idref = e["idref"], let href = items[idref] else { return nil }
            let clean = (href.components(separatedBy: "#").first ?? href).removingPercentEncoding ?? href
            let u = base.appendingPathComponent(clean).standardizedFileURL
            return u.path.hasPrefix(dir.standardizedFileURL.path) ? u : nil
        }
        guard !spine.isEmpty else { throw EpubError.bad("empty spine") }
        return EpubBook(dir: dir, spine: spine, title: opf.text("title"))
    }
}

enum EpubError: LocalizedError {
    case bad(String)
    var errorDescription: String? {
        if case .bad(let m) = self { return "This EPUB couldn't be opened (\(m))." }
        return nil
    }
}

/// Minimal ZIP reader for EPUBs: stored and deflated entries, central directory, path-safe, size-capped.
enum MiniZip {
    static func extract(_ zip: URL, to dir: URL) throws {
        let d = try Data(contentsOf: zip, options: .mappedIfSafe)
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard d.count > 22 else { throw EpubError.bad("too small") }
        var eocd = -1
        var i = d.count - 22
        let floor = max(0, d.count - 65_557)
        while i >= floor {
            if d[i] == 0x50, d[i + 1] == 0x4B, d[i + 2] == 0x05, d[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw EpubError.bad("not a zip") }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        let rootPath = dir.standardizedFileURL.path
        var total = 0
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(p) == 0x02014B50 else { throw EpubError.bad("bad directory") }
            let method = u16(p + 10), csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32), local = u32(p + 42)
            guard csize != 0xFFFF_FFFF, usize != 0xFFFF_FFFF else { throw EpubError.bad("zip64") }
            let name = String(decoding: d[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + elen + clen
            if name.hasSuffix("/") { continue }
            let parts = name.split(separator: "/")
            guard !name.hasPrefix("/"), !parts.contains("..") else { continue }
            let dest = dir.appendingPathComponent(name).standardizedFileURL
            guard dest.path.hasPrefix(rootPath + "/") else { continue }
            total += usize
            guard total < 1_500_000_000 else { throw EpubError.bad("too large") }
            guard local + 30 <= d.count else { throw EpubError.bad("bad entry") }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + csize <= d.count else { throw EpubError.bad("truncated") }
            let raw = d[start..<(start + csize)]
            let out: Data
            switch method {
            case 0: out = Data(raw)
            case 8: out = try inflate(Data(raw), size: usize)
            default: continue
            }
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try out.write(to: dest)
        }
    }

    private static func inflate(_ src: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        guard !src.isEmpty else { throw EpubError.bad("empty entry") }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          s.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == size else { throw EpubError.bad("damaged entry") }
        return out
    }
}

/// Flat XML scan: every element's attributes in document order (namespace prefixes dropped) plus text.
final class XMLScan: NSObject, XMLParserDelegate {
    private(set) var elements: [(name: String, attrs: [String: String], text: String)] = []
    private var stack: [Int] = []

    init(url: URL) throws {
        super.init()
        guard let p = XMLParser(contentsOf: url) else { throw EpubError.bad("missing \(url.lastPathComponent)") }
        p.delegate = self
        p.shouldProcessNamespaces = false
        guard p.parse() else { throw EpubError.bad("unreadable \(url.lastPathComponent)") }
    }

    private static func local(_ n: String) -> String { n.split(separator: ":").last.map(String.init) ?? n }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        var a: [String: String] = [:]
        for (k, v) in attributeDict { a[Self.local(k)] = v }
        elements.append((Self.local(elementName), a, ""))
        stack.append(elements.count - 1)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let i = stack.last { elements[i].text += string }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }

    func all(_ name: String) -> [[String: String]] { elements.filter { $0.name == name }.map(\.attrs) }
    func first(_ name: String) -> [String: String]? { all(name).first }
    func text(_ name: String) -> String? {
        elements.first(where: { $0.name == name })?.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
