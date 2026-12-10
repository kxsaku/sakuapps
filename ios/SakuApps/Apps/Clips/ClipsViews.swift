import AVKit
import Charts
import SwiftUI

enum ClipsTab: Hashable { case today, queue, create, bounce, more }

struct ClipsRoot: View {
    let goHome: () -> Void
    @StateObject private var store = ClipsStore()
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
                        case .setup: UnreachableView(appName: "SakuClips", message: "SakuClips has no password yet. Set one in the web app first.") { Task { await store.start() } }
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
        .task { await store.start() }
        .onChange(of: phase) { _, p in
            if p == .active {
                if store.gate.needsRetry { Task { await store.start() } }
                else if store.gate == .open { store.startPulse() }
            } else if p == .background { store.stopPulse() }
        }
        .onDisappear { store.stopPulse() }
    }
}

struct ClipsTabs: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @State private var tab: ClipsTab = .today
    @State private var morePath: [ClipsMoreRoute] = []
    @Environment(\.appAccent) private var accent

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { ClipsToday(store: store, goHome: goHome) }
                .tabItem { Label("Today", systemImage: "chart.line.uptrend.xyaxis") }.tag(ClipsTab.today)
            NavigationStack { ClipsQueue(store: store, goHome: goHome) }
                .tabItem { Label("Queue", systemImage: "list.bullet") }.tag(ClipsTab.queue)
            NavigationStack { ClipsCreate(store: store, goHome: goHome) }
                .tabItem { Label("Create", systemImage: "plus.square") }.tag(ClipsTab.create)
            NavigationStack { ClipsBounce(store: store, goHome: goHome) }
                .tabItem { Label("Bounce", systemImage: "arrow.2.squarepath") }.tag(ClipsTab.bounce)
            NavigationStack(path: $morePath) { ClipsMore(store: store, goHome: goHome) }
                .tabItem { Label("More", systemImage: "ellipsis") }.tag(ClipsTab.more)
        }
        .tint(accent)
        .onAppear {
            guard Demo.isOn, let s = Demo.screen else { return }
            switch s {
            case "clips.queue": tab = .queue
            case "clips.create": tab = .create
            case "clips.bounce": tab = .bounce
            case "clips.more": tab = .more
            case "clips.works": tab = .more; morePath = [.works]
            case "clips.sources": tab = .more; morePath = [.sources]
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
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Palette.surface3
            if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
        }
        .frame(width: width, height: width * 16 / 9)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: clipId) {
            let p = "media/thumb/\(clipId)"
            if let c = store.images.cached(p) { image = c; return }
            let i = await store.images.load(p)
            withAnimation(Motion.quick) { image = i }
        }
    }
}

struct ClipPlayerSheet: View {
    let store: ClipsStore
    let clipId: Int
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
        .onAppear { let p = store.player(clipId); player = p; p.play() }
        .onDisappear { player?.pause() }
    }
}

struct IdentifiedInt: Identifiable { let id: Int }

struct StatTile: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 24, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                .contentTransition(.numericText())
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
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
                Text([e.stage, CFmt.ago(e.at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Today

struct ClipsToday: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @State private var works: CWorks?
    @State private var confirmPause = false
    @State private var busy = false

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
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible())], spacing: Space.m) {
                        StatTile(label: "Posted, last 24 h", value: CFmt.n(o.numbers?.posted_24h))
                        StatTile(label: "Posted, last 7 days", value: CFmt.n(o.numbers?.posted_7d))
                        StatTile(label: "Views, all posts", value: CFmt.n(o.numbers?.views_total))
                        StatTile(label: "Clips made, 7 days", value: CFmt.n(o.numbers?.clips_made_7d))
                    }
                    ViewsCard(store: store)
                    pipelineCard(o)
                    if let waves = works?.breaking?.waves?.filter({ $0.status == "riding" || $0.status == "watching" }), !waves.isEmpty {
                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Breaking now")
                            ForEach(waves) { w in
                                Card {
                                    HStack {
                                        Text(w.title ?? "Story").font(Type_.headline).foregroundStyle(Palette.text)
                                        Spacer()
                                        Pill(text: w.status == "riding" ? "Riding" : "Watching", tone: w.status == "riding" ? .warn : .neutral)
                                    }
                                    if let s = w.summary { Text(s).font(Type_.callout).foregroundStyle(Palette.text2).lineLimit(3) }
                                }
                            }
                        }
                    }
                    if let held = o.actions?.held, held > 0 {
                        NavigationLink(value: ClipsMoreRoute.held) {
                            Banner(tone: .warn, text: "\(held) clip\(held == 1 ? "" : "s") held back by the quality check. They won't post.") {
                                Image(systemName: "chevron.right").foregroundStyle(Palette.text3)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if let ev = o.events, !ev.isEmpty {
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionLabel(text: "Activity")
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
        .navigationTitle("SakuClips")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClipsMoreRoute.self) { ClipsMoreDestination(store: store, route: $0) }
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await store.loadOverview(); works = try? await store.works() }
        .task(id: store.stamp) { works = try? await store.works() }
        .confirmationDialog(store.overview?.health?.paused == true ? "Start the pipeline again?" : "Pause the pipeline?",
                            isPresented: $confirmPause, titleVisibility: .visible) {
            if store.overview?.health?.paused == true {
                Button("Resume") { setPaused(false) }
            } else {
                Button("Pause everything", role: .destructive) { setPaused(true) }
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
                    Text(paused ? "Paused" : (workerOK ? "Running on its own" : "Worker not responding"))
                        .font(Type_.headline).foregroundStyle(paused ? Palette.warn : (workerOK ? Palette.text : Palette.bad))
                    if let c = o.pipeline?.current, let t = c.title, !paused {
                        Text("Working on: \(t)").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                    }
                }
                Spacer()
                Button(paused ? "Resume" : "Pause") { confirmPause = true }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(busy)
            }
            HStack(spacing: 6) {
                Pill(text: workerOK ? "Worker OK" : "Worker down", tone: workerOK ? .ok : .bad)
                Pill(text: h?.ai == true ? "Claude OK" : "Claude down", tone: h?.ai == true ? .ok : .bad)
                if let gb = h?.disk_free_gb { Pill(text: "NAS \(Int(gb)) GB free", tone: gb < 50 ? .warn : .neutral) }
                else { Pill(text: "NAS unreachable", tone: .bad) }
            }
        }
    }

    private func pipelineCard(_ o: COverview) -> some View {
        Card {
            SectionLabel(text: "Pipeline")
            HStack {
                pipe("Videos in line", o.pipeline?.queued, .sources)
                pipe("Rendering", o.pipeline?.rendering, .rendering)
                pipe("Waiting to post", o.pipeline?.scheduled, .scheduled)
            }
        }
    }

    private func pipe(_ label: String, _ n: Int?, _ r: ClipsMoreRoute) -> some View {
        NavigationLink(value: r) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.map(String.init) ?? "–").font(.system(size: 20, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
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
            if let d = data {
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
                if let top = d.top?.prefix(3), !top.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(top.enumerated()), id: \.offset) { _, t in
                            HStack {
                                Text(t.title ?? "Post").font(Type_.callout).foregroundStyle(Palette.text2).lineLimit(1)
                                Spacer()
                                Text("+\(CFmt.n(t.gain))").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text)
                            }
                        }
                    }
                }
            } else {
                Placeholder(height: 150)
            }
        }
        .task(id: "\(range)|\(store.stamp.isEmpty ? 0 : 1)") { data = try? await store.views(range) }
    }
}

// MARK: - Queue

struct ClipsQueue: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @State private var q: CQueue?
    @State private var error: String?
    @State private var confirmAuto: Bool?
    @State private var confirmNow: CQueue.Queued?
    @State private var confirmRemove: CQueue.Queued?
    @State private var editing: IdentifiedInt?
    @State private var watching: IdentifiedInt?
    @State private var timesOpen = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let error { Banner(tone: .bad, text: error) }
                if let q {
                    autoCard(q.auto)
                    if !q.sending.isEmpty { timed("Posting now", q.sending) }
                    upNext(q)
                    if !q.scheduled.isEmpty { timed("Set for a time", q.scheduled) }
                    recent(q.recent)
                } else if error == nil {
                    LoadingBlock(height: 140)
                    LoadingBlock(height: 220)
                }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Posting")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await load() }
        .task(id: store.stamp) { await load() }
        .sheet(item: $editing) { e in ClipTextSheet(store: store, clipId: e.id) }
        .sheet(item: $watching) { w in ClipPlayerSheet(store: store, clipId: w.id) }
        .sheet(isPresented: $timesOpen) {
            if let a = q?.auto { PostTimesSheet(store: store, auto: a) { q = nil; Task { await load() } } }
        }
        .confirmationDialog(confirmAuto == true ? "Turn auto-posting on?" : "Turn auto-posting off?",
                            isPresented: Binding(get: { confirmAuto != nil }, set: { if !$0 { confirmAuto = nil } }),
                            titleVisibility: .visible) {
            if confirmAuto == true {
                Button("Turn on") { setAuto(["on": true]) }
            } else {
                Button("Turn off", role: .destructive) { setAuto(["on": false]) }
            }
        } message: {
            Text(confirmAuto == true ? "Clips in the queue post publicly at the set times." :
                    "Nothing posts until you turn it back on. Scheduled clips go back into the queue.")
        }
        .confirmationDialog("Post this clip now?", isPresented: Binding(get: { confirmNow != nil }, set: { if !$0 { confirmNow = nil } }),
                            titleVisibility: .visible, presenting: confirmNow) { c in
            Button("Post now") { act(c.id, "now", ok: "Posting now") }
        } message: { c in
            Text("\"\(c.heading)\" goes public on \((c.platforms ?? []).map { CFmt.platform($0) }.joined(separator: ", ")) right away.")
        }
        .confirmationDialog("Take this clip out of the queue?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { c in
            Button("Remove from queue", role: .destructive) { act(c.id, "remove", ok: "Removed from the queue") }
        } message: { _ in Text("It won't be posted. Nothing already posted is touched.") }
    }

    private func load() async {
        do { let v = try await store.queue(); withAnimation(Motion.standard) { q = v }; error = nil }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func setAuto(_ body: [String: Any]) {
        Task { if await store.setAuto(body) != nil { await load() } }
    }

    private func act(_ clip: Int, _ action: String, index: Int? = nil, ok: String? = nil) {
        Task {
            if await store.queueAction(clip, action, index: index) {
                if let ok { store.toaster.show(ok, tone: .ok) }
                await load()
            }
        }
    }

    private func autoCard(_ a: CAuto) -> some View {
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return Card {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(a.on ? "Auto-posting is on" : "Auto-posting is off").font(Type_.headline)
                        .foregroundStyle(a.on ? Palette.text : Palette.warn)
                    if a.on, let n = a.next { Text("Next post \(CFmt.when(n))").font(Type_.caption).foregroundStyle(Palette.text3) }
                }
                Spacer()
                Toggle("", isOn: Binding(get: { a.on }, set: { confirmAuto = $0 })).labelsHidden()
            }
            HStack(spacing: 6) {
                ForEach(["youtube", "instagram", "facebook"], id: \.self) { p in
                    let connected = a.connected[p] ?? false
                    let on = a.platforms[p] ?? false
                    Button {
                        var pl = a.platforms; pl[p] = !on
                        setAuto(["platforms": pl])
                    } label: {
                        Pill(text: CFmt.platform(p) + (connected ? "" : " (not connected)"), tone: on && connected ? .ok : .neutral)
                    }
                    .buttonStyle(.plain)
                    .disabled(!connected)
                }
            }
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { d in
                    let on = a.days.contains(d)
                    Button {
                        var ds = Set(a.days); if on { ds.remove(d) } else { ds.insert(d) }
                        setAuto(["days": ds.sorted()])
                    } label: {
                        Text(days[d]).font(Type_.micro).frame(maxWidth: .infinity, minHeight: 28)
                            .foregroundStyle(on ? Palette.text : Palette.text3)
                            .background(on ? Palette.surface3 : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
            Button { timesOpen = true } label: {
                HStack {
                    Text("\(a.times.count) post time\(a.times.count == 1 ? "" : "s") a day").font(Type_.callout).foregroundStyle(Palette.text2)
                    Spacer()
                    Text("Edit").font(Type_.callout)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func upNext(_ q: CQueue) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Up next (\(q.queued.count))")
            if q.queued.isEmpty { EmptyNote(text: "The queue is empty. New clips join it as they're made.") }
            ForEach(Array(q.queued.enumerated()), id: \.element.id) { i, c in
                HStack(spacing: Space.m) {
                    Button { watching = IdentifiedInt(id: c.id) } label: { ClipThumb(store: store, clipId: c.id, width: 40) }
                        .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.heading).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                        Text([c.at.map { CFmt.when($0) }, CFmt.dur(c.duration)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Menu {
                        Button { watching = IdentifiedInt(id: c.id) } label: { Label("Watch", systemImage: "play") }
                        Button { editing = IdentifiedInt(id: c.id) } label: { Label("Title and caption", systemImage: "text.cursor") }
                        if i > 0 { Button { act(c.id, "move", index: i - 1) } label: { Label("Move up", systemImage: "arrow.up") } }
                        if i < q.queued.count - 1 { Button { act(c.id, "move", index: i + 1) } label: { Label("Move down", systemImage: "arrow.down") } }
                        Divider()
                        Button { confirmNow = c } label: { Label("Post now", systemImage: "paperplane") }
                        Button(role: .destructive) { confirmRemove = c } label: { Label("Remove from queue", systemImage: "minus.circle") }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text2)
                            .frame(width: 40, height: 40).contentShape(Rectangle())
                    }
                }
                .padding(Space.s)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
        }
    }

    private func timed(_ title: String, _ rows: [CQueue.Timed]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            ForEach(rows, id: \.self) { t in
                HStack(spacing: Space.m) {
                    ClipThumb(store: store, clipId: t.clip_id, width: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title ?? "Clip \(t.clip_id)").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                        Text(([t.at.map { CFmt.when($0) }] + (t.platforms ?? []).map { Optional(CFmt.platform($0)) }).compactMap { $0 }.joined(separator: " · "))
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                        ForEach(t.errors ?? [], id: \.self) { e in Text(e).font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func recent(_ rows: [CQueue.Recent]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Recently posted")
            ForEach(rows) { r in
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.hook_text ?? "Post").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                        Text("\(CFmt.platform(r.platform)) · \(CFmt.ago(r.posted_at))").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Text("\(CFmt.n(r.views)) views").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                    if let s = r.url, let u = URL(string: s) {
                        Link(destination: u) { Image(systemName: "arrow.up.right").foregroundStyle(Palette.text3) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

struct PostTimesSheet: View {
    @ObservedObject var store: ClipsStore
    let auto: CAuto
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var times: [String] = []
    @State private var adding = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(times, id: \.self) { t in Text(label(t)).monospacedDigit() }
                        .onDelete { times.remove(atOffsets: $0) }
                } footer: { Text("Pacific time. Swipe left to remove a time. At most 24.") }
                Section {
                    DatePicker("New time", selection: $adding, displayedComponents: .hourAndMinute)
                    Button("Add this time") {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: adding)
                        let t = String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
                        if !times.contains(t), times.count < 24 { times.append(t); times.sort(by: { minutes($0) < minutes($1) }) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Post times")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { Task { if await store.setAuto(["times": times]) != nil { saved(); dismiss() } } }
                        .disabled(times.isEmpty || times == auto.times)
                }
            }
            .onAppear { times = auto.times.sorted(by: { minutes($0) < minutes($1) }) }
        }
    }

    private func minutes(_ t: String) -> Int {
        let p = t.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : 0
    }
    private func label(_ t: String) -> String {
        let m = minutes(t), h = m / 60
        return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, m % 60, h < 12 ? "AM" : "PM")
    }
}

struct ClipTextSheet: View {
    @ObservedObject var store: ClipsStore
    let clipId: Int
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
                    if let h = l.hook_text, !h.isEmpty {
                        Section("On-screen hook") { Text(h).foregroundStyle(Palette.text2) }
                    }
                    Section { TextField("Title", text: $title, axis: .vertical) } header: { Text("Title") } footer: { Text("\(title.count)/100") }
                    Section("Description") { TextField("Description", text: $caption, axis: .vertical).lineLimit(3...10) }
                    Section { TextField("tag another_tag", text: $tags) } header: { Text("Hashtags") } footer: {
                        Text("Up to 12, separated by spaces. Edited fields stay as you wrote them; the AI won't rewrite them.")
                    }
                } else {
                    ProgressView()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Title and caption")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await store.saveText(clipId, title: String(title.prefix(100)), caption: caption, hashtags: tags) != nil {
                                store.toaster.show("Saved", tone: .ok); dismiss()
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
    @State private var text = ""
    @State private var link = ""
    @State private var rows: [CRequest]?
    @State private var error: String?
    @State private var sending = false
    @State private var opened: CRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Card {
                    Text("Describe a moment, or paste a video link. SakuClips finds the video and the exact part, then shows you what it found.")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    TextField("", text: $text, prompt: Text("e.g. the bit where he explains compound interest").foregroundColor(Palette.text3), axis: .vertical)
                        .lineLimit(2...5)
                        .foregroundStyle(Palette.text)
                        .padding(Space.m)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    TextField("", text: $link, prompt: Text("Link (optional)").foregroundColor(Palette.text3))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .foregroundStyle(Palette.text)
                        .padding(Space.m)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    Button { send() } label: { if sending { ProgressView().tint(Palette.bg) } else { Text("Find it") } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(sending || (text.trimmingCharacters(in: .whitespaces).count < 4 && link.isEmpty))
                }
                if let error { Banner(tone: .bad, text: error) }
                if let rows {
                    if rows.isEmpty { EmptyNote(text: "Nothing asked for yet.") }
                    ForEach(rows) { r in
                        Button { if r.status == "proposed" { opened = r } } label: { RequestRow(r: r) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Create a clip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await load() }
        .task(id: store.stamp) { await load() }
        .sheet(item: $opened) { r in ProposalSheet(store: store, request: r) { opened = nil; Task { await load() } } }
    }

    private func load() async {
        do { let r = try await store.requests(); withAnimation(Motion.standard) { rows = r }; error = nil }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func send() {
        sending = true
        Task {
            if await store.newRequest(text: text.trimmingCharacters(in: .whitespacesAndNewlines), url: link.trimmingCharacters(in: .whitespaces)) {
                text = ""; link = ""
                store.toaster.show("Looking for it. This takes a minute or two.", tone: .ok)
                await load()
            }
            sending = false
        }
    }
}

struct RequestRow: View {
    let r: CRequest
    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text(r.text?.isEmpty == false ? r.text! : (r.url ?? "Request")).font(Type_.callout.weight(.medium))
                    .foregroundStyle(Palette.text).lineLimit(2)
                if let e = r.error, r.status == "failed" { Text(e).font(Type_.caption).foregroundStyle(Palette.bad).lineLimit(2) }
                else if let s = r.stage, r.status == "researching" || r.status == "new" { Text(s).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1) }
                else if let c = r.clip { Text("Clip: \(c.status ?? "")").font(Type_.caption).foregroundStyle(Palette.text3) }
                Text(CFmt.ago(r.at)).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Pill(text: label, tone: tone)
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }
    private var label: String {
        switch r.status {
        case "new", "researching": return "Searching"
        case "proposed": return "Found it"
        case "confirmed": return "Making it"
        case "failed": return "Not found"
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
    @State private var confirm = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let p = request.result?.proposal {
                        if let v = p.video {
                            Card {
                                if let t = v.thumb, let u = URL(string: t) {
                                    AsyncImage(url: u) { i in i.resizable().scaledToFill() } placeholder: { Palette.surface3 }
                                        .frame(height: 180).frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                                }
                                Text(v.title ?? "Video").font(Type_.headline).foregroundStyle(Palette.text)
                                Text([v.channel, v.views.map { "\(CFmt.n($0)) views" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                                if let s = p.start, let e = p.end {
                                    Text("Moment \(CFmt.dur(s)) to \(CFmt.dur(e))").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text2)
                                }
                            }
                        }
                        if let c = p.confidence { Pill(text: "\(c.capitalized) confidence", tone: c == "high" ? .ok : (c == "low" ? .warn : .neutral)) }
                        if let q = p.quote, !q.isEmpty {
                            Text("\u{201C}\(q)\u{201D}").font(Type_.body.italic()).foregroundStyle(Palette.text)
                        }
                        if let s = p.summary { Text(s).font(Type_.callout).foregroundStyle(Palette.text2) }
                        if let w = p.why_moment { Text(w).font(Type_.callout).foregroundStyle(Palette.text3) }
                    }
                    Button("Make this clip") { confirm = true }.buttonStyle(PrimaryButtonStyle()).disabled(busy)
                    Button("Not this one") {
                        busy = true
                        Task { await store.dismissRequest(request.id); busy = false; done() }
                    }
                    .buttonStyle(SecondaryButtonStyle()).disabled(busy)
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle("What it found")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            .confirmationDialog("Make this clip?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Make it") {
                    busy = true
                    Task {
                        if await store.confirmRequest(request.id) {
                            store.toaster.show("Making it. It joins the posting queue when it's ready.", tone: .ok)
                        }
                        busy = false; done()
                    }
                }
            } message: {
                Text("Review is off, so the finished clip is posted automatically at the next free slot.")
            }
        }
    }
}
