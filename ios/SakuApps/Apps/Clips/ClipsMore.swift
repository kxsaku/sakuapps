import SwiftUI

enum ClipsMoreRoute: Hashable { case held, log, sources, rendering, scheduled, works, direct, insights, setup, notes, creators }

struct ClipsMoreDestination: View {
    @ObservedObject var store: ClipsStore
    let route: ClipsMoreRoute
    var body: some View {
        switch route {
        case .held: HeldClips(store: store)
        case .log: ClipsLog(store: store)
        case .sources, .creators: ClipsSources(store: store, startOnCreators: route == .creators)
        case .rendering: PipelineList(store: store, kind: "rendering", title: "Rendering")
        case .scheduled: PipelineList(store: store, kind: "scheduled", title: "Waiting to post")
        case .works: WhatWorks(store: store)
        case .direct: DirectIt(store: store)
        case .insights: ClipsInsights(store: store)
        case .setup: ClipsSetup(store: store)
        case .notes: ClipsNotes(store: store)
        }
    }
}

struct ClipsMore: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    var body: some View {
        List {
            Section("Steer it") {
                row("Direct it", "Tell it what to change, in plain words", "text.bubble", .direct)
                row("What works", "Winners, duds, breaking news", "chart.bar", .works)
                row("Standing notes", "What the AI always keeps in mind", "note.text", .notes)
            }
            Section("Watch it") {
                row("Posted", "Per platform, last 7 or 30 days", "square.grid.2x2", .insights)
                row("Sources", "Creators and the videos in line", "tray.full", .sources)
                row("Held by quality check", "Clips that won't post", "hand.raised", .held)
                row("Activity log", "Everything it did, warnings first", "list.bullet.rectangle", .log)
            }
            Section("Setup") {
                row("Accounts and alerts", "YouTube, Instagram, Facebook", "person.2", .setup)
            }
            Section {
                Button("Sign out", role: .destructive) { Task { await store.signOut() } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle("More")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClipsMoreRoute.self) { ClipsMoreDestination(store: store, route: $0) }
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
    }

    private func row(_ title: String, _ sub: String, _ icon: String, _ r: ClipsMoreRoute) -> some View {
        NavigationLink(value: r) {
            HStack(spacing: Space.m) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(Palette.text2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Type_.body).foregroundStyle(Palette.text)
                    Text(sub).font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
        }
    }
}

// MARK: - Bounce

struct ClipsBounce: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @State private var section = 0
    @State private var data: CBounce?
    @State private var error: String?
    @AppStorage("clips.bounceHours") private var hours = 72
    @State private var confirmOn = false
    @State private var confirmRemove: CBounce.Account?
    @State private var addOpen = false
    @State private var addText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Picker("", selection: $section) { Text("Standouts").tag(0); Text("Pages").tag(1); Text("Auto-repost").tag(2) }
                    .pickerStyle(.segmented)
                if let error { Banner(tone: .bad, text: error) }
                if let d = data {
                    switch section {
                    case 0: posts(d)
                    case 1: pages(d)
                    default: auto(d)
                    }
                } else if error == nil { LoadingBlock(height: 220) }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Bounce")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await load() }
        .task(id: "\(hours)|\(store.stamp)") { await load() }
        .confirmationDialog("Turn auto-repost on?", isPresented: $confirmOn, titleVisibility: .visible) {
            Button("Turn on") { setAuto(["on": true]) }
        } message: { Text("Standout posts from your tracked pages are reposted publicly on their own, up to the daily limit.") }
        .confirmationDialog("Stop tracking this page?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { a in
            Button("Stop tracking @\(a.username ?? "")", role: .destructive) {
                Task { if await store.bounceRemove(a.id) { await load() } }
            }
        }
        .alert("Track pages", isPresented: $addOpen) {
            TextField("Links or @names", text: $addText).textInputAutocapitalization(.never)
            Button("Add") {
                let t = addText; addText = ""
                Task {
                    store.toaster.show("Reading the pages…")
                    if await store.bounceAdd(t) { store.toaster.show("Added", tone: .ok); await load() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Instagram pages whose standout posts can be reposted. Separate several with spaces.") }
    }

    private func load() async {
        do { let d = try await store.bounce(hours: hours, show: "best"); withAnimation(Motion.standard) { data = d }; error = nil }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func setAuto(_ body: [String: Any]) {
        Task { if await store.bounceAuto(body) != nil { await load() } }
    }

    @ViewBuilder private func posts(_ d: CBounce) -> some View {
        Picker("Window", selection: $hours) {
            Text("24 h").tag(24); Text("3 days").tag(72); Text("7 days").tag(168); Text("14 days").tag(336)
        }
        .pickerStyle(.segmented)
        let list = d.posts.filter { $0.status != "dismissed" }
        if list.isEmpty { EmptyNote(text: "No standout posts in this window.") }
        ForEach(list) { p in
            HStack(alignment: .top, spacing: Space.m) {
                AsyncImage(url: p.thumb.flatMap { URL(string: $0) }) { i in i.resizable().scaledToFill() } placeholder: { Palette.surface3 }
                    .frame(width: 64, height: 86).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("@\(p.username ?? "")").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        if let x = p.outlier { Pill(text: String(format: "%.1f×", x), tone: x >= 3 ? .ok : .neutral) }
                    }
                    Text("\(CFmt.n(p.views)) views · \(CFmt.ago(p.posted_at))").font(Type_.caption).foregroundStyle(Palette.text3)
                    if let c = p.caption, !c.isEmpty { Text(c).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(2) }
                    if let s = p.post_state {
                        Pill(text: s == "posted" ? "Reposted" : (s == "scheduled" ? "Scheduled \(CFmt.when(p.post_at))" : "In queue"),
                             tone: s == "posted" ? .ok : .info)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    if let s = p.permalink, let u = URL(string: s) { Link(destination: u) { Label("Open on Instagram", systemImage: "arrow.up.right") } }
                    if p.status == "new" || p.status == "failed" {
                        Button { Task { if await store.bounceDismiss(p.id) { await load() } } } label: { Label("Hide", systemImage: "eye.slash") }
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Palette.text2).frame(width: 36, height: 36).contentShape(Rectangle())
                }
            }
            .padding(Space.s)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        }
    }

    @ViewBuilder private func pages(_ d: CBounce) -> some View {
        Button("Track more pages") { addOpen = true }.buttonStyle(SecondaryButtonStyle())
        ForEach(d.accounts) { a in
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("@\(a.username ?? "")").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    Text("\(CFmt.n(a.followers)) followers · usually \(CFmt.n(a.normal_views.map { Int($0) })) views")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    if let e = a.error, !e.isEmpty { Text(e).font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Button {
                        Task { if await store.bounceCredit(a.id, !(a.credit?.value ?? false)) { await load() } }
                    } label: { Label(a.credit?.value == true ? "Stop crediting" : "Credit this page", systemImage: "at") }
                    Button(role: .destructive) { confirmRemove = a } label: { Label("Stop tracking", systemImage: "minus.circle") }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Palette.text2).frame(width: 36, height: 36).contentShape(Rectangle())
                }
            }
            .padding(Space.m)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        }
    }

    @ViewBuilder private func auto(_ d: CBounce) -> some View {
        let a = d.auto ?? CBounce.Auto(on: false, window: 72, per_day: 10)
        Card {
            HStack {
                Text(a.on ? "Auto-repost is on" : "Auto-repost is off").font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                Toggle("", isOn: Binding(get: { a.on }, set: { on in if on { confirmOn = true } else { setAuto(["on": false]) } })).labelsHidden()
            }
            Picker("Look back", selection: Binding(get: { a.window ?? 72 }, set: { setAuto(["window": $0]) })) {
                Text("24 h").tag(24); Text("3 days").tag(72); Text("7 days").tag(168); Text("14 days").tag(336)
            }
            .pickerStyle(.segmented)
            Stepper(value: Binding(get: { a.per_day ?? 10 }, set: { setAuto(["per_day": $0]) }), in: 1...20) {
                Text("\(a.per_day ?? 10) reposts a day").font(Type_.callout).foregroundStyle(Palette.text2)
            }
        }
        if let up = d.upcoming, !up.isEmpty {
            SectionLabel(text: "Coming up")
            ForEach(up) { u in
                HStack {
                    Text("@\(u.username ?? "")").font(Type_.callout).foregroundStyle(Palette.text)
                    Spacer()
                    Text(CFmt.when(u.auto_at)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
            }
        }
    }
}

// MARK: - Held by QA (read only)

struct HeldClips: View {
    @ObservedObject var store: ClipsStore
    @State private var rows: [CClip]?
    @State private var error: String?
    @State private var watching: IdentifiedInt?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("The quality check stopped these. They stay unposted; nothing here needs you.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if let error { Banner(tone: .bad, text: error) }
                ForEach(rows ?? []) { c in
                    Button { watching = IdentifiedInt(id: c.id) } label: {
                        HStack(alignment: .top, spacing: Space.m) {
                            ClipThumb(store: store, clipId: c.id, width: 44)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(c.heading).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                                if let n = c.status_note ?? c.keep_note { Text(n).font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(3) }
                                Text(CFmt.ago(c.updated_at)).font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if rows == nil && error == nil { LoadingBlock() }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Held back")
        .navigationBarTitleDisplayMode(.inline)
        .task { do { rows = try await store.held() } catch { self.error = error.localizedDescription } }
        .sheet(item: $watching) { w in ClipPlayerSheet(store: store, clipId: w.id) }
    }
}

// MARK: - Log

struct ClipsLog: View {
    @ObservedObject var store: ClipsStore
    @State private var level = "all"
    @State private var rows: [CEvent]?
    @State private var error: String?
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.m) {
                Picker("", selection: $level) { Text("All").tag("all"); Text("Warnings").tag("warn"); Text("Errors").tag("error") }
                    .pickerStyle(.segmented)
                if let error { Banner(tone: .bad, text: error) }
                ForEach(rows ?? []) { EventRow(e: $0) }
                if rows == nil && error == nil { LoadingBlock() }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: level) {
            do { rows = try await store.events(level == "all" ? nil : level); error = nil }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Pipeline lists

struct PipelineList: View {
    @ObservedObject var store: ClipsStore
    let kind: String
    let title: String
    @State private var rows: [CSource]?
    @State private var error: String?
    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Palette.bad) }
            ForEach(rows ?? []) { r in
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.title ?? "Item \(r.id)").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                    Text([r.status, r.lane, r.at.map { CFmt.when($0) }].compactMap { $0 }.joined(separator: " · "))
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            if rows?.isEmpty == true { Text("Nothing here right now.").foregroundStyle(Palette.text3) }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if rows == nil && error == nil { ProgressView() } }
        .task { do { rows = try await store.pipeline(kind) } catch { self.error = error.localizedDescription } }
    }
}

// MARK: - Sources

struct ClipsSources: View {
    @ObservedObject var store: ClipsStore
    var startOnCreators = true
    @State private var tab = 0
    @State private var creators: [CCreator]?
    @State private var sources: [CSourceRow]?
    @State private var error: String?
    @State private var addCreatorOpen = false
    @State private var addVideoOpen = false
    @State private var url = ""
    @State private var kind = "podcast"
    @State private var blockAsk: CCreator?
    @State private var blockReason = ""

    var body: some View {
        List {
            Picker("", selection: $tab) { Text("Creators").tag(0); Text("Videos").tag(1) }
                .pickerStyle(.segmented).listRowBackground(Color.clear)
            if let error { Text(error).foregroundStyle(Palette.bad) }
            if tab == 0 {
                Button("Add a creator") { url = ""; addCreatorOpen = true }
                ForEach(creators ?? []) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(c.name ?? c.url ?? "Creator").font(Type_.callout).foregroundStyle(Palette.text)
                            Text([c.kind, c.sources.map { "\($0) videos" }, c.views.map { "\(CFmt.n($0)) views" }].compactMap { $0 }
                                .joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        Spacer()
                        Menu {
                            if c.status != "active" { Button("Use this creator") { setCreator(c, "active") } }
                            if c.status != "paused" { Button("Pause") { setCreator(c, "paused") } }
                            if c.status != "blocked" { Button("Block", role: .destructive) { blockReason = ""; blockAsk = c } }
                        } label: {
                            Pill(text: (c.status ?? "").capitalized, tone: c.status == "active" ? .ok : (c.status == "blocked" ? .bad : .neutral))
                        }
                    }
                }
            } else {
                Button("Queue a video") { url = ""; addVideoOpen = true }
                ForEach(sources ?? []) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title ?? s.url ?? "Video").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                        Text([s.status, s.creator, s.clips.map { "\($0) clips" }, CFmt.ago(s.updated_at)].compactMap { $0 }
                            .joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3)
                        if let e = s.stage_error, !e.isEmpty { Text(e).font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(2) }
                    }
                    .swipeActions {
                        if s.status == "failed" { Button("Retry") { act(s, "retry") }.tint(Palette.info) }
                        if ["queued", "failed", "fetched", "transcribed"].contains(s.status ?? "") {
                            Button("Skip") { act(s, "skip") }.tint(Palette.text3)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { tab = startOnCreators ? 0 : 1 }
        .task(id: store.stamp) { await load() }
        .refreshable { await load() }
        .alert("Add a creator", isPresented: $addCreatorOpen) {
            TextField("Channel link", text: $url).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("Podcast") { kind = "podcast"; addCreator() }
            Button("Streamer") { kind = "streamer"; addCreator() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Their new videos are clipped and posted automatically.") }
        .alert("Queue a video", isPresented: $addVideoOpen) {
            TextField("Video link", text: $url).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("Queue it") {
                let u = url
                Task {
                    do { try await store.api.raw("POST", "api/sources", json: ["url": u]); store.toaster.show("Queued", tone: .ok); await load() }
                    catch { store.report(error) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It's clipped and the clips are posted automatically.") }
        .alert("Block this creator?", isPresented: Binding(get: { blockAsk != nil }, set: { if !$0 { blockAsk = nil } }), presenting: blockAsk) { c in
            TextField("Why (optional)", text: $blockReason)
            Button("Block", role: .destructive) { setCreator(c, "blocked", reason: blockReason) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Their videos waiting in line are skipped too.") }
    }

    private func load() async {
        do {
            async let c = store.creators()
            async let s = store.sources()
            let (cc, ss) = try await (c, s)
            creators = cc; sources = ss; error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
    private func setCreator(_ c: CCreator, _ status: String, reason: String? = nil) {
        Task { if await store.setCreator(c.id, status: status, reason: reason) { await load() } }
    }
    private func addCreator() {
        let u = url, k = kind
        Task {
            store.toaster.show("Reading the channel…")
            if await store.addCreator(u, kind: k) { store.toaster.show("Added", tone: .ok); await load() }
        }
    }
    private func act(_ s: CSourceRow, _ a: String) {
        Task { if await store.sourceAction(s.id, a) { await load() } }
    }
}

// MARK: - What works

struct WhatWorks: View {
    @ObservedObject var store: ClipsStore
    @State private var w: CWorks?
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let error { Banner(tone: .bad, text: error) }
                if let w {
                    if let p = w.perf {
                        Text("Learned from \(p.n ?? 0) posts. It shifts production toward what wins, on each platform.")
                            .font(Type_.callout).foregroundStyle(Palette.text2)
                        list("Working", p.winners ?? [], .ok)
                        list("Not working", p.duds ?? [], .bad)
                        if let alloc = p.alloc, !alloc.isEmpty {
                            Card {
                                SectionLabel(text: "Where new clips come from")
                                ForEach(alloc.sorted(by: { $0.value > $1.value }), id: \.key) { item in
                                    let k = item.key, v = item.value
                                    HStack {
                                        Text(k.capitalized).font(Type_.callout).foregroundStyle(Palette.text2).frame(width: 110, alignment: .leading)
                                        GeometryReader { g in Capsule().fill(Palette.info).frame(width: max(3, g.size.width * v)) }.frame(height: 6)
                                        Text("\(Int((v * 100).rounded()))%").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                                            .frame(width: 40, alignment: .trailing)
                                    }
                                }
                            }
                        }
                    }
                    if let waves = w.breaking?.waves, !waves.isEmpty {
                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel(text: "Breaking news")
                            ForEach(waves.prefix(8)) { wave in
                                HStack {
                                    Text(wave.title ?? "Story").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                                    Spacer()
                                    Text(wave.status ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                            }
                        }
                    }
                } else if error == nil { LoadingBlock(height: 200) }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("What works")
        .navigationBarTitleDisplayMode(.inline)
        .task { do { w = try await store.works() } catch { self.error = error.localizedDescription } }
    }

    private func list(_ title: String, _ items: [CWorks.Item], _ tone: Tone) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            if items.isEmpty { EmptyNote(text: "Not enough data yet.") }
            ForEach(items.prefix(6), id: \.self) { i in
                HStack {
                    Text(i.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    if let x = i.x { Text(String(format: "%.1f× typical", x)).font(Type_.caption.monospacedDigit()).foregroundStyle(tone.color) }
                }
            }
        }
    }
}

// MARK: - Direct it

struct DirectIt: View {
    @ObservedObject var store: ClipsStore
    @State private var text = ""
    @State private var rows: [CDirection]?
    @State private var sending = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Card {
                    Text("Say what you want changed. The AI adjusts its own settings and replies; anything that needs new code is flagged.")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    TextField("", text: $text, prompt: Text("e.g. fewer gaming clips, more finance").foregroundColor(Palette.text3), axis: .vertical)
                        .lineLimit(2...6).foregroundStyle(Palette.text)
                        .padding(Space.m).background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    Button { send() } label: { if sending { ProgressView().tint(Palette.bg) } else { Text("Send") } }
                        .buttonStyle(PrimaryButtonStyle()).disabled(sending || text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(rows ?? []) { d in
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack {
                            Text(CFmt.ago(d.at)).font(Type_.caption).foregroundStyle(Palette.text3)
                            Spacer()
                            Pill(text: d.status == "pending" ? "Working on it" : (d.status == "needs_dev" ? "Needs new code" : "Done"),
                                 tone: d.status == "pending" ? .info : (d.status == "needs_dev" ? .warn : .ok))
                        }
                        Text(d.text).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        if let r = d.reply, !r.isEmpty { Text(r).font(Type_.callout).foregroundStyle(Palette.text2) }
                        ForEach(d.actions?.changed ?? [], id: \.self) { c in
                            Text("• \(c)").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                    .padding(Space.m)
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Direct it")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: store.stamp) {
            rows = try? await store.directions()
        }
    }
    private func send() {
        sending = true
        Task {
            if await store.direct(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                text = ""; rows = try? await store.directions()
            }
            sending = false
        }
    }
}

// MARK: - Insights (posted)

struct ClipsInsights: View {
    @ObservedObject var store: ClipsStore
    @State private var range = "7d"
    @State private var d: CPosted?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Picker("", selection: $range) { Text("24 h").tag("24h"); Text("7 days").tag("7d"); Text("30 days").tag("30d"); Text("All").tag("all") }
                    .pickerStyle(.segmented)
                if let d {
                    ForEach(["youtube", "instagram", "facebook"], id: \.self) { p in
                        let t = d.platforms?[p]
                        Card {
                            Text(CFmt.platform(p)).font(Type_.headline).foregroundStyle(Palette.text)
                            HStack {
                                StatTile(label: "Posts", value: CFmt.n(t?.count ?? 0))
                                StatTile(label: "Views", value: CFmt.n(t?.views ?? 0))
                                StatTile(label: "Likes", value: CFmt.n(t?.likes ?? 0))
                            }
                        }
                    }
                    SectionLabel(text: "Best posts")
                    ForEach(d.posts.sorted(by: { ($0.views ?? 0) > ($1.views ?? 0) }).prefix(15)) { p in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title ?? p.hook_text ?? "Post").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                                Text("\(CFmt.platform(p.platform)) · \(CFmt.ago(p.posted_at))").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer()
                            Text(CFmt.n(p.views)).font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text2)
                            if let s = p.url, let u = URL(string: s) { Link(destination: u) { Image(systemName: "arrow.up.right").foregroundStyle(Palette.text3) } }
                        }
                    }
                } else { LoadingBlock(height: 200) }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Posted")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: range) { d = try? await store.posted(range) }
    }
}

// MARK: - Notes

struct ClipsNotes: View {
    @ObservedObject var store: ClipsStore
    @State private var notes = ""
    @State private var loaded = false
    @State private var saving = false
    var body: some View {
        Form {
            Section {
                TextField("", text: $notes, axis: .vertical).lineLimit(6...20)
            } footer: { Text("The AI reads these every time it picks and writes clips.") }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle("Standing notes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save") {
                    saving = true
                    Task { if await store.saveNotes(notes) { store.toaster.show("Saved", tone: .ok) }; saving = false }
                }
                .disabled(!loaded || saving)
            }
        }
        .task { if let t = try? await store.taste() { notes = t.notes ?? ""; loaded = true } }
    }
}

// MARK: - Setup

struct ClipsSetup: View {
    @ObservedObject var store: ClipsStore
    @State private var a: CAccounts?
    var body: some View {
        List {
            Section("Accounts") {
                status("YouTube", a?.youtube?.connected, nil)
                status("Instagram", a?.instagram?.connected, a?.instagram?.username.map { "@\($0)" })
                status("Facebook", a?.facebook?.connected, a?.facebook?.page)
                if let miss = a?.facebook?.missing, !miss.isEmpty {
                    Text("Facebook is missing permissions: \(miss.joined(separator: ", ")). Reconnect it in the web app.")
                        .font(Type_.caption).foregroundStyle(Palette.warn)
                }
            }
            Section {
                Button("Send a test alert") { Task { await store.testAlerts() } }
            } footer: { Text("Connecting or disconnecting accounts is done in the web app; it needs the platforms' own sign-in pages.") }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .task { a = try? await store.accounts() }
    }
    private func status(_ name: String, _ ok: Bool?, _ detail: String?) -> some View {
        HStack {
            Text(name).foregroundStyle(Palette.text)
            if let detail { Text(detail).foregroundStyle(Palette.text3) }
            Spacer()
            Pill(text: ok == true ? "Connected" : (ok == nil ? "…" : "Not connected"), tone: ok == true ? .ok : (ok == nil ? .neutral : .bad))
        }
    }
}
