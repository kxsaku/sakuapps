import SwiftUI
import UIKit

// SakuTexts building blocks. Colour jobs: accent (orchid) = "you can act here / selected" and your own outgoing
// bubbles; ok / warn / bad / info only for message and system state. Client text is always Text(verbatim:).

// MARK: - Small pieces

/// A label/value pair in a brief (task card, draft facts). Values are digits and dates, never interpreted text.
struct TextsFact: View {
    let label: String
    let value: String
    var tone: Tone = .neutral

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(label).font(Type_.callout).foregroundStyle(Palette.text3)
                .frame(width: 104, alignment: .leading)
            Text(verbatim: value).font(Type_.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(tone == .neutral ? Palette.text : tone.color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// One health line in the status header: a dot and a word.
struct TextsHealthItem: View {
    let label: String
    let state: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(Type_.micro).tracking(0.6).foregroundStyle(Palette.text3)
            HStack(spacing: 6) {
                let tone = TextsWords.healthTone(state)
                if tone == .neutral {
                    Circle().strokeBorder(Palette.text3, lineWidth: 1.5).frame(width: 8, height: 8)
                } else {
                    Circle().fill(tone.color).frame(width: 8, height: 8)
                }
                Text(TextsWords.health(state)).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The reasons a draft waits for you, or why the guard stopped a text: plain sentences.
struct TextsReasons: View {
    let codes: [String]
    var tone: Tone = .warn

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(codes.enumerated()), id: \.offset) { _, code in
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Circle().fill(tone.color).frame(width: 5, height: 5).offset(y: -2)
                    Text(verbatim: TextsWords.reason(code)).font(Type_.caption).foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A button label that turns into a spinner while its action runs (same size, nothing shifts).
struct TextsBusyLabel: View {
    let title: String
    var symbol: String? = nil
    let busy: Bool
    var tint: Color = Palette.bg

    var body: some View {
        ZStack {
            Group {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
            .opacity(busy ? 0 : 1)
            if busy { ProgressView().tint(tint) }
        }
    }
}

// MARK: - Draft card

/// A pending draft: what Claude wants to send and why it waits for you. Approve (Face ID), Edit and approve, Reject.
struct TextsDraftCard: View {
    @ObservedObject var store: TextsStore
    let draft: TextsDraft
    /// Drafts inbox: show whose thread it is, with a way into it.
    var open: (() -> Void)? = nil
    let edit: () -> Void
    @State private var confirmReject = false
    @State private var warn: TextsWarn?
    @Environment(\.appAccent) private var accent

    private var busy: Bool { store.isBusy("draft.\(draft.id)") }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            header
            Text(verbatim: draft.body)
                .font(Type_.body).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.m)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            if !draft.prices.isEmpty || !draft.slots.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(draft.prices.enumerated()), id: \.offset) { _, p in
                        TextsFact(label: "Price", value: TextsFormat.price(p))
                    }
                    ForEach(Array(draft.slots.enumerated()), id: \.offset) { _, s in
                        TextsFact(label: "Time", value: TextsFormat.slot(s))
                    }
                }
            }
            if !draft.reasons.isEmpty { TextsReasons(codes: draft.reasons) }
            if draft.needsFaceID {
                Label("Face ID only. Notifications don't offer a one-tap send for this one.", systemImage: "lock")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(accent.opacity(0.35), lineWidth: 1))
        .sheet(item: $warn) { w in TextsWarnSheet(warn: w) { _ = await store.approve(draft, override: true) } }
        .confirmationDialog("Reject this draft?", isPresented: $confirmReject, titleVisibility: .visible) {
            Button("Reject", role: .destructive) { Task { await store.reject(draft) } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Nothing is sent. Claude doesn't retry it.")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text("DRAFT").font(Type_.micro).tracking(0.8).foregroundStyle(accent)
            if let open {
                Button(action: open) {
                    HStack(spacing: 3) {
                        Text(verbatim: draft.title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open the conversation with \(draft.title)")
            }
            Spacer(minLength: Space.s)
            if let left = TextsFormat.until(draft.expiresAt) {
                Text(left == "expired" ? "Expired" : "Expires \(left)")
                    .font(Type_.caption.monospacedDigit())
                    .foregroundStyle(left == "expired" ? Palette.bad : Palette.text3)
            }
        }
    }

    private var approveTitle: String {
        switch (!draft.prices.isEmpty, !draft.slots.isEmpty) {
        case (true, true): return "Approve price and time"
        case (true, false): return "Approve price and send"
        case (false, true): return "Approve time and send"
        default: return "Approve and send"
        }
    }

    private var buttons: some View {
        VStack(spacing: Space.s) {
            Button {
                Task {
                    if let r = await store.approve(draft), r.outcome == "WARN" {
                        warn = TextsWarn(body: draft.body, warnings: r.warnings)
                    }
                }
            } label: {
                TextsBusyLabel(title: approveTitle, symbol: "faceid", busy: busy)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy)
            HStack(spacing: Space.s) {
                Button(action: edit) { Text("Edit") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
                Button { confirmReject = true } label: { Text("Reject") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
            }
        }
    }
}

// MARK: - Task card

/// A delegated task's brief, repeated back with every price as digits. Confirm (Face ID) starts it; Stop always works.
struct TextsTaskCard: View {
    @ObservedObject var store: TextsStore
    let task: TextsTask
    var open: (() -> Void)? = nil
    @State private var confirmStop = false
    @Environment(\.appAccent) private var accent

    private var busy: Bool { store.isBusy("task.\(task.id)") }
    private var citedLabel: String {
        guard let ch = task.issuerChannel else { return "Your words" }
        return "Your words, from " + TextsWords.issuer(ch)
    }
    private var who: String? { task.name ?? task.threadID.flatMap { store.thread($0)?.title } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("TASK").font(Type_.micro).tracking(0.8).foregroundStyle(accent)
                if let who {
                    if let open {
                        Button(action: open) {
                            HStack(spacing: 3) {
                                Text(verbatim: who).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(verbatim: who).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    }
                }
                Spacer(minLength: Space.s)
                Pill(text: TextsWords.taskStatus(task.status), tone: task.needsConfirm ? .warn : (task.status == "active" ? .info : .neutral))
            }
            if !task.goal.isEmpty {
                Text(verbatim: task.goal).font(Type_.body).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                if let s = task.service { TextsFact(label: "Service", value: s) }
                TextsFact(label: "Start price", value: task.startPrice.map(TextsFormat.money) ?? "None set")
                TextsFact(label: "Lowest price", value: task.floorPrice.map(TextsFormat.money) ?? "None set")
                if let n = task.maxConcessions { TextsFact(label: "Price steps", value: "At most \(n)") }
                if let d = task.deadline { TextsFact(label: "Deadline", value: TextsFormat.long(d)) }
            }
            if let s = task.startPrice, let f = task.floorPrice, f > s {
                Banner(tone: .warn, text: "The lowest price is above the start price. Check the brief before confirming.")
            }
            if let cited = task.citedText {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: citedLabel)
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    Text(verbatim: cited).font(Type_.callout).italic().foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if task.isLive { buttons }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
            .strokeBorder(task.needsConfirm ? Palette.warn.opacity(0.45) : Palette.line, lineWidth: 1))
        .confirmationDialog("Stop this task?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop task", role: .destructive) { Task { await store.stop(task) } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Claude stops working on it. The thread goes back to drafts for you.")
        }
    }

    private var buttons: some View {
        VStack(spacing: Space.s) {
            if task.needsConfirm {
                Button { Task { await store.confirm(task) } } label: {
                    TextsBusyLabel(title: "Confirm and start", symbol: "faceid", busy: busy)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
            }
            Button { confirmStop = true } label: { Text(task.needsConfirm ? "Don't start" : "Stop task") }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(busy)
        }
    }
}

// MARK: - Warn sheet

/// The guard's warnings for a text you wrote (quiet hours, near-duplicate...). Send anyway needs Face ID again.
struct TextsWarn: Identifiable {
    let id = UUID()
    let body: String
    let warnings: [String]
}

struct TextsWarnSheet: View {
    let warn: TextsWarn
    let send: () async -> Void
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("Check before sending").font(Type_.title).foregroundStyle(Palette.text)
                    TextsReasons(codes: warn.warnings.isEmpty ? ["unknown_warning"] : warn.warnings)
                    Text(verbatim: warn.body).font(Type_.body).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.m)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    Button {
                        busy = true
                        Task {
                            await send()
                            busy = false
                            dismiss()
                        }
                    } label: {
                        TextsBusyLabel(title: "Send anyway", symbol: "faceid", busy: busy)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    Button("Keep editing") { dismiss() }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(busy)
                }
                .padding(Space.xl)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .interactiveDismissDisabled(busy)
    }
}

// MARK: - Edit draft sheet

struct TextsEditDraftSheet: View {
    @ObservedObject var store: TextsStore
    let draft: TextsDraft
    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(store: TextsStore, draft: TextsDraft) {
        self.store = store
        self.draft = draft
        _text = State(initialValue: draft.body)
    }

    @State private var warn: TextsWarn?
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var busy: Bool { store.isBusy("draft.\(draft.id)") }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(verbatim: "To \(draft.title)").font(Type_.callout).foregroundStyle(Palette.text3)
                TextEditor(text: $text)
                    .font(Type_.body)
                    .foregroundStyle(Palette.text)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled(false)
                    .focused($focused)
                    .padding(Space.s)
                    .frame(minHeight: 180)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                HStack {
                    Text("Sent as you after Face ID. The guard still checks it.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    Spacer()
                    Text("\(text.count)").font(Type_.caption.monospacedDigit())
                        .foregroundStyle(text.count > 480 ? Palette.warn : Palette.text3)
                }
                Spacer(minLength: 0)
                Button {
                    let body = trimmed
                    Task {
                        guard let r = await store.approve(draft, edited: body) else { return }
                        if r.outcome == "WARN" { warn = TextsWarn(body: body, warnings: r.warnings) }
                        else if r.outcome != "BLOCK" { dismiss() }
                    }
                } label: {
                    TextsBusyLabel(title: "Approve edited text", symbol: "faceid", busy: busy)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || trimmed.isEmpty)
            }
            .padding(Space.l)
            .background(Palette.bg)
            .navigationTitle("Edit draft")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .interactiveDismissDisabled(busy)
        .onAppear { if !Demo.isOn { focused = true } }
        .sheet(item: $warn) { w in
            TextsWarnSheet(warn: w) {
                if let r = await store.approve(draft, edited: w.body, override: true), r.outcome != "BLOCK", r.outcome != "WARN" {
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Mode sheet

struct TextsModeSheet: View {
    @ObservedObject var store: TextsStore
    let threadID: String
    let current: String
    @State private var picking: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("Changing the mode needs Face ID.").font(Type_.callout).foregroundStyle(Palette.text3)
                    ForEach(["draft", "routine", "task"], id: \.self) { m in row(m) }
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationTitle("Mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
    }

    private func row(_ m: String) -> some View {
        let on = m == current
        return Button {
            guard !on, picking == nil else { return }
            picking = m
            Task {
                let ok = await store.setMode(threadID, m)
                picking = nil
                if ok { dismiss() }
            }
        } label: {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(TextsWords.mode(m)).font(Type_.headline).foregroundStyle(Palette.text)
                    Text(TextsWords.modeDetail(m)).font(Type_.callout).foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    if m == "task" {
                        Text("A task starts only after you confirm its brief.").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
                Spacer(minLength: Space.s)
                ZStack {
                    if picking == m { ProgressView().tint(Palette.text2) }
                    else if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(accent) }
                }
                .frame(width: 24, height: 24)
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
                .strokeBorder(on ? accent.opacity(0.6) : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.985))
        .disabled(picking != nil)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Attachment viewer

extension TextsMedia: Identifiable { var id: String { url } }

struct TextsMediaSheet: View {
    @ObservedObject var store: TextsStore
    let media: TextsMedia
    @State private var image: UIImage?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.bg.ignoresSafeArea()
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().padding(Space.l)
                } else if let error {
                    VStack(spacing: Space.m) {
                        Text(verbatim: error).font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.center)
                    }
                    .padding(Space.xl)
                } else {
                    ProgressView().tint(Palette.text3)
                }
            }
            .navigationTitle(media.isImage ? "Photo" : "Attachment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationBackground(Palette.bg)
        .task { await load() }
    }

    private func load() async {
        guard media.isImage else {
            error = "This attachment (\(media.contentType.isEmpty ? "unknown type" : media.contentType)) isn't opened on the phone."
            return
        }
        do {
            let data = try await store.media(media)
            if let img = UIImage(data: data) { image = img } else { error = "The picture could not be read." }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
