import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// SakuLearn Inbox: a 1:1 port of the web app's pages/Inbox.jsx, pages/Conversation.jsx,
// components/ConversationCard.jsx, components/ComposeModal.jsx and components/RecipientPicker.jsx.
// Sending, replying and uploading go to Canvas through the SakuLearn server, exactly like the web app.

// MARK: - Models

struct LMailConvo: Decodable, Identifiable, Hashable {
    let id: Int
    let subject: String?
    let workflow_state: String?
    let last_message: String?
    let last_message_at: String?
    let last_authored_message_at: String?
    let message_count: Int?
    let participants: [LParticipant]?
    let context_name: String?

    var unread: Bool { workflow_state == "unread" }
    var title: String { (subject ?? "").isEmpty ? "(no subject)" : (subject ?? "") }
    var names: String {
        let n = (participants ?? []).compactMap { $0.name }.filter { !$0.isEmpty }
        return n.isEmpty ? "Unknown" : n.joined(separator: ", ")
    }
}

struct LMailRecipient: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    init(id: Int, name: String) { self.id = id; self.name = name }
    enum CodingKeys: String, CodingKey { case id, name }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        if let i = try? c.decode(Int.self, forKey: .id) { id = i }
        else if let s = try? c.decode(String.self, forKey: .id), let i = Int(s) { id = i }
        else { id = 0 }
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
    }
    var label: String { name.isEmpty ? "ID \(id)" : name }
}

struct LMailDraft: Decodable, Identifiable, Hashable {
    let id: Int
    let context_code: String?
    let recipients_json: String?
    let subject: String?
    let body: String?
    let updated_at: String?

    var recipients: [LMailRecipient] {
        guard let s = recipients_json, let d = s.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([LMailRecipient].self, from: d)) ?? []
    }
}

struct LMailPerson: Decodable, Hashable { let id: Int?; let name: String?; let avatar_url: String? }
struct LMailFile: Decodable, Hashable {
    let id: Int?
    let display_name: String?
    let filename: String?
    let url: String?
    let size: Int?
}
struct LMailMessage: Decodable, Identifiable, Hashable {
    let id: Int
    let author_id: Int?
    let body: String?
    let created_at: String?
    let attachments: [LMailFile]?
}
struct LMailThread: Decodable {
    let id: Int
    let subject: String?
    let workflow_state: String?
    let context_name: String?
    let context_code: String?
    let participants: [LMailPerson]?
    let messages: [LMailMessage]?

    var courseId: Int? {
        guard let c = context_code, c.hasPrefix("course_") else { return nil }
        return Int(c.dropFirst("course_".count))
    }
}

struct LMailUser: Decodable, Identifiable, Hashable { let id: Int; let name: String; let role: String? }
struct LMailUpload: Decodable, Identifiable, Hashable {
    let id: Int
    let display_name: String?
    let size: Int?
    let content_type: String?
}

// MARK: - Store calls

extension LearnStore {
    func mailList(_ scope: String) async throws -> [LMailConvo] { try await fetchKept("api/inbox?scope=\(scope)", timeout: 60) }
    func mailDrafts() async throws -> [LMailDraft] { try await fetchKept("api/drafts") }
    func mailDeleteDraft(_ id: Int) async throws { try await api.raw("DELETE", "api/drafts/\(id)") }

    /// POST /api/drafts (insert when id is nil, update otherwise). Returns the draft id.
    func mailSaveDraft(id: Int?, contextCode: String, recipients: [LMailRecipient], subject: String, body: String) async throws -> Int? {
        let recips: [[String: Any]] = recipients.map { r in ["id": r.id, "name": r.name] }
        var payload: [String: Any] = ["context_code": contextCode, "recipients": recips, "subject": subject, "body": body]
        if let id { payload["id"] = id } else { payload["id"] = NSNull() }
        let (data, _) = try await api.raw("POST", "api/drafts", json: payload)
        struct R: Decodable { let id: Int? }
        return (try? JSONDecoder().decode(R.self, from: data))?.id ?? id
    }

    /// Note: Canvas marks a conversation read when it is opened (GET), like the web app.
    func mailThread(_ id: Int) async throws -> LMailThread { try await fetchKept("api/inbox/\(id)", timeout: 40) }

    func mailMarkRead(_ id: Int) async {
        _ = try? await api.raw("PUT", "api/inbox/\(id)/mark-read")
    }

    func mailRefreshUnread() async {
        if let u: LUnread = try? await fetch("api/inbox/unread", timeout: 25) {
            withAnimation(Motion.standard) { unread = u.unread_count?.value ?? unread }
        }
    }

    func mailReply(_ id: Int, body: String, attachmentIds: [Int]) async throws {
        var p: [String: Any] = ["body": body]
        if !attachmentIds.isEmpty { p["attachment_ids"] = attachmentIds }
        try await api.raw("POST", "api/inbox/\(id)/reply", json: p, timeout: 60)
    }

    func mailSend(recipients: [String], subject: String, body: String, contextCode: String, attachmentIds: [Int]) async throws {
        var p: [String: Any] = ["recipients": recipients, "subject": subject, "body": body]
        if !contextCode.isEmpty { p["context_code"] = contextCode }
        if !attachmentIds.isEmpty { p["attachment_ids"] = attachmentIds }
        try await api.raw("POST", "api/inbox/compose", json: p, timeout: 60)
    }

    /// Multipart upload of one file (field "file") to the user's Canvas conversation-attachments folder.
    func mailUpload(_ file: URL) async throws -> LMailUpload {
        let data = try await Task.detached { try Data(contentsOf: file) }.value
        let name = file.lastPathComponent
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let boundary = "SakuApps-\(UUID().uuidString)"
        let ascii = String(name.unicodeScalars.map { $0.isASCII && $0 != "\"" && $0 != "\r" && $0 != "\n" ? Character($0) : "_" })
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ascii
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)\r\n".utf8))
        body.append(Data("Content-Type: \(type)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let (out, _) = try await api.body("POST", "api/inbox/upload", data: body,
                                          contentType: "multipart/form-data; boundary=\(boundary)", timeout: 180, retry: true)
        return try api.decodeJSON(out, as: LMailUpload.self)
    }

    /// The web app's per-file checks: over 50 MB is refused with a toast; failures toast "Upload failed: ...".
    func mailUploadChecked(_ file: URL) async -> LMailUpload? {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > 50 * 1024 * 1024 {
            toaster.show("\(file.lastPathComponent) exceeds 50MB limit", tone: .bad, seconds: 6)
            return nil
        }
        do { return try await mailUpload(file) }
        catch is CancellationError { return nil }
        catch {
            toaster.show("Upload failed: \(LFmt.clean(error))", tone: .bad, seconds: 6)
            return nil
        }
    }

    func mailSubject(for body: String) async throws -> String? {
        let (d, _) = try await api.raw("POST", "api/inbox/generate-subject", json: ["body": body], timeout: 60)
        struct R: Decodable { let subject: String? }
        return try api.decodeJSON(d, as: R.self).subject
    }

    func mailCourses() async throws -> [LCourse] {
        struct W: Decodable { let courses: [LCourse] }
        let w: W = try await fetch("api/courses", timeout: 45)
        return w.courses
    }

    func mailUsers(_ courseId: Int, type: String) async throws -> [LMailUser] {
        try await fetch("api/courses/\(courseId)/users?type=\(type)", timeout: 45)
    }
}

// MARK: - Shared pieces (also used by LearnKnowledge.swift and LearnSettings2.swift)

enum LMailFmt {
    /// formatDateTime: "Dec 9 3:04 PM", Pacific.
    static func dateTime(_ s: String?) -> String {
        guard let d = LTime.parse(s) else { return "" }
        return "\(LTime.shortF.string(from: d)) \(LTime.timeF.string(from: d))"
    }
    static func size(_ bytes: Int?) -> String {
        guard let b = bytes, b > 0 else { return "" }
        if b < 1024 { return "\(b) B" }
        if b < 1024 * 1024 { return String(format: "%.1f KB", Double(b) / 1024) }
        return String(format: "%.1f MB", Double(b) / (1024 * 1024))
    }
    static func isHTML(_ s: String) -> Bool { s.contains("<p") || s.contains("<div") || s.contains("<br") }
    static func plainBody(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Plain message text with web links made tappable.
    static func linked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return a }
        let ns = s as NSString
        for m in det.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            guard let url = m.url, let r = Range(m.range, in: s), let ar = Range(r, in: a) else { continue }
            a[ar].link = url
            a[ar].swiftUI.foregroundColor = Palette.info
        }
        return a
    }
}

/// Segmented tabs with an optional count badge (the web app's `.tabs` row).
struct LMailSegmented: View {
    struct Item: Identifiable, Hashable {
        let id: String
        let label: String
        var count: Int = 0
    }
    let items: [Item]
    @Binding var selection: String
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { it in
                Button {
                    withAnimation(Motion.standard) { selection = it.id }
                } label: {
                    HStack(spacing: 5) {
                        Text(it.label).font(Type_.callout.weight(.medium)).lineLimit(1)
                        if it.count > 0 {
                            Text("\(it.count)")
                                .font(Type_.micro.monospacedDigit())
                                .foregroundStyle(Palette.bg)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(Palette.text3, in: Capsule())
                                .contentTransition(.numericText())
                        }
                    }
                    .foregroundStyle(selection == it.id ? Palette.text : Palette.text3)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background {
                        if selection == it.id {
                            RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                                .fill(Palette.surface3)
                                .matchedGeometryEffect(id: "seg", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == it.id ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Wrapping row (chips).
struct LMailFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let p = ProposedViewSize(width: maxW.isFinite ? maxW : nil, height: nil)
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(p)
            if x > 0, x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: maxW.isFinite ? maxW : widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = ProposedViewSize(width: bounds.width, height: nil)
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(p)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: s.width, height: s.height))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

extension View {
    /// Single-line input field look used across the Learn forms.
    func lmailField() -> some View {
        self.font(Type_.body)
            .foregroundStyle(Palette.text)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 44)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// Multi-line text input that grows with its content.
struct LMailEditor: View {
    @Binding var text: String
    let placeholder: String
    var minLines = 5
    var maxLines = 18

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.text3), axis: .vertical)
            .lineLimit(minLines...maxLines)
            .font(Type_.body)
            .foregroundStyle(Palette.text)
            .padding(Space.m)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// A photo/video from the library or a file from Files, copied to a temporary file.
struct LMailPickedFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
        FileRepresentation(importedContentType: .item) { try copy($0.file) }
    }
    static func copy(_ src: URL) throws -> LMailPickedFile {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("learn-mail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(src.lastPathComponent.isEmpty ? "file" : src.lastPathComponent)
        try FileManager.default.copyItem(at: src, to: dest)
        return LMailPickedFile(url: dest)
    }
    static func copyScoped(_ u: URL) -> URL? {
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        return (try? copy(u))?.url
    }
}

/// "Attach" button: the web app's file input, as Photos or Files.
struct LMailAttachMenu: View {
    let title: String
    let uploading: Bool
    let picked: ([URL]) -> Void
    @State private var photosOpen = false
    @State private var filesOpen = false
    @State private var picks: [PhotosPickerItem] = []

    var body: some View {
        Menu {
            Button { photosOpen = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            Button { filesOpen = true } label: { Label("Files", systemImage: "folder") }
        } label: {
            HStack(spacing: 6) {
                if uploading { ProgressView().controlSize(.mini).tint(Palette.text2) }
                else { Image(systemName: "paperclip").font(.system(size: 13, weight: .semibold)) }
                Text(uploading ? "Uploading..." : title).font(Type_.callout.weight(.medium))
            }
            .foregroundStyle(Palette.text2)
            .padding(.horizontal, Space.m)
            .frame(minHeight: 34)
            .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .disabled(uploading)
        .photosPicker(isPresented: $photosOpen, selection: $picks, maxSelectionCount: 10,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        .onChange(of: picks) { _, p in load(p) }
        .fileImporter(isPresented: $filesOpen, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { picked(urls.compactMap { LMailPickedFile.copyScoped($0) }) }
        }
    }

    private func load(_ p: [PhotosPickerItem]) {
        guard !p.isEmpty else { return }
        Task { @MainActor in
            var urls: [URL] = []
            for item in p {
                if let f = try? await item.loadTransferable(type: LMailPickedFile.self) { urls.append(f.url) }
            }
            picks = []
            picked(urls)
        }
    }
}

/// Uploaded-attachment chip with a remove button.
struct LMailAttachmentChip: View {
    let file: LMailUpload
    let remove: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
            Text(file.display_name ?? "File").font(Type_.caption).foregroundStyle(Palette.text2)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .leading)
            if !LMailFmt.size(file.size).isEmpty {
                Text(LMailFmt.size(file.size)).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.text3)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(file.display_name ?? "file")")
        }
        .padding(.leading, 10).padding(.trailing, 2)
        .frame(minHeight: 30)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

private struct LMailSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Placeholder(width: 190, height: 13)
            Placeholder(width: 120, height: 10)
            Placeholder(height: 11)
            Placeholder(width: 220, height: 11)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

// MARK: - Inbox

private struct LMailComposeRequest: Identifiable {
    let id = UUID()
    let draft: LMailDraft?
}

/// Inbox / Drafts / Sent / Archived with New Message. Conversation rows push `LearnRoute.conversation`,
/// which the enclosing stack should route to `LMailConversationScreen`.
struct LMailInboxScreen: View {
    @ObservedObject var store: LearnStore
    @AppStorage("learn.inbox.scope") private var scope = "inbox"
    @State private var lists: [String: [LMailConvo]] = [:]
    @State private var error: String?
    @State private var drafts: [LMailDraft] = []
    @State private var draftsLoaded = false
    @State private var draftCount = 0
    @State private var compose: LMailComposeRequest?

    init(store: LearnStore) {
        _store = ObservedObject(wrappedValue: store)
        // Last kept lists: every scope draws at once and refreshes in place.
        var kept: [String: [LMailConvo]] = [:]
        for sc in ["inbox", "sent", "archived"] {
            if let l = store.kept("api/inbox?scope=\(sc)", as: [LMailConvo].self) { kept[sc] = l }
        }
        _lists = State(initialValue: kept)
        if let d = store.kept("api/drafts", as: [LMailDraft].self) {
            _drafts = State(initialValue: d)
            _draftsLoaded = State(initialValue: true)
            _draftCount = State(initialValue: d.count)
        }
    }

    private var scopes: [LMailSegmented.Item] {
        [LMailSegmented.Item(id: "inbox", label: "Inbox"),
         LMailSegmented.Item(id: "drafts", label: "Drafts", count: draftCount),
         LMailSegmented.Item(id: "sent", label: "Sent"),
         LMailSegmented.Item(id: "archived", label: "Archived")]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                LMailSegmented(items: scopes, selection: $scope)
                Button { compose = LMailComposeRequest(draft: nil) } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .buttonStyle(PrimaryButtonStyle())
                if let error {
                    Banner(tone: .bad, text: error) {
                        Button("Retry") { Task { await load() } }
                            .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    }
                }
                content
            }
            .padding(Space.l)
            .padding(.bottom, Space.xl)
            .animation(Motion.standard, value: scope)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scope) { await load() }
        .task { await refreshDraftCount() }
        .onChange(of: scope) { _, _ in error = nil }
        .refreshable {
            await load()
            if scope != "drafts" { await refreshDraftCount() }
        }
        .sheet(item: $compose) { req in
            LMailComposeSheet(store: store, draft: req.draft) { Task { await afterCompose() } }
        }
    }

    @ViewBuilder private var content: some View {
        if scope == "drafts" {
            if !draftsLoaded {
                skeletons
            } else if drafts.isEmpty {
                emptyCard("No drafts")
            } else {
                VStack(spacing: Space.s) {
                    ForEach(drafts) { d in
                        LMailDraftCard(draft: d,
                                       open: { compose = LMailComposeRequest(draft: d) },
                                       delete: { Task { await deleteDraft(d) } })
                            .transition(.asymmetric(insertion: .opacity,
                                                    removal: .opacity.combined(with: .scale(scale: 0.96))))
                    }
                }
            }
        } else if let list = lists[scope] {
            if list.isEmpty {
                emptyCard("No messages")
            } else {
                VStack(spacing: Space.s) {
                    ForEach(list) { c in
                        NavigationLink(value: LearnRoute.conversation(c.id, c.title)) { LMailConvoCard(c: c) }
                            .buttonStyle(PressScale(amount: 0.985))
                    }
                }
            }
        } else if error == nil {
            skeletons
        }
    }

    private var skeletons: some View {
        VStack(spacing: Space.s) { ForEach(0..<5, id: \.self) { _ in LMailSkeletonCard() } }
    }

    private func emptyCard(_ t: String) -> some View {
        Text(t).font(Type_.callout).foregroundStyle(Palette.text3)
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
    }

    private func load() async {
        if scope == "drafts" { await loadDrafts(); return }
        let s = scope
        do {
            let l = try await store.mailList(s)
            withAnimation(Motion.standard) { lists[s] = l; error = nil }
        } catch is CancellationError {
        } catch {
            if scope == s { self.error = LFmt.clean(error) }
        }
    }

    private func loadDrafts() async {
        do {
            let d = try await store.mailDrafts()
            withAnimation(Motion.standard) { drafts = d; draftsLoaded = true; draftCount = d.count }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { drafts = []; draftsLoaded = true }
        }
    }

    private func refreshDraftCount() async {
        if let d = try? await store.mailDrafts() { withAnimation(Motion.standard) { draftCount = d.count } }
    }

    private func deleteDraft(_ d: LMailDraft) async {
        let before = drafts
        withAnimation(Motion.standard) {
            drafts.removeAll { $0.id == d.id }
            draftCount = drafts.count
        }
        do {
            try await store.mailDeleteDraft(d.id)
            store.toaster.show("Draft deleted")
        } catch {
            withAnimation(Motion.standard) { drafts = before; draftCount = before.count }
            store.toaster.show("Failed to delete", tone: .bad)
        }
    }

    private func afterCompose() async {
        if scope == "drafts" {
            await loadDrafts()
        } else {
            await load()
            await refreshDraftCount()
        }
    }
}

private struct LMailConvoCard: View {
    let c: LMailConvo

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if c.unread {
                Circle().fill(Palette.info).frame(width: 8, height: 8).padding(.top, 6)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(c.title)
                    .font(Type_.callout.weight(c.unread ? .semibold : .medium))
                    .foregroundStyle(Palette.text).lineLimit(1)
                Text(c.names).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                if let m = c.last_message, !m.isEmpty {
                    Text(m).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(LTime.ago(c.last_message_at ?? c.last_authored_message_at))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                if let n = c.message_count, n > 1 {
                    Text("\(n) msgs").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1)
        .overlay(alignment: .leading) {
            if c.unread { Rectangle().fill(Palette.info).frame(width: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct LMailDraftCard: View {
    let draft: LMailDraft
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        let names = draft.recipients.map(\.label).joined(separator: ", ")
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "pencil").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text3)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text((draft.subject ?? "").isEmpty ? "(no subject)" : (draft.subject ?? ""))
                    .font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                if !names.isEmpty {
                    Text("To: \(names)").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                }
                if let b = draft.body, !b.isEmpty {
                    Text(String(b.prefix(100))).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(LTime.ago(draft.updated_at)).font(Type_.micro).foregroundStyle(Palette.text3)
                Button(action: delete) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.text3)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete draft")
            }
        }
        .padding(.leading, 14).padding(.vertical, 12).padding(.trailing, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.text3).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .onTapGesture(perform: open)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Conversation

struct LMailConversationScreen: View {
    @ObservedObject var store: LearnStore
    let id: Int
    let title: String
    @State private var t: LMailThread?
    @State private var error: String?
    @State private var web: IdentifiedURL?
    @State private var reply = ""
    @State private var sending = false
    @State private var files: [LMailUpload] = []
    @State private var uploading = false
    @State private var markedRead = false
    @FocusState private var replyFocused: Bool
    @Environment(\.appAccent) private var accent

    init(store: LearnStore, id: Int, title: String) {
        _store = ObservedObject(wrappedValue: store)
        self.id = id
        self.title = title
        _t = State(initialValue: store.kept("api/inbox/\(id)", as: LMailThread.self))   // last kept: draw at once
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let t {
                        header(t)
                        let people = t.participants ?? []
                        let msgs = Array((t.messages ?? []).reversed())
                        ForEach(msgs) { m in
                            LMailMessageCard(m: m,
                                             author: people.first(where: { $0.id != nil && $0.id == m.author_id })?.name ?? "Unknown",
                                             open: { web = IdentifiedURL(url: $0) })
                        }
                        if msgs.isEmpty {
                            Text("No messages in this conversation").font(Type_.callout).foregroundStyle(Palette.text3)
                                .frame(maxWidth: .infinity, minHeight: 80)
                        }
                        replyBox.id("reply")
                    } else if let error {
                        Text(title).font(Type_.title).foregroundStyle(Palette.text)
                        Banner(tone: .bad, text: error)
                        Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        skeleton
                    }
                }
                .padding(Space.l)
                .padding(.bottom, Space.xl)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: replyFocused) { _, f in
                if f { withAnimation(Motion.standard) { proxy.scrollTo("reply", anchor: .bottom) } }
            }
        }
        .background(Palette.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }

    private func header(_ t: LMailThread) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text((t.subject ?? "").isEmpty ? "(no subject)" : (t.subject ?? ""))
                .font(Type_.title).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            if let ctx = t.context_name, !ctx.isEmpty {
                HStack(spacing: Space.s) {
                    Text(ctx).font(Type_.caption.weight(.semibold)).foregroundStyle(accent).lineLimit(1)
                    if let cid = t.courseId {
                        NavigationLink(value: LearnRoute.course(cid)) { chip("Class", "book") }
                            .buttonStyle(PressScale())
                    }
                    if let u = store.canvas("conversations/\(id)") {
                        Button { web = IdentifiedURL(url: u) } label: { chip("Canvas", "arrow.up.forward.square") }
                            .buttonStyle(PressScale())
                    }
                }
            }
            let names = (t.participants ?? []).compactMap { $0.name }.joined(separator: ", ")
            if !names.isEmpty {
                Text(names).font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, Space.xs)
    }

    private func chip(_ label: String, _ symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            Text(label).font(Type_.micro)
        }
        .foregroundStyle(Palette.text2)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Palette.surface3, in: Capsule())
    }

    private var replyBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            LMailEditor(text: $reply, placeholder: "Write a reply...", minLines: 5, maxLines: 14)
                .focused($replyFocused)
            LMailFlow(spacing: Space.s) {
                LMailAttachMenu(title: "Attach", uploading: uploading) { urls in Task { await upload(urls) } }
                ForEach(files) { f in
                    LMailAttachmentChip(file: f) { withAnimation(Motion.standard) { files.removeAll { $0.id == f.id } } }
                }
            }
            Button { Task { await send() } } label: { Text(sending ? "Sending..." : "Send Reply") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(sending || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.top, Space.s)
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Placeholder(width: 240, height: 20)
            Placeholder(width: 150, height: 12)
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Placeholder(width: 90, height: 13); Spacer(); Placeholder(width: 70, height: 11) }
                    Placeholder(height: 12)
                    Placeholder(width: 200, height: 12)
                }
                .padding(Space.l)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            }
        }
    }

    private func load() async {
        do {
            let x = try await store.mailThread(id)
            withAnimation(Motion.standard) { t = x; error = nil }
            if x.workflow_state == "unread", !markedRead {
                markedRead = true
                await store.mailMarkRead(id)
            }
            await store.mailRefreshUnread()
        } catch is CancellationError {
        } catch {
            self.error = LFmt.clean(error)
        }
    }

    private func upload(_ urls: [URL]) async {
        for u in urls {
            uploading = true
            if let r = await store.mailUploadChecked(u) {
                withAnimation(Motion.standard) { files.append(r) }
            }
            uploading = false
        }
    }

    private func send() async {
        let text = reply
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sending = true
        defer { sending = false }
        do {
            try await store.mailReply(id, body: text, attachmentIds: files.map(\.id))
            store.toaster.show("Reply sent", tone: .ok)
            withAnimation(Motion.standard) { reply = ""; files = [] }
            replyFocused = false
            await load()
        } catch is CancellationError {
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }
}

private struct LMailMessageCard: View {
    let m: LMailMessage
    let author: String
    let open: (URL) -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(author).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Space.s)
                Text(LMailFmt.dateTime(m.created_at)).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            if let b = m.body, !b.isEmpty {
                if LMailFmt.isHTML(b) {
                    CanvasHTML(html: b, open: open)
                } else {
                    Text(LMailFmt.linked(b))
                        .font(Type_.body).foregroundStyle(Palette.text2)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.openURL, OpenURLAction { url in open(url); return .handled })
                }
            }
            let atts = m.attachments ?? []
            if !atts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(atts.enumerated()), id: \.offset) { _, a in
                        attachment(a)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    @ViewBuilder private func attachment(_ a: LMailFile) -> some View {
        let name = a.display_name ?? a.filename ?? "Attachment"
        let size = LMailFmt.size(a.size)
        let row = HStack(spacing: 6) {
            Image(systemName: "doc").font(.system(size: 12, weight: .semibold))
            Text(name).font(Type_.caption.weight(.medium)).lineLimit(1).truncationMode(.middle)
            if !size.isEmpty { Text(size).font(Type_.caption).foregroundStyle(Palette.text3) }
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        if let s = a.url, let u = URL(string: s) {
            Button { open(u) } label: { row }.buttonStyle(PressScale())
        } else {
            row
        }
    }
}

// MARK: - Compose

/// Full compose form (course, recipients, subject with AI suggestion, body, attachments) with draft
/// autosave every 15 s and on Cancel. `onSent` runs after a send or a draft save so lists can reload.
struct LMailComposeSheet: View {
    @ObservedObject var store: LearnStore
    let draft: LMailDraft?
    let onSent: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    @State private var courses: [LCourse] = []
    @State private var contextCode: String
    @State private var recipients: [LMailRecipient]
    @State private var manualMode = false
    @State private var manualId = ""
    @State private var subject: String
    @State private var bodyText: String
    @State private var sending = false
    @State private var draftId: Int?
    @State private var justSaved = false
    @State private var files: [LMailUpload] = []
    @State private var uploading = false
    @State private var generating = false
    @State private var saving = false
    @State private var closing = false

    init(store: LearnStore, draft: LMailDraft?, onSent: (() -> Void)? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.draft = draft
        self.onSent = onSent
        _contextCode = State(initialValue: draft?.context_code ?? "")
        _recipients = State(initialValue: draft?.recipients ?? [])
        _subject = State(initialValue: draft?.subject ?? "")
        _bodyText = State(initialValue: draft?.body ?? "")
        _draftId = State(initialValue: draft?.id)
    }

    private var hasContent: Bool {
        !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !recipients.isEmpty
    }
    private var manualTrim: String { manualId.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var plainBody: String { LMailFmt.plainBody(bodyText) }
    private var hasRecipients: Bool { !recipients.isEmpty || (manualMode && !manualTrim.isEmpty) }
    private var canSend: Bool { !sending && hasRecipients && !plainBody.isEmpty }
    private var courseId: Int? {
        guard contextCode.hasPrefix("course_") else { return nil }
        return Int(contextCode.dropFirst("course_".count))
    }
    private var activeCourses: [LCourse] { courses.filter { $0.status != "completed" && $0.status != "hidden" } }
    private var completedCourses: [LCourse] { courses.filter { $0.status == "completed" } }
    private var courseLabel: String? {
        guard let cid = courseId else { return nil }
        if let c = courses.first(where: { $0.id == cid }) { return c.status == "completed" ? "\(c.name) (completed)" : c.name }
        return store.course(cid)?.name ?? contextCode
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    field("Course") { coursePicker }
                    toField
                    field("Subject") { subjectRow }
                    field("Message") {
                        LMailEditor(text: $bodyText, placeholder: "Write your message...", minLines: 9, maxLines: 30)
                    }
                    LMailFlow(spacing: Space.s) {
                        LMailAttachMenu(title: "Attach file", uploading: uploading) { urls in Task { await upload(urls) } }
                        ForEach(files) { f in
                            LMailAttachmentChip(file: f) { withAnimation(Motion.standard) { files.removeAll { $0.id == f.id } } }
                        }
                    }
                }
                .padding(Space.l)
                .padding(.bottom, Space.xxl)
                .animation(Motion.standard, value: manualMode)
                .animation(Motion.standard, value: contextCode)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { Task { await close() } }.disabled(closing || sending)
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text(draft == nil ? "New Message" : "Edit Draft").font(Type_.headline).foregroundStyle(Palette.text)
                        if justSaved {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.ok)
                                .transition(.opacity.combined(with: .scale(scale: 0.6)))
                                .accessibilityLabel("Draft saved")
                        }
                    }
                    .animation(Motion.standard, value: justSaved)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await send() } } label: {
                        Text(sending ? "Sending..." : "Send").fontWeight(.semibold)
                    }
                    .disabled(!canSend)
                }
            }
        }
        .tint(accent)
        .interactiveDismissDisabled(hasContent || sending)
        .presentationBackground(Palette.bg)
        .modifier(ToastHost(toaster: store.toaster))
        .task {
            if let c = try? await store.mailCourses() { withAnimation(Motion.standard) { courses = c } }
        }
        .task { await autosaveLoop() }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            content()
        }
    }

    private var coursePicker: some View {
        Menu {
            ForEach(activeCourses) { c in
                Button { pickCourse(c) } label: {
                    if "course_\(c.id)" == contextCode { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                }
            }
            if !completedCourses.isEmpty {
                Section("Completed") {
                    ForEach(completedCourses) { c in
                        Button { pickCourse(c) } label: {
                            if "course_\(c.id)" == contextCode { Label("\(c.name) (completed)", systemImage: "checkmark") }
                            else { Text("\(c.name) (completed)") }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: Space.s) {
                Text(courseLabel ?? "Select course...")
                    .foregroundStyle(courseLabel == nil ? Palette.text3 : Palette.text)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                if courses.isEmpty { ProgressView().controlSize(.small) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
            }
            .lmailField()
            .contentShape(Rectangle())
        }
    }

    private func pickCourse(_ c: LCourse) {
        withAnimation(Motion.standard) {
            contextCode = "course_\(c.id)"
            recipients = []
            manualMode = false
        }
    }

    private var toField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("To").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Button(manualMode ? "Pick from list" : "Enter ID manually") { manualMode.toggle() }
                    .font(Type_.caption.weight(.semibold)).foregroundStyle(accent)
            }
            if manualMode {
                TextField("", text: $manualId, prompt: Text("Canvas user ID").foregroundColor(Palette.text3))
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lmailField()
                    .transition(.opacity)
            } else if let cid = courseId {
                LMailRecipientPicker(store: store, courseId: cid, selected: $recipients)
                    .transition(.opacity)
            } else {
                Text("Select a course to choose recipients")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                    .padding(.vertical, 10)
            }
        }
    }

    private var subjectRow: some View {
        HStack(spacing: 6) {
            TextField("", text: $subject, prompt: Text("Subject (optional)").foregroundColor(Palette.text3))
                .lmailField()
            Button { Task { await generateSubject() } } label: {
                Group {
                    if generating { ProgressView().controlSize(.small).tint(accent) }
                    else { Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold)) }
                }
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(generating ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(accent.opacity(0.3), lineWidth: 1))
            }
            .buttonStyle(PressScale())
            .disabled(generating || plainBody.isEmpty)
            .opacity(plainBody.isEmpty ? 0.5 : 1)
            .accessibilityLabel("Generate subject with AI")
        }
    }

    // MARK: actions

    private func autosaveLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled || closing || sending { return }
            if hasContent, !saving, await save() != nil {
                justSaved = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                justSaved = false
            }
        }
    }

    @discardableResult
    private func save() async -> Int? {
        guard hasContent else { return nil }
        saving = true
        defer { saving = false }
        do {
            let id = try await store.mailSaveDraft(id: draftId, contextCode: contextCode, recipients: recipients,
                                                   subject: subject, body: bodyText)
            if draftId == nil { draftId = id }
            return id ?? draftId
        } catch {
            return nil
        }
    }

    private func waitForSave() async {
        while saving { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func close() async {
        closing = true
        if hasContent {
            await waitForSave()
            await save()
            store.toaster.show("Draft saved")
            onSent?()
        }
        dismiss()
    }

    private func send() async {
        let ids: [String] = manualMode && !manualTrim.isEmpty ? [manualTrim] : recipients.map { String($0.id) }
        guard !ids.isEmpty, !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            store.toaster.show("Recipient and message required", tone: .bad)
            return
        }
        sending = true
        defer { sending = false }
        do {
            try await store.mailSend(recipients: ids, subject: subject, body: bodyText, contextCode: contextCode,
                                     attachmentIds: files.map(\.id))
            await waitForSave()
            if let d = draftId { try? await store.mailDeleteDraft(d) }
            store.toaster.show("Message sent", tone: .ok)
            onSent?()
            closing = true
            dismiss()
        } catch is CancellationError {
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func generateSubject() async {
        let text = plainBody
        guard !text.isEmpty else {
            store.toaster.show("Write a message first", tone: .bad)
            return
        }
        generating = true
        defer { generating = false }
        do {
            if let s = try await store.mailSubject(for: text), !s.isEmpty {
                withAnimation(Motion.standard) { subject = s }
            }
        } catch is CancellationError {
        } catch {
            store.toaster.show("Failed to generate subject", tone: .bad)
        }
    }

    private func upload(_ urls: [URL]) async {
        for u in urls {
            uploading = true
            if let r = await store.mailUploadChecked(u) {
                withAnimation(Motion.standard) { files.append(r) }
            }
            uploading = false
        }
    }
}

// MARK: - Recipient picker

struct LMailRecipientPicker: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    @Binding var selected: [LMailRecipient]
    @State private var tab = "teacher"
    @State private var teachers: [LMailUser] = []
    @State private var students: [LMailUser] = []
    @State private var loadingT = true
    @State private var loadingS = true
    @State private var search = ""
    @Environment(\.appAccent) private var accent

    private var list: [LMailUser] { tab == "teacher" ? teachers : students }
    private var loading: Bool { tab == "teacher" ? loadingT : loadingS }
    private var filtered: [LMailUser] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? list : list.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !selected.isEmpty {
                LMailFlow(spacing: 6) {
                    ForEach(selected) { s in
                        HStack(spacing: 2) {
                            Text(s.label).font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                            Button { toggle(id: s.id, name: s.name) } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.text2)
                                    .frame(width: 22, height: 22).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(s.label)")
                        }
                        .padding(.leading, 10).padding(.trailing, 2)
                        .frame(minHeight: 28)
                        .background(accent.opacity(0.16), in: Capsule())
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
            }
            LMailSegmented(items: [LMailSegmented.Item(id: "teacher", label: "Teachers"),
                                   LMailSegmented.Item(id: "student", label: "Students")],
                           selection: $tab)
            if tab == "student" {
                HStack(spacing: Space.s) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.text3)
                    TextField("", text: $search, prompt: Text("Search students...").foregroundColor(Palette.text3))
                        .autocorrectionDisabled()
                }
                .lmailField()
            }
            VStack(spacing: 0) {
                if loading {
                    ProgressView().tint(Palette.text3).frame(maxWidth: .infinity, minHeight: 64)
                } else if filtered.isEmpty {
                    Text(search.isEmpty ? "No users found" : "No matches")
                        .font(Type_.callout).foregroundStyle(Palette.text3)
                        .frame(maxWidth: .infinity, minHeight: 64)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(filtered) { u in row(u) }
                        }
                    }
                    .frame(maxHeight: 280)
                    .scrollIndicators(.automatic)
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        }
        .animation(Motion.standard, value: selected)
        .animation(Motion.standard, value: tab)
        .task(id: courseId) { await load() }
        .onChange(of: tab) { _, _ in search = "" }
    }

    private func row(_ u: LMailUser) -> some View {
        let on = selected.contains { $0.id == u.id }
        return Button { toggle(id: u.id, name: u.name) } label: {
            HStack(spacing: 10) {
                Text(u.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Space.s)
                if let r = u.role, !r.isEmpty, r != "Student" {
                    Text(r == "Ta" ? "TA" : r).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(on ? accent : Palette.lineStrong)
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 44)
            .background(on ? accent.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(id: Int, name: String) {
        if selected.contains(where: { $0.id == id }) {
            selected.removeAll { $0.id == id }
        } else {
            selected.append(LMailRecipient(id: id, name: name))
        }
    }

    private func load() async {
        loadingT = true; loadingS = true
        teachers = []; students = []
        async let t: [LMailUser] = (try? await store.mailUsers(courseId, type: "teacher")) ?? []
        async let ta: [LMailUser] = (try? await store.mailUsers(courseId, type: "ta")) ?? []
        async let st: [LMailUser] = (try? await store.mailUsers(courseId, type: "student")) ?? []
        let (a, b) = await (t, ta)
        withAnimation(Motion.standard) { teachers = a + b; loadingT = false }
        let s = await st
        withAnimation(Motion.standard) { students = s; loadingS = false }
    }
}

// MARK: - Demo

/// Demo answers for Inbox, Knowledge and Settings (all invented data). Register in LearnDemoParts.parts.
enum LearnDemoMail {
    private static let lock = NSLock()
    private static var drafts: [[String: Any]] = [seedDraft()]
    private static var nextDraft = 12
    private static var nextUpload = 7001
    private static var autoIds: [Int] = [501, 503]
    private static var statuses: [Int: String] = [:]
    private static var finalLetters: [Int: String] = [:]
    private static var acked: Set<Int> = []
    private static var devicesGone: Set<Int> = []
    private static var notif: [String: Any] = seedNotif()

    private static func at(_ h: Double) -> String {
        ISO8601DateFormatter().string(from: Demo.fixedNow.addingTimeInterval(h * 3600))
    }

    static func handle(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "api" else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let r = mail(method, parts, query, body) { return r }
        if let r = know(method, parts, body) { return r }
        if let r = settings(method, parts, query, body) { return r }
        return nil
    }

    // MARK: mail

    private static func seedDraft() -> [String: Any] {
        var d: [String: Any] = [:]
        d["id"] = 11
        d["context_code"] = "course_502"
        d["recipients_json"] = "[{\"id\": 3, \"name\": \"Dr. Fenn\"}]"
        d["subject"] = "Office hours this week"
        d["body"] = "Hi Dr. Fenn,\n\nCould I come by on Thursday to go over question 4 on Problem Set 10?"
        d["updated_at"] = ISO8601DateFormatter().string(from: Demo.fixedNow.addingTimeInterval(-26 * 3600))
        return d
    }

    private static func person(_ id: Int, _ name: String) -> [String: Any] {
        ["id": id, "name": name, "avatar_url": NSNull()]
    }

    private static func convo(_ id: Int, _ subject: String, _ who: (Int, String), _ last: String, _ h: Double,
                              unread: Bool, ctx: String, count: Int) -> [String: Any] {
        var d: [String: Any] = [:]
        d["id"] = id; d["subject"] = subject
        d["workflow_state"] = unread ? "unread" : "read"
        d["last_message"] = last; d["last_message_at"] = at(h); d["last_authored_message_at"] = at(h - 1)
        d["message_count"] = count
        d["participants"] = [person(1, "You"), person(who.0, who.1)]
        d["context_name"] = ctx
        return d
    }

    private static func conversations(_ scope: String) -> [[String: Any]] {
        let writ = "WRIT 110 : Writing About Places"
        let geol = "GEOL 101 : Earth Systems"
        let data = "DATA 140 : Statistics in Practice"
        switch scope {
        case "sent":
            return [convo(80, "Question about Lab 8", (4, "Prof. Okafor"), "Is the plate boundary map due with the lab or separately?", -30, unread: false, ctx: geol, count: 1)]
        case "archived":
            return [convo(81, "Welcome to DATA 140", (3, "Dr. Fenn"), "Welcome! The syllabus and first problem set are posted.", -2200, unread: false, ctx: data, count: 1)]
        default:
            let all: [[String: Any]] = [
                convo(77, "Final project rubric", (2, "Prof. Alder"), "The rubric for the final portfolio is posted. Read the reflection section closely.", -3, unread: true, ctx: writ, count: 2),
                convo(78, "Lab group for week 15", (6, "Sam Ortiz"), "Want to pair up for the field lab? I can drive.", -26, unread: false, ctx: geol, count: 3),
                convo(79, "Problem Set 9 regrade", (3, "Dr. Fenn"), "I've updated your score on question 4.", -80, unread: false, ctx: data, count: 2),
            ]
            return scope == "unread" ? all.filter { ($0["workflow_state"] as? String) == "unread" } : all
        }
    }

    private static func message(_ id: Int, _ author: Int, _ h: Double, _ body: String, _ files: [[String: Any]]) -> [String: Any] {
        ["id": id, "author_id": author, "created_at": at(h), "body": body, "attachments": files]
    }

    private static func thread(_ id: Int) -> [String: Any]? {
        var pool: [[String: Any]] = conversations("inbox")
        pool += conversations("sent")
        pool += conversations("archived")
        guard let c = pool.first(where: { ($0["id"] as? Int) == id }) else { return nil }
        let parts = (c["participants"] as? [[String: Any]]) ?? []
        let other = (parts.last?["id"] as? Int) ?? 2
        let courseByCtx: [String: Int] = ["WRIT 110 : Writing About Places": 501, "DATA 140 : Statistics in Practice": 502, "GEOL 101 : Earth Systems": 503]
        let ctx = (c["context_name"] as? String) ?? ""
        var msgs: [[String: Any]] = []
        if id == 77 {
            let file: [String: Any] = ["id": 5, "display_name": "Portfolio rubric.pdf", "filename": "portfolio-rubric.pdf",
                                       "url": "https://canvas.example.edu/files/5/download", "size": 248_000]
            msgs.append(message(2, 1, -3, "Thanks, I'll read it tonight. Should the reflection cite the essays directly?", []))
            msgs.append(message(1, 2, -5, "Hello everyone,\n\nThe rubric for the final portfolio is posted under Week 15. Read the reflection section closely: it is worth a third of the grade.\n\nDetails: https://canvas.example.edu/courses/501/pages/final-portfolio", [file]))
        } else {
            msgs.append(message(2, 1, -2, "Sounds good, thank you.", []))
            msgs.append(message(1, other, -6, (c["last_message"] as? String) ?? "", []))
        }
        var d: [String: Any] = [:]
        d["id"] = id
        d["subject"] = c["subject"] ?? NSNull()
        d["workflow_state"] = c["workflow_state"] ?? NSNull()
        d["context_name"] = ctx
        d["context_code"] = courseByCtx[ctx].map { "course_\($0)" } ?? "user_1"
        d["participants"] = parts
        d["messages"] = msgs
        return d
    }

    private static func users(_ cid: Int, _ type: String) -> [[String: Any]] {
        let teacher: [Int: String] = [501: "Prof. Alder", 502: "Dr. Fenn", 503: "Prof. Okafor", 504: "Dr. Lund"]
        switch type {
        case "teacher": return [["id": 2 + (cid % 10), "name": teacher[cid] ?? "Prof. Alder", "role": "Teacher"]]
        case "ta": return cid == 502 ? [["id": 9, "name": "Jules Park", "role": "Ta"]] : []
        default:
            let names = ["Avery Chen", "Bea Morales", "Caleb Nwosu", "Dana Ito", "Eli Brooks", "Farah Haddad", "Gus Lindqvist", "Hana Sato", "Sam Ortiz"]
            return names.enumerated().map { i, n in ["id": 100 + i, "name": n, "role": "Student"] }
        }
    }

    private static func mail(_ m: String, _ p: [String], _ q: [String: String], _ body: Any?) -> (Int, Any)? {
        let b = body as? [String: Any] ?? [:]
        if p[1] == "inbox" {
            if p.count == 2, m == "GET" { return (200, conversations(q["scope"] ?? "inbox")) }
            if p.count == 3, p[2] == "upload", m == "POST" {
                nextUpload += 1
                return (200, ["id": nextUpload, "display_name": "Upload \(nextUpload - 7001).pdf", "size": 182_400, "content_type": "application/pdf"] as [String: Any])
            }
            if p.count == 3, p[2] == "compose", m == "POST" { return (200, [["id": 90, "subject": (b["subject"] as? String) ?? ""] as [String: Any]]) }
            if p.count == 3, p[2] == "generate-subject", m == "POST" { return (200, ["subject": "Question about the final portfolio"]) }
            if p.count >= 3, let id = Int(p[2]) {
                if p.count == 3, m == "GET" {
                    if let t = thread(id) { return (200, t) }
                    return (404, ["error": "Conversation not found"])
                }
                if p.count == 4, p[3] == "mark-read" { return (200, ["success": true]) }
                if p.count == 4, p[3] == "reply" { return (200, ["id": id, "message_count": 3] as [String: Any]) }
            }
            return nil
        }
        if p[1] == "drafts" {
            if p.count == 2, m == "GET" {
                return (200, drafts.sorted { (($0["updated_at"] as? String) ?? "") > (($1["updated_at"] as? String) ?? "") })
            }
            if p.count == 2, m == "POST" {
                let recips = b["recipients"] ?? [Any]()
                let json = (try? JSONSerialization.data(withJSONObject: recips)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                var d: [String: Any] = [:]
                d["context_code"] = b["context_code"] ?? ""
                d["recipients_json"] = json
                d["subject"] = b["subject"] ?? ""
                d["body"] = b["body"] ?? ""
                d["updated_at"] = at(0)
                if let id = b["id"] as? Int, let i = drafts.firstIndex(where: { ($0["id"] as? Int) == id }) {
                    d["id"] = id
                    drafts[i] = d
                    return (200, ["id": id])
                }
                nextDraft += 1
                d["id"] = nextDraft
                drafts.append(d)
                return (200, ["id": nextDraft])
            }
            if p.count == 3, m == "DELETE", let id = Int(p[2]) {
                drafts.removeAll { ($0["id"] as? Int) == id }
                return (200, ["success": true])
            }
            return nil
        }
        if p[1] == "courses" {
            if p.count == 2, m == "GET" {
                let list = courseList()
                return (200, ["courses": list, "by_term": [String: Any]()] as [String: Any])
            }
            guard p.count >= 3, let cid = Int(p[2]) else { return nil }
            if p.count == 3, m == "GET" {
                if let c = courseList().first(where: { ($0["id"] as? Int) == cid }) { return (200, c) }
                return (404, ["error": "Course not found"])
            }
            if p.count == 4, p[3] == "users", m == "GET" { return (200, users(cid, q["type"] ?? "")) }
            if p.count == 4, p[3] == "status", m == "POST" {
                let st = (b["status"] as? String) ?? ""
                guard ["active", "completed", "hidden"].contains(st) else {
                    return (400, ["error": "status must be \"active\", \"completed\" or \"hidden\""])
                }
                statuses[cid] = st
                return lifecycleReply(cid)
            }
            if p.count == 4, p[3] == "final-grade", m == "POST" {
                if let g = b["grade"] as? String, !g.isEmpty { finalLetters[cid] = g } else { finalLetters[cid] = nil }
                return lifecycleReply(cid)
            }
            if p.count == 5, p[3] == "grade-change", p[4] == "ack", m == "POST" {
                acked.insert(cid)
                return lifecycleReply(cid)
            }
        }
        return nil
    }

    private static func lifecycleReply(_ cid: Int) -> (Int, Any) {
        guard let c = courseList().first(where: { ($0["id"] as? Int) == cid }) else { return (404, ["error": "Course not found"]) }
        return (200, ["success": true, "course": c] as [String: Any])
    }

    private static func course(_ id: Int, _ name: String, _ code: String, _ status: String, _ term: String,
                               score: Double?, grade: String?, finalPct: Double? = nil, finalLetter: String? = nil,
                               service: Bool = false, changed: Bool = false) -> [String: Any] {
        let st = statuses[id] ?? status
        let done = st == "completed"
        let pct: Double? = done ? (finalPct ?? score) : nil
        let manual = finalLetters[id]
        let autoLetter: String? = done ? (finalLetter ?? grade ?? LFmt.letter(pct)) : nil
        var d: [String: Any] = [:]
        d["id"] = id; d["name"] = name; d["code"] = code; d["status"] = st
        d["term_name"] = term; d["color"] = NSNull(); d["workflow_state"] = "available"
        d["excluded"] = 0; d["is_service"] = service; d["looks_finished"] = false
        d["current_score"] = score.map { $0 as Any } ?? NSNull()
        d["current_grade"] = grade.map { $0 as Any } ?? NSNull()
        d["final_pct"] = pct.map { $0 as Any } ?? NSNull()
        d["final_letter"] = (manual ?? autoLetter).map { $0 as Any } ?? NSNull()
        d["final_letter_manual"] = manual != nil
        d["completed_at"] = done ? at(-2000) as Any : NSNull() as Any
        let showChange = changed && done && !acked.contains(id)
        d["grade_changed_at"] = showChange ? at(-60) as Any : NSNull() as Any
        d["grade_change_prev"] = showChange ? 89.5 as Any : NSNull() as Any
        d["teachers_json"] = "[]"
        return d
    }

    private static func courseList() -> [[String: Any]] {
        [
            course(501, "WRIT 110 : Writing About Places", "WRIT 110", "active", "Fall 2026", score: 93.4, grade: "A"),
            course(502, "DATA 140 : Statistics in Practice", "DATA 140", "active", "Fall 2026", score: 86.2, grade: "B"),
            course(503, "GEOL 101 : Earth Systems", "GEOL 101", "active", "Fall 2026", score: 78.9, grade: "C"),
            course(504, "MUS 120 : Listening to Film", "MUS 120", "active", "Fall 2026", score: nil, grade: nil),
            course(590, "Student Success Center", "SSC", "active", "Default Term", score: nil, grade: nil, service: true),
            course(480, "HIST 100 : Cities Through Time", "HIST 100", "completed", "Spring 2026", score: 91.0, grade: "A",
                   finalPct: 91.0, finalLetter: "A", changed: true),
            course(470, "ART 101 : Seeing and Drawing", "ART 101", "completed", "Fall 2025", score: 84.0, grade: "B",
                   finalPct: 84.0, finalLetter: "B"),
            course(460, "PE 105 : Yoga Basics", "PE 105", "hidden", "Fall 2025", score: nil, grade: nil),
        ]
    }

    // MARK: knowledge

    private static func kItem(_ id: Int, _ mid: Int, _ type: String, _ title: String, _ chars: Int) -> [String: Any] {
        ["id": id, "module_item_id": mid, "item_type": type, "item_title": title, "char_count": chars,
         "file_content_type": NSNull(), "file_name": NSNull(), "source_url": NSNull(), "last_fetched": at(-20)]
    }

    private static func kModule(_ id: Int, _ name: String, _ items: [[String: Any]]) -> [String: Any] {
        let total = items.reduce(0) { $0 + (($1["char_count"] as? Int) ?? 0) }
        return ["module_id": id, "module_name": name, "module_position": id, "total_chars": total, "items": items]
    }

    private static func textbooks(_ cid: Int) -> [[String: Any]] {
        guard cid == 501 else { return [] }
        let a: [String: Any] = ["title": "The Art of Noticing Places", "author": "R. Calder", "isbn": "9780000000011", "cover_url": NSNull()]
        let b: [String: Any] = ["title": "A Pocket Guide to MLA", "author": "J. Weller", "isbn": "9780000000028", "cover_url": NSNull()]
        return [a, b]
    }

    private static func know(_ m: String, _ p: [String], _ body: Any?) -> (Int, Any)? {
        guard p[1] == "knowledge" else { return nil }
        let names: [Int: String] = [501: "WRIT 110 : Writing About Places", 502: "DATA 140 : Statistics in Practice",
                                    503: "GEOL 101 : Earth Systems", 504: "MUS 120 : Listening to Film"]
        if p.count == 2, m == "GET" {
            let stats: [(Int, Int, Int)] = [(501, 14, 86_400), (502, 9, 41_250), (503, 6, 12_800), (504, 0, 0)]
            let rows: [[String: Any]] = stats.map { s in
                var d: [String: Any] = [:]
                d["course_id"] = s.0; d["course_name"] = names[s.0] ?? ""; d["course_color"] = NSNull()
                d["cached_items"] = s.1; d["total_chars"] = s.2
                d["last_fetched"] = s.1 > 0 ? at(-20) as Any : NSNull() as Any
                d["syllabus_parsed"] = s.0 == 501 || s.0 == 502
                d["textbooks"] = textbooks(s.0)
                return d
            }
            return (200, rows)
        }
        guard p.count >= 3, let cid = Int(p[2]) else { return nil }
        if p.count == 3, m == "GET" {
            var mods: [[String: Any]] = []
            var schedule: [String: Any] = [:]
            if cid == 501 {
                let w14: [[String: Any]] = [kItem(1, 2, "Page", "Reading: The Art of Noticing", 18_400),
                                            kItem(2, 4, "Assignment", "Essay 3: A Place You Know", 2_150),
                                            kItem(3, 5, "Discussion", "Peer Review: Essay 3", 1_320)]
                let w13: [[String: Any]] = [kItem(4, 7, "File", "MLA quick sheet", 6_900),
                                            kItem(5, 6, "ExternalUrl", "Library guide", 640)]
                mods = [kModule(1, "Week 14: Revising for Place", w14), kModule(2, "Week 13: Sources", w13)]
                let reading: [String: Any] = ["textbook": "The Art of Noticing Places", "chapters": "ch. 7", "pages": "pp. 112-140"]
                schedule["Week 13"] = ["A Pocket Guide to MLA, ch. 2-3"]
                schedule["Week 14"] = [reading]
            }
            let total = mods.reduce(0) { $0 + (($1["total_chars"] as? Int) ?? 0) }
            let count = mods.reduce(0) { $0 + (($1["items"] as? [Any])?.count ?? 0) }
            var syl: [String: Any] = [:]
            syl["parsed"] = cid == 501 || cid == 502
            syl["textbooks"] = textbooks(cid)
            syl["reading_schedule"] = schedule
            syl["last_parsed"] = cid == 501 ? at(-100) as Any : NSNull() as Any
            let head: [String: Any] = ["id": cid, "name": names[cid] ?? "Course", "color": NSNull()]
            return (200, ["course": head, "modules": mods, "total_items": count, "total_chars": total, "syllabus": syl] as [String: Any])
        }
        if p.count == 3, m == "DELETE" { return (200, ["ok": true]) }
        if p.count == 4, p[3] == "refresh", m == "POST" { return (200, ["ok": true, "message": "Refresh started in background"] as [String: Any]) }
        if p.count == 5, p[3] == "item", m == "GET" {
            let text = "Noticing a place means slowing down. Before you write, spend ten minutes in the place and list what you hear, smell and feel, not only what you see.\n\nThen ask what has changed: who used this place ten years ago, and who uses it now?"
            return (200, ["id": 1, "course_id": cid, "module_item_id": Int(p[4]) ?? 0, "item_type": "Page",
                          "item_title": "Reading: The Art of Noticing", "extracted_text": text, "char_count": text.count] as [String: Any])
        }
        if p.count == 5, p[3] == "syllabus", p[4] == "parse", m == "POST" {
            return (200, ["textbooks": textbooks(cid), "reading_schedule": [String: Any]()] as [String: Any])
        }
        if p.count == 5, p[3] == "syllabus", p[4] == "text" {
            if m == "GET" { return (200, ["raw_text": cid == 501 ? "WRIT 110 syllabus\n\nEssays 60%, participation 40%. Late work loses 10% per day." : ""]) }
            if m == "PUT" { return (500, Data()) }       // the live server's PUT is broken (HTML 500); mirror it
        }
        return nil
    }

    // MARK: settings

    private static func seedNotif() -> [String: Any] {
        ["due_24h": true, "due_6h": true, "due_1h": false, "new_grades": true, "new_announcements": true,
         "new_messages": true, "quiet_start": "22:00", "quiet_end": "07:00"]
    }

    private static func settings(_ m: String, _ p: [String], _ q: [String: String], _ body: Any?) -> (Int, Any)? {
        let b = body as? [String: Any] ?? [:]
        let key = p[1...].joined(separator: "/")
        switch (m, key) {
        case ("GET", "config"):
            return (200, ["canvas_url": "https://canvas.example.edu", "has_token": true, "setup_complete": true,
                          "api_key": "d3m0a1b2c3d4e5f60718293a4b5c6d7e8f9012345678abcd"] as [String: Any])
        case ("GET", "status"):
            let sync: [String: Any] = ["status": "idle", "step": "Complete", "percent": 100]
            let last: [String: Any] = ["id": 1, "started_at": at(-0.05), "completed_at": at(-0.04), "status": "completed", "items_synced": 124]
            return (200, ["setup_complete": true, "has_token": true, "course_count": 8, "db_size_bytes": 8_650_000,
                          "sync_status": sync, "last_sync": last] as [String: Any])
        case ("POST", "setup/test-token"):
            let t = (b["token"] as? String) ?? ""
            if t.count < 8 { return (400, ["error": "Invalid access token"]) }
            return (200, ["success": true, "profile": ["name": "Sam Rivera", "login_id": "srivera", "primary_email": "student@example.edu"] as [String: Any]] as [String: Any])
        case ("POST", "setup/save-token"):
            return (200, ["success": true, "api_key": "d3m0a1b2c3d4e5f60718293a4b5c6d7e8f9012345678abcd"] as [String: Any])
        case ("GET", "notifications/settings"):
            return (200, notif)
        case ("POST", "notifications/settings"):
            notif = b
            return (200, ["ok": true])
        case ("GET", "notifications/devices"):
            let all: [[String: Any]] = [
                ["id": 1, "name": "iPhone (Safari)", "endpoint_hint": "a1b2c3d4e5f6", "created_at": at(-900), "user_agent": "Mozilla/5.0 (iPhone)"],
                ["id": 2, "name": "Windows (Firefox)", "endpoint_hint": "0f9e8d7c6b5a", "created_at": at(-2400), "user_agent": "Mozilla/5.0 (Windows)"],
            ]
            return (200, all.filter { !devicesGone.contains(($0["id"] as? Int) ?? 0) })
        case ("POST", "notifications/test"):
            let n = 2 - devicesGone.count
            if n <= 0 { return (400, ["error": "No subscriptions"]) }
            return (200, ["ok": true, "sent": n, "total": n] as [String: Any])
        case ("GET", "auto-complete/courses"):
            return (200, ["course_ids": autoIds])
        case ("POST", "auto-complete/courses"):
            autoIds = (b["course_ids"] as? [Int]) ?? []
            return (200, ["ok": true])
        case ("GET", "sapling/status"):
            let k1: [String: Any] = ["key": "sk_demo00001...", "status": "active", "days_left": 9, "expires": "2026-12-19T10:00:00", "created": "2026-12-05T10:00:00"]
            let k2: [String: Any] = ["key": "sk_demo00002...", "status": "active", "days_left": 12, "expires": "2026-12-22T10:00:00", "created": "2026-12-08T10:00:00"]
            let k3: [String: Any] = ["key": "sk_demo00000...", "status": "expired", "days_left": NSNull(), "expires": "2026-11-30T10:00:00", "created": "2026-11-16T10:00:00"]
            return (200, ["active": 2, "config_keys": 2, "used_emails": 3, "next_expiry": "2026-12-19T10:00:00",
                          "pipeline_running": false, "keys": [k1, k2, k3]] as [String: Any])
        case ("GET", "sapling/logs"):
            let rows: [[String: Any]] = [
                ["ts": "2026-12-08T12:00:02Z", "type": "pipeline", "msg": "Pipeline started"],
                ["ts": "2026-12-08T12:01:40Z", "type": "verify", "msg": "Waiting for 1 verification email(s)"],
                ["ts": "2026-12-08T12:03:05Z", "type": "pipeline", "msg": "Pipeline complete: 1 new keys, 2 total"],
                ["ts": "2026-12-10T12:00:01Z", "type": "pipeline", "msg": "Pipeline started"],
                ["ts": "2026-12-10T12:00:01Z", "type": "skip", "msg": "All keys still active"],
            ]
            return (200, rows)
        case ("POST", "sapling/run"):
            return (200, ["status": "skipped", "reason": "All keys still active"])
        case ("POST", "sapling/test"):
            let r1: [String: Any] = ["key": "sk_demo00001...", "type": "config", "working": true, "status_code": 200]
            let r2: [String: Any] = ["key": "sk_demo00002...", "type": "config", "working": true, "status_code": 200]
            return (200, ["keys": [r1, r2], "working": 2, "total": 2] as [String: Any])
        default:
            break
        }
        if m == "DELETE", p.count == 4, p[1] == "notifications", p[2] == "devices", let id = Int(p[3]) {
            devicesGone.insert(id)
            return (200, ["ok": true])
        }
        return nil
    }
}
