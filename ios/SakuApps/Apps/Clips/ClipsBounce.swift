import SwiftUI

/// Bounce Post: repost the standout posts of the pages you track. Posts / Pages / Auto-repost / Reader.
struct ClipsBounce: View {
    @ObservedObject var store: ClipsStore
    @AppStorage("clips.bounceTab") private var tab = "posts"
    @AppStorage("clips.bounceHours") private var hours = 72
    @AppStorage("clips.bounceShow") private var show = "best"
    @AppStorage("clips.bounceCreditNew") private var creditNew = true
    @State private var d: CBounce?
    @State private var reader: CReader?
    @State private var error: String?
    @State private var picked: Set<Int> = []
    @State private var refreshing = false
    @State private var confirmAll = false
    @State private var confirmNow: Int?
    @State private var sheetIDs: [Int]?
    @State private var dupAsk: (ids: [Int], mode: String, every: Double, start: Double?)?
    @State private var addText = ""
    @State private var addBusy = false
    @State private var sessionID = ""
    @State private var readerBusy = false
    @State private var confirmAutoOn = false
    @State private var howOpen = false

    static let ranges: [(Int, String)] = [(24, "24 h"), (72, "3 days"), (168, "7 days"), (336, "14 days"), (720, "30 days")]
    static let fr: [Int: String] = [24: "24 hours", 72: "3 days", 168: "7 days", 336: "14 days", 720: "30 days"]

    private var readerOn: Bool { !(reader?.account ?? "").isEmpty && !(reader?.session ?? .null).isNull && reader?.session?.bool != false }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text("Repost the standout posts of the pages you track.").font(Type_.callout).foregroundStyle(Palette.text2)
                if let d {
                    HStack(spacing: 6) {
                        Button { tab = "reader" } label: { Pill(text: readerOn ? "Song reader on" : "Song reader off", tone: readerOn ? .ok : .bad) }
                            .buttonStyle(.plain)
                        Button { tab = "auto" } label: {
                            Pill(text: d.auto?.on == true ? "Auto-repost every \(Self.fr[d.auto?.window ?? 72] ?? "")" : "Auto-repost off",
                                 tone: d.auto?.on == true ? .ok : .neutral)
                        }
                        .buttonStyle(.plain)
                    }
                    Picker("", selection: $tab) {
                        Text("Posts\(grabbable(d).isEmpty ? "" : " \(grabbable(d).count)")").tag("posts")
                        Text("Pages \(d.accounts.count)").tag("pages")
                        Text("Auto").tag("auto")
                        Text("Reader").tag("reader")
                    }
                    .pickerStyle(.segmented)
                    if let error { Banner(tone: .bad, text: error) }
                    switch tab {
                    case "pages": pages(d)
                    case "auto": auto(d)
                    case "reader": readerTab(d)
                    default: posts(d)
                    }
                } else if let error {
                    Banner(tone: .bad, text: error) { Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true)) }
                } else {
                    LoadingBlock(height: 320)
                }
            }
            .padding(Space.l)
            .padding(.bottom, picked.isEmpty ? 0 : 70)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .overlay(alignment: .bottom) { if tab == "posts" && !picked.isEmpty { selectionBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(Motion.standard, value: picked.isEmpty)
        .navigationTitle("Bounce")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear {
            if d == nil { d = store.known(ClipsStore.bouncePath(hours: hours, show: show)) }
            if reader == nil { reader = ScreenMemo.get("clips.api/bounce/reader", as: CReader.self) }   // memory only
        }
        .task(id: "\(hours)|\(show)|\(store.stamp)") { await load() }
        .task { if let r = try? await store.bounceReader() { reader = r } }
        .sheet(isPresented: Binding(get: { sheetIDs != nil }, set: { if !$0 { sheetIDs = nil } })) {
            if let ids = sheetIDs {
                ClipsBouncePostSheet(count: ids.count) { mode, every, start in send(ids, mode: mode, every: every, start: start) }
                    .presentationDetents([.medium, .large])
            }
        }
        .confirmationDialog("Grab all \(d.map { grabbable($0).count } ?? 0)?", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("Grab all") {
                Task { if let n = await store.bounceGrabAll(hours: hours) { store.toaster.show("Grabbing \(n)", tone: .ok); await load() } }
            }
        } message: {
            Text("Every standout from the last \(Self.fr[hours] ?? "") goes into the posting queue, shuffled so no page posts twice in a row. Anything already posted is skipped.")
        }
        .confirmationDialog("Post this now?", isPresented: Binding(get: { confirmNow != nil }, set: { if !$0 { confirmNow = nil } }),
                            titleVisibility: .visible, presenting: confirmNow) { id in
            Button("Post now") { send([id], mode: "now", every: 0, start: nil) }
        } message: { _ in Text("It goes out right away on every platform it is set for (reels: Instagram, Facebook, YouTube; image posts: Instagram, Facebook).") }
        .confirmationDialog(dupTitle, isPresented: Binding(get: { dupAsk != nil }, set: { if !$0 { dupAsk = nil } }), titleVisibility: .visible) {
            Button("Post again") { if let a = dupAsk { grab(a.ids, force: true, mode: a.mode, every: a.every, start: a.start) } }
            Button("Skip duplicates") { if let a = dupAsk { grab(a.ids, force: false, mode: a.mode, every: a.every, start: a.start) } }
        } message: { Text(dupText) }
        .confirmationDialog("Turn auto-repost on?", isPresented: $confirmAutoOn, titleVisibility: .visible) {
            Button("Turn on") { saveAuto(["on": true]) }
        } message: { Text("Standout posts from your tracked pages are reposted publicly on their own, up to the daily limit.") }
    }

    private func load() async {
        do {
            let v = try await store.bounce(hours: hours, show: show)
            withAnimation(Motion.standard) { d = v }
            let live = Set(v.posts.filter(movable).map(\.id))
            picked = picked.intersection(live)
            error = nil
            // keep checking while posts are being fetched (every 8 s)
            if v.busy == true && tab == "posts" {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if !Task.isCancelled { await load() }
            }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func grabbable(_ d: CBounce) -> [CBounce.Post] { d.posts.filter { $0.best == true && ["new", "failed"].contains($0.status ?? "") } }
    private func movable(_ p: CBounce.Post) -> Bool {
        ["new", "failed"].contains(p.status ?? "") || (p.status == "grabbed" && ["queued", "scheduled"].contains(p.post_state ?? ""))
    }
    private static func kindLabel(_ k: String?) -> String { k == "carousel" ? "Carousel" : (k == "image" ? "Image" : "Reel") }

    // MARK: sending

    private var dupCount: Int {
        guard let a = dupAsk, let d else { return 0 }
        return d.posts.filter { a.ids.contains($0.id) && !($0.dup ?? "").isEmpty }.count
    }
    private var dupTitle: String { "\(dupCount) already posted" }
    private var dupText: String {
        dupCount == 1 ? "This one is the same picture as something you already reposted. Post it again anyway?"
            : "These are the same picture as something you already reposted. Post them again anyway?"
    }

    private func send(_ ids: [Int], mode: String, every: Double, start: Double?) {
        let dups = d?.posts.filter { ids.contains($0.id) && !($0.dup ?? "").isEmpty } ?? []
        if !dups.isEmpty { dupAsk = (ids, mode, every, start); return }
        grab(ids, force: false, mode: mode, every: every, start: start)
    }

    private func grab(_ ids: [Int], force: Bool, mode: String, every: Double, start: Double?) {
        Task {
            if let n = await store.bounceGrab(ids, force: force, mode: mode, every: every, start: start) {
                store.toaster.show(mode == "queue" ? "\(n) going into the posting queue" : (mode == "now" ? "Posting \(n) now (a minute or two each to upload)" : "\(n) scheduled"), tone: .ok)
                picked.subtract(ids)
                await load()
            }
        }
    }

    private var selectionBar: some View {
        HStack {
            Text("\(picked.count) selected").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            Spacer()
            Button("Clear") { picked = [] }.buttonStyle(SecondaryButtonStyle(compact: true))
            Button("Post...") { sheetIDs = Array(picked) }.buttonStyle(ClipsBurstButtonStyle(on: false))
        }
        .padding(Space.m)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .padding(Space.l)
    }

    // MARK: posts

    @ViewBuilder private func posts(_ d: CBounce) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Self.ranges.indices, id: \.self) { i in
                    ClipsChip(text: Self.ranges[i].1, on: hours == Self.ranges[i].0) { hours = Self.ranges[i].0 }
                }
                Divider().frame(height: 20)
                ClipsChip(text: "Standouts", on: show == "best") { show = "best" }
                ClipsChip(text: "Everything", on: show == "all") { show = "all" }
            }
        }
        HStack {
            Button(refreshing ? "Refreshing..." : "Refresh") {
                refreshing = true
                Task { _ = await store.bounceRefresh(); refreshing = false; await load() }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(refreshing)
            Spacer()
            let g = grabbable(d)
            if !g.isEmpty { Button("Grab all \(g.count)") { confirmAll = true }.buttonStyle(SecondaryButtonStyle(compact: true)) }
        }
        Text("Standouts: at least \(ClipsNum.s(d.min_x ?? 3))x their own page's normal and in the best 30% of the range. Tap a picture's corner to select it.")
            .font(Type_.caption).foregroundStyle(Palette.text3)
        if !readerOn && d.posts.contains(where: { $0.kind != "reel" && $0.best == true }) {
            Banner(tone: .warn, text: "Image posts need the song reader to keep their song.") {
                Button("Connect it") { tab = "reader" }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        if d.posts.isEmpty {
            if d.accounts.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    EmptyNote(text: "Track some pages first.")
                    Button("Add pages") { tab = "pages" }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
            } else {
                EmptyNote(text: "No standouts in this range yet. Try a longer range or Everything.")
            }
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible())], spacing: Space.s) {
            ForEach(d.posts) { p in card(p) }
        }
    }

    private func card(_ p: CBounce.Post) -> some View {
        let sel = movable(p)
        let on = picked.contains(p.id)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                ClipsRemoteImage(url: p.thumb).frame(height: 200).frame(maxWidth: .infinity)
                HStack(alignment: .top) {
                    if sel {
                        Button { if on { picked.remove(p.id) } else { picked.insert(p.id) } } label: {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 24))
                                .foregroundStyle(on ? Palette.ok : .white).shadow(radius: 2)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(ClipsNum.s(p.outlier ?? 0))x").font(Type_.micro.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background((p.outlier ?? 0) >= 3 ? Palette.bad.opacity(0.9) : Color.black.opacity(0.6), in: Capsule())
                        Text(Self.kindLabel(p.kind)).font(Type_.micro).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule())
                    }
                    .padding(6)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    if let s = p.permalink, let u = URL(string: s) {
                        Link("@\(p.username ?? "")", destination: u).font(Type_.caption.weight(.semibold)).lineLimit(1)
                    } else { Text("@\(p.username ?? "")").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text) }
                    Spacer()
                    Text(CFmt.ago(p.posted_at)).font(.system(size: 10)).foregroundStyle(Palette.text3)
                }
                Text((p.views.map { "\(CFmt.full($0)) views · " } ?? "") + "\(CFmt.full(p.likes)) likes · \(CFmt.full(p.comments)) comments")
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.text3).lineLimit(2)
                state(p)
                if let dup = p.dup, !dup.isEmpty { Text("Already posted (same as \(dup))").font(.system(size: 10)).foregroundStyle(Palette.warn) }
                if let c = p.caption, !c.isEmpty { Text(String(c.prefix(140))).font(.system(size: 11)).foregroundStyle(Palette.text2).lineLimit(3) }
                if sel {
                    HStack {
                        Button("Post now") { confirmNow = p.id }.buttonStyle(SecondaryButtonStyle(compact: true))
                        if ["new", "failed"].contains(p.status ?? "") {
                            Button("Hide") {
                                Task { if await store.bounceDismiss(p.id) { withAnimation(Motion.standard) { picked.remove(p.id) }; await load() } }
                            }
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                }
            }
            .padding(Space.s)
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(on ? Palette.ok : Palette.line, lineWidth: on ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .opacity(p.best == true ? 1 : 0.6)
        .animation(Motion.quick, value: on)
    }

    @ViewBuilder private func state(_ p: CBounce.Post) -> some View {
        if p.post_state == "posted" {
            if let s = p.post_url, let u = URL(string: s) { Link("Posted \(CFmt.ago(p.post_at))", destination: u).font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.ok) }
            else { Text("Posted \(CFmt.ago(p.post_at))").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.ok) }
        } else if p.post_state == "scheduled" {
            Text((p.post_at ?? 0) <= CFmt.now + 90 ? "Posting now" : "Scheduled · \(CFmt.when(p.post_at))").font(Type_.caption).foregroundStyle(Palette.info)
        } else if p.post_state == "queued" {
            Text("In the posting queue").font(Type_.caption).foregroundStyle(Palette.text2)
        } else if p.status == "grabbing" {
            Text("Getting it").font(Type_.caption).foregroundStyle(Palette.text2)
        } else if p.status == "failed" {
            Text("Failed, try again" + ((p.error ?? "").isEmpty ? "" : ": " + (p.error ?? ""))).font(Type_.caption).foregroundStyle(Palette.bad).lineLimit(2)
        }
    }

    // MARK: pages

    @ViewBuilder private func pages(_ d: CBounce) -> some View {
        Card {
            Text("Add pages").font(Type_.headline).foregroundStyle(Palette.text)
            HStack {
                ClipsField(placeholder: "Instagram profile links or @names, one or many", text: $addText, keyboard: .URL)
                Button(addBusy ? "Reading pages..." : "Track") {
                    let t = addText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { return }
                    addBusy = true
                    Task {
                        if let n = await store.bounceAdd(t, credit: creditNew) {
                            addText = ""; store.toaster.show(n > 0 ? "Tracking \(n) new page(s)" : "Already tracked", tone: .ok)
                        }
                        addBusy = false
                        await load()
                    }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(addBusy)
            }
            Toggle("Credit these pages in the caption", isOn: $creditNew).font(Type_.callout)
            Text("Only Business or Creator accounts can be read (most clip and meme pages are).").font(Type_.caption).foregroundStyle(Palette.text3)
        }
        if d.accounts.isEmpty { EmptyNote(text: "No pages yet.") }
        ForEach(d.accounts) { a in
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("@\(a.username ?? "")").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        if let e = a.error, !e.isEmpty { Pill(text: "can't read", tone: .bad) }
                    }
                    Text(a.checked_at != nil ? "\(CFmt.full(a.followers)) followers · normal: \(norm(a))" : "checking")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    if let e = a.error, !e.isEmpty { Text(e).font(.system(size: 10)).foregroundStyle(Palette.text3).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 6) {
                    Toggle("Credit", isOn: Binding(get: { a.credit?.value ?? false }, set: { on in
                        Task {
                            if await store.bounceCredit(a.id, on) {
                                store.toaster.show(on ? "Credited in captions" : "No credit in captions"); await load()
                            }
                        }
                    }))
                    .font(Type_.caption).fixedSize()
                    Button("Remove") { Task { if await store.bounceRemove(a.id) { await load() } } }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            .padding(Space.m)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        }
    }

    private func norm(_ a: CBounce.Account) -> String {
        let n = a.norms ?? .null
        var parts: [String] = []
        if let r = n["reel"]["normal"].double { parts.append("reels ~\(CFmt.full(Int(r.rounded()))) views") }
        if let s = n["still"]["normal"].double { parts.append("images ~\(CFmt.full(Int(s.rounded()))) likes") }
        return parts.isEmpty ? "not enough posts yet" : parts.joined(separator: " · ")
    }

    // MARK: auto-repost

    private func saveAuto(_ body: [String: Any]) {
        Task {
            if await store.bounceAuto(body) != nil {
                store.toaster.show("Saved")
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await load()
            }
        }
    }

    @ViewBuilder private func auto(_ d: CBounce) -> some View {
        let a = d.auto ?? CBounce.Auto(on: false, window: 72, per_day: 3)
        let w = a.window ?? 72, n = a.per_day ?? 3
        let look = d.lookback?[String(w)] ?? w
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Auto-repost").font(Type_.headline).foregroundStyle(Palette.text)
                    Text("\(n) post\(n > 1 ? "s" : "") a day, picked from the best of the last \(Self.fr[look] ?? "\(look) hours") that haven't been reposted, at each day's best times. Every \(Self.fr[w] ?? "") it picks again.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { a.on }, set: { on in if on { confirmAutoOn = true } else { saveAuto(["on": false]) } })).labelsHidden()
            }
            ClipsLabeled(label: "Every") {
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { i in
                        ClipsChip(text: Self.ranges[i].1, on: w == Self.ranges[i].0) { saveAuto(["window": Self.ranges[i].0]) }
                    }
                }
            }
            HStack {
                Text("Posts a day").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Picker("Posts a day", selection: Binding(get: { n }, set: { saveAuto(["per_day": $0]) })) {
                    ForEach(1...20, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
        Card {
            Text("Schedule").font(Type_.headline).foregroundStyle(Palette.text)
            let up = d.upcoming ?? []
            if up.isEmpty {
                let end = (d.cycle ?? .null)["end"].double ?? 0
                Text(a.on ? (end > 0 ? "Nothing stood out this time. Next look: \(CFmt.when(end))." : "Picking the first posts...") : "Turn it on to start.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            ForEach(up) { u in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CFmt.when(u.auto_at)).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        Text("@\(u.username ?? "") · \(Self.kindLabel(u.kind))").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    let label = u.post_status == "posted" ? "posted" : (u.status == "grabbing" ? "getting it" : (u.status == "failed" ? "failed" : "scheduled"))
                    Pill(text: label, tone: u.post_status == "posted" ? .ok : (u.status == "failed" ? .bad : .neutral))
                }
            }
        }
    }

    // MARK: song reader

    @ViewBuilder private func readerTab(_ d: CBounce) -> some View {
        Card {
            HStack {
                Text("Song reader").font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                Pill(text: readerOn ? "Connected: @\(reader?.account ?? "")" : "Not connected", tone: readerOn ? .ok : .bad)
            }
            Text("Instagram only shows which song an image post uses to logged-in viewers, so a throwaway account reads it (never your page account). Image posts wait while it is off, so they never go out without their song.\(d.reader_ok_at.map { " Last worked " + CFmt.ago($0) + "." } ?? "")")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            ClipsLabeled(label: "Session ID") {
                HStack {
                    ClipsField(placeholder: "Paste the sessionid cookie", text: $sessionID, secure: true)
                    Button(readerBusy ? "Connecting..." : (readerOn ? "Replace" : "Connect")) {
                        readerBusy = true
                        let sid = sessionID
                        Task {
                            if let r = await store.bounceConnectReader(sid) {
                                if let e = r.error, !e.isEmpty { store.toaster.show("Instagram didn't accept it: " + e, tone: .bad, seconds: 6) }
                                else { store.toaster.show("Connected @\(r.username ?? "")", tone: .ok); sessionID = "" }
                            }
                            reader = try? await store.bounceReader()
                            readerBusy = false
                            await load()
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(readerBusy || sessionID.isEmpty)
                }
            }
            DisclosureGroup(isExpanded: $howOpen) {
                VStack(alignment: .leading, spacing: 6) {
                    step(1, "On a computer, open a private window (LibreWolf: Ctrl+Shift+P) and log in to the throwaway account on instagram.com.")
                    step(2, "Press F12, open Storage (it may be behind the >> arrow), then Cookies, then https://www.instagram.com.")
                    step(3, "Copy the full value of sessionid and paste it above.")
                    step(4, "Close the window. Do not press Log out: that ends the session.")
                }
                .padding(.top, 6)
            } label: { Text("How to get the session ID").font(Type_.caption).foregroundStyle(Palette.text3) }
        }
    }

    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n).").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            Text(t).font(Type_.caption).foregroundStyle(Palette.text2)
        }
    }
}

/// "Post..." for several selected posts: all now, spaced out, or into the posting queue.
struct ClipsBouncePostSheet: View {
    let count: Int
    let go: (String, Double, Double?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = "now"
    @State private var n = 1
    @State private var unit = 3600
    @State private var startAt = false
    @State private var at = Date().addingTimeInterval(600)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    option("now", "Post now, all at once", "Each goes out right away (uploads run one after another, a minute or two each).")
                    option("spread", "Space them out", "One post every ...")
                    if mode == "spread" {
                        Stepper("Every \(n)", value: $n, in: 1...999)
                        Picker("Unit", selection: $unit) {
                            Text("seconds").tag(1); Text("minutes").tag(60); Text("hours").tag(3600); Text("days").tag(86400)
                        }
                        Toggle("Start at a time", isOn: $startAt)
                        if startAt { DatePicker("Starting", selection: $at, displayedComponents: [.date, .hourAndMinute]) }
                    }
                    option("queue", "Add to the posting queue", "They go out at your regular posting times with the rest of the queue.")
                } footer: {
                    if mode == "spread" { Text(preview) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Post \(count) post\(count > 1 ? "s" : "")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(mode == "spread" ? "Schedule" : (mode == "queue" ? "Add to queue" : "Post now")) {
                        let start: Double? = mode == "spread" && startAt ? at.timeIntervalSince1970 : nil
                        if let s = start, s < Date().timeIntervalSince1970 - 60 { return }
                        dismiss()
                        go(mode, Double(max(1, n) * unit), start)
                    }
                    .fontWeight(.semibold)
                    .disabled(mode == "spread" && startAt && at.timeIntervalSince1970 < Date().timeIntervalSince1970 - 60)
                }
            }
        }
    }

    private var preview: String {
        let t0 = startAt ? at.timeIntervalSince1970 : Date().timeIntervalSince1970
        let times = (0..<count).map { CFmt.when(t0 + Double($0 * n * unit)) }
        return "Times: \(times.prefix(6).joined(separator: ", "))\(times.count > 6 ? ", ..." : ""). Shuffled so no page posts twice in a row."
            + (startAt && at.timeIntervalSince1970 < Date().timeIntervalSince1970 - 60 ? " Pick a start time in the future." : "")
    }

    private func option(_ v: String, _ title: String, _ sub: String) -> some View {
        Button { withAnimation(Motion.quick) { mode = v } } label: {
            HStack(alignment: .top, spacing: Space.m) {
                Image(systemName: mode == v ? "largecircle.fill.circle" : "circle").foregroundStyle(mode == v ? Palette.info : Palette.text3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Text(sub).font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
