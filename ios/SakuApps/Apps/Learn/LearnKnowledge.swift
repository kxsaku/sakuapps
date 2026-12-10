import SwiftUI

// SakuLearn Knowledge Base: a 1:1 port of the web app's pages/Knowledge.jsx (overview + course detail).
// The cache is what the AI tools read; refresh crawls Canvas module content on the server.

// MARK: - Models

/// Any JSON value (the syllabus reading schedule has no fixed shape).
enum LKnowJSON: Decodable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([LKnowJSON])
    case object([String: LKnowJSON])
    case null

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([LKnowJSON].self) { self = .array(a) }
        else if let o = try? c.decode([String: LKnowJSON].self) { self = .object(o) }
        else { self = .null }
    }

    /// One reading line, as the web app prints it.
    var text: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return LFmt.num(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return ""
        case .array(let a): return a.map { $0.text }.filter { !$0.isEmpty }.joined(separator: ", ")
        case .object(let o):
            let parts: [String?] = [o["textbook"]?.text, o["chapters"]?.text, o["pages"]?.text]
            return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    /// Object.entries(): key order is the server's (Flask sorts keys), arrays by index.
    var entries: [(String, [LKnowJSON])] {
        func list(_ v: LKnowJSON) -> [LKnowJSON] { if case .array(let a) = v { return a }; return [v] }
        switch self {
        case .object(let o): return o.keys.sorted().map { k in (k, list(o[k] ?? .null)) }
        case .array(let a): return a.enumerated().map { i, v in (String(i), list(v)) }
        default: return []
        }
    }
}

struct LKnowTextbook: Decodable, Hashable {
    let title: String?
    let author: String?
    let isbn: String?
    let cover_url: String?
    enum CodingKeys: String, CodingKey { case title, author, isbn, cover_url }

    init(from d: Decoder) throws {
        if let c = try? d.container(keyedBy: CodingKeys.self) {
            title = Self.text(c, .title)
            author = Self.text(c, .author)
            isbn = Self.text(c, .isbn)
            cover_url = Self.text(c, .cover_url)
        } else {
            title = try? d.singleValueContainer().decode(String.self)
            author = nil; isbn = nil; cover_url = nil
        }
    }

    private static func text(_ c: KeyedDecodingContainer<CodingKeys>, _ k: CodingKeys) -> String? {
        if let s = try? c.decode(String.self, forKey: k) { return s.isEmpty ? nil : s }
        if let i = try? c.decode(Int.self, forKey: k) { return String(i) }
        if let f = try? c.decode(Double.self, forKey: k) { return LFmt.num(f) }
        return nil
    }
}

struct LKnowCourseSummary: Decodable, Identifiable, Hashable {
    let course_id: Int
    let course_name: String?
    let course_color: String?
    let cached_items: Int?
    let total_chars: Int?
    let last_fetched: String?
    let syllabus_parsed: Bool?
    let textbooks: [LKnowTextbook]?
    var id: Int { course_id }
}

struct LKnowItem: Decodable, Identifiable, Hashable {
    let id: Int
    let module_item_id: Int?
    let item_type: String?
    let item_title: String?
    let char_count: Int?
}

struct LKnowModule: Decodable, Identifiable, Hashable {
    let module_id: Int?
    let module_name: String?
    let total_chars: Int?
    let items: [LKnowItem]
    var id: String { "\(module_id ?? -1)|\(module_name ?? "")" }
}

struct LKnowSyllabus: Decodable, Hashable {
    let parsed: Bool?
    let textbooks: [LKnowTextbook]?
    let reading_schedule: LKnowJSON?
    let last_parsed: String?
}

struct LKnowCourse: Decodable {
    struct Head: Decodable, Hashable { let id: Int; let name: String?; let color: String? }
    let course: Head
    let modules: [LKnowModule]
    let total_items: Int?
    let total_chars: Int?
    let syllabus: LKnowSyllabus?
}

// MARK: - Store calls

extension LearnStore {
    func knowOverview() async throws -> [LKnowCourseSummary] { try await fetchKept("api/knowledge", timeout: 45) }
    func knowCourse(_ cid: Int) async throws -> LKnowCourse { try await fetch("api/knowledge/\(cid)", timeout: 45) }

    /// The id is the MODULE ITEM id (items[].module_item_id), not items[].id.
    func knowItemText(_ cid: Int, moduleItem: Int) async throws -> String {
        struct R: Decodable { let extracted_text: String? }
        let r: R = try await fetch("api/knowledge/\(cid)/item/\(moduleItem)")
        return r.extracted_text ?? ""
    }

    func knowRefresh(_ cid: Int) async throws { try await api.raw("POST", "api/knowledge/\(cid)/refresh") }
    func knowClear(_ cid: Int) async throws { try await api.raw("DELETE", "api/knowledge/\(cid)") }

    /// Re-reads the syllabus with AI. Returns how many textbooks it found.
    func knowParseSyllabus(_ cid: Int) async throws -> Int {
        let (d, _) = try await api.raw("POST", "api/knowledge/\(cid)/syllabus/parse", timeout: 180)
        let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        if let e = obj?["error"] as? String, !e.isEmpty { throw APIError.server(status: 500, message: e) }
        return (obj?["textbooks"] as? [Any])?.count ?? 0
    }

    func knowSyllabusText(_ cid: Int) async throws -> String {
        struct R: Decodable { let raw_text: String? }
        let r: R = try await fetch("api/knowledge/\(cid)/syllabus/text")
        return r.raw_text ?? ""
    }

    func knowSaveSyllabusText(_ cid: Int, text: String) async throws {
        try await api.raw("PUT", "api/knowledge/\(cid)/syllabus/text", json: ["text": text])
    }
}

// MARK: - Helpers

enum LKnowFmt {
    /// charLabel: 1.2M / 3.4k / 812
    static func chars(_ n: Int?) -> String {
        let v = n ?? 0
        if v > 1_000_000 { return String(format: "%.1fM", Double(v) / 1_000_000) }
        if v > 1000 { return String(format: "%.1fk", Double(v) / 1000) }
        return "\(v)"
    }

    private static let dateF: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = LTime.zone; f.dateFormat = "M/d/yyyy"; return f
    }()
    static func date(_ s: String?) -> String? { LTime.parse(s).map { dateF.string(from: $0) } }

    /// "#8b9cff" -> Color; nil when absent or malformed.
    static func color(_ s: String?) -> Color? {
        guard var h = s?.trimmingCharacters(in: .whitespaces), h.hasPrefix("#") else { return nil }
        h.removeFirst()
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        return Color(hex: v)
    }

    static func typeColor(_ t: String?) -> Color {
        switch t {
        case "Page": return Palette.info
        case "File": return Color(hex: 0x6FCFCF)
        case "Assignment": return Palette.warn
        case "Quiz": return Palette.bad
        case "Discussion": return Palette.ok
        default: return Palette.text3
        }
    }
}

/// Small tinted action button (Refresh, Clear Cache, Parse Syllabus...).
private struct LKnowTint: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type_.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 32)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

private struct LKnowRef: Hashable { let id: Int }

// MARK: - Overview

struct LKnowScreen: View {
    @ObservedObject var store: LearnStore
    @State private var list: [LKnowCourseSummary]?
    @State private var error: String?
    @State private var refreshing: Set<Int> = []
    @State private var open: LKnowRef?
    @Environment(\.appAccent) private var accent

    init(store: LearnStore) {
        _store = ObservedObject(wrappedValue: store)
        _list = State(initialValue: store.kept("api/knowledge", as: [LKnowCourseSummary].self))   // last kept: draw at once
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Cached course content for AI pipelines. Tap a course to browse or refresh.")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                if let error {
                    Banner(tone: .bad, text: error) {
                        Button("Retry") { Task { await load() } }
                            .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    }
                }
                if let list {
                    if list.isEmpty {
                        Text("No cached content yet. Run the AI pipeline on an assignment to start building the knowledge base, or tap Refresh on a course.")
                            .font(Type_.callout).foregroundStyle(Palette.text3).multilineTextAlignment(.center)
                            .padding(Space.xl)
                            .frame(maxWidth: .infinity)
                            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    }
                    ForEach(list) { c in card(c) }
                } else if error == nil {
                    ForEach(0..<4, id: \.self) { _ in LoadingBlock(height: 112) }
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Knowledge Base")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $open) { r in LKnowCourseScreen(store: store, courseId: r.id) }
        .task { await load() }
        .refreshable { await load() }
    }

    private func card(_ c: LKnowCourseSummary) -> some View {
        VStack(spacing: 0) {
            Button { open = LKnowRef(id: c.course_id) } label: {
                HStack(spacing: Space.m) {
                    RoundedRectangle(cornerRadius: 3).fill(LKnowFmt.color(c.course_color) ?? LColor.of(c.course_id))
                        .frame(width: 6, height: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.course_name ?? "Course").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                            .lineLimit(1)
                        HStack(spacing: Space.m) {
                            Text("\(c.cached_items ?? 0) items")
                            Text("\(LKnowFmt.chars(c.total_chars)) chars")
                            if let d = LKnowFmt.date(c.last_fetched) { Text(d) }
                        }
                        .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Pill(text: c.syllabus_parsed == true ? "Syllabus" : "No Syllabus", tone: c.syllabus_parsed == true ? .ok : .neutral)
                    let covers = (c.textbooks ?? []).prefix(3).compactMap { $0.cover_url }.compactMap { URL(string: $0) }
                    ForEach(covers, id: \.self) { u in
                        CachedAsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { Palette.surface3 }
                            .frame(width: 24, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                    }
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
                }
                .padding(.horizontal, Space.l).padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack {
                Spacer()
                let busy = refreshing.contains(c.course_id)
                Button(busy ? "Refreshing..." : "Refresh") { refresh(c.course_id) }
                    .buttonStyle(LKnowTint(color: accent))
                    .disabled(busy)
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        }
        .background(Palette.surface1)
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func load() async {
        do {
            let l = try await store.knowOverview()
            withAnimation(Motion.standard) { list = l; error = nil }
        } catch is CancellationError {
        } catch {
            self.error = LFmt.clean(error)
        }
    }

    private func refresh(_ cid: Int) {
        refreshing.insert(cid)
        Task { @MainActor in
            do {
                try await store.knowRefresh(cid)
                store.toaster.show("Refresh started", tone: .ok)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await load()
            } catch {
                store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            refreshing.remove(cid)
        }
    }
}

// MARK: - Course detail

private struct LKnowPreview: Identifiable { let id: Int; let title: String }

struct LKnowCourseScreen: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    @State private var data: LKnowCourse?
    @State private var loaded = false
    @State private var error: String?
    @State private var expandedMod: String?
    @State private var preview: LKnowPreview?
    @State private var scheduleOpen = false
    @State private var refreshing = false
    @State private var clearing = false
    @State private var parsing = false
    @State private var confirmClear = false
    @State private var syllabusOpen = false
    @State private var syllabusText = ""
    @State private var syllabusLoaded = false
    @State private var syllabusSaving = false
    @State private var syllabusError: String?
    @Environment(\.appAccent) private var accent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let d = data {
                    header(d)
                    syllabusCard
                    textbooks(d.syllabus?.textbooks ?? [])
                    schedule(d.syllabus?.reading_schedule)
                    modules(d.modules)
                } else if loaded {
                    Text(error ?? "Course not found").font(Type_.callout).foregroundStyle(Palette.text3)
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                } else {
                    LoadingBlock(height: 150); LoadingBlock(height: 56); LoadingBlock(height: 220)
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xl)
            .animation(Motion.standard, value: expandedMod)
            .animation(Motion.standard, value: syllabusOpen)
            .animation(Motion.standard, value: scheduleOpen)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle(data?.course.name ?? "Knowledge Base")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Clear all cached content for this course?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) { Task { await clear() } }
        }
        .sheet(item: $preview) { p in
            LKnowPreviewSheet(store: store, courseId: courseId, moduleItemId: p.id, title: p.title)
        }
    }

    private func header(_ d: LKnowCourse) -> some View {
        let parsed = d.syllabus?.parsed == true
        return Card {
            HStack(spacing: Space.m) {
                RoundedRectangle(cornerRadius: 3).fill(LKnowFmt.color(d.course.color) ?? LColor.of(d.course.id))
                    .frame(width: 6, height: 32)
                Text(d.course.name ?? "Course").font(Type_.headline).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.l) {
                Text("\(d.total_items ?? 0) items cached")
                Text("\(LKnowFmt.chars(d.total_chars)) characters")
            }
            .font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text3)
            LMailFlow(spacing: Space.s) {
                Button(refreshing ? "Refreshing..." : "Refresh All") { refreshAll() }
                    .buttonStyle(LKnowTint(color: accent)).disabled(refreshing)
                Button(clearing ? "Clearing..." : "Clear Cache") { confirmClear = true }
                    .buttonStyle(LKnowTint(color: Palette.bad)).disabled(clearing)
                Button(parsing ? "Parsing..." : (parsed ? "Re-parse Syllabus" : "Parse Syllabus")) { Task { await parse() } }
                    .buttonStyle(LKnowTint(color: Palette.ok)).disabled(parsing)
            }
        }
    }

    private func disclosureHeader(_ title: String, open: Bool) -> some View {
        HStack {
            SectionLabel(text: title)
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.text3)
                .rotationEffect(.degrees(open ? 90 : 0))
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private func section<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface1)
            .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var syllabusCard: some View {
        section {
            Button {
                if !syllabusLoaded { Task { await loadSyllabusText() } }
                syllabusOpen.toggle()
            } label: {
                disclosureHeader(syllabusText.isEmpty ? "Syllabus content" : "Syllabus content (\(syllabusText.count) chars)",
                                 open: syllabusOpen)
            }
            .buttonStyle(RowPressStyle())
            if syllabusOpen {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Paste your syllabus text here. This content is used by the AI Auto-Check when answering quiz questions.")
                        .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                    if !syllabusLoaded {
                        ProgressView().tint(Palette.text3).frame(maxWidth: .infinity, minHeight: 80)
                    } else {
                        LMailEditor(text: $syllabusText,
                                    placeholder: "Paste syllabus content here (from Canvas Simple Syllabus, PDF, etc.)...",
                                    minLines: 9, maxLines: 24)
                    }
                    if let syllabusError { Banner(tone: .bad, text: syllabusError) }
                    HStack {
                        Spacer()
                        Button(syllabusSaving ? "Saving..." : "Save Syllabus") { Task { await saveSyllabus() } }
                            .buttonStyle(LKnowTint(color: Palette.ok))
                            .disabled(syllabusSaving || syllabusText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(14)
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder private func textbooks(_ books: [LKnowTextbook]) -> some View {
        if !books.isEmpty {
            section {
                SectionLabel(text: "Textbooks").padding(.horizontal, 14).frame(minHeight: 42)
                Rectangle().fill(Palette.line).frame(height: 1)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Space.m) {
                        ForEach(Array(books.enumerated()), id: \.offset) { _, b in book(b) }
                    }
                    .padding(14)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func book(_ b: LKnowTextbook) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let s = b.cover_url, let u = URL(string: s) {
                    CachedAsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { Palette.surface3 }
                } else {
                    ZStack {
                        accent.opacity(0.1)
                        Image(systemName: "book.closed").font(.system(size: 28, weight: .light)).foregroundStyle(accent)
                    }
                }
            }
            .frame(width: 150, height: 120)
            .clipped()
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title ?? "Untitled").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let a = b.author { Text(a).font(Type_.micro).foregroundStyle(Palette.text3).lineLimit(1) }
                if let i = b.isbn {
                    Text("ISBN: \(i)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.text3).lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .frame(width: 150, alignment: .leading)
        .background(Palette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    @ViewBuilder private func schedule(_ s: LKnowJSON?) -> some View {
        let rows = s?.entries ?? []
        if !rows.isEmpty {
            section {
                Button { scheduleOpen.toggle() } label: { disclosureHeader("Reading schedule", open: scheduleOpen) }
                    .buttonStyle(RowPressStyle())
                if scheduleOpen {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.0).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                            ForEach(Array(r.1.enumerated()), id: \.offset) { _, reading in
                                Text(reading.text).font(Type_.caption).foregroundStyle(Palette.text2)
                                    .padding(.leading, Space.m)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    private func modules(_ mods: [LKnowModule]) -> some View {
        section {
            SectionLabel(text: "Cached modules (\(mods.count))").padding(.horizontal, 14).frame(minHeight: 42)
            Rectangle().fill(Palette.line).frame(height: 1)
            if mods.isEmpty {
                Text("No cached content. Tap Refresh All to populate.")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
            ForEach(mods) { m in
                let open = expandedMod == m.id
                Button { expandedMod = open ? nil : m.id } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.text3)
                            .rotationEffect(.degrees(open ? 90 : 0))
                        Text(m.module_name ?? "Module").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Spacer(minLength: Space.s)
                        Text("\(m.items.count) items").font(Type_.caption).foregroundStyle(Palette.text3)
                        Text(LKnowFmt.chars(m.total_chars)).font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(open ? accent.opacity(0.06) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
                if open {
                    VStack(spacing: 0) {
                        ForEach(m.items) { it in item(it) }
                    }
                    .background(Palette.bg.opacity(0.5))
                    .transition(.opacity)
                }
            }
        }
    }

    private func item(_ it: LKnowItem) -> some View {
        let type = it.item_type ?? "Item"
        return Button {
            if let mid = it.module_item_id { preview = LKnowPreview(id: mid, title: it.item_title ?? type) }
        } label: {
            HStack(spacing: 6) {
                Text(type).font(.system(size: 10, weight: .bold)).foregroundStyle(LKnowFmt.typeColor(type))
                    .padding(.horizontal, 5).frame(height: 18)
                    .background(LKnowFmt.typeColor(type).opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text(it.item_title ?? "").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                Spacer(minLength: Space.s)
                Text(LKnowFmt.chars(it.char_count)).font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text3)
            }
            .padding(.leading, 36).padding(.trailing, 14).frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .disabled(it.module_item_id == nil)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line.opacity(0.5)).frame(height: 1) }
    }

    // MARK: actions

    private func load() async {
        do {
            let d = try await store.knowCourse(courseId)
            withAnimation(Motion.standard) { data = d; error = nil; loaded = true }
        } catch is CancellationError {
        } catch {
            self.error = LFmt.clean(error)
            loaded = true
        }
    }

    private func refreshAll() {
        refreshing = true
        Task { @MainActor in
            do {
                try await store.knowRefresh(courseId)
                store.toaster.show("Refresh started", tone: .ok)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                await load()
            } catch {
                store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
            refreshing = false
        }
    }

    private func clear() async {
        clearing = true
        defer { clearing = false }
        do {
            try await store.knowClear(courseId)
            store.toaster.show("Cache cleared", tone: .ok)
            await load()
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func parse() async {
        parsing = true
        defer { parsing = false }
        do {
            let n = try await store.knowParseSyllabus(courseId)
            store.toaster.show("\(n) textbooks found", tone: .ok)
            await load()
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func loadSyllabusText() async {
        if let t = try? await store.knowSyllabusText(courseId) { syllabusText = t }
        withAnimation(Motion.standard) { syllabusLoaded = true }
    }

    private func saveSyllabus() async {
        syllabusSaving = true
        defer { syllabusSaving = false }
        do {
            try await store.knowSaveSyllabusText(courseId, text: syllabusText)
            withAnimation(Motion.standard) { syllabusError = nil }
            store.toaster.show("Syllabus saved", tone: .ok)
            await load()
        } catch APIError.server(let status, let msg) {
            // The server's PUT handler currently fails with an HTML 500 page (no JSON message).
            let m = msg == "Error \(status)"
                ? "The server could not save the syllabus text (error \(status)). Nothing was saved. This is a bug in the SakuLearn server, not in the text."
                : LFmt.clean(APIError.server(status: status, message: msg))
            withAnimation(Motion.standard) { syllabusError = m }
            store.toaster.show("Syllabus not saved", tone: .bad, seconds: 6)
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { syllabusError = LFmt.clean(error) }
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }
}

// MARK: - Item preview

private struct LKnowPreviewSheet: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    let moduleItemId: Int
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(title).font(Type_.headline).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let text {
                        Text(text).font(Type_.callout).foregroundStyle(Palette.text2)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    } else {
                        ProgressView().tint(Palette.text3).frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationTitle("Content Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .task {
            do {
                let t = try await store.knowItemText(courseId, moduleItem: moduleItemId)
                withAnimation(Motion.standard) { text = t.isEmpty ? "(empty)" : t }
            } catch is CancellationError {
            } catch {
                withAnimation(Motion.standard) { text = "Failed to load" }
            }
        }
    }
}
