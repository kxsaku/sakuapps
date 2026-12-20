import SwiftUI
import UIKit

// MARK: - Root

enum TextsRoute: Hashable { case thread(String), bills(String?), unknown }

struct TextsRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.texts
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.gate == .open {
                TextsHome(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .pair(let message): TextsPairView(store: store, message: message)
                        case .unreachable(let m): UnreachableView(appName: "SakuTexts", message: m) { Task { await store.start() } }
                        default: ConnectingView()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            if store.gate.needsRetry { Task { await store.start() } }
            else if store.gate == .open { Task { await store.refresh(loud: false) } }
        }
        .onAppear { takeLink() }
        .onReceive(DeepLink.shared.$pending) { _ in takeLink() }
    }

    private func takeLink() {
        if let parts = DeepLink.shared.take(.texts), let link = TextsLink(parts: parts) { store.open(link) }
    }
}

// MARK: - Pairing

struct TextsPairView: View {
    @ObservedObject var store: TextsStore
    let message: String?
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    @Environment(\.appAccent) private var accent

    private var digits: String { code.filter(\.isNumber) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("SakuTexts").font(Type_.display).foregroundStyle(Palette.text)
                if let message {
                    Banner(tone: .warn, text: message)
                } else {
                    Text("Pair this iPhone once. After that, every approval, send and mode change needs Face ID on this phone.")
                        .font(Type_.body).foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Card {
                    SectionLabel(text: "How it works")
                    step(1, "On docker-host, run saku-texts pair. It shows an 8-digit code that works for 10 minutes.")
                    step(2, "Enter the code below. SakuApps makes a Face ID key that never leaves this phone.")
                    step(3, "Done. Reading and pausing work without Face ID; anything that sends or changes a rule asks for it.")
                }
                TextField("", text: $code, prompt: Text("8-digit code").foregroundColor(Palette.text3))
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .tracking(4)
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.l)
                    .frame(height: 60)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                        .strokeBorder(focused ? accent : Palette.line, lineWidth: 1))
                    .focused($focused)
                    .onChange(of: code) { _, v in
                        let d = String(v.filter(\.isNumber).prefix(8))
                        if d != v { code = d }
                        if error != nil { error = nil }
                    }
                Text(error ?? " ").font(Type_.callout).foregroundStyle(Palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: pair) {
                    TextsBusyLabel(title: "Pair this iPhone", busy: busy)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || digits.count != 8)
            }
            .padding(Space.xl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .onAppear { if !Demo.isOn { focused = true } else { code = "4815" } }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text("\(n)").font(Type_.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text3)
            Text(text).font(Type_.callout).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pair() {
        busy = true
        focused = false
        let c = digits
        Task {
            error = await store.pair(code: c)
            busy = false
        }
    }
}

// MARK: - Home

struct TextsHome: View {
    @ObservedObject var store: TextsStore
    let goHome: () -> Void
    @State private var path: [TextsRoute] = []
    @State private var showNew = false
    @State private var editing: TextsDraft?
    @State private var shown = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    TextsStatusHeader(store: store)
                    TextsMoreRows(store: store)
                    TextsPanePicker(store: store)
                    pane
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xxl)
                .animation(Motion.standard, value: store.pane)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .refreshable { await store.refresh() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 2) {
                        Button { showNew = true } label: {
                            Image(systemName: "square.and.pencil").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Palette.text2).frame(width: 36, height: 36)
                        }
                        .accessibilityLabel("Text a new number")
                        TextsMenu(store: store)
                    }
                }
            }
            .navigationDestination(for: TextsRoute.self) { r in
                switch r {
                case .thread(let id): TextsThreadView(store: store, threadID: id)
                case .bills(let focus): TextsBillsView(store: store, focus: focus)
                case .unknown: TextsUnknownView(store: store) { id in path = [.thread(id)] }
                }
            }
        }
        .sheet(isPresented: $showNew) {
            TextsNewThreadSheet(store: store) { id in path = [.thread(id)] }
        }
        .sheet(item: $editing) { d in TextsEditDraftSheet(store: store, draft: d) }
        .onChange(of: store.route) { _, r in follow(r) }
        // Lists stay current while Texts is open: a quiet refresh every 30 s while the app is active.
        .task(id: phase == .active) {
            guard phase == .active, !Demo.isOn else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                await store.refresh(loud: false)
            }
        }
        .onAppear {
            follow(store.route)
            demoSetup()
        }
    }

    @ViewBuilder private var pane: some View {
        switch store.pane {
        case .threads: threadList
        case .drafts: draftList
        case .tasks: taskList
        }
    }

    private var threadList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let threads = store.threads {
                if threads.isEmpty {
                    EmptyNote(text: "No conversations yet. Text a new number with the pencil button.")
                        .padding(.vertical, Space.m)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(threads.enumerated()), id: \.element.id) { i, t in
                            NavigationLink(value: TextsRoute.thread(t.id)) { TextsThreadRow(thread: t) }
                                .buttonStyle(RowPressStyle())
                            if i < threads.count - 1 {
                                Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, Space.l)
                            }
                        }
                    }
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                }
            } else {
                VStack(spacing: Space.s) { ForEach(0..<5, id: \.self) { _ in LoadingBlock(height: 84) } }
            }
        }
        .transition(.opacity)
    }

    private var draftList: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let drafts = store.drafts {
                if drafts.isEmpty {
                    EmptyNote(text: "No drafts waiting for you.").padding(.vertical, Space.m)
                }
                ForEach(drafts) { d in
                    TextsDraftCard(store: store, draft: d, open: { path = [.thread(d.threadID)] }, edit: { editing = d })
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            } else {
                LoadingBlock(height: 220)
            }
        }
        .transition(.opacity)
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let tasks = store.tasks {
                if tasks.isEmpty {
                    EmptyNote(text: "No tasks waiting for your confirm.").padding(.vertical, Space.m)
                }
                ForEach(tasks) { t in
                    TextsTaskCard(store: store, task: t, open: opener(t.threadID))
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            } else {
                LoadingBlock(height: 260)
            }
        }
        .transition(.opacity)
    }

    private func opener(_ id: String?) -> (() -> Void)? {
        guard let id else { return nil }
        return { path = [.thread(id)] }
    }

    private func follow(_ r: TextsLink?) {
        switch r {
        case .thread(let id)?:
            store.route = nil
            store.pane = .threads
            path = [.thread(id)]
        case .bill(let id)?:
            store.route = nil
            path = [.bills(id)]
        default:
            return
        }
    }

    private func demoSetup() {
        guard Demo.isOn, !shown, let s = Demo.screen else { return }
        shown = true
        switch s {
        case "texts.drafts": store.pane = .drafts
        case "texts.tasks": store.pane = .tasks
        case "texts.new": showNew = true
        case "texts.thread", "texts.warn", "texts.mode", "texts.edit", "texts.blocked": path = [.thread(TextsDemo.draftThread)]
        case "texts.task": path = [.thread(TextsDemo.taskThread)]
        case "texts.takeover": path = [.thread(TextsDemo.takeoverThread)]
        case "texts.unknown": path = [.thread(TextsDemo.unknownThread)]
        case "texts.bills", "texts.markpaid": path = [.bills(nil)]
        case "texts.bill": path = [.bills(TextsDemo.focusBill)]
        case "texts.numbers": path = [.unknown]
        default: break
        }
    }
}

// MARK: - Status header

struct TextsStatusHeader: View {
    @ObservedObject var store: TextsStore

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("Texts").font(Type_.display).foregroundStyle(Palette.text)
                Spacer(minLength: Space.s)
                if let s = store.status {
                    Pill(text: s.paused ? "Paused" : "Running", tone: s.paused ? .warn : .ok)
                }
            }
            Text(summary).font(Type_.callout).foregroundStyle(Palette.text2)
                .contentTransition(.numericText())
                .animation(Motion.standard, value: summary)
            if let s = store.status {
                if s.paused {
                    Banner(tone: .warn, text: "All autonomous texting is paused. Texts still arrive and notify you; nothing is sent on its own.") {
                        Button { Task { await store.resume(thread: nil) } } label: {
                            TextsBusyLabel(title: "Resume", symbol: "faceid", busy: store.isBusy("pause.global"), tint: Palette.text)
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(store.isBusy("pause.global"))
                    }
                    .transition(.opacity)
                }
                if !s.campaignApproved {
                    Banner(tone: .info, text: "The business number's carrier registration isn't approved yet. Twilio texts can't go out until it is; Mac texts are not affected.")
                        .transition(.opacity)
                }
                health(s)
            } else {
                Placeholder(height: 54)
            }
        }
        .animation(Motion.standard, value: store.status)
    }

    private var summary: String {
        let d = store.draftCount, t = store.taskCount
        if d == 0 && t == 0 { return "Nothing waiting for you." }
        var parts: [String] = []
        if d > 0 { parts.append(d == 1 ? "1 draft" : "\(d) drafts") }
        if t > 0 { parts.append(t == 1 ? "1 task" : "\(t) tasks") }
        return parts.joined(separator: " and ") + " waiting for you."
    }

    private func health(_ s: TextsStatus) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            TextsHealthItem(label: "Twilio", state: s.twilio)
            TextsHealthItem(label: "Mac", state: s.mac)
            TextsHealthItem(label: "Assistant", state: s.worker)
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

// MARK: - Pane picker

struct TextsPanePicker: View {
    @ObservedObject var store: TextsStore
    @Namespace private var ns
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: 4) {
            item(.threads, "Threads", count: nil)
            item(.drafts, "Drafts", count: store.draftCount)
            item(.tasks, "Tasks", count: store.taskCount)
        }
        .padding(4)
        .background(Palette.surface1, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: store.pane)
    }

    private func item(_ p: TextsStore.Pane, _ title: String, count: Int?) -> some View {
        let on = store.pane == p
        return Button {
            withAnimation(Motion.quick) { store.pane = p }
        } label: {
            HStack(spacing: 6) {
                Text(title).font(Type_.callout.weight(.semibold))
                if let count, count > 0 {
                    Text("\(count)").font(Type_.micro.monospacedDigit())
                        .foregroundStyle(Palette.bg)
                        .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
                        .background(accent, in: Capsule())
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(on ? Palette.text : Palette.text2)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                if on { Capsule().fill(Palette.surface3).matchedGeometryEffect(id: "pane", in: ns) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityLabel(count.map { $0 > 0 ? "\(title), \($0) waiting" : title } ?? title)
    }
}

// MARK: - Thread row

struct TextsThreadRow: View {
    let thread: TextsThread
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Circle().fill(thread.unread > 0 ? accent : Color.clear).frame(width: 8, height: 8).padding(.top, 7)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(verbatim: thread.title)
                        .font(Type_.headline.weight(thread.unread > 0 ? .bold : .semibold))
                        .foregroundStyle(Palette.text).lineLimit(1)
                    Spacer(minLength: Space.s)
                    Text(TextsFormat.listStamp(thread.lastMessageAt)).font(Type_.caption.monospacedDigit())
                        .foregroundStyle(thread.unread > 0 ? Palette.text : Palette.text3)
                }
                Text(verbatim: meta).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                if !thread.lastPreview.isEmpty {
                    Text(verbatim: thread.lastPreview).font(Type_.callout)
                        .foregroundStyle(thread.unread > 0 ? Palette.text : Palette.text2)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                if badges { badgeRow }
            }
            if thread.unread > 0 {
                Text("\(thread.unread)").font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.bg)
                    .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                    .background(accent, in: Capsule())
                    .padding(.top, 24)
            }
        }
        .padding(.vertical, Space.m)
        .padding(.trailing, Space.l)
        .padding(.leading, Space.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var meta: String {
        var parts: [String] = []
        if !thread.e164Masked.isEmpty, thread.e164Masked != thread.title { parts.append(thread.e164Masked) }
        parts.append(TextsWords.channel(thread.channel))
        parts.append(TextsWords.modeShort(thread.autonomy))
        return parts.joined(separator: " · ")
    }

    private var badges: Bool { thread.paused || thread.takeover || thread.pendingDrafts > 0 }

    private var badgeRow: some View {
        HStack(spacing: 6) {
            if thread.pendingDrafts > 0 {
                Pill(text: thread.pendingDrafts == 1 ? "1 draft" : "\(thread.pendingDrafts) drafts", tone: .info)
            }
            if thread.takeover { Pill(text: "You took over", tone: .neutral) }
            if thread.paused { Pill(text: "Paused", tone: .warn) }
        }
        .padding(.top, 2)
    }
}

// MARK: - Menu

private struct TextsMenu: View {
    @ObservedObject var store: TextsStore
    @State private var confirmUnpair = false

    var body: some View {
        Menu {
            if store.status?.paused == true {
                Button { Task { await store.resume(thread: nil) } } label: { Label("Resume all texting", systemImage: "faceid") }
            } else {
                Button { Task { await store.pause(thread: nil) } } label: { Label("Pause all texting", systemImage: "pause.circle") }
            }
            Button { Task { await store.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            Divider()
            Button(role: .destructive) { confirmUnpair = true } label: { Label("Unpair this iPhone", systemImage: "iphone.slash") }
                .disabled(store.isBusy("unpair"))
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text2)
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("Options")
        .confirmationDialog("Unpair this iPhone?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair", role: .destructive) { Task { await store.unpair() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The server stops accepting this iPhone, then its Face ID key and session are deleted here. Pairing again needs a new code from saku-texts pair.")
        }
    }
}
