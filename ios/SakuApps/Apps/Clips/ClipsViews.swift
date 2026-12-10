import AVKit
import Charts
import SwiftUI

enum ClipsTab: Hashable { case today, queue, create, studio, more }

struct ClipsRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.clips
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.gate == .open {
                ClipsTabs(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .signIn: PinEntry(appName: "SakuClips", creating: false, numeric: false) { await store.signIn($0) }
                        case .setup: ClipsSetPassword(store: store)
                        case .unreachable(let m): UnreachableView(appName: "SakuClips", message: m) { Task { await store.start() } }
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
            if p == .active {
                if store.gate.needsRetry { Task { await store.start() } }
                else if store.gate == .open { store.startPulse() }
            } else if p == .background { store.stopPulse() }
        }
        .onDisappear { store.leave() }
    }
}

/// First run on a new server: choose the password (the web app's Welcome screen).
struct ClipsSetPassword: View {
    @ObservedObject var store: ClipsStore
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Welcome").font(Type_.display).foregroundStyle(Palette.text)
            Text("Set the SakuClips password. You'll use it on every device.").font(Type_.body).foregroundStyle(Palette.text2)
            ClipsField(placeholder: "Password", text: $pw, secure: true)
            ClipsField(placeholder: "Again", text: $pw2, secure: true)
            Text(error ?? " ").font(Type_.callout).foregroundStyle(Palette.bad)
            Button {
                if pw != pw2 { error = "The two don't match."; return }
                busy = true
                Task { error = await store.setPassword(pw); busy = false }
            } label: { if busy { ProgressView().tint(Palette.bg) } else { Text("Set password") } }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(pw.isEmpty || busy)
            Spacer()
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.bg)
    }
}

struct ClipsTabs: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @State private var tab: ClipsTab
    @State private var todayPath: [ClipsMoreRoute]
    @State private var morePath: [ClipsMoreRoute]
    @State private var studioPath: [ClipsStudioRoute]
    @Environment(\.appAccent) private var accent

    init(store: ClipsStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        // Back where the user left off (the store outlives this view).
        _tab = State(initialValue: store.savedTab)
        _todayPath = State(initialValue: store.savedTodayPath)
        _morePath = State(initialValue: store.savedMorePath)
        _studioPath = State(initialValue: store.savedStudioPath)
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $todayPath) { ClipsToday(store: store, goHome: goHome, openQueue: { tab = .queue }) }
                .tabItem { Label("Today", systemImage: "chart.line.uptrend.xyaxis") }.tag(ClipsTab.today)
            NavigationStack { ClipsQueue(store: store, goHome: goHome) }
                .tabItem { Label("Post", systemImage: "list.bullet") }.tag(ClipsTab.queue)
                .badge(store.postCount)
            NavigationStack { ClipsCreate(store: store, goHome: goHome) }
                .tabItem { Label("Create", systemImage: "plus.square") }.tag(ClipsTab.create)
            NavigationStack(path: $studioPath) { ClipsStudioHome(store: store, goHome: goHome) }
                .tabItem { Label("Studio", systemImage: "film") }.tag(ClipsTab.studio)
            NavigationStack(path: $morePath) { ClipsMore(store: store, goHome: goHome) }
                .tabItem { Label("More", systemImage: "ellipsis") }.tag(ClipsTab.more)
                .badge(store.reviewCount)
        }
        .tint(accent)
        .onChange(of: tab) { _, v in store.savedTab = v }
        .onChange(of: todayPath) { _, v in store.savedTodayPath = v }
        .onChange(of: morePath) { _, v in store.savedMorePath = v }
        .onChange(of: studioPath) { _, v in store.savedStudioPath = v }
        .onAppear {
            guard Demo.isOn, let s = Demo.screen else { return }
            switch s {
            case "clips.queue": tab = .queue
            case "clips.create": tab = .create
            case "clips.studio": tab = .studio
            case "clips.studio.project": tab = .studio; studioPath = [.project(1)]
            case "clips.more": tab = .more
            case "clips.bounce": tab = .more; morePath = [.bounce]
            case "clips.works": tab = .more; morePath = [.works]
            case "clips.sources": tab = .more; morePath = [.sources]
            case "clips.review": tab = .more; morePath = [.review]
            case "clips.campaigns": tab = .more; morePath = [.campaigns]
            case "clips.stats": tab = .more; morePath = [.stats]
            case "clips.setup": tab = .more; morePath = [.setup]
            case "clips.learned": tab = .more; morePath = [.learned]
            default: break
            }
        }
    }
}

// MARK: - Shared

struct ClipThumb: View {
    let store: ClipsStore
    let clipId: Int
    var width: CGFloat = 54
    var body: some View {
        ClipsMediaImage(store: store, path: "media/thumb/\(clipId)")
            .frame(width: width, height: width * 16 / 9)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// An image behind the signed-in session (thumbnails, Studio pictures), cached.
struct ClipsMediaImage: View {
    let store: ClipsStore
    let path: String
    var fit = false
    @State private var image: UIImage?
    var body: some View {
        // A thumbnail already in memory is drawn on the first frame (no placeholder flash on return).
        let shown: UIImage? = image ?? store.images.cached(path)
        ZStack {
            Palette.surface3
            if let shown {
                if fit { Image(uiImage: shown).resizable().scaledToFit().transition(.opacity) }
                else { Image(uiImage: shown).resizable().scaledToFill().transition(.opacity) }
            }
        }
        .clipped()
        .task(id: path) {
            if let c = store.images.cached(path) { image = c; return }
            let i = await store.images.load(path)
            withAnimation(Motion.quick) { image = i }
        }
    }
}

/// A picture from the open web (Bounce pages, Create proposals, Studio search results).
struct ClipsRemoteImage: View {
    let url: String?
    var body: some View {
        ZStack {
            Palette.surface3
            if let s = url, let u = URL(string: s) {
                CachedAsyncImage(url: u, transaction: Transaction(animation: Motion.quick)) { phase in
                    if let i = phase.image { i.resizable().scaledToFill() } else { Color.clear }
                }
            }
        }
        .clipped()
    }
}

struct ClipPlayerSheet: View {
    let store: ClipsStore
    let clipId: Int
    var path: String? = nil
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player { VideoPlayer(player: player).ignoresSafeArea(edges: .bottom) }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .toolbarBackground(.black, for: .navigationBar)
        }
        .onAppear { let p = store.player(path: path ?? "media/clip/\(clipId)"); player = p; p.play() }
        .onDisappear { player?.pause() }
    }
}

/// Inline player for a signed-in video path; the player is made once per path.
struct ClipsInlinePlayer: View {
    let store: ClipsStore
    let path: String
    var height: CGFloat = 220
    var seek: Double? = nil
    @State private var player: AVPlayer?
    var body: some View {
        ZStack {
            Color.black
            if let player { VideoPlayer(player: player) }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .task(id: path) { player?.pause(); player = store.player(path: path) }
        .onChange(of: seek) { _, t in
            guard let t, let player else { return }
            player.seek(to: CMTime(seconds: t, preferredTimescale: 600)); player.play()
        }
        .onDisappear { player?.pause() }
    }
}

struct IdentifiedInt: Identifiable { let id: Int }
struct ClipsURL: Identifiable { let url: URL; var id: String { url.absoluteString } }

struct StatTile: View {
    let label: String
    let value: String
    var more = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 4) {
                Text(label).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                if more { Spacer(minLength: 0); Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.text3) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

struct EventRow: View {
    let e: CEvent
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Circle().fill(e.level == "error" ? Palette.bad : (e.level == "warn" ? Palette.warn : Palette.text3)).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.message ?? "").font(Type_.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                Text([e.stage, CFmt.when(e.at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small on/off choice (platforms, days, ranges).
struct ClipsChip: View {
    let text: String
    let on: Bool
    var disabled = false
    let action: () -> Void
    @Environment(\.appAccent) private var accent
    var body: some View {
        Button(action: action) {
            Text(text).font(Type_.caption.weight(.medium))
                .foregroundStyle(disabled ? Palette.text3.opacity(0.6) : (on ? accent : Palette.text2))
                .padding(.horizontal, 11).frame(minHeight: 30)
                .background(on ? accent.opacity(0.16) : Palette.surface2, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? accent.opacity(0.5) : Palette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .animation(Motion.quick, value: on)
    }
}

/// Text field in the house style; `axis: .vertical` for several lines.
struct ClipsField: View {
    let placeholder: String
    @Binding var text: String
    var secure = false
    var multiline = false
    var minLines = 3
    var keyboard: UIKeyboardType = .default
    var body: some View {
        Group {
            if secure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.text3))
            } else if multiline {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.text3), axis: .vertical)
                    .lineLimit(minLines...14)
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.text3))
                    .keyboardType(keyboard)
            }
        }
        .textInputAutocapitalization(keyboard == .URL || secure ? TextInputAutocapitalization.never : TextInputAutocapitalization.sentences)
        .autocorrectionDisabled(keyboard == .URL || secure)
        .font(Type_.callout)
        .foregroundStyle(Palette.text)
        .padding(.horizontal, Space.m).padding(.vertical, 10)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
    }
}

struct ClipsLabeled<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            content
        }
    }
}

// MARK: - Today

struct ClipsToday: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    let openQueue: () -> Void
    @State private var works: CWorks?
    @State private var confirmPause = false
    @State private var busy = false
    @State private var insight: ClipsInsight?

    private let cols = [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible())]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let e = store.overviewError, store.overview == nil {
                    Banner(tone: .bad, text: e) {
                        Button("Retry") { Task { await store.loadOverview() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                if let o = store.overview {
                    statusCard(o)
                    actions(o)
                    notes(o)
                    breaking
                    numbers(o)
                    ViewsCard(store: store)
                    pipeline(o)
                    if let ev = o.events {
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionLabel(text: "Activity")
                            if ev.isEmpty { EmptyNote(text: "Nothing yet.") }
                            ForEach(ev) { EventRow(e: $0) }
                            NavigationLink("Full log", value: ClipsMoreRoute.log).font(Type_.callout)
                        }
                    }
                } else if store.overviewError == nil {
                    LoadingBlock(height: 110)
                    LoadingBlock(height: 160)
                }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClipsMoreRoute.self) { ClipsMoreDestination(store: store, route: $0) }
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await store.loadOverview(); if let w = try? await store.works() { works = w } }
        .task(id: store.stamp) { if let w = try? await store.works() { works = w } }
        .sheet(item: $insight) { k in ClipsInsightSheet(store: store, kind: k) }
        .onAppear {
            if works == nil { works = store.known("api/works") }
            if Demo.isOn, Demo.screen == "clips.insight" { insight = .views }
        }
        .confirmationDialog(store.overview?.health?.paused == true ? "Resume the pipeline?" : "Pause the pipeline?",
                            isPresented: $confirmPause, titleVisibility: .visible) {
            if store.overview?.health?.paused == true {
                Button("Resume pipeline") { setPaused(false) }
            } else {
                Button("Pause pipeline", role: .destructive) { setPaused(true) }
            }
        } message: {
            Text(store.overview?.health?.paused == true
                 ? "It starts finding, making and posting clips again on its own."
                 : "No new clips are found, made or posted until you resume it.")
        }
    }

    private func setPaused(_ on: Bool) {
        busy = true
        Task { await store.setPaused(on); busy = false }
    }

    private func statusCard(_ o: COverview) -> some View {
        let h = o.health
        let paused = h?.paused == true
        let workerOK = h?.worker == true
        return Card {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(paused ? "Pipeline paused." : (workerOK ? "Pipeline running." : "Worker is not running."))
                        .font(Type_.headline).foregroundStyle(paused ? Palette.warn : (workerOK ? Palette.text : Palette.bad))
                    if let c = o.pipeline?.current {
                        Text("Working on \(c.title ?? "source \(c.id ?? 0)") (\(c.status ?? "")).")
                            .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                    }
                }
                Spacer()
                Button(paused ? "Resume" : "Pause") { confirmPause = true }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(busy)
            }
            FlowLayout(spacing: 6) {
                Pill(text: workerOK ? "worker up" : "worker down", tone: workerOK ? .ok : .bad)
                Pill(text: h?.ai == true ? "claude ok" : "claude unreachable", tone: h?.ai == true ? .ok : .bad)
                if let gb = h?.disk_free_gb {
                    Pill(text: "NAS " + (gb >= 1000 ? String(format: "%.1f TB", gb / 1000) : "\(Int(gb)) GB") + " free", tone: gb > 12 ? .ok : .warn)
                } else { Pill(text: "NAS unreachable", tone: .bad) }
                ForEach(["instagram", "youtube"], id: \.self) { p in
                    let on = h?.platforms?[p] == true
                    Pill(text: "\(CFmt.platform(p)) \(on ? "api" : "not connected")", tone: on ? .ok : .neutral)
                }
            }
        }
    }

    private func actions(_ o: COverview) -> some View {
        let a = o.actions
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s), GridItem(.flexible())], spacing: Space.s) {
            NavigationLink(value: ClipsMoreRoute.review) { ClipsActionTile(label: "Clips to review", n: a?.review ?? 0, sub: "Approve before they post") }
                .buttonStyle(PressScale())
            Button(action: openQueue) { ClipsActionTile(label: "Waiting for Go live", n: a?.waiting_tap ?? 0, sub: "Campaign clips, posts on your tap") }
                .buttonStyle(PressScale())
            Button(action: openQueue) { ClipsActionTile(label: "Submit to campaign", n: a?.submit ?? 0, sub: "Within 30 min of posting") }
                .buttonStyle(PressScale())
        }
    }

    @ViewBuilder private func notes(_ o: COverview) -> some View {
        if let d = o.actions?.drafts, d > 0 {
            NavigationLink(value: ClipsMoreRoute.campaigns) {
                Banner(tone: .info, text: "\(d) campaign(s) need your approval (outside the rules).") {
                    Text("Open campaigns").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.info)
                }
            }.buttonStyle(.plain)
        }
        if let held = o.actions?.held, held > 0 {
            NavigationLink(value: ClipsMoreRoute.held) {
                Banner(tone: .warn, text: "\(held) clip(s) held by QA.") {
                    Text("See why").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.warn)
                }
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var breaking: some View {
        if let waves = works?.breaking?.waves?.filter({ $0.status == "riding" }), !waves.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Breaking now")
                ForEach(waves) { w in
                    NavigationLink(value: ClipsMoreRoute.works) {
                        Card {
                            HStack(alignment: .firstTextBaseline) {
                                Text(w.title ?? "Story").font(Type_.headline).foregroundStyle(Palette.text)
                                Spacer()
                                Pill(text: "\(Int(w.magnitude ?? 0))/10", tone: .bad)
                            }
                            if let s = w.summary, !s.isEmpty { Text(s).font(Type_.callout).foregroundStyle(Palette.text2) }
                            let finding = (w.requests ?? []).filter { $0.status == "new" || $0.status == "researching" }.count
                            Text("\(w.clips?.count ?? 0) clip(s) made, \(finding) being found").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func numbers(_ o: COverview) -> some View {
        let n = o.numbers
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Numbers")
            LazyVGrid(columns: cols, spacing: Space.m) {
                tile("Posted, 24 h · \(CFmt.full(n?.posted_7d)) this week", CFmt.full(n?.posted_24h), .posted)
                tile("Tracked views", CFmt.full(n?.views_total), .views)
                tile("Est. campaign earnings", CFmt.money(n?.est_earnings), .earnings)
                tile("Paid out (logged)", CFmt.money(n?.actual_earnings), .paid)
            }
        }
    }

    private func pipeline(_ o: COverview) -> some View {
        let p = o.pipeline
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Pipeline")
            LazyVGrid(columns: cols, spacing: Space.m) {
                tile("Sources in progress", CFmt.full(p?.queued), .sources)
                tile("Clips rendering", CFmt.full(p?.rendering), .rendering)
                tile("Posts scheduled", CFmt.full(p?.scheduled), .scheduled)
                tile("Clips made, 7 d", CFmt.full(o.numbers?.clips_made_7d), .clips)
            }
        }
    }

    private func tile(_ label: String, _ value: String, _ k: ClipsInsight) -> some View {
        Button { insight = k } label: { StatTile(label: label, value: value, more: true) }
            .buttonStyle(PressScale())
    }
}

struct ClipsActionTile: View {
    let label: String
    let n: Int
    let sub: String
    @Environment(\.appAccent) private var accent
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(n)").font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(n > 0 ? accent : Palette.text)
            Text(label).font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2).lineLimit(2)
            Text(sub).font(.system(size: 11)).foregroundStyle(Palette.text3).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .padding(Space.m)
        .background(n > 0 ? accent.opacity(0.08) : Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(n > 0 ? accent.opacity(0.45) : Palette.line, lineWidth: 1))
    }
}

struct ViewsCard: View {
    @ObservedObject var store: ClipsStore
    @AppStorage("clips.viewsRange") private var range = "7d"
    @State private var data: CViews?
    @Environment(\.appAccent) private var accent

    var body: some View {
        Card {
            HStack {
                SectionLabel(text: "Views")
                Spacer()
                Picker("Range", selection: $range) {
                    Text("24 h").tag("24h")
                    Text("7 d").tag("7d")
                    Text("30 d").tag("30d")
                }
                .pickerStyle(.segmented).frame(width: 170)
            }
            if let d = data, d.series.count > 1 {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("+\(CFmt.n(d.gain))").font(.system(size: 26, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                    Text("in this period").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Chart(d.series, id: \.t) { p in
                    AreaMark(x: .value("Time", Date(timeIntervalSince1970: p.t)), y: .value("Views", p.v))
                        .foregroundStyle(LinearGradient(colors: [accent.opacity(0.35), accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", Date(timeIntervalSince1970: p.t)), y: .value("Views", p.v))
                        .foregroundStyle(accent).lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel().foregroundStyle(Palette.text3) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Palette.line); AxisValueLabel().foregroundStyle(Palette.text3) } }
                .frame(height: 150)
            } else {
                Placeholder(height: 150)
            }
        }
        .onAppear { if data == nil { data = store.known(ClipsStore.viewsPath(range)) } }
        .task(id: "\(range)|\(store.stamp.isEmpty ? 0 : 1)") {
            // Last known numbers for this range first (no placeholder flash), then the fresh ones in place.
            if let k: CViews = store.known(ClipsStore.viewsPath(range)) { data = k }
            if let v = try? await store.views(range) { data = v }
        }
    }
}

// MARK: - Post (queue)

struct ClipsQueue: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @State private var q: CQueue?
    @State private var error: String?
    @State private var confirmAuto: Bool?
    @State private var confirmNow: CQueue.Queued?
    @State private var confirmRemove: CQueue.Queued?
    @State private var confirmLive: CClip?
    @State private var confirmStop = false
    @State private var editing: IdentifiedInt?
    @State private var watching: IdentifiedInt?
    @State private var timesOpen = false
    @State private var burstOpen = false
    @State private var prefs: CBurstPrefs?
    @AppStorage("clips.queueOpen") private var queueOpen = false
    @AppStorage("clips.schedOpen") private var schedOpen = false

    @ViewBuilder private func loadedTop(_ q: CQueue) -> some View {
        autoCard(q.auto)
        burstCard(q)
        if !q.sending.isEmpty { timed("Posting now", q.sending, now: true, open: .constant(true)) }
        let scheduledTitle: String = "Scheduled (" + String(q.scheduled.count) + ")"
        if !q.scheduled.isEmpty { timed(scheduledTitle, q.scheduled, now: false, open: $schedOpen) }
    }

    @ViewBuilder private func loadedBottom(_ q: CQueue) -> some View {
        if let subs = q.submissions, !subs.isEmpty { submissions(subs) }
        if let tap = q.tap, !tap.isEmpty { goLive(tap) }
        upNext(q)
        recent(q.recent)
    }

    var body: some View {
        withDialogs(withSheets(page))
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Text("Approved clips line up in the queue. Auto-posting sends the top one out at each time you pick.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if let error { Banner(tone: .bad, text: error) }
                if let q {
                    loadedTop(q)
                    loadedBottom(q)
                } else if error == nil {
                    LoadingBlock(height: 140)
                    LoadingBlock(height: 220)
                }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await load() }
        .task(id: store.stamp) { await load() }
        .onAppear { if q == nil { q = store.known("api/queue") } }
    }

    private func withSheets<V: View>(_ v: V) -> some View {
        v
        .sheet(item: $editing) { e in ClipTextSheet(store: store, clipId: e.id) { Task { await load() } } }
        .sheet(item: $watching) { w in ClipPlayerSheet(store: store, clipId: w.id) }
        .sheet(isPresented: $timesOpen) {
            if let a = q?.auto { PostTimesSheet(store: store, auto: a) { Task { await load() } } }
        }
        .sheet(isPresented: $burstOpen) {
            if let q { ClipsBurstSheet(store: store, prefs: currentPrefs(q), connected: q.auto.connected) { Task { await load() } } }
        }
        .confirmationDialog(confirmAuto == true ? "Turn on auto-posting?" : "Turn off auto-posting?",
                            isPresented: Binding(get: { confirmAuto != nil }, set: { if !$0 { confirmAuto = nil } }),
                            titleVisibility: .visible) {
            if confirmAuto == true {
                Button("Turn on") { setAuto(["on": true], "Auto-posting on") }
            } else {
                Button("Turn off", role: .destructive) { setAuto(["on": false], "Auto-posting off") }
            }
        } message: {
            Text(confirmAuto == true ? "Clips in the queue will post publicly at your times." :
                    "Nothing posts on its own until you turn it back on.")
        }
    }

    private func withDialogs<V: View>(_ v: V) -> some View {
        v
        .confirmationDialog("Post this now?", isPresented: Binding(get: { confirmNow != nil }, set: { if !$0 { confirmNow = nil } }),
                            titleVisibility: .visible, presenting: confirmNow) { c in
            Button("Post now") { act(c.id, "now", ok: "Posting now") }
        } message: { _ in Text("It goes public on \(postTargets) right away.") }
        .confirmationDialog("Take this clip out of the queue?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { c in
            Button("Back to Review") { act(c.id, "review", ok: "Back in Review") }
            Button("Remove", role: .destructive) { act(c.id, "remove", ok: "Removed") }
        } message: { _ in Text("Back to Review: edit or re-render it there, then approve it again to re-queue it. Remove: it is not posted anywhere.") }
        .confirmationDialog("Go live now?", isPresented: Binding(get: { confirmLive != nil }, set: { if !$0 { confirmLive = nil } }),
                            titleVisibility: .visible, presenting: confirmLive) { c in
            Button("Go live") {
                Task {
                    if await store.goLive(c.id) {
                        store.toaster.show("Posting now. Links appear here when live.", tone: .ok)
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        await load()
                    }
                }
            }
        } message: { _ in Text("It posts on every connected platform. Submit the links within 30 minutes.") }
        .confirmationDialog("Stop posting?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop posting", role: .destructive) {
                Task { if await store.burstStop() { store.toaster.show("Stopped"); await load() } }
            }
        } message: { Text("Anything uploading right now finishes. Nothing new starts.") }
    }

    private var postTargets: String {
        guard let a = q?.auto else { return "" }
        return ["youtube", "instagram", "facebook"].filter { (a.platforms[$0] ?? false) && (a.connected[$0] ?? false) }
            .map { CFmt.platform($0) }.joined(separator: " and ")
    }

    private func load() async {
        do { let v = try await store.queue(); withAnimation(Motion.standard) { q = v; prefs = nil }; error = nil }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func setAuto(_ body: [String: Any], _ msg: String = "Saved") {
        Task { if await store.setAuto(body) != nil { store.toaster.show(msg, tone: .ok); await load() } }
    }

    private func act(_ clip: Int, _ action: String, index: Int? = nil, ok: String? = nil) {
        Task {
            if await store.queueAction(clip, action, index: index) {
                if let ok { store.toaster.show(ok, tone: .ok) }
                await load()
            }
        }
    }

    // auto-posting

    private func autoCard(_ a: CAuto) -> some View {
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return Card {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Auto-posting").font(Type_.headline).foregroundStyle(Palette.text)
                    Text(a.on ? (a.next.map { "On. Next post \(CFmt.slot($0))." } ?? "On, but no days or times are set.") : "Off. Nothing posts on its own.")
                        .font(Type_.caption).foregroundStyle(a.on ? Palette.text3 : Palette.warn)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { a.on }, set: { on in
                    if on && a.times.isEmpty { store.toaster.show("Add a time first", tone: .warn); return }
                    confirmAuto = on
                })).labelsHidden()
            }
            ClipsLabeled(label: "Post to") {
                HStack(spacing: 6) {
                    ForEach(["youtube", "instagram", "facebook"], id: \.self) { p in
                        let connected = a.connected[p] ?? false
                        ClipsChip(text: CFmt.platform(p) + (connected ? "" : " (connect in Setup)"), on: (a.platforms[p] ?? false) && connected,
                                  disabled: !connected) {
                            setAuto(["platforms": [p: !(a.platforms[p] ?? false)]])
                        }
                    }
                }
            }
            ClipsLabeled(label: "Days") {
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { d in
                        let on = a.days.contains(d)
                        Button {
                            var ds = Set(a.days); if on { ds.remove(d) } else { ds.insert(d) }
                            setAuto(["days": ds.sorted()])
                        } label: {
                            Text(days[d]).font(Type_.micro).frame(maxWidth: .infinity, minHeight: 30)
                                .foregroundStyle(on ? Palette.text : Palette.text3)
                                .background(on ? Palette.surface3 : Palette.surface2.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button { timesOpen = true } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Times").font(Type_.caption).foregroundStyle(Palette.text3)
                        Spacer()
                        Text("Edit").font(Type_.callout)
                    }
                    if a.times.isEmpty { Text("No times yet.").font(Type_.callout).foregroundStyle(Palette.text3) }
                    else {
                        FlowLayout(spacing: 5) {
                            ForEach(a.times, id: \.self) { t in Pill(text: PostTimesSheet.label(t)) }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // post the queue now

    private func currentPrefs(_ q: CQueue) -> CBurstPrefs {
        prefs ?? q.burst_prefs ?? CBurstPrefs(youtube: true, instagram: true, facebook: true, gap: 10)
    }

    private func pref(_ p: CBurstPrefs, _ k: String) -> Bool {
        switch k { case "youtube": return p.youtube ?? true; case "instagram": return p.instagram ?? true; default: return p.facebook ?? true }
    }

    private func savePrefs(_ change: [String: Any]) {
        Task {
            if let p = await store.burstPrefs(change) { withAnimation(Motion.quick) { prefs = p } }
        }
    }

    @ViewBuilder private func burstCard(_ q: CQueue) -> some View {
        let b = q.burst
        if b?.on == true {
            let total = b?.clips?.count ?? 0, done = b?.done?.count ?? 0
            let next: String = {
                if let w = b?.waiting, !w.isNull { return "uploading now" }
                if let n = b?.next_at, n > CFmt.now { return "next " + CFmt.when(n) }
                return "next one starting"
            }()
            let to = (b?.platforms ?? [:]).filter { $0.value }.keys.sorted().map { CFmt.platform($0) }.joined(separator: " and ")
            let gap = (b?.gap ?? 0) > 0 ? ", \(Int(((b?.gap ?? 0) / 60).rounded())) min apart" : ", back to back"
            Card {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Post the queue now").font(Type_.headline).foregroundStyle(Palette.text)
                        Text("Posting: sent \(done) of \(total) · \(next) · to \(to.isEmpty ? "your phone" : to)\(gap). Keeps going with the app closed.")
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Button("Stop Posting") { confirmStop = true }.buttonStyle(ClipsBurstButtonStyle(on: true))
                }
                ProgressView(value: Double(done), total: Double(max(1, total))).tint(Palette.ok)
            }
        } else {
            let p = currentPrefs(q)
            Card {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Post the queue now").font(Type_.headline).foregroundStyle(Palette.text)
                        Text("Starts right away: every clip in the queue, in order, one after another.")
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Button("Begin Posting") {
                        let picked = ["youtube", "instagram", "facebook"].filter { pref(p, $0) && (q.auto.connected[$0] ?? false) }
                        if picked.isEmpty { store.toaster.show("Pick YouTube or Instagram first", tone: .warn); return }
                        burstOpen = true
                    }
                    .buttonStyle(ClipsBurstButtonStyle(on: false))
                    .disabled(q.queued.isEmpty)
                }
                ClipsLabeled(label: "Post to") {
                    HStack(spacing: 6) {
                        ForEach(["youtube", "instagram", "facebook"], id: \.self) { k in
                            let connected = q.auto.connected[k] ?? false
                            ClipsChip(text: CFmt.platform(k), on: pref(p, k) && connected, disabled: !connected) {
                                savePrefs([k: !(pref(p, k) && connected)])
                            }
                        }
                    }
                }
                HStack {
                    Text("Between posts").font(Type_.caption).foregroundStyle(Palette.text3)
                    Spacer()
                    Picker("Between posts", selection: Binding(get: { p.gap ?? 10 }, set: { g in savePrefs(["gap": g]); store.toaster.show("Saved") })) {
                        ForEach(ClipsBurstSheet.gaps.indices, id: \.self) { i in Text(ClipsBurstSheet.gaps[i].1).tag(ClipsBurstSheet.gaps[i].0) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
    }

    // campaign submissions + go live (campaign clips with campaign_post_mode on_tap)

    private func submissions(_ subs: [CQueue.Submission]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Submit to campaigns")
            ForEach(subs) { s in
                Card {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.campaign ?? "Campaign").font(Type_.headline).foregroundStyle(Palette.text)
                            Text("\(CFmt.platform(s.platform)) · \(s.hook_text ?? "")").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                        }
                        Spacer()
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let left = (s.deadline ?? 0) - Date().timeIntervalSince1970
                            Text(left > 0 ? "\(Int(left) / 60):" + String(format: "%02d", Int(left) % 60) + " left" : "window passed \(CFmt.span(-left)) ago")
                                .font(Type_.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(left <= 0 ? Palette.bad : (left < 600 ? Palette.warn : Palette.text2))
                        }
                    }
                    HStack(spacing: Space.s) {
                        Button("Copy post link") { UIPasteboard.general.string = s.post_url ?? ""; store.toaster.show("Copied") }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                        if let c = s.campaign_url, let u = URL(string: c) {
                            Link(destination: u) { Text("Open campaign") }.buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                        Spacer()
                        Button("Submitted") {
                            Task { if await store.markSubmitted(s.id) { store.toaster.show("Marked submitted", tone: .ok); await load() } }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
    }

    private func goLive(_ tap: [CClip]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Campaign clips - Go live")
            Text("Tap Go live only when you can submit within 30 minutes. It posts to every connected platform at once.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            ForEach(tap) { c in
                HStack(alignment: .top, spacing: Space.m) {
                    Button { watching = IdentifiedInt(id: c.id) } label: { ClipThumb(store: store, clipId: c.id, width: 54) }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(c.hook_text ?? c.heading).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        Text([c.campaign, CFmt.dur(c.duration)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                        HStack {
                            Button("Go live") { confirmLive = c }.buttonStyle(SecondaryButtonStyle(compact: true))
                            Button("Discard") {
                                Task { if await store.reject(c.id, reason: "discarded at go-live") { await load() } }
                            }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Space.s)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
        }
    }

    // the queue

    private func upNext(_ q: CQueue) -> some View {
        let shown = queueOpen ? q.queued : Array(q.queued.prefix(3))
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: q.queued.isEmpty ? "Queue" : "Queue (\(q.queued.count))")
            if q.queued.isEmpty { EmptyNote(text: "Empty. New clips join the queue by themselves once they pass the checks.") }
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
                queueRow(q, i, c)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if q.queued.count > 3 {
                Button {
                    withAnimation(Motion.standard) { queueOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(queueOpen ? "Show less" : "Show all \(q.queued.count) in the queue")
                        Image(systemName: "chevron.down").rotationEffect(.degrees(queueOpen ? 180 : 0))
                    }
                    .font(Type_.callout.weight(.medium)).frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.text2)
            }
        }
    }

    private func queueRow(_ q: CQueue, _ i: Int, _ c: CQueue.Queued) -> some View {
        let whenText: String = c.at.map { q.auto.on ? CFmt.slot($0) : "\(CFmt.slot($0)) once auto-posting is on" } ?? "No time left in the schedule"
        return HStack(spacing: Space.m) {
            Button { watching = IdentifiedInt(id: c.id) } label: { ClipThumb(store: store, clipId: c.id, width: 40) }
                .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(i + 1). \(c.heading)").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                if let t = c.title, !t.isEmpty, let h = c.hook_text, t != h {
                    Text("On screen: \(h)").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                }
                Text([whenText, CFmt.dur(c.duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button { watching = IdentifiedInt(id: c.id) } label: { Label("Watch", systemImage: "play") }
                Button { editing = IdentifiedInt(id: c.id) } label: { Label("Details", systemImage: "text.cursor") }
                if i > 0 { Button { act(c.id, "move", index: i - 1) } label: { Label("Up", systemImage: "arrow.up") } }
                if i < q.queued.count - 1 { Button { act(c.id, "move", index: i + 1) } label: { Label("Down", systemImage: "arrow.down") } }
                Divider()
                Button {
                    if postTargets.isEmpty { store.toaster.show("Switch on YouTube or Instagram first", tone: .warn) } else { confirmNow = c }
                } label: { Label("Post now", systemImage: "paperplane") }
                Button(role: .destructive) { confirmRemove = c } label: { Label("Remove", systemImage: "minus.circle") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text2)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
        }
        .padding(Space.s)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private func timed(_ title: String, _ rows: [CQueue.Timed], now: Bool, open: Binding<Bool>) -> some View {
        let shown = (now || open.wrappedValue) ? rows : Array(rows.prefix(3))
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            if !now { Text("Set times from Bounce and Post now. These go out on their own, separate from the queue below.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach(shown, id: \.self) { t in
                HStack(spacing: Space.m) {
                    Button { watching = IdentifiedInt(id: t.clip_id) } label: { ClipThumb(store: store, clipId: t.clip_id, width: 32) }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title ?? "Clip \(t.clip_id)").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(([now ? ((t.errors ?? []).isEmpty ? "Uploading" : "Retrying") : CFmt.slot(t.at)]
                                  + (t.platforms ?? []).map { CFmt.platform($0) }).joined(separator: " · "))
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                            if t.bounce == true { Pill(text: "Bounce") }
                        }
                        ForEach(t.errors ?? [], id: \.self) { e in Text(e).font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !now && rows.count > 3 {
                Button { withAnimation(Motion.standard) { open.wrappedValue.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(open.wrappedValue ? "Show less" : "Show all \(rows.count) scheduled")
                        Image(systemName: "chevron.down").rotationEffect(.degrees(open.wrappedValue ? 180 : 0))
                    }
                    .font(Type_.callout.weight(.medium)).frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain).foregroundStyle(Palette.text2)
            }
        }
    }

    private func recent(_ rows: [CQueue.Recent]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Recently posted")
            if rows.isEmpty { EmptyNote(text: "No posts yet.") }
            ForEach(rows) { r in
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.hook_text ?? "Post").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                        Text("\(CFmt.when(r.posted_at)) · \(CFmt.platform(r.platform))").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Text(r.views == nil ? "-" : "\(CFmt.full(r.views)) views").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                    if let s = r.url, let u = URL(string: s) {
                        Link(destination: u) { Image(systemName: "arrow.up.right").foregroundStyle(Palette.text3) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// Begin Posting (green) / Stop Posting (red): one button whose colour cross-fades with the state.
struct ClipsBurstButtonStyle: ButtonStyle {
    let on: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type_.callout.weight(.semibold))
            .foregroundStyle(enabled ? Palette.bg : Palette.text3)
            .padding(.horizontal, Space.m).frame(minHeight: 36)
            .background(enabled ? (on ? Palette.bad : Palette.ok) : Palette.surface3, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Motion.standard, value: on)
    }
}

/// "Before anything goes live": pick which queued clips a posting run sends, read each one's captions, then start.
struct ClipsBurstSheet: View {
    static let gaps: [(Int, String)] = [(0, "Back to back"), (5, "5 min"), (10, "10 min"), (15, "15 min"), (30, "30 min"), (60, "1 hour"), (120, "2 hours")]
    @ObservedObject var store: ClipsStore
    let prefs: CBurstPrefs
    let connected: [String: Bool]
    let started: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pv: CBurstPreview?
    @State private var error: String?
    @State private var picked: Set<Int> = []
    @State private var open: Set<Int> = []
    @State private var busy = false

    private var plats: [String] {
        ["youtube", "instagram", "facebook"].filter { k in
            let on: Bool = k == "youtube" ? (prefs.youtube ?? true) : (k == "instagram" ? (prefs.instagram ?? true) : (prefs.facebook ?? true))
            return on && (connected[k] ?? false)
        }
    }
    private var gap: Int { prefs.gap ?? 10 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let pv {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.m) {
                            header(pv)
                            ForEach(Array(pv.clips.enumerated()), id: \.element.id) { i, c in row(i, c) }
                        }
                        .padding(Space.l)
                    }
                    footer(pv)
                } else if let error {
                    Banner(tone: .bad, text: error).padding(Space.l)
                    Spacer()
                } else {
                    LoadingBlock(height: 220).padding(Space.l)
                    Spacer()
                }
            }
            .background(Palette.bg)
            .navigationTitle("Before anything goes live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .task {
                do {
                    let r = try await store.burstPreview(platforms: plats, gap: gap)
                    picked = Set(r.clips.filter { $0.lane != "world" }.map(\.id))
                    withAnimation(Motion.standard) { pv = r }
                } catch is CancellationError {} catch { self.error = error.localizedDescription }
            }
        }
    }

    private func lanes(_ pv: CBurstPreview) -> [(String, Int)] {
        var n: [String: Int] = [:]
        for c in pv.clips { n[c.lane ?? "unsorted", default: 0] += 1 }
        return n.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    private func header(_ pv: CBurstPreview) -> some View {
        let world = pv.clips.contains { $0.lane == "world" }
        return VStack(alignment: .leading, spacing: Space.s) {
            Text("\(pv.clips.count) clip\(pv.clips.count == 1 ? "" : "s") to \(plats.map { CFmt.platform($0) }.joined(separator: " and ")), \(gap > 0 ? "\(gap) min apart" : "back to back"), top first. Tap a clip to read its captions.\(world ? " World clips (other countries' politics) start unticked." : "")")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            FlowLayout(spacing: 6) {
                ClipsChip(text: "All", on: false) { picked = Set(pv.clips.map(\.id)) }
                ClipsChip(text: "None", on: false) { picked = [] }
                ClipsChip(text: "Next 5", on: false) { picked = Set(pv.clips.prefix(5).map(\.id)) }
                ClipsChip(text: "Next 10", on: false) { picked = Set(pv.clips.prefix(10).map(\.id)) }
                let ls = lanes(pv)
                ForEach(ls.indices, id: \.self) { li in
                    let l = ls[li]
                    let mine = pv.clips.filter { ($0.lane ?? "unsorted") == l.0 }.map(\.id)
                    let any = mine.contains { picked.contains($0) }
                    ClipsChip(text: "\(CFmt.lane(l.0)) \(l.1)", on: any) {
                        if any { picked.subtract(mine) } else { picked.formUnion(mine) }
                    }
                }
            }
        }
    }

    private func row(_ i: Int, _ c: CBurstPreview.Clip) -> some View {
        let on = picked.contains(c.id)
        let isOpen = open.contains(c.id)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                Button {
                    if on { picked.remove(c.id) } else { picked.insert(c.id) }
                } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                        .foregroundStyle(on ? Palette.ok : Palette.text3)
                }
                .buttonStyle(.plain)
                ClipThumb(store: store, clipId: c.id, width: 30)
                Button {
                    withAnimation(Motion.standard) { if isOpen { open.remove(c.id) } else { open.insert(c.id) } }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(i + 1). \(c.title ?? c.hook ?? "Clip")").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(isOpen ? 4 : 1)
                        Text([CFmt.lane(c.lane ?? "unsorted"), i == 0 ? "now" : "about " + CFmt.when(c.eta),
                              c.duration.map { "\(Int($0.rounded()))s" } ?? "", c.paid == true ? "paid label" : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if isOpen {
                ForEach(["youtube", "instagram"], id: \.self) { p in
                    if let t = c.texts?[p], !t.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Pill(text: CFmt.platform(p)); if p == "youtube" { Text(c.title ?? "").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text) } }
                            Text(t).font(Type_.caption).foregroundStyle(Palette.text2).textSelection(.enabled)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(Space.s)
        .background(on ? Palette.surface1 : Palette.surface1.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private func footer(_ pv: CBurstPreview) -> some View {
        let n = picked.count
        return HStack {
            Text("\(n) of \(pv.clips.count) ticked").font(Type_.caption).foregroundStyle(Palette.text3)
            Spacer()
            Button {
                busy = true
                let ids = pv.clips.map(\.id).filter { picked.contains($0) }
                Task {
                    if await store.burstStart(clips: ids, gap: gap, platforms: plats) {
                        store.toaster.show("Posting started", tone: .ok); started(); dismiss()
                    }
                    busy = false
                }
            } label: { Text("Post \(n) clip\(n == 1 ? "" : "s")").padding(.horizontal, Space.l) }
            .buttonStyle(ClipsBurstButtonStyle(on: false))
            .disabled(n == 0 || busy)
        }
        .padding(Space.l)
        .background(Palette.surface1)
    }
}

struct PostTimesSheet: View {
    @ObservedObject var store: ClipsStore
    let auto: CAuto
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var times: [String] = []
    @State private var adding = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var every = 3
    @State private var from = 9
    @State private var to = 21

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if times.isEmpty { Text("No times yet.").foregroundStyle(Palette.text3) }
                    ForEach(times, id: \.self) { t in Text(Self.label(t)).monospacedDigit() }
                        .onDelete { times.remove(atOffsets: $0) }
                } footer: { Text("Swipe left to remove a time. At most 24.") }
                Section {
                    DatePicker("New time", selection: $adding, displayedComponents: .hourAndMinute)
                    Button("Add") {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: adding)
                        let t = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
                        if !times.contains(t), times.count < 24 { times.append(t); times.sort(by: { Self.minutes($0) < Self.minutes($1) }) }
                    }
                }
                Section {
                    Picker("Every", selection: $every) { ForEach([1, 2, 3, 4, 6, 8], id: \.self) { Text("\($0) h").tag($0) } }
                    Picker("From", selection: $from) { ForEach(0..<24, id: \.self) { Text(Self.label(String(format: "%02d:00", $0))).tag($0) } }
                    Picker("To", selection: $to) { ForEach(0..<24, id: \.self) { Text(Self.label(String(format: "%02d:00", $0))).tag($0) } }
                    Button("Use these times") {
                        if to < from { store.toaster.show("The end time is before the start time", tone: .warn); return }
                        times = stride(from: from, through: to, by: every).map { String(format: "%02d:00", $0) }
                    }
                } header: { Text("Or") }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Post times")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            if await store.setAuto(["times": times]) != nil {
                                store.toaster.show("\(times.count) times set", tone: .ok); saved(); dismiss()
                            }
                        }
                    }
                    .disabled(times == auto.times)
                }
            }
            .onAppear { times = auto.times.sorted(by: { Self.minutes($0) < Self.minutes($1) }) }
        }
    }

    static func minutes(_ t: String) -> Int {
        let p = t.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : 0
    }
    static func label(_ t: String) -> String {
        let m = minutes(t), h = m / 60
        return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, m % 60, h < 12 ? "AM" : "PM")
    }
}

/// Post details: title / description / hashtags, saved without a re-render; shows what each platform gets.
struct ClipTextSheet: View {
    @ObservedObject var store: ClipsStore
    let clipId: Int
    var saved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: CClipText?
    @State private var title = ""
    @State private var caption = ""
    @State private var tags = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if let l = loaded {
                    Section {
                        Text(l.hook_text ?? "").foregroundStyle(Palette.text2)
                    } header: { Text("On-screen headline") } footer: {
                        Text("Burned into the video. Everything below is the post text and saves instantly.")
                    }
                    Section { TextField("Title", text: $title, axis: .vertical) } header: { Text("Title") } footer: { Text("\(title.count)/100") }
                    Section("Description") { TextField("Description", text: $caption, axis: .vertical).lineLimit(3...10) }
                    Section { TextField("business podcast money", text: $tags).textInputAutocapitalization(.never) } header: { Text("Hashtags") } footer: {
                        Text("In order of importance. Instagram and Facebook keep the first 5, YouTube 8.")
                    }
                    Section("What each platform gets") {
                        if (l.posts ?? []).isEmpty { Text("Nothing waiting to post; the text is saved on the clip.").foregroundStyle(Palette.text3) }
                        ForEach(Array((l.posts ?? []).enumerated()), id: \.offset) { _, p in
                            VStack(alignment: .leading, spacing: 4) {
                                Pill(text: CFmt.platform(p.platform))
                                Text(p.caption ?? "").font(Type_.caption).foregroundStyle(Palette.text2).textSelection(.enabled)
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Post details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await store.saveText(clipId, title: String(title.prefix(100)), caption: caption, hashtags: tags) != nil {
                                store.toaster.show("Saved. No re-render needed.", tone: .ok); saved(); dismiss()
                            }
                            saving = false
                        }
                    }
                    .disabled(loaded == nil || saving)
                }
            }
            .task {
                do {
                    let t = try await store.text(clipId)
                    loaded = t; title = t.title ?? ""; caption = t.caption ?? ""; tags = (t.hashtags ?? []).joined(separator: " ")
                } catch { store.report(error); dismiss() }
            }
        }
    }
}

// MARK: - Create

struct ClipsCreate: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @AppStorage("clips.createDraft") private var text = ""
    @State private var link = ""
    @State private var rows: [CRequest]?
    @State private var error: String?
    @State private var sending = false
    @State private var opened: CRequest?
    @FocusState private var focused: Bool
    /// Proposals already popped open this session (the web app opens a fresh one by itself, once).
    static var shown: Set<Int> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Card {
                    Text("Describe the clip you want. It finds the video and the exact moment, shows you, and makes it once you say so.")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    TextField("", text: $text, prompt: Text("There's a new video where someone says ... Make a clip of that part.").foregroundColor(Palette.text3), axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focused)
                        .foregroundStyle(Palette.text)
                        .padding(Space.m)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    ClipsField(placeholder: "Link (optional): YouTube, Twitch, Kick, X, TikTok, Instagram...", text: $link, keyboard: .URL)
                    Button { send() } label: { if sending { ProgressView().tint(Palette.bg) } else { Text("Find it") } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(sending || (text.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 && link.isEmpty))
                }
                if let error { Banner(tone: .bad, text: error) }
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel(text: "Your requests")
                    if let rows {
                        if rows.isEmpty { EmptyNote(text: "Nothing yet.") }
                        ForEach(rows) { r in RequestRow(r: r, open: { opened = r }, dismiss: { dismissReq(r) }, retry: { retry(r) }) }
                    } else if error == nil { LoadingBlock(height: 120) }
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Create a clip")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClipsMoreRoute.self) { ClipsMoreDestination(store: store, route: $0) }
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await load() }
        .task(id: store.stamp) { await load() }
        .onAppear { if rows == nil { rows = store.known("api/requests") } }
        .sheet(item: $opened) { r in ProposalSheet(store: store, request: r) { opened = nil; Task { await load() } } }
    }

    private func load() async {
        do {
            let r = try await store.requests()
            withAnimation(Motion.standard) { rows = r }
            error = nil
            if opened == nil, let ready = r.first(where: { $0.status == "proposed" && !Self.shown.contains($0.id) }) {
                Self.shown.insert(ready.id)
                opened = ready
            }
        }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func send() {
        sending = true
        Task {
            if await store.newRequest(text: text.trimmingCharacters(in: .whitespacesAndNewlines), url: link.trimmingCharacters(in: .whitespaces)) {
                text = ""; link = ""
                store.toaster.show("Researching. This page updates as it goes.", tone: .ok)
                await load()
            }
            sending = false
        }
    }

    private func dismissReq(_ r: CRequest) {
        Task { if await store.dismissRequest(r.id) { await load() } }
    }

    private func retry(_ r: CRequest) {
        text = r.text ?? ""; link = r.url ?? ""; focused = true
    }
}

struct RequestRow: View {
    let r: CRequest
    let open: () -> Void
    let dismiss: () -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\u{201C}\(r.text ?? "")\u{201D}").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(3)
                    if let u = r.url, !u.isEmpty { Text(u).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Pill(text: label, tone: tone)
            }
            detail
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    @ViewBuilder private var detail: some View {
        let p = r.result?.proposal
        if r.status == "new" || r.status == "researching" {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(r.stage ?? "Working").font(Type_.caption).foregroundStyle(Palette.text3) }
        } else if r.status == "failed" {
            Text(r.error ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
            HStack {
                Button("Try again with more detail", action: retry).buttonStyle(SecondaryButtonStyle(compact: true))
                Button("Dismiss", action: dismiss).buttonStyle(SecondaryButtonStyle(compact: true))
            }
        } else if let p {
            Text("\(p.video?.title ?? "") · \(p.video?.channel ?? "") · \(CFmt.clock(p.start))-\(CFmt.clock(p.end))")
                .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
            if r.status == "proposed" {
                HStack {
                    Button("See the proposal", action: open).buttonStyle(SecondaryButtonStyle(compact: true))
                    Button("Dismiss", action: dismiss).buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            if r.status == "confirmed" {
                if let c = r.clip {
                    if c.status == "review" {
                        NavigationLink(value: ClipsMoreRoute.review) { Text("Done: in Review").font(Type_.caption.weight(.semibold)) }
                    } else {
                        Text("Clip \(CFmt.status(c.status))").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                } else {
                    Text("Getting the footage (\(r.source_status ?? "queued"))").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
        }
    }

    private var label: String {
        switch r.status {
        case "new": return "Starting"
        case "researching": return "Researching"
        case "proposed": return "Ready for you"
        case "failed": return "Couldn't find it"
        case "confirmed": return "Making the clip"
        case "dismissed": return "Dismissed"
        default: return r.status.capitalized
        }
    }
    private var tone: Tone {
        switch r.status {
        case "proposed": return .info
        case "confirmed": return .ok
        case "failed": return .bad
        default: return .neutral
        }
    }
}

struct ProposalSheet: View {
    @ObservedObject var store: ClipsStore
    let request: CRequest
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var fix = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let p = request.result?.proposal {
                        video(p)
                        SectionLabel(text: "The clip")
                        Card {
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(CFmt.clock(p.start)) to \(CFmt.clock(p.end)) of the video").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                                Spacer()
                            }
                            Text("about \(Int((p.length ?? ((p.end ?? 0) - (p.start ?? 0))).rounded()))s, trimmed to a complete thought").font(Type_.caption).foregroundStyle(Palette.text3)
                            if let s = p.summary, !s.isEmpty { Text(s).font(Type_.callout).foregroundStyle(Palette.text2) }
                            if let q = p.quote, !q.isEmpty {
                                Text("\u{201C}\(q)\u{201D}").font(Type_.body.italic()).foregroundStyle(Palette.text)
                                    .padding(Space.m).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                            }
                            if let w = p.why_moment, !w.isEmpty { Text(w).font(Type_.caption).foregroundStyle(Palette.text3) }
                        }
                    }
                    if let alts = request.result?.alternatives, !alts.isEmpty {
                        SectionLabel(text: "Not it? Other matches")
                        Card {
                            ForEach(Array(alts.enumerated()), id: \.offset) { _, a in
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) { Pill(text: a.platform ?? "video"); Text(a.title ?? "").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2) }
                                        Text([a.channel, a.at.map { CFmt.ago($0) }].compactMap { $0 }.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3)
                                    }
                                    Spacer()
                                    Button("Use this one") { useAlt(a) }.buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        ClipsField(placeholder: "Not quite? Say what's off, e.g. it's the part where he talks about ...", text: $fix)
                        Button("Search again") { again() }.buttonStyle(SecondaryButtonStyle()).disabled(busy)
                    }
                    Button("Make this clip") { make() }.buttonStyle(PrimaryButtonStyle()).disabled(busy)
                }
                .padding(Space.l)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Palette.bg)
            .navigationTitle("Is this the one?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Later") { dismiss() } } }
        }
    }

    @ViewBuilder private func video(_ p: CRequest.Proposal) -> some View {
        if let v = p.video {
            Card {
                ZStack(alignment: .bottomTrailing) {
                    ClipsRemoteImage(url: v.thumb).frame(height: 190).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    Text(CFmt.clock(v.duration)).font(Type_.micro).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.7), in: Capsule()).padding(6)
                }
                HStack(spacing: 6) {
                    Pill(text: (v.platform ?? "") + ((v.kind ?? "link") != "link" ? " " + (v.kind ?? "") : ""))
                    Pill(text: "\(p.confidence ?? "?") confidence", tone: p.confidence == "high" ? .ok : (p.confidence == "low" ? .bad : .info))
                }
                if let s = v.url, let u = URL(string: s) {
                    Link(destination: u) { Text(v.title ?? "Video").font(Type_.headline).multilineTextAlignment(.leading) }
                } else {
                    Text(v.title ?? "Video").font(Type_.headline).foregroundStyle(Palette.text)
                }
                Text([v.channel, v.at.map { "posted " + CFmt.ago($0) }, v.views.map { "\(CFmt.full($0)) views" }].compactMap { $0 }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                if let w = p.why_video, !w.isEmpty { Text(w).font(Type_.caption).foregroundStyle(Palette.text2) }
            }
        }
    }

    private func make() {
        busy = true
        Task {
            if await store.confirmRequest(request.id) {
                store.toaster.show("Making it. It lands in Review or the posting queue when done.", tone: .ok)
                done()
            }
            busy = false
        }
    }
    private func useAlt(_ a: CRequest.Alt) {
        busy = true
        Task {
            if await store.newRequest(text: request.text ?? "", url: a.url), await store.dismissRequest(request.id) {
                store.toaster.show("Checking that one"); done()
            }
            busy = false
        }
    }
    private func again() {
        let f = fix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty else { store.toaster.show("Say what's off first", tone: .warn); return }
        busy = true
        Task {
            if await store.newRequest(text: (request.text ?? "") + "\n\nNot the first try: " + f, url: request.url ?? ""),
               await store.dismissRequest(request.id) {
                store.toaster.show("Searching again"); done()
            }
            busy = false
        }
    }
}
