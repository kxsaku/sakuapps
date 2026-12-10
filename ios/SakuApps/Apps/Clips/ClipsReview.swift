import AVKit
import SwiftUI

/// Review (and Held by QA): watch, fix the post text (saves as you type), edit / trim, approve or reject.
/// Still live after autonomous mode: breaking clips, the Studio short and anything QA held land here.
struct ClipsReview: View {
    @ObservedObject var store: ClipsStore
    let held: Bool
    @State private var clips: [CClip]?
    @State private var songs: [CSong] = []
    @State private var gone: Set<Int> = []
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text(held ? "These failed an automatic check. Approve only if the check was wrong."
                     : "Watch, tweak the caption, approve. Approved clips get scheduled on every platform.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                HStack(spacing: Space.s) {
                    NavigationLink(value: ClipsMoreRoute.direct) { Text("Direct it") }.buttonStyle(SecondaryButtonStyle(compact: true))
                    NavigationLink(value: ClipsMoreRoute.learned) { Text("What it learned") }.buttonStyle(SecondaryButtonStyle(compact: true))
                    if !held { NavigationLink(value: ClipsMoreRoute.held) { Text("Held by QA") }.buttonStyle(SecondaryButtonStyle(compact: true)) }
                }
                if let error { Banner(tone: .bad, text: error) }
                if let clips {
                    let shown = clips.filter { !gone.contains($0.id) }
                    if shown.isEmpty { EmptyNote(text: "Nothing waiting.") }
                    ForEach(shown) { c in
                        ClipsReviewCard(store: store, c: c, songs: songs) { withAnimation(Motion.standard) { _ = gone.insert(c.id) } }
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                } else if error == nil {
                    LoadingBlock(height: 420)
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle(held ? "Held by QA" : "Review")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: store.stamp) { await load() }
    }

    private func load() async {
        do {
            async let list = store.clips(status: held ? "qa_failed" : "review")
            let m = try? await store.music()
            let l = try await list
            songs = m?.songs ?? []
            withAnimation(Motion.standard) { clips = l }
            error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}

struct ClipsReviewCard: View {
    @ObservedObject var store: ClipsStore
    let c: CClip
    let songs: [CSong]
    let removed: () -> Void
    @State private var title = ""
    @State private var caption = ""
    @State private var tags = ""
    @State private var seeded = false
    @State private var saved = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var playing = false
    @State private var transcriptOpen = false
    @State private var editing = false
    @State private var trimming = false
    @State private var rejecting = false
    @State private var reason = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            video
            VStack(alignment: .leading, spacing: Space.m) {
                Text(c.hook_text ?? c.heading).font(Type_.headline).foregroundStyle(Palette.text)
                meta
                scores
                if let k = c.keep_note, !k.isEmpty { Text(k).font(Type_.caption).foregroundStyle(Palette.text3) }
                if !c.issues.isEmpty {
                    Text(c.issues.joined(separator: "\n")).font(Type_.caption).foregroundStyle(Palette.warn)
                        .padding(Space.s).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                texts
                if let t = c.transcript, !t.isEmpty {
                    DisclosureGroup(isExpanded: $transcriptOpen) {
                        Text(t).font(Type_.caption).foregroundStyle(Palette.text3).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                            .textSelection(.enabled)
                    } label: { Text("Transcript").font(Type_.caption).foregroundStyle(Palette.text3) }
                }
                if let r = c.edit?["reply"].string, !r.isEmpty {
                    Text("Your last edit: \(r)").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                actions
            }
            .padding(Space.m)
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .onAppear {
            guard !seeded else { return }
            seeded = true
            title = c.title ?? ""; caption = c.caption ?? ""; tags = (c.hashtags ?? []).joined(separator: " ")
        }
        .sheet(isPresented: $editing) { ClipsEditSheet(store: store, c: c, songs: songs, sent: removed) }
        .sheet(isPresented: $trimming) { ClipsTimelineSheet(store: store, c: c, sent: removed) }
        .alert("Why reject it?", isPresented: $rejecting) {
            TextField("What was wrong with it", text: $reason)
            Button("Cancel", role: .cancel) { reason = "" }
            Button("Reject", role: .destructive) {
                let r = reason
                reason = ""
                Task { if await store.reject(c.id, reason: r) { store.toaster.show("Rejected"); removed() } }
            }
        } message: { Text("Be specific: the moment, length, framing, title. Every future clip learns from this.") }
    }

    @ViewBuilder private var video: some View {
        ZStack {
            if playing {
                ClipsAutoPlayer(store: store, path: "media/clip/\(c.id)")
            } else {
                Button { withAnimation(Motion.quick) { playing = true } } label: {
                    ZStack {
                        ClipsMediaImage(store: store, path: "media/thumb/\(c.id)")
                        Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white)
                            .frame(width: 64, height: 64).background(.black.opacity(0.45), in: Circle())
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 440)
        .background(Color.black)
    }

    private var meta: some View {
        let parts: [String] = [CFmt.type(c.clip_type), c.duration.map { "\(Int($0.rounded()))s" } ?? "",
                               c.variant == "long" ? "long cut" : "", c.music.map { "music: \($0)" } ?? ""].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(parts.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3)
                if let camp = c.campaign, !camp.isEmpty { Pill(text: camp, tone: .info) }
            }
            if let s = c.source_title, !s.isEmpty { Text(s).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2) }
        }
    }

    private var scores: some View {
        let s = c.scores ?? .null
        let items: [(String, String)] = [("overall", s["overall"].string ?? "-"), ("hook", s["hook"].string ?? "-"),
                                         ("clarity", s["clarity"].string ?? "-"), ("payoff", s["payoff"].string ?? "-")]
            + (c.keep_score?.value.map { [("fits your taste", ClipsNum.s($0))] } ?? [])
        return FlowLayout(spacing: 10) {
            ForEach(items.indices, id: \.self) { i in
                HStack(spacing: 4) {
                    Text(items[i].0).font(Type_.caption).foregroundStyle(Palette.text3)
                    Text(items[i].1).font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text)
                }
            }
        }
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("Title").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Text(saved).font(Type_.caption).foregroundStyle(saved.hasPrefix("Not saved") ? Palette.bad : Palette.text3)
                    .contentTransition(.opacity)
            }
            ClipsField(placeholder: "Title", text: Binding(get: { title }, set: { title = String($0.prefix(100)); textChanged() }))
            Text("Description").font(Type_.caption).foregroundStyle(Palette.text3)
            ClipsField(placeholder: "Description", text: Binding(get: { caption }, set: { caption = $0; textChanged() }), multiline: true, minLines: 3)
            Text("Hashtags").font(Type_.caption).foregroundStyle(Palette.text3)
            ClipsField(placeholder: "business podcast money", text: Binding(get: { tags }, set: { tags = $0; textChanged() }), keyboard: .asciiCapable)
        }
    }

    /// Title / description / hashtags save as you type (no re-render, no approve needed), 0.7 s after the last key.
    private func textChanged() {
        saved = "Saving..."
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
            do {
                let _: CClipText = try await store.api.send("POST", "api/clips/\(c.id)/text",
                                                            json: ["title": title, "caption": caption, "hashtags": tags])
                saved = "Saved"
            } catch is CancellationError {
            } catch { saved = "Not saved: " + error.localizedDescription }
        }
    }

    private var actions: some View {
        HStack(spacing: Space.s) {
            Button("Reject") { rejecting = true }.buttonStyle(SecondaryButtonStyle(compact: true)).tint(Palette.bad)
            Button("Edit") { editing = true }.buttonStyle(SecondaryButtonStyle(compact: true))
            Button("Trim / extend") { trimming = true }.buttonStyle(SecondaryButtonStyle(compact: true))
            Spacer(minLength: 0)
            Button {
                busy = true
                Task {
                    let h = tags.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
                    if await store.approve(c.id, title: title, caption: caption, hashtags: h) {
                        store.toaster.show("Approved and scheduled", tone: .ok); removed()
                    }
                    busy = false
                }
            } label: { Text("Approve").padding(.horizontal, 4) }
            .buttonStyle(ClipsBurstButtonStyle(on: false))
            .disabled(busy)
        }
    }
}

/// Plays a signed-in video inline and starts at once.
struct ClipsAutoPlayer: View {
    let store: ClipsStore
    let path: String
    @State private var player: AVPlayer?
    var body: some View {
        ZStack {
            Color.black
            if let player { VideoPlayer(player: player) }
        }
        .onAppear { let p = store.player(path: path); player = p; p.play() }
        .onDisappear { player?.pause() }
    }
}

// MARK: - Edit (re-render with changes)

struct ClipsEditSheet: View {
    @ObservedObject var store: ClipsStore
    let c: CClip
    let songs: [CSong]
    let sent: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picks: [String: String] = [:]
    @State private var trimStart = ""
    @State private var trimEnd = ""
    @State private var hook = ""
    @State private var text = ""
    @State private var busy = false

    private var options: [(String, String, [(String, String)])] {
        let music: [(String, String)] = [("true", "Keep / add a trending song"), ("new", "A different song"), ("false", "No music")]
            + songs.map { (String($0.id), "\($0.title ?? "") - \(($0.artist ?? "").split(separator: ",").first.map(String.init) ?? "")") }
        return [
            ("camera", "Camera", [("default", "Default"), ("smooth", "Smoother"), ("steady", "Steady, one framing")]),
            ("layout", "Layout", [("auto", "Automatic"), ("full", "Whole frame"), ("crop", "Tight crop")]),
            ("sfx", "Sound effects", [("true", "On"), ("false", "Off")]),
            ("music", "Music", music),
            ("music_level", "Music volume", [("quieter", "Quieter"), ("normal", "Normal"), ("louder", "Louder")]),
            ("visuals", "Pop-up pictures", [("true", "On"), ("false", "Off")]),
            ("strip_music", "Music already in the clip", [("true", "Remove it under our song"), ("false", "Keep it")]),
            ("translate", "Foreign speech", [("true", "English subtitles"), ("false", "As spoken")]),
            ("speaker_colors", "Subtitle colours", [("true", "One per speaker"), ("false", "All the same")]),
            ("zoom", "Zoom", [("normal", "Normal"), ("subtle", "Subtle"), ("off", "Off")]),
        ]
    }

    /// The value as the web page's select would show it ("true", "12", "smooth").
    private static func js(_ v: CJ) -> String {
        switch v {
        case .bool(let b): return b ? "true" : "false"
        case .null: return ""
        default: return v.string ?? ""
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(options.indices, id: \.self) { i in
                        let o = options[i]
                        Picker(o.1, selection: Binding(get: { picks[o.0] ?? "" }, set: { picks[o.0] = $0 })) {
                            Text("Keep as is").tag("")
                            ForEach(o.2.indices, id: \.self) { k in Text(o.2[k].1).tag(o.2[k].0) }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("earlier +", text: $trimStart).keyboardType(.numbersAndPunctuation)
                        TextField("later +", text: $trimEnd).keyboardType(.numbersAndPunctuation)
                    }
                } header: { Text("Start / end (seconds)") }
                Section("Headline") { TextField(c.hook_text ?? "", text: $hook) }
                Section("Anything else") {
                    TextField("For example: smoother camera, no whoosh at the start, end right after the laugh.", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Re-render") { go() }.disabled(busy) }
            }
            .onAppear {
                let e = c.edit ?? .null
                for o in options {
                    let cur = Self.js(e[o.0])
                    if o.2.contains(where: { $0.0 == cur }) { picks[o.0] = cur }
                }
            }
        }
    }

    private func go() {
        var controls: [String: Any] = [:]
        for (k, v) in picks where !v.isEmpty {
            if v == "true" { controls[k] = true }
            else if v == "false" { controls[k] = false }
            else if k == "music" && v != "new" { controls[k] = Int(v) ?? v }
            else { controls[k] = v }
        }
        if let s = Double(trimStart.trimmingCharacters(in: .whitespaces)) { controls["trim_start"] = s }
        if let e = Double(trimEnd.trimmingCharacters(in: .whitespaces)) { controls["trim_end"] = e }
        let h = hook.trimmingCharacters(in: .whitespaces)
        if !h.isEmpty { controls["hook_text"] = h }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if controls.isEmpty && t.isEmpty { store.toaster.show("Pick a change or describe one", tone: .warn); return }
        busy = true
        Task {
            if await store.edit(c.id, controls: controls, text: t) {
                store.toaster.show("Re-rendering with your changes. It comes back to Review in a few minutes.", tone: .ok)
                sent(); dismiss()
            }
            busy = false
        }
    }
}

// MARK: - Trim / extend (timeline editor)

/// Watches an AVPlayer's time for the timeline editor.
@MainActor
final class ClipsPlayhead: ObservableObject {
    let player: AVPlayer
    @Published var time: Double = 0
    @Published var failed = false
    /// Stop when the playhead reaches this (Play the clip / Play the ending).
    var stopAt: Double?
    private var token: Any?
    private var statusObs: NSKeyValueObservation?

    init(player: AVPlayer) {
        self.player = player
        token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds.isFinite ? t.seconds : 0
                if let s = self.stopAt, self.time >= s { self.player.pause(); self.stopAt = nil }
            }
        }
        statusObs = player.currentItem?.observe(\.status) { [weak self] item, _ in
            let bad = item.status == .failed
            Task { @MainActor in self?.failed = bad }
        }
    }
    func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        time = max(0, t)
    }
    func stop() {
        player.pause()
        if let token { player.removeTimeObserver(token) }
        token = nil
    }
}

struct ClipsTimelineSheet: View {
    @ObservedObject var store: ClipsStore
    let c: CClip
    let sent: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var d: CTimeline?
    @State private var error: String?
    @State private var wideLoading = false

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    VStack { EmptyNote(text: error); Spacer() }.padding(Space.l)
                } else if let d {
                    if d.has_video == true && !wideLoading {
                        ClipsTimelineEditor(store: store, c: c, d: d, loadWide: loadWide, sent: { sent(); dismiss() }, cancel: { dismiss() })
                    } else {
                        VStack(spacing: Space.l) {
                            if wideLoading || d.fetching == true {
                                ProgressView()
                                Text(wideLoading ? "Loading the whole video. Your clip keeps its place; this takes a minute or two."
                                     : "Downloading the footage again (a minute or two for most videos)...")
                                    .font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.center)
                            } else {
                                Text("The footage for this clip was cleared to save space after it rendered.")
                                    .font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.center)
                                Button("Download it again") {
                                    Task { if await store.fetchSource(c.id, wide: false) { await load() } }
                                }
                                .buttonStyle(PrimaryButtonStyle())
                            }
                        }
                        .padding(Space.xl)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    VStack { LoadingBlock(height: 300); Spacer() }.padding(Space.l)
                }
            }
            .background(Palette.bg)
            .navigationTitle("Trim / extend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let v = try await store.timeline(c.id)
            withAnimation(Motion.standard) { d = v }
            error = nil
            // keep checking while it downloads (every 5 s, or 4 s after "Load the whole video")
            if v.has_video != true || wideLoading {
                if v.fetching == true || wideLoading {
                    try? await Task.sleep(nanoseconds: wideLoading ? 4_000_000_000 : 5_000_000_000)
                    if !Task.isCancelled {
                        if wideLoading, v.fetching != true, v.has_video == true { wideLoading = false }
                        await load()
                    }
                }
            }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func loadWide() {
        Task {
            if await store.fetchSource(c.id, wide: true) {
                wideLoading = true
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await load()
            }
        }
    }
}

struct ClipsTimelineEditor: View {
    @ObservedObject var store: ClipsStore
    let c: CClip
    let d: CTimeline
    let loadWide: () -> Void
    let sent: () -> Void
    let cancel: () -> Void
    @StateObject private var ph: ClipsPlayhead
    @State private var s: Double
    @State private var e: Double
    @State private var zoom = "15"
    @State private var a: Double = 0
    @State private var b: Double = 1
    @State private var busy = false
    @Environment(\.appAccent) private var accent

    init(store: ClipsStore, c: CClip, d: CTimeline, loadWide: @escaping () -> Void, sent: @escaping () -> Void, cancel: @escaping () -> Void) {
        _store = ObservedObject(wrappedValue: store)
        self.c = c; self.d = d; self.loadWide = loadWide; self.sent = sent; self.cancel = cancel
        _ph = StateObject(wrappedValue: ClipsPlayhead(player: store.player(path: "media/source/\(c.id)")))
        _s = State(initialValue: d.start ?? 0)
        _e = State(initialValue: d.end ?? 0)
    }

    static let zooms: [(String, String)] = [("15", "Close"), ("60", "1 min"), ("300", "5 min"), ("all", "All")]
    private var dur: Double { max(d.duration ?? 0, e, 1) }
    private var maxLen: Double { d.max_len ?? 180 }
    private var len: Double { e - s }
    private var bad: Bool { len > maxLen || len < 5 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                VideoPlayer(player: ph.player)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                HStack {
                    Text(String(format: "%.1f s", len) + (len > maxLen ? " (over \(Int(maxLen)) s)" : (len < 5 ? " (too short)" : "")))
                        .font(Type_.headline.monospacedDigit()).foregroundStyle(bad ? Palette.bad : Palette.text)
                    Spacer()
                    Text(ph.failed ? "This file can't play here; the bar and words still work." : CFmt.tenths(ph.time))
                        .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
                track
                HStack {
                    Text(CFmt.tenths(a)); Spacer(); Text(CFmt.tenths(b))
                }
                .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                HStack(spacing: 6) {
                    ForEach(Self.zooms.indices, id: \.self) { i in
                        let z = Self.zooms[i]
                        ClipsChip(text: z.1, on: zoom == z.0) { zoom = z.0; withAnimation(Motion.standard) { win() } }
                    }
                }
                nudge("Start", isStart: true)
                nudge("End", isStart: false)
                FlowLayout(spacing: 6) {
                    Button("Play the clip") { ph.seek(s); ph.stopAt = e; ph.player.play() }.buttonStyle(SecondaryButtonStyle(compact: true))
                    Button("Play the ending") { ph.seek(max(s, e - 5)); ph.stopAt = e; ph.player.play() }.buttonStyle(SecondaryButtonStyle(compact: true))
                    Button("Start here") { s = ph.time; clamp(); withAnimation(Motion.standard) { win() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                    Button("End here") { e = ph.time; clamp(); withAnimation(Motion.standard) { win() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
                if d.section == true {
                    Banner(tone: .info, text: "Only part of the original video was downloaded for this clip (the bar ends where it ends).") {
                        Button("Load the whole video") { ph.player.pause(); loadWide() }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                words
                HStack(spacing: Space.s) {
                    Button("Cancel", action: cancel).buttonStyle(SecondaryButtonStyle())
                    Button("Render this range") { render() }.buttonStyle(PrimaryButtonStyle()).disabled(bad || busy)
                }
                .padding(.top, Space.s)
            }
            .padding(Space.l)
        }
        .onAppear { win(); ph.seek(s) }
        .onDisappear { ph.stop() }
    }

    private func win() {
        if zoom == "all" { a = 0; b = dur }
        else {
            let pad = Double(zoom) ?? 15
            a = max(0, s - pad); b = min(dur, e + pad)
            if b - a < 1 { b = a + 1 }
        }
    }
    private func clamp() {
        s = max(0, min(s, e - 1))
        e = min(dur, max(e, s + 1))
    }
    private func x(_ t: Double, _ w: CGFloat) -> CGFloat { CGFloat((t - a) / max(0.001, b - a)) * w }
    private func t(_ px: CGFloat, _ w: CGFloat) -> Double { a + Double(min(1, max(0, px / max(1, w)))) * (b - a) }

    private var track: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface2)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in ph.seek(t(loc.x, w)) }
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(0.28))
                    .frame(width: max(2, x(e, w) - x(s, w)))
                    .offset(x: x(s, w))
                    .allowsHitTesting(false)
                Rectangle().fill(Palette.text).frame(width: 2)
                    .offset(x: min(w, max(0, x(ph.time, w))) - 1)
                    .allowsHitTesting(false)
                handle(w, isStart: true)
                handle(w, isStart: false)
            }
        }
        .frame(height: 48)
    }

    private func handle(_ w: CGFloat, isStart: Bool) -> some View {
        Capsule().fill(accent)
            .frame(width: 8, height: 48)
            .frame(width: 36, height: 48)
            .contentShape(Rectangle())
            .offset(x: x(isStart ? s : e, w) - 18)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { v in
                    // the drag location is relative to the handle; translate back to the track
                    let base = x(isStart ? s : e, w) - 18
                    let tt = t(base + v.location.x, w)
                    if isStart { s = tt } else { e = tt }
                    clamp()
                    ph.seek(isStart ? s : max(s, e - 0.05))
                }
                .onEnded { _ in
                    if zoom != "all" && (s < a + 2 || e > b - 2) { withAnimation(Motion.standard) { win() } }
                })
    }

    private func nudge(_ label: String, isStart: Bool) -> some View {
        HStack(spacing: 6) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3).frame(width: 36, alignment: .leading)
            ForEach([-1.0, -0.2], id: \.self) { dv in
                Button(dv == -1 ? "-1" : "-0.2") { move(isStart, dv) }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
            Text(CFmt.tenths(isStart ? s : e)).font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                .frame(minWidth: 70)
            ForEach([0.2, 1.0], id: \.self) { dv in
                Button(dv == 1 ? "+1" : "+0.2") { move(isStart, dv) }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
    }

    private func move(_ isStart: Bool, _ dv: Double) {
        if isStart { s += dv } else { e += dv }
        clamp()
        if zoom != "all" && (s < a || e > b) { withAnimation(Motion.standard) { win() } }
        ph.seek(isStart ? s : max(s, e - 3))
    }

    private var words: some View {
        let ctx = (d.words ?? []).filter { w in (w[1].double ?? 0) >= s - 25 && (w[0].double ?? 0) <= e + 25 }
        return Group {
            if ctx.isEmpty {
                Text("No transcript for this part.").font(Type_.caption).foregroundStyle(Palette.text3)
            } else {
                FlowLayout(spacing: 4) {
                    ForEach(ctx.indices, id: \.self) { i in
                        let w = ctx[i]
                        let ws = w[0].double ?? 0, we = w[1].double ?? 0
                        let out = we <= s || ws >= e
                        Text(w[2].str).font(Type_.callout).foregroundStyle(out ? Palette.text3.opacity(0.6) : Palette.text)
                            .onTapGesture { ph.stopAt = nil; ph.seek(ws); ph.player.play() }
                    }
                }
                .padding(Space.m)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
        }
    }

    private func render() {
        busy = true
        Task {
            let st = (s * 100).rounded() / 100, en = (e * 100).rounded() / 100
            if await store.edit(c.id, controls: ["start_at": st, "end_at": en], text: "") {
                store.toaster.show("Rendering your range. It comes back to Review in a few minutes.", tone: .ok)
                sent()
            }
            busy = false
        }
    }
}
