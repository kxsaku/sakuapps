import SwiftUI
import UIKit

// MARK: - Thread

struct TextsThreadView: View {
    @ObservedObject var store: TextsStore
    let threadID: String
    @State private var compose = ""
    @State private var blocked: [String]?
    @State private var warn: TextsWarn?
    @State private var showMode = false
    @State private var editing: TextsDraft?
    @State private var viewing: TextsMedia?
    @State private var demoDone = false
    @FocusState private var composeFocused: Bool
    @Environment(\.appAccent) private var accent
    @Environment(\.scenePhase) private var phase

    private var detail: TextsThreadDetail? { store.details[threadID] }
    private var thread: TextsThread? { store.thread(threadID) }
    private var name: String { thread?.title ?? "Conversation" }
    private var drafts: [TextsDraft] { store.pendingDrafts(in: threadID) }
    /// Pending drafts are shown as cards (the drafts list is their source of truth), not as bubbles.
    private var rows: [TextsMessage]? {
        guard let all = store.messages[threadID] else { return nil }
        return store.drafts == nil ? all : all.filter { $0.status != "draft" }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s) {
                    controls
                    history
                    ForEach(drafts) { d in
                        TextsDraftCard(store: store, draft: d, edit: { editing = d })
                            .padding(.top, Space.s)
                            .id("draft.\(d.id)")
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .animation(Motion.standard, value: drafts)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .refreshable { await store.loadThread(threadID) }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .onChange(of: store.messages[threadID]?.last?.id) { _, _ in
                withAnimation(Motion.standard) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: drafts.count) { _, _ in
                withAnimation(Motion.standard) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { titleView }
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
        .task { await store.loadThread(threadID) }
        // New texts while the conversation is open: a quiet reload every 20 s (only while on screen and active).
        .task(id: phase == .active) {
            guard phase == .active, !Demo.isOn else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { break }
                await store.loadThread(threadID)
            }
        }
        .modifier(TextsThreadSheets(store: store, threadID: threadID, current: thread?.autonomy ?? "draft",
                                    showMode: $showMode, editing: $editing, warn: $warn, viewing: $viewing,
                                    resend: resend))
        .onChange(of: store.drafts) { _, _ in demoSetup() }
        .onAppear(perform: demoSetup)
    }

    // MARK: header

    private var titleView: some View {
        VStack(spacing: 1) {
            Text(verbatim: name).font(Type_.headline).foregroundStyle(Palette.text).lineLimit(1)
            if let t = thread {
                Text(verbatim: [t.e164Masked == name ? "" : t.e164Masked, TextsWords.channel(t.channel)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var menu: some View {
        Menu {
            Button { showMode = true } label: { Label("Mode: \(TextsWords.mode(thread?.autonomy ?? "draft"))", systemImage: "slider.horizontal.3") }
            if thread?.paused == true {
                Button { Task { await store.resume(thread: threadID) } } label: { Label("Resume this thread", systemImage: "faceid") }
            } else {
                Button { Task { await store.pause(thread: threadID) } } label: { Label("Pause this thread", systemImage: "pause.circle") }
            }
            if let c = detail?.contact, !c.approved {
                Button { Task { await store.approveContact(c, thread: threadID) } } label: { Label("Approve texting this number", systemImage: "faceid") }
            }
            Button { Task { await store.loadThread(threadID) } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text2)
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("Thread options")
    }

    /// Mode and pause up top, then whatever needs you: paused / took over / new number / the task brief.
    @ViewBuilder private var controls: some View {
        if let t = thread {
            HStack(spacing: Space.s) {
                Button { showMode = true } label: {
                    HStack(spacing: 6) {
                        Text("Mode").font(Type_.callout).foregroundStyle(Palette.text3)
                        Text(TextsWords.mode(t.autonomy)).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(accent)
                    }
                    .padding(.horizontal, Space.m).frame(height: 36)
                    .background(Palette.surface2, in: Capsule())
                    .overlay(Capsule().strokeBorder(accent.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(PressScale(amount: 0.97))
                .accessibilityLabel("Mode, \(TextsWords.mode(t.autonomy)). Change with Face ID.")
                Spacer(minLength: 0)
                pauseButton(t)
            }
            .padding(.bottom, Space.xs)

            if store.status?.paused == true {
                Banner(tone: .warn, text: "All autonomous texting is paused. You can still send by hand.")
            }
            if t.takeover {
                Banner(tone: .info, text: "You took over this thread: a text went out that the assistant didn't send. It stays paused until you resume it.")
            }
            if t.paused, !t.takeover {
                Banner(tone: .warn, text: "This thread is paused. Texts still arrive; the assistant sends nothing here.")
            }
            if let c = detail?.contact, !c.approved {
                Banner(tone: .warn, text: "New number. Approve texting it before anything can be sent.") {
                    Button { Task { await store.approveContact(c, thread: threadID) } } label: {
                        TextsBusyLabel(title: "Approve", symbol: "faceid", busy: store.isBusy("contact.\(c.id)"), tint: Palette.text)
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(store.isBusy("contact.\(c.id)"))
                }
            }
            if t.channel == "twilio", store.status?.campaignApproved == false {
                Banner(tone: .info, text: "Twilio texts are held until the business number's carrier registration is approved.")
            }
            if let task = detail?.task, task.isLive {
                TextsTaskCard(store: store, task: task)
                    .padding(.vertical, Space.xs)
            }
        }
        if let e = store.threadErrors[threadID] {
            Banner(tone: .bad, text: e) {
                Button("Retry") { Task { await store.loadThread(threadID) } }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
    }

    private func pauseButton(_ t: TextsThread) -> some View {
        let busy = store.isBusy("pause.\(threadID)")
        return Button {
            Task { if t.paused { await store.resume(thread: threadID) } else { await store.pause(thread: threadID) } }
        } label: {
            ZStack {
                HStack(spacing: 6) {
                    Image(systemName: t.paused ? "faceid" : "pause.fill").font(.system(size: 12, weight: .bold))
                    Text(t.paused ? "Resume" : "Pause").font(Type_.callout.weight(.semibold))
                }
                .opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(Palette.text) }
            }
            .foregroundStyle(t.paused ? Palette.text : Palette.warn)
            .padding(.horizontal, Space.m).frame(height: 36)
            .background(t.paused ? Palette.surface3 : Palette.warn.opacity(0.14), in: Capsule())
        }
        .buttonStyle(PressScale(amount: 0.97))
        .disabled(busy)
        .accessibilityLabel(t.paused ? "Resume this thread, needs Face ID" : "Pause this thread")
    }

    // MARK: messages

    @ViewBuilder private var history: some View {
        if let rows {
            if !store.historyDone.contains(threadID), !rows.isEmpty {
                Button { Task { await store.loadOlder(threadID) } } label: {
                    ZStack {
                        Text("Earlier texts").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text2)
                            .opacity(store.isBusy("older.\(threadID)") ? 0 : 1)
                        if store.isBusy("older.\(threadID)") { ProgressView().tint(Palette.text3) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.plain)
            }
            if rows.isEmpty, drafts.isEmpty {
                Text("No texts yet.").font(Type_.callout).foregroundStyle(Palette.text3)
                    .frame(maxWidth: .infinity).padding(.vertical, Space.xxl)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, m in
                if let day = dayLabel(i, rows) {
                    Text(day).font(Type_.label).foregroundStyle(Palette.text3)
                        .frame(maxWidth: .infinity).padding(.top, Space.l).padding(.bottom, Space.xs)
                }
                TextsBubble(message: m, viewMedia: { viewing = $0 })
                    .id(m.id)
            }
        } else if store.threadErrors[threadID] == nil {
            VStack(spacing: Space.s) {
                ForEach(0..<4, id: \.self) { i in
                    HStack {
                        if i % 2 == 1 { Spacer(minLength: 60) }
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.surface1)
                            .frame(height: i % 2 == 1 ? 52 : 70)
                        if i % 2 == 0 { Spacer(minLength: 60) }
                    }
                }
            }
            .padding(.top, Space.l)
        }
    }

    private func dayLabel(_ i: Int, _ rows: [TextsMessage]) -> String? {
        guard let d = rows[i].createdAt else { return nil }
        if i > 0, let p = rows[i - 1].createdAt, Calendar.current.isDate(p, inSameDayAs: d) { return nil }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"
        return f.string(from: d)
    }

    // MARK: composer

    private var trimmed: String { compose.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var sending: Bool { store.isBusy("send.\(threadID)") }

    private var composer: some View {
        VStack(spacing: 0) {
            Divider().overlay(Palette.line)
            if let blocked {
                HStack(alignment: .top, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Not sent").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                        ForEach(Array(blocked.enumerated()), id: \.offset) { _, r in
                            Text(verbatim: r).font(Type_.caption).foregroundStyle(Palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { withAnimation(Motion.standard) { self.blocked = nil } } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.text3)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, Space.l).padding(.top, Space.s)
                .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: Space.s) {
                TextField("", text: $compose, prompt: Text("Text as you").foregroundColor(Palette.text3), axis: .vertical)
                    .lineLimit(1...6)
                    .font(Type_.body).foregroundStyle(Palette.text)
                    .focused($composeFocused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button(action: sendTapped) {
                    Group {
                        if sending { ProgressView().tint(Palette.bg) }
                        else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)) }
                    }
                    .foregroundStyle(Palette.bg)
                    .frame(width: 40, height: 40)
                    .background(!trimmed.isEmpty || sending ? accent : Palette.surface3, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(trimmed.isEmpty || sending)
                .accessibilityLabel("Send with Face ID")
            }
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        }
        .background(Palette.surface1)
        .animation(Motion.standard, value: blocked)
    }

    private func sendTapped() {
        let body = trimmed
        guard !body.isEmpty else { return }
        Task {
            guard let r = await store.send(thread: threadID, body: body) else { return }
            handle(r, body: body)
        }
    }

    /// WARN after "Send anyway": sent with override_warnings.
    private func resend(_ body: String) async {
        guard let r = await store.send(thread: threadID, body: body, override: true) else { return }
        // A second WARN after an override would be a server bug: show it as not sent rather than loop.
        if r.outcome == "WARN" {
            blocked = r.warnings.isEmpty ? ["The server still wants a confirm."] : r.warnings.map(TextsWords.reason)
            return
        }
        handle(r, body: body)
    }

    private func handle(_ r: TextsSendReply, body: String) {
        switch r.outcome {
        case "WARN":
            warn = TextsWarn(body: body, warnings: r.warnings)
        case "BLOCK":
            blocked = r.warnings.isEmpty ? [r.detail ?? "The guard blocked it."] : r.warnings.map(TextsWords.reason)
        default:
            compose = ""
            blocked = nil
        }
    }

    private func demoSetup() {
        guard Demo.isOn, !demoDone, let s = Demo.screen else { return }
        switch s {
        case "texts.warn":
            demoDone = true
            compose = TextsDemo.warnText
            warn = TextsWarn(body: TextsDemo.warnText, warnings: ["warn_quiet_hours"])
        case "texts.mode":
            demoDone = true
            showMode = true
        case "texts.blocked":
            demoDone = true
            compose = TextsDemo.blockedText
            blocked = [TextsWords.reason("asks_secret")]
        case "texts.edit":
            guard let d = drafts.first else { return }
            demoDone = true
            editing = d
        default:
            demoDone = true
        }
    }
}

/// The thread's sheets in one place (many modifiers on one body slow the type checker down).
private struct TextsThreadSheets: ViewModifier {
    @ObservedObject var store: TextsStore
    let threadID: String
    let current: String
    @Binding var showMode: Bool
    @Binding var editing: TextsDraft?
    @Binding var warn: TextsWarn?
    @Binding var viewing: TextsMedia?
    let resend: (String) async -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showMode) { TextsModeSheet(store: store, threadID: threadID, current: current) }
            .sheet(item: $editing) { d in TextsEditDraftSheet(store: store, draft: d) }
            .sheet(item: $warn) { w in TextsWarnSheet(warn: w) { await resend(w.body) } }
            .sheet(item: $viewing) { m in TextsMediaSheet(store: store, media: m) }
    }
}

// MARK: - Bubble

struct TextsBubble: View {
    let message: TextsMessage
    let viewMedia: (TextsMedia) -> Void
    @Environment(\.appAccent) private var accent

    private var out: Bool { message.outbound }
    private var problem: Bool { message.status == "failed" || message.status == "blocked" }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if out { Spacer(minLength: 56) }
            VStack(alignment: out ? .trailing : .leading, spacing: 4) {
                if !message.body.isEmpty {
                    // Untrusted text: verbatim, no links, no Markdown, no data detectors.
                    Text(verbatim: message.body)
                        .font(Type_.body)
                        .foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .background(fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            if problem {
                                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.bad.opacity(0.55), lineWidth: 1)
                            }
                        }
                }
                ForEach(message.media, id: \.self) { m in
                    if m.url.isEmpty {
                        // The server keeps the file but serves no link to the phone: say so, no dead button.
                        mediaLabel(m, note: "not shown on the phone")
                    } else {
                        Button { viewMedia(m) } label: { mediaLabel(m, note: nil) }
                            .buttonStyle(PressScale(amount: 0.97))
                    }
                }
                meta
                if message.callerIDUnverified {
                    // Voicemail transcripts: the number comes from the phone network and can be spoofed.
                    Label("Caller ID unverified", systemImage: "recordingtape")
                        .font(Type_.caption).foregroundStyle(Palette.warn)
                        .padding(.horizontal, 4)
                        .accessibilityLabel("Voicemail. Caller ID unverified.")
                }
                if !message.guardReasons.isEmpty {
                    TextsReasons(codes: message.guardReasons, tone: problem ? .bad : .warn)
                        .frame(maxWidth: 280, alignment: out ? .trailing : .leading)
                }
            }
            if !out { Spacer(minLength: 56) }
        }
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
    }

    private var fill: Color { out ? accent.opacity(0.20) : Palette.surface2 }

    private func mediaLabel(_ m: TextsMedia, note: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: m.isImage ? "photo" : "paperclip").font(.system(size: 13, weight: .semibold))
            Text(m.isImage ? "Photo" : "Attachment").font(Type_.callout.weight(.medium))
            if let note { Text(note).font(Type_.caption).foregroundStyle(Palette.text3) }
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, Space.m).frame(height: 36)
        .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var meta: some View {
        let time = message.createdAt.map(TextsFormat.time) ?? ""
        var line = Text("")
        if out {
            let who = TextsWords.origin(message.origin)
            let status = TextsWords.status(message.status)
            let tone = TextsWords.statusTone(message.status)
            if let who { line = line + Text(who + " · ").foregroundColor(Palette.text3) }
            if !status.isEmpty {
                line = line + Text(status).foregroundColor(tone == .neutral ? Palette.text2 : tone.color)
                if !time.isEmpty { line = line + Text(" · ").foregroundColor(Palette.text3) }
            }
            line = line + Text(time).foregroundColor(Palette.text3)
        } else {
            line = Text(time).foregroundColor(Palette.text3)
        }
        return line.font(Type_.caption.monospacedDigit()).padding(.horizontal, 4)
    }
}

// MARK: - New thread

struct TextsNewThreadSheet: View {
    @ObservedObject var store: TextsStore
    let opened: (String) -> Void
    @State private var number = ""
    @State private var name = ""
    @State private var channel = "twilio"
    @State private var message = ""
    @State private var blocked: [String]?
    @State private var warn: TextsWarn?
    @State private var warnThread: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    private var e164: String? { TextsFormat.e164(number) }
    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var busy: Bool { store.isBusy("new") || store.isBusy(warnThread.map { "send.\($0)" } ?? "-") }
    private var ready: Bool { e164 != nil && !trimmed.isEmpty && !busy }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    field("Number") {
                        TextField("", text: $number, prompt: Text("Phone number").foregroundColor(Palette.text3))
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .font(.system(size: 20, weight: .medium).monospacedDigit())
                            .foregroundStyle(Palette.text)
                            .modifier(TextsFieldBox())
                        Text(verbatim: numberHint).font(Type_.caption)
                            .foregroundStyle(number.isEmpty || e164 != nil ? Palette.text3 : Palette.warn)
                    }
                    field("Name (optional)") {
                        TextField("", text: $name, prompt: Text("Contact name").foregroundColor(Palette.text3))
                            .textContentType(.name)
                            .font(Type_.body).foregroundStyle(Palette.text)
                            .modifier(TextsFieldBox())
                    }
                    field("Send from") {
                        HStack(spacing: Space.s) {
                            channelOption("twilio", "Twilio", "Business number")
                            channelOption("mac", "Mac", "Personal number")
                        }
                        if channel == "twilio", store.status?.campaignApproved == false {
                            Banner(tone: .info, text: "The business number's carrier registration isn't approved yet, so a Twilio text won't go out.")
                        }
                    }
                    field("First text") {
                        TextEditor(text: $message)
                            .font(Type_.body).foregroundStyle(Palette.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 120)
                            .padding(Space.s)
                            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    }
                    Text("A new number needs Face ID. The text is sent as you; the guard still checks it (opt-outs, quiet hours).")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let blocked {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Not sent").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                            ForEach(Array(blocked.enumerated()), id: \.offset) { _, r in
                                Text(verbatim: r).font(Type_.caption).foregroundStyle(Palette.text2)
                            }
                        }
                    }
                    Button(action: send) {
                        TextsBusyLabel(title: "Send with Face ID", symbol: "faceid", busy: busy)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!ready)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.bg)
            .navigationTitle("New text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .interactiveDismissDisabled(busy)
        .sheet(item: $warn) { w in TextsWarnSheet(warn: w) { await resend(w.body) } }
        .onAppear {
            if Demo.isOn { number = "(555) 555-0187"; name = "Rowan Mills"; message = "Hi Rowan, this is Alex. Your new laptop is ready to pick up." }
        }
    }

    private var numberHint: String {
        if number.isEmpty { return "10 digits for a US number, or + and the country code." }
        if let e = e164 { return "Sends to \(e)" }
        return "That doesn't look like a full phone number."
    }

    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            content()
        }
    }

    private func channelOption(_ value: String, _ title: String, _ detail: String) -> some View {
        let on = channel == value
        return Button { withAnimation(Motion.quick) { channel = value } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text(detail).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? accent.opacity(0.14) : Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(on ? accent : Palette.line, lineWidth: 1))
        }
        .buttonStyle(PressScale(amount: 0.98))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func send() {
        guard let e = e164 else { return }
        let body = trimmed
        let nm = name.trimmingCharacters(in: .whitespaces)
        blocked = nil
        Task {
            guard let r = await store.newThread(e164: e, name: nm.isEmpty ? nil : nm, channel: channel, body: body) else { return }
            switch r.outcome {
            case "WARN":
                warnThread = r.threadID
                warn = TextsWarn(body: body, warnings: r.warnings)
            case "BLOCK":
                blocked = r.warnings.isEmpty ? [r.detail ?? "The guard blocked it."] : r.warnings.map(TextsWords.reason)
                if r.threadID != nil { await store.refresh(loud: false) }
            default:
                finish(r.threadID)
            }
        }
    }

    /// After "Send anyway". When the server already made the thread, the override goes to that thread's /send
    /// (resending /threads/new could make a second thread); otherwise /threads/new again with override_warnings.
    private func resend(_ body: String) async {
        let reply: TextsSendReply?
        if let t = warnThread {
            reply = await store.send(thread: t, body: body, override: true)
        } else {
            guard let e = e164 else { return }
            let nm = name.trimmingCharacters(in: .whitespaces)
            reply = await store.newThread(e164: e, name: nm.isEmpty ? nil : nm, channel: channel, body: body, override: true)
        }
        guard let r = reply else { return }
        if r.outcome == "BLOCK" || r.outcome == "WARN" {
            blocked = r.warnings.isEmpty ? [r.detail ?? "Not sent."] : r.warnings.map(TextsWords.reason)
            return
        }
        finish(r.threadID ?? warnThread)
    }

    private func finish(_ threadID: String?) {
        dismiss()
        if let threadID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { opened(threadID) }
        }
    }
}

private struct TextsFieldBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Space.l)
            .frame(minHeight: 50)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}
