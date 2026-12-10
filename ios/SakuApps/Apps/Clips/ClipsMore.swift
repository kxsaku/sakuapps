import SwiftUI

enum ClipsMoreRoute: Hashable { case review, held, log, sources, works, direct, learned, setup, campaigns, stats, bounce }

struct ClipsMoreDestination: View {
    @ObservedObject var store: ClipsStore
    let route: ClipsMoreRoute
    var body: some View {
        switch route {
        case .review: ClipsReview(store: store, held: false)
        case .held: ClipsReview(store: store, held: true)
        case .log: ClipsLog(store: store)
        case .sources: ClipsSources(store: store)
        case .works: WhatWorks(store: store)
        case .direct: DirectIt(store: store)
        case .learned: ClipsLearned(store: store)
        case .setup: ClipsSetup(store: store)
        case .campaigns: ClipsCampaigns(store: store)
        case .stats: ClipsStats(store: store)
        case .bounce: ClipsBounce(store: store)
        }
    }
}

struct ClipsMore: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    var body: some View {
        List {
            Section {
                row("Review", "Breaking clips, the Studio short, edits", "checkmark.rectangle.stack", .review, badge: store.reviewCount)
                row("Held by QA", "Clips an automatic check stopped", "hand.raised", .held)
            }
            Section("Post and earn") {
                row("Bounce Post", "Repost standout posts of pages you track", "arrow.2.squarepath", .bounce)
                row("Campaigns", "Briefs, rates, budget, rules", "megaphone", .campaigns)
                row("Stats", "Views per day, by type, payouts", "chart.bar.xaxis", .stats)
            }
            Section("Steer it") {
                row("Direct it", "Tell it what to change, in plain words", "text.bubble", .direct)
                row("What works", "Winners, duds, the mix, breaking news", "chart.line.uptrend.xyaxis", .works)
                row("What it learned", "Rules from your reviews, standing notes", "brain", .learned)
                row("Sources", "Creators and the videos in line", "tray.full", .sources)
            }
            Section {
                row("Setup", "Accounts, Studio keys, music, alerts, rules", "gearshape", .setup)
                row("Log", "Everything it did, warnings first", "list.bullet.rectangle", .log)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle("More")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClipsMoreRoute.self) { ClipsMoreDestination(store: store, route: $0) }
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
    }

    private func row(_ title: String, _ sub: String, _ icon: String, _ r: ClipsMoreRoute, badge: Int = 0) -> some View {
        NavigationLink(value: r) {
            HStack(spacing: Space.m) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(Palette.text2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Type_.body).foregroundStyle(Palette.text)
                    Text(sub).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer()
                if badge > 0 {
                    Text("\(badge)").font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.bg)
                        .padding(.horizontal, 7).frame(minHeight: 20).background(Palette.bad, in: Capsule())
                }
            }
        }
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
                Text("Every stage writes here; failures also go to Discord.").font(Type_.callout).foregroundStyle(Palette.text2)
                Picker("", selection: $level) { Text("All").tag("all"); Text("Warnings").tag("warn"); Text("Errors").tag("error") }
                    .pickerStyle(.segmented)
                if let error { Banner(tone: .bad, text: error) }
                if rows?.isEmpty == true { EmptyNote(text: "Nothing yet.") }
                ForEach(rows ?? []) { EventRow(e: $0) }
                if rows == nil && error == nil { LoadingBlock() }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear { if rows == nil { rows = store.known(ClipsStore.eventsPath(level == "all" ? nil : level)) } }
        .task(id: "\(level)|\(store.stamp)") { await load() }
    }
    private func load() async {
        do { let r = try await store.events(level == "all" ? nil : level); withAnimation(Motion.standard) { rows = r }; error = nil }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
}

// MARK: - Sources

struct ClipsSources: View {
    @ObservedObject var store: ClipsStore
    @State private var creators: [CCreator]?
    @State private var sources: [CSourceRow]?
    @State private var error: String?
    @State private var crURL = ""
    @State private var crKind = "podcast"
    @State private var adding = false
    @State private var srcURL = ""
    @State private var blockAsk: CCreator?
    @State private var blockReason = "copyright strike"
    @AppStorage("clips.pipeOpen") private var pipeOpen = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text("Podcasts are clipped from each new episode. Streamers and big YouTubers are clipped from what is hot right now: their most viewed recent Twitch/Kick clips and the most replayed parts of new uploads.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if let error { Banner(tone: .bad, text: error) }
                SectionLabel(text: "Creators")
                Card {
                    ClipsField(placeholder: "YouTube, Twitch or Kick channel link", text: $crURL, keyboard: .URL)
                    HStack {
                        Picker("", selection: $crKind) { Text("Podcast").tag("podcast"); Text("Streamer / YouTuber").tag("streamer") }
                            .pickerStyle(.segmented)
                        Button { addCreator() } label: { if adding { ProgressView() } else { Text("Add creator") } }
                            .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(adding || crURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let creators {
                    if creators.isEmpty { EmptyNote(text: "No creators yet.") }
                    ForEach(creators) { c in creatorRow(c) }
                } else if error == nil { LoadingBlock(height: 120) }
                SectionLabel(text: "Add a single video")
                Card {
                    HStack {
                        ClipsField(placeholder: "YouTube, Drive, Dropbox or direct video link", text: $srcURL, keyboard: .URL)
                        Button("Queue") {
                            let u = srcURL.trimmingCharacters(in: .whitespaces)
                            Task { if await store.addSource(u) { srcURL = ""; store.toaster.show("Queued", tone: .ok); await load() } }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(srcURL.isEmpty)
                    }
                }
                SectionLabel(text: "Pipeline")
                if let sources {
                    if sources.isEmpty { EmptyNote(text: "Nothing in the pipeline.") }
                    let shown = pipeOpen ? sources : Array(sources.prefix(25))
                    ForEach(shown) { s in sourceRow(s) }
                    if sources.count > 25 {
                        Button(pipeOpen ? "Show less" : "Show all \(sources.count)") { withAnimation(Motion.standard) { pipeOpen.toggle() } }
                            .font(Type_.callout.weight(.medium)).frame(maxWidth: .infinity, minHeight: 40).foregroundStyle(Palette.text2)
                    }
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if creators == nil, sources == nil {
                let c: [CCreator]? = store.known("api/creators")
                let r: [CSourceRow]? = store.known("api/sources")
                if c != nil && r != nil { creators = c; sources = r }
            }
        }
        .task(id: store.stamp) { await load() }
        .refreshable { await load() }
        .alert("Block this creator?", isPresented: Binding(get: { blockAsk != nil }, set: { if !$0 { blockAsk = nil } }), presenting: blockAsk) { c in
            TextField("Why", text: $blockReason)
            Button("Block", role: .destructive) { setCreator(c, "blocked", reason: blockReason) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Why? For example: filed a takedown.") }
    }

    private func creatorRow(_ c: CCreator) -> some View {
        let plat = (c.platform ?? "youtube").capitalized
        return HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                if let s = c.url, let u = URL(string: s) {
                    Link(c.name ?? s, destination: u).font(Type_.callout.weight(.medium))
                } else {
                    Text(c.name ?? "Creator").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                }
                Text([plat, c.kind == "streamer" ? "streamer" : "podcast", c.notes ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                Text("\(c.sources ?? 0) sources · \(CFmt.full(c.views)) views").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                if let r = c.blocked_reason, !r.isEmpty { Text(r).font(Type_.caption).foregroundStyle(Palette.bad) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Pill(text: CFmt.status(c.status), tone: c.status == "active" ? .ok : (c.status == "blocked" ? .bad : .neutral))
                HStack(spacing: 6) {
                    if c.status != "active" {
                        Button("Activate") { setCreator(c, "active") }.buttonStyle(SecondaryButtonStyle(compact: true))
                    } else {
                        Button("Pause") { setCreator(c, "paused") }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    if c.status != "blocked" {
                        Button("Block") { blockReason = "copyright strike"; blockAsk = c }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private func sourceRow(_ s: CSourceRow) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                if let str = s.url, let u = URL(string: str) {
                    Link(destination: u) { Text(s.title ?? str).font(Type_.callout).lineLimit(2).multilineTextAlignment(.leading) }
                } else { Text(s.title ?? "Video").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2) }
                Text([s.campaign ?? s.creator ?? s.kind ?? "", "\(s.clips ?? 0) clips", CFmt.ago(s.created_at)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                if let e = s.stage_error, !e.isEmpty { Text(e).font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Pill(text: CFmt.status(s.status), tone: s.status == "done" ? .ok : (s.status == "failed" ? .bad : .neutral))
                if ["failed", "skipped"].contains(s.status ?? "") {
                    Button("Retry") { act(s, "retry") }.buttonStyle(SecondaryButtonStyle(compact: true))
                } else if s.status != "done" {
                    Button("Skip") { act(s, "skip") }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
        }
        .padding(Space.s)
    }

    private func load() async {
        do {
            async let c = store.creators()
            async let s = store.sources()
            let cc = try await c
            let ss = try await s
            withAnimation(Motion.standard) { creators = cc; sources = ss }
            error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
    private func setCreator(_ c: CCreator, _ status: String, reason: String? = nil) {
        Task { if await store.setCreator(c.id, status: status, reason: reason) { await load() } }
    }
    private func addCreator() {
        adding = true
        let u = crURL, k = crKind
        Task {
            if let name = await store.addCreator(u, kind: k) { crURL = ""; store.toaster.show("Added \(name)", tone: .ok); await load() }
            adding = false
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
    @State private var breakingOn = false
    @State private var autopost = false
    @State private var drivesMix = true
    @State private var confirmAutopost = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                if let error { Banner(tone: .bad, text: error) }
                if let w {
                    let p = w.perf
                    Text((p?.n ?? 0) > 0
                         ? "Scored from views, likes and comments on \(p?.n ?? 0) posted clips (posts older than 18 hours, last 45 days)\(p?.at.map { ", updated " + CFmt.ago($0) } ?? ""). \"1.0x\" is a normal post on that platform; every picking step leans toward the winners and away from the duds."
                         : "Scored hourly once 10 clips have been out for 18 hours.")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    breaking(w.breaking)
                    if let p, (p.n ?? 0) > 0 { perf(p) }
                } else if error == nil { LoadingBlock(height: 240) }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("What works")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear {
            if w == nil, let v: CWorks = store.known("api/works") {
                w = v
                breakingOn = v.breaking?.enabled ?? false; autopost = v.breaking?.autopost ?? false; drivesMix = v.drives_mix ?? true
            }
        }
        .task(id: store.stamp) { await load() }
        .confirmationDialog("Post breaking clips without your approval?", isPresented: $confirmAutopost, titleVisibility: .visible) {
            Button("Post them automatically") { autopost = true; save("breaking_autopost", true) }
        } message: { Text("Breaking clips go out publicly as soon as they are made, without a stop in Review.") }
    }

    private func load() async {
        do {
            let v = try await store.works()
            withAnimation(Motion.standard) { w = v }
            breakingOn = v.breaking?.enabled ?? false; autopost = v.breaking?.autopost ?? false; drivesMix = v.drives_mix ?? true
            error = nil
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func save(_ k: String, _ v: Bool) {
        Task { if await store.setSetting(k, v) { store.toaster.show("Saved") } }
    }

    static func breakingNote(_ b: CWorks.Breaking?) -> String {
        let min = ClipsNum.s(b?.min ?? 7)
        let tail = b?.autopost == true ? " and posted without waiting" : ", and you get a push to approve each one"
        var last = ""
        if let c = b?.checked { last = " Last check " + CFmt.ago(c) + "." }
        return "Watches X trends (via trends24), Google Trends and Reddit news every 10 minutes. A story at " + min
            + "/10 or more opens a wave: clips of fresh footage are found and made right away" + tail + "." + last
    }

    @ViewBuilder private func breaking(_ b: CWorks.Breaking?) -> some View {
        SectionLabel(text: "Breaking news")
        Card {
            Text(Self.breakingNote(b))
                .font(Type_.caption).foregroundStyle(Palette.text3)
            let waves = b?.waves ?? []
            if waves.isEmpty { Text("Nothing erupting right now.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach(waves) { x in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(x.title ?? "Story").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        Spacer()
                        Pill(text: "\(x.status == "riding" ? "riding" : (x.status == "done" ? "over" : "watching")) · \(ClipsNum.s(x.magnitude ?? 0))/10",
                             tone: x.status == "riding" ? .bad : .neutral)
                    }
                    if let s = x.summary, !s.isEmpty { Text(s).font(Type_.caption).foregroundStyle(Palette.text3) }
                    if x.status != "watching" {
                        let cl = (x.clips ?? []).map { "\($0.hook_text ?? "clip") (\($0.status ?? ""))" }.joined(separator: "; ")
                        Text("\(x.clips?.count ?? 0) clip(s): \(cl.isEmpty ? "being found" : cl)").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
                .padding(.vertical, 4)
            }
            Toggle("Ride breaking news", isOn: Binding(get: { breakingOn }, set: { breakingOn = $0; save("breaking_enabled", $0) }))
                .font(Type_.callout)
            Toggle("Post breaking clips without my approval", isOn: Binding(get: { autopost }, set: { on in
                if on { confirmAutopost = true } else { autopost = false; save("breaking_autopost", false) }
            }))
            .font(Type_.callout)
        }
    }

    @ViewBuilder private func perf(_ p: CWorks.Perf) -> some View {
        SectionLabel(text: "Winners and duds")
        Card {
            Text("People watch").font(Type_.headline).foregroundStyle(Palette.text)
            if (p.winners ?? []).isEmpty { Text("No clear winner yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach((p.winners ?? []).indices, id: \.self) { i in kind((p.winners ?? [])[i]) }
        }
        Card {
            Text("People scroll past").font(Type_.headline).foregroundStyle(Palette.text)
            if (p.duds ?? []).isEmpty { Text("No clear dud yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach((p.duds ?? []).indices, id: \.self) { i in kind((p.duds ?? [])[i]) }
        }
        SectionLabel(text: "The mix it is making now")
        Card {
            Text("Each lane's most share of the work in progress, Review and the queue. Set by testing which lanes beat a normal post (Thompson sampling); lanes with little data keep getting tried, and your own limits always win (politics 25% at most, comedy and foreign politics off, streamers at least 30%).")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            let caps = (p.caps ?? [:]).sorted { $0.value > $1.value }
            ForEach(caps.indices, id: \.self) { i in
                let l = caps[i].key, v = caps[i].value
                let r = p.record?[l] ?? [0, 0]
                let won = r.first ?? 0, lost = r.count > 1 ? r[1] : 0
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Space.s) {
                        Text(CFmt.lane(l)).font(Type_.callout).foregroundStyle(Palette.text2).frame(width: 90, alignment: .leading)
                        ClipsBarH(fraction: v, color: ClipsColors.lane(l), height: 8)
                        Text("\(Int((v * 100).rounded()))%").font(Type_.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                            .frame(width: 40, alignment: .trailing)
                    }
                    Text(won + lost > 0 ? "\(won) of \(won + lost) clips beat a normal post" : "no posts yet").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            Toggle("Let the numbers set the mix", isOn: Binding(get: { drivesMix }, set: { drivesMix = $0; save("perf_drives_mix", $0) }))
                .font(Type_.callout)
        }
        table("By lane", p.kinds?["lane"] ?? [], "Lane")
        table("By subject", (p.kinds?["topic"] ?? []).filter { ($0.n ?? 0) >= 2 }, "Subject")
        table("By channel", (p.kinds?["channel"] ?? []).filter { ($0.n ?? 0) >= 2 }, "Channel")
        table("By length", p.kinds?["length"] ?? [], "Length")
        SectionLabel(text: "Typical post")
        Card {
            let base = (p.base ?? [:]).sorted { $0.key < $1.key }
            ForEach(base.indices, id: \.self) { i in
                HStack {
                    Text(CFmt.platform(base[i].key)).font(Type_.callout).foregroundStyle(Palette.text2)
                    Spacer()
                    Text("\(CFmt.full(base[i].value.median_views)) views").font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                }
            }
            if let z = p.zero, z > 0 { Text("\(z) clip(s) got zero views everywhere.").font(Type_.caption).foregroundStyle(Palette.text3) }
        }
        clips("Best clips", p.top ?? [])
        clips("Worst clips", p.bottom ?? [])
    }

    private func kind(_ k: CWorks.Item) -> some View {
        HStack(spacing: 4) {
            Text(k.dim ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
            Text(k.name).font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text)
            Text("· \(ClipsNum.s(k.x ?? 0))x · \(k.n ?? 0) clips").font(Type_.caption).foregroundStyle(Palette.text3)
        }
    }

    private func table(_ title: String, _ rows: [CWorks.Item], _ label: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            Card {
                if rows.isEmpty { Text("Not enough posts yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
                else {
                    HStack {
                        Text(label).frame(maxWidth: .infinity, alignment: .leading)
                        Text("vs normal").frame(width: 70, alignment: .trailing)
                        Text("Clips").frame(width: 44, alignment: .trailing)
                        Text("Views").frame(width: 70, alignment: .trailing)
                    }
                    .font(Type_.micro).foregroundStyle(Palette.text3)
                    ForEach(rows.indices, id: \.self) { i in
                        let k = rows[i], x = k.x ?? 1
                        HStack {
                            Text(k.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(ClipsNum.s(x))x").font(Type_.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(x >= 1.25 ? Palette.ok : (x <= 0.8 ? Palette.bad : Palette.text2)).frame(width: 70, alignment: .trailing)
                            Text("\(k.n ?? 0)").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2).frame(width: 44, alignment: .trailing)
                            Text(CFmt.n(k.views.map { Int($0) })).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2).frame(width: 70, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func clips(_ title: String, _ list: [CWorks.PClip]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            Card {
                if list.isEmpty { Text("Not enough posts yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
                ForEach(list.indices, id: \.self) { i in
                    let c = list[i]
                    HStack(alignment: .top, spacing: Space.m) {
                        ClipThumb(store: store, clipId: c.clip_id, width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title ?? "").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                            let plats = (c.platforms ?? [:]).sorted { $0.key < $1.key }.map { "\(CFmt.platform($0.key)) \(CFmt.full($0.value.views))" }
                            Text(([CFmt.lane(c.lane), c.channel ?? ""] + plats).filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.1fx", exp(c.score ?? 0))).font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                            Text("\(CFmt.full(c.likes)) likes · \(CFmt.full(c.comments)) comments").font(.system(size: 10)).foregroundStyle(Palette.text3)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - What it learned

struct ClipsLearned: View {
    @ObservedObject var store: ClipsStore
    @State private var t: CTaste?
    @State private var error: String?
    @State private var notes = ""
    @State private var seeded = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                if let error { Banner(tone: .bad, text: error) }
                if let t {
                    Text("Rules distilled from \(t.verdicts ?? 0) review\(t.verdicts == 1 ? "" : "s") and posted-clip views\(t.updated_at.map { ", updated " + CFmt.ago($0) } ?? "")\(t.pending == true ? ". New feedback is being folded in (within 10 minutes)" : ""). They steer picking moments, trimming, framing, titles and the final check.")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    Button("Relearn now") {
                        Task { if await store.relearn() { store.toaster.show("Relearning within 10 minutes") } }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    SectionLabel(text: "Is it learning?")
                    keepRate(t)
                    judge(t)
                    SectionLabel(text: "What it did with your comments")
                    comments(t)
                    SectionLabel(text: "Your standing notes")
                    Card {
                        Text("Always followed as written, never rewritten by the system.").font(Type_.caption).foregroundStyle(Palette.text3)
                        ClipsField(placeholder: "For example: no clips over 45 seconds. Gaming clips must show the gameplay.", text: $notes, multiline: true, minLines: 5)
                        Button("Save notes") { Task { if await store.saveNotes(notes) { store.toaster.show("Saved", tone: .ok) } } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    ForEach((t.sections ?? []).indices, id: \.self) { i in
                        let s = (t.sections ?? [])[i]
                        SectionLabel(text: s.label)
                        Card {
                            if s.rules.isEmpty { Text("Nothing yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
                            ForEach(s.rules.indices, id: \.self) { k in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(k + 1).").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 22, alignment: .trailing)
                                    Text(s.rules[k]).font(Type_.callout).foregroundStyle(Palette.text2)
                                }
                            }
                        }
                    }
                } else if error == nil { LoadingBlock(height: 300) }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("What it learned")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear {
            // Saved copy first; the notes field shows the saved notes too, and load() re-seeds it from the server.
            if t == nil, let k: CTaste = store.known("api/taste") { t = k; if !seeded { notes = k.notes ?? "" } }
        }
        .task(id: store.stamp) { await load() }
    }

    private func load() async {
        do {
            let v = try await store.taste()
            withAnimation(Motion.standard) { t = v }
            if !seeded { notes = v.notes ?? ""; seeded = true }
            error = nil
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func keepRate(_ t: CTaste) -> some View {
        Card {
            Text("Your keep rate").font(Type_.headline).foregroundStyle(Palette.text)
            let days = t.days ?? []
            if days.isEmpty { Text("No reviews yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach(days.indices, id: \.self) { i in
                let d = days[i], k = d.kept ?? 0, r = d.rejected ?? 0
                let rate = Double(k) / Double(max(1, k + r))
                HStack(spacing: Space.s) {
                    Text(d.day ?? "").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 86, alignment: .leading)
                    ClipsBarH(fraction: rate, color: Palette.ok, height: 6)
                    Text("\(k)/\(k + r) · \(Int((rate * 100).rounded()))%").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                        .frame(width: 84, alignment: .trailing)
                }
            }
            Text("This should rise as it learns what you keep.").font(Type_.caption).foregroundStyle(Palette.text3)
        }
    }

    private func judge(_ t: CTaste) -> some View {
        Card {
            Text("How well it predicts you").font(Type_.headline).foregroundStyle(Palette.text)
            if let j = t.judge, let acc = j.accuracy {
                Text("\(pct(acc)) right on \(j.n ?? 0) past reviews (catches \(pct(j.rejects_caught)) of what you reject, keeps \(pct(j.keeps_kept)) of what you keep).")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if let la = j.live_accuracy {
                    Text("On clips it scored before you saw them: \(pct(la)) (\(j.live_n ?? 0)).").font(Type_.callout).foregroundStyle(Palette.text2)
                }
                let hist = (j.history ?? []).compactMap { $0 }
                if hist.count > 1 {
                    Text("Over time: " + hist.map { pct($0) }.joined(separator: " → ")).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Text(j.on == true ? "Filtering: moments it is sure you would reject are skipped before rendering."
                     : "Watching only. It starts skipping moments itself once it is right at least 70% of the time without losing more than 1 in 5 clips you would keep.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            } else {
                Text("Measured after your next review.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
    }

    private func pct(_ v: Double?) -> String { "\(Int(((v ?? 0) * 100).rounded()))%" }

    private func comments(_ t: CTaste) -> some View {
        Card {
            let list = t.comments ?? []
            if list.isEmpty { Text("No comments yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach(list.indices, id: \.self) { i in
                let c = list[i]
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Pill(text: c.verdict ?? "", tone: c.verdict == "approve" ? .ok : (c.verdict == "reject" ? .bad : .neutral))
                        Text(c.hook ?? "").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                        Spacer()
                        Text(CFmt.ago(c.at)).font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Text("\u{201C}\(c.reason ?? "")\u{201D}").font(Type_.callout).foregroundStyle(Palette.text)
                    Text(ruleText(c)).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                if i < list.count - 1 { Divider().overlay(Palette.line) }
            }
        }
    }

    private func ruleText(_ c: CTaste.Comment) -> String {
        guard let r = c.rule else { return "Not carried by a rule yet: the next update adds one (within 10 minutes)." }
        if r.n == 0 { return "One-clip instruction, done in that clip." }
        return "Now a rule (\(r.section ?? "") #\(r.n ?? 0)): \(r.text ?? "")"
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
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text("Tell it what you want in your own words: what to clip more or less of, who to follow or drop, how clips should look, sound or feel. It changes what it can right away, follows it from then on, and tells you what it did.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                NavigationLink(value: ClipsMoreRoute.learned) { Text("What it learned") }.buttonStyle(SecondaryButtonStyle(compact: true))
                Card {
                    ClipsField(placeholder: "For example: more funny gaming fails, fewer finance podcasts. Follow a streamer's Kick streams. Titles should be shorter and punchier.",
                               text: $text, multiline: true, minLines: 4)
                    Button { send() } label: { if sending { ProgressView().tint(Palette.bg) } else { Text("Send") } }
                        .buttonStyle(PrimaryButtonStyle()).disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                SectionLabel(text: "History")
                if rows?.isEmpty == true { EmptyNote(text: "No directions yet.") }
                ForEach(rows ?? []) { d in item(d) }
                if rows == nil { LoadingBlock(height: 140) }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Direct it")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear { if rows == nil { rows = store.known("api/directions") } }
        .task(id: store.stamp) {
            // poll every 4 s while one is pending
            while !Task.isCancelled {
                await load()
                if rows?.contains(where: { $0.status == "pending" }) != true { break }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private func load() async {
        if let r = try? await store.directions() { withAnimation(Motion.standard) { rows = r } }
    }

    private func item(_ d: CDirection) -> some View {
        let ch = d.actions?.changed ?? []
        let dev = d.actions?.needs_developer
        return VStack(alignment: .leading, spacing: Space.s) {
            Text(CFmt.when(d.at)).font(Type_.caption).foregroundStyle(Palette.text3)
            Text(d.text).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            if d.status == "pending" {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(d.reply?.isEmpty == false ? d.reply! : "Working on it...").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            } else {
                if let r = d.reply, !r.isEmpty { Text(r).font(Type_.callout).foregroundStyle(Palette.text2) }
                ForEach(ch.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(i + 1).").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                        Text(ch[i]).font(Type_.caption).foregroundStyle(Palette.text2)
                    }
                }
                if let dev, !dev.isEmpty {
                    Text("Needs new code, sent to Discord: \(dev)").font(Type_.caption).foregroundStyle(Palette.warn)
                        .padding(Space.s).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private func send() {
        sending = true
        Task {
            if await store.direct(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                text = ""; store.toaster.show("Sent", tone: .ok); await load()
                while !Task.isCancelled, rows?.contains(where: { $0.status == "pending" }) == true {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    await load()
                }
            }
            sending = false
        }
    }
}

// MARK: - Campaigns

struct ClipsCampaigns: View {
    @ObservedObject var store: ClipsStore
    @State private var list: [CCampaign]?
    @State private var error: String?
    @State private var adding = false
    @State private var mk = "whop"
    @State private var cpm = ""
    @State private var bu = ""
    @State private var url = ""
    @State private var brief = ""
    @State private var foot = ""
    @State private var msg = ""
    @State private var saving = false
    @State private var budgetFor: CCampaign?
    @State private var budget = ""
    @State private var rulesOpen: Set<Int> = []

    static let markets: [(String, String)] = [("whop", "Whop Content Rewards"), ("vyro", "vyro"), ("clipping.net", "clipping.net"), ("reach.cat", "reach.cat"),
                                              ("clipaffiliates", "clipaffiliates"), ("direct", "Direct deal"), ("other", "other")]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text("Paste a campaign brief; the bot reads it, checks it against your rules and queues the footage.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if !adding {
                    Button("Add campaign") { withAnimation(Motion.standard) { adding = true } }.buttonStyle(PrimaryButtonStyle())
                } else { form.transition(.opacity.combined(with: .move(edge: .top))) }
                if let error { Banner(tone: .bad, text: error) }
                if let list {
                    if list.isEmpty { EmptyNote(text: "No campaigns yet. Add one from Whop Content Rewards, Vyro, Clipping.net or a direct deal.") }
                    ForEach(list) { c in card(c) }
                } else if error == nil { LoadingBlock(height: 200) }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Campaigns")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear { if list == nil { list = store.known("api/campaigns") } }
        .task(id: store.stamp) { await load() }
        .alert("Budget used", isPresented: Binding(get: { budgetFor != nil }, set: { if !$0 { budgetFor = nil } }), presenting: budgetFor) { c in
            TextField("e.g. 35", text: $budget).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) { budget = "" }
            Button("Save") {
                let v = budget; budget = ""
                guard !v.isEmpty else { return }
                Task { if await store.updateCampaign(c.id, ["budget_used": v]) { await load() } }
            }
        } message: { _ in Text("How much of the campaign budget is used, in %.") }
    }

    private func load() async {
        do { let v = try await store.campaigns(); withAnimation(Motion.standard) { list = v }; error = nil }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private var form: some View {
        Card {
            HStack {
                Text("Marketplace").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Picker("Marketplace", selection: $mk) {
                    ForEach(Self.markets.indices, id: \.self) { i in Text(Self.markets[i].1).tag(Self.markets[i].0) }
                }.pickerStyle(.menu)
            }
            HStack(spacing: Space.s) {
                ClipsLabeled(label: "Rate, $ per 1k views") { ClipsField(placeholder: "from the brief", text: $cpm, keyboard: .decimalPad) }
                ClipsLabeled(label: "Budget used, %") { ClipsField(placeholder: "e.g. 35", text: $bu, keyboard: .decimalPad) }
            }
            ClipsLabeled(label: "Campaign page link (where you submit posts)") { ClipsField(placeholder: "https://", text: $url, keyboard: .URL) }
            ClipsLabeled(label: "Brief") {
                ClipsField(placeholder: "Paste everything on the campaign page: rules, requirements, footage links", text: $brief, multiline: true, minLines: 6)
            }
            ClipsLabeled(label: "Extra footage links (optional, one per line)") { ClipsField(placeholder: "", text: $foot, multiline: true, minLines: 2) }
            if !msg.isEmpty { Text(msg).font(Type_.caption).foregroundStyle(msg.hasPrefix("Reading") ? Palette.text3 : Palette.bad) }
            HStack {
                Button("Cancel") { withAnimation(Motion.standard) { adding = false } }.buttonStyle(SecondaryButtonStyle(compact: true))
                Spacer()
                Button("Read brief and add") { save() }.buttonStyle(SecondaryButtonStyle(compact: true)).disabled(saving)
            }
        }
    }

    private func save() {
        saving = true; msg = "Reading the brief..."
        Task {
            do {
                struct R: Decodable { let problems: [String]? }
                let r: R = try await store.api.send("POST", "api/campaigns",
                                                    json: ["marketplace": mk, "cpm": cpm, "budget_used": bu, "url": url, "brief_text": brief, "footage": foot],
                                                    timeout: 180)
                let p = r.problems ?? []
                store.toaster.show(p.isEmpty ? "Added. Footage queued." : "Added as draft: " + p[0], tone: p.isEmpty ? .ok : .warn)
                cpm = ""; bu = ""; url = ""; brief = ""; foot = ""; msg = ""
                withAnimation(Motion.standard) { adding = false }
                await load()
            } catch { msg = error.localizedDescription }
            saving = false
        }
    }

    private func set(_ c: CCampaign, _ status: String) {
        Task { if await store.updateCampaign(c.id, ["status": status]) { await load() } }
    }

    private func card(_ c: CCampaign) -> some View {
        let b = c.brief ?? .null
        let meta = [c.marketplace ?? "", c.cpm.map { "$\(ClipsNum.s($0)) / 1k views" } ?? "rate unknown",
                    c.budget_used.map { "budget \(Int(($0 * 100).rounded()))% used" } ?? "", (c.platforms ?? []).joined(separator: ", ")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(c.name ?? "Campaign").font(Type_.headline).foregroundStyle(Palette.text)
                        Pill(text: CFmt.status(c.status), tone: c.status == "active" ? .ok : (c.status == "draft" ? .warn : .neutral))
                    }
                    Text(meta).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer()
            }
            FlowLayout(spacing: 6) {
                if let s = c.url, let u = URL(string: s) { Link(destination: u) { Text("Open") }.buttonStyle(SecondaryButtonStyle(compact: true)) }
                if c.status == "active" {
                    Button("Pause") { set(c, "paused") }.buttonStyle(SecondaryButtonStyle(compact: true))
                } else {
                    Button(c.status == "draft" ? "Approve" : "Activate") { set(c, "active") }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
                Button("End") { set(c, "ended") }.buttonStyle(SecondaryButtonStyle(compact: true))
                Button("Budget %") { budgetFor = c }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
            if let r = c.reject_reason, !r.isEmpty, c.status == "draft" {
                Text(r).font(Type_.caption).foregroundStyle(Palette.warn)
                    .padding(Space.s).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: Space.m) {
                ClipsKPI(label: "Sources", value: "\(c.sources ?? 0)")
                ClipsKPI(label: "Clips", value: "\(c.clips ?? 0)")
                ClipsKPI(label: "Views", value: CFmt.full(c.views))
                ClipsKPI(label: "Est. earnings", value: CFmt.money(c.estimate))
            }
            DisclosureGroup(isExpanded: Binding(get: { rulesOpen.contains(c.id) }, set: { if $0 { rulesOpen.insert(c.id) } else { rulesOpen.remove(c.id) } })) {
                VStack(alignment: .leading, spacing: 6) {
                    if !b["content_focus"].str.isEmpty { rule("Focus:", b["content_focus"].str) }
                    if !b["do"].strings.isEmpty { rule("Do:", b["do"].strings.joined(separator: "; ")) }
                    if !b["dont"].strings.isEmpty { rule("Don't:", b["dont"].strings.joined(separator: "; ")) }
                    let tags = (b["required_hashtags"].strings.map { "#" + $0 } + b["required_mentions"].strings).joined(separator: " ")
                    rule("Tags:", tags.isEmpty ? "none" : tags)
                    rule("Length:", b["min_len"].double != nil ? "\(b["min_len"].str)-\(b["max_len"].str)s" : "default")
                    rule("Pay caps:", c.max_payout_per_clip.map { "$\(ClipsNum.s($0)) max/clip" } ?? "none stated")
                    if !b["notes"].str.isEmpty { Text(b["notes"].str).font(Type_.caption).foregroundStyle(Palette.text3) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            } label: { Text("Rules the bot follows").font(Type_.caption).foregroundStyle(Palette.text3) }
        }
    }

    private func rule(_ k: String, _ v: String) -> some View {
        (Text(k + " ").bold() + Text(v)).font(Type_.caption).foregroundStyle(Palette.text2)
    }
}

// MARK: - Stats

struct ClipsStats: View {
    @ObservedObject var store: ClipsStore
    @State private var s: CStats?
    @State private var error: String?
    @State private var amount = ""
    @State private var note = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text("Views are pulled once a day. Week 4 of the plan: double down on what's working.").font(Type_.callout).foregroundStyle(Palette.text2)
                if let error { Banner(tone: .bad, text: error) }
                if let s {
                    SectionLabel(text: "Views per posting day")
                    Card {
                        if s.series.isEmpty { Text("No posts yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
                        let mx = Double(max(1, s.series.map { $0.views ?? 0 }.max() ?? 1))
                        ForEach(s.series.indices, id: \.self) { i in
                            let d = s.series[i]
                            HStack(spacing: Space.s) {
                                Text(d.d ?? "").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 86, alignment: .leading)
                                ClipsBarH(fraction: Double(d.views ?? 0) / mx, color: Palette.info, height: 8)
                                Text(CFmt.full(d.views)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text).frame(width: 80, alignment: .trailing)
                            }
                        }
                    }
                    group("By clip type", s.by_type, "Type", types: true)
                    group("By platform", s.by_platform, "Platform", types: false)
                    group("By cut", s.by_variant, "Cut", types: false)
                    SectionLabel(text: "Top posts")
                    Card {
                        if s.top.isEmpty { Text("No data yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
                        ForEach(s.top.indices, id: \.self) { i in
                            let t = s.top[i]
                            HStack(spacing: Space.s) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.hook_text ?? "").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(CFmt.type(t.clip_type)).font(Type_.caption).foregroundStyle(Palette.text3)
                                        if let str = t.url, let u = URL(string: str) { Link(t.platform ?? "", destination: u).font(Type_.caption) }
                                        else { Text(t.platform ?? "").font(Type_.caption).foregroundStyle(Palette.text3) }
                                    }
                                }
                                Spacer()
                                Text(CFmt.full(t.views)).font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text)
                            }
                        }
                    }
                    SectionLabel(text: "Payouts received")
                    Card {
                        HStack(spacing: Space.s) {
                            ClipsField(placeholder: "Amount, $", text: $amount, keyboard: .decimalPad).frame(width: 120)
                            ClipsField(placeholder: "Note (campaign, period)", text: $note)
                        }
                        Button("Log payout") {
                            Task { if await store.logPayout(amount: amount, note: note) { amount = ""; note = ""; store.toaster.show("Logged", tone: .ok); await load() } }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(amount.isEmpty)
                        ForEach(s.earnings) { e in
                            HStack {
                                Text(CFmt.when(e.at)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 110, alignment: .leading)
                                Text(CFmt.money(e.amount)).font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                                Text(e.note ?? "").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                } else if error == nil { LoadingBlock(height: 300) }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear { if s == nil { s = store.known("api/stats") } }
        .task { await load() }
    }

    private func load() async {
        do { let v = try await store.stats(); withAnimation(Motion.standard) { s = v }; error = nil }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func group(_ title: String, _ rows: [CStats.Group], _ label: String, types: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            Card {
                if rows.isEmpty { Text("No data yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
                else {
                    HStack {
                        Text(label).frame(maxWidth: .infinity, alignment: .leading)
                        Text("Posts").frame(width: 50, alignment: .trailing)
                        Text("Views").frame(width: 80, alignment: .trailing)
                        Text("Avg").frame(width: 70, alignment: .trailing)
                    }
                    .font(Type_.micro).foregroundStyle(Palette.text3)
                    ForEach(rows.indices, id: \.self) { i in
                        let r = rows[i]
                        HStack {
                            Text(types ? CFmt.type(r.k) : (r.k ?? "")).font(Type_.callout).foregroundStyle(Palette.text).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(r.posts ?? 0)").frame(width: 50, alignment: .trailing)
                            Text(CFmt.full(r.views)).frame(width: 80, alignment: .trailing)
                            Text(CFmt.full(Int((r.avg_views ?? 0).rounded()))).frame(width: 70, alignment: .trailing)
                        }
                        .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                    }
                }
            }
        }
    }
}
