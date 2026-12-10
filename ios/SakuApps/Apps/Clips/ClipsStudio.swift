import SwiftUI

enum ClipsStudioRoute: Hashable { case project(Int) }

/// A mutable Studio settings dict (format, voice, look...) with typed bindings.
struct CStudioSettings: Equatable {
    var v: [String: CJ]
    init(_ j: CJ) { v = j.object }
    subscript(_ k: String) -> CJ { get { v[k] ?? .null } set { v[k] = newValue } }
    func str(_ k: String, _ d: String = "") -> String { v[k]?.string ?? d }
    func bool(_ k: String, _ d: Bool = false) -> Bool { v[k]?.bool ?? d }
    func num(_ k: String, _ d: Double = 0) -> Double { v[k]?.double ?? d }
    var any: [String: Any] { v.mapValues { $0.any } }
    var platforms: [String: Bool] { v["platforms"]?.object.mapValues { $0.truthy } ?? [:] }
}

// MARK: - Studio home

struct ClipsStudioHome: View {
    @ObservedObject var store: ClipsStore
    let goHome: () -> Void
    @AppStorage("clips.studioTab") private var tab = "make"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Type an idea. It researches, writes, draws, voices and edits it, and stops for your OK at each step.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                Picker("", selection: $tab) {
                    Text("Make a video").tag("make")
                    Text("Check an idea").tag("ideas")
                }
                .pickerStyle(.segmented)
                if tab == "ideas" {
                    ClipsIdeasPane(store: store, make: { text in ClipsStudioMake.prompt = text; withAnimation(Motion.standard) { tab = "make" } })
                } else {
                    ClipsStudioMake(store: store)
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Studio")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClipsStudioRoute.self) { r in
            switch r { case .project(let id): ClipsStudioProjectView(store: store, pid: id) }
        }
        .navigationDestination(for: ClipsMoreRoute.self) { ClipsMoreDestination(store: store, route: $0) }
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
    }
}

struct ClipsStudioMake: View {
    @ObservedObject var store: ClipsStore
    /// The prompt being typed survives leaving the tab (the web app keeps ST.prompt), and Idea check's "Make this" fills it.
    static var prompt = ""
    static var draft: CStudioSettings?
    @State private var home: CStudioHome?
    @State private var error: String?
    @State private var text = ""
    @State private var s = CStudioSettings(.obj([:]))
    @State private var remember = false
    @State private var more = false
    @State private var starting = false
    @State private var path: Int?
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let error, home == nil {
                Banner(tone: .bad, text: error) { Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true)) }
            }
            if let home {
                form(home)
                SectionLabel(text: "Videos")
                if home.projects.isEmpty { EmptyNote(text: "Nothing yet. Type an idea above.") }
                ForEach(home.projects) { p in
                    NavigationLink(value: ClipsStudioRoute.project(p.id)) { ClipsProjectCard(store: store, p: p) }
                        .buttonStyle(PressScale())
                }
            } else if error == nil {
                LoadingBlock(height: 280)
            }
        }
        .onAppear {
            // Last known Studio home first, so the form and the videos are there at once.
            if home == nil, let h: CStudioHome = store.known("api/studio") {
                s = Self.draft ?? CStudioSettings(h.defaults)
                home = h
            }
        }
        .task { text = Self.prompt; await load() }
        .onChange(of: text) { _, t in Self.prompt = t }
        .onChange(of: s) { _, v in Self.draft = v }
        .onDisappear { pollTask?.cancel() }
    }

    private func load() async {
        do {
            let h = try await store.studioHome()
            if Self.draft == nil { Self.draft = CStudioSettings(h.defaults) }
            s = Self.draft ?? CStudioSettings(h.defaults)
            withAnimation(Motion.standard) { home = h }
            error = nil
            pollTask?.cancel()
            if h.projects.contains(where: { $0.state == "working" }) {
                pollTask = Task {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if !Task.isCancelled { await load() }
                }
            }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private var lens: [(Int, String)] {
        s.str("format") == "short" ? [(30, "30 s"), (45, "45 s"), (60, "60 s")]
            : [(1, "1 min"), (3, "3 min"), (5, "5 min"), (8, "8 min"), (10, "10 min"), (15, "15 min"), (20, "20 min")]
    }

    private func setLook(_ v: String, _ home: CStudioHome) {
        s["visuals"] = .str(v)
        // the presenter has her own voice and is made for vertical shorts; the others go back to a narrator
        if v == "presenter" {
            s["voice"] = .str("saku_mochi"); s["format"] = .str("short"); s["caption_style"] = .str("bold")
            s["art_style"] = .str(CStudio.presenterArt)
        } else if s.str("voice") == "saku_mochi" {
            let d = home.defaults["voice"].str
            s["voice"] = .str(d == "saku_mochi" || d.isEmpty ? "am_michael" : d)
        }
    }

    @ViewBuilder private func form(_ home: CStudioHome) -> some View {
        Card {
            TextField("", text: $text, prompt: Text("What if Earth lost all its oxygen for one minute?").foregroundColor(Palette.text3), axis: .vertical)
                .lineLimit(3...8).font(Type_.body).foregroundStyle(Palette.text)
                .padding(Space.m).background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            ClipsLabeled(label: "Format") {
                Picker("", selection: Binding(get: { s.str("format", "long") }, set: { s["format"] = .str($0) })) {
                    Text("Long video").tag("long"); Text("Short").tag("short")
                }.pickerStyle(.segmented)
            }
            ClipsLabeled(label: "Length") {
                let key = s.str("format") == "short" ? "short_seconds" : "minutes"
                FlowLayout(spacing: 6) {
                    ForEach(lens.indices, id: \.self) { i in
                        ClipsChip(text: lens[i].1, on: Int(s.num(key)) == lens[i].0) { s[key] = .num(Double(lens[i].0)) }
                    }
                }
            }
            ClipsLabeled(label: "Look") {
                FlowLayout(spacing: 6) {
                    ForEach(CStudio.visuals.indices, id: \.self) { i in
                        let v = CStudio.visuals[i]
                        ClipsChip(text: v.1, on: s.str("visuals") == v.0) { withAnimation(Motion.quick) { setLook(v.0, home) } }
                    }
                }
            }
            if s.str("visuals") == "presenter" {
                ClipsLabeled(label: "Presenter") {
                    let chars = [("rotate", "Rotate each video")] + (home.characters ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value.name ?? $0.key) }
                    FlowLayout(spacing: 6) {
                        ForEach(chars.indices, id: \.self) { i in
                            ClipsChip(text: chars[i].1, on: s.str("character", "rotate") == chars[i].0) { s["character"] = .str(chars[i].0) }
                        }
                    }
                }
            }
            HStack {
                Text("Voice").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                ClipsVoicePicker(voices: home.voices, voice: Binding(get: { s.str("voice") }, set: { s["voice"] = .str($0) }))
                Button("Play") { store.playAudio("media/studio/voice/\(s.str("voice"))") }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
            HStack {
                Text("Tone").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Picker("Tone", selection: Binding(get: { s.str("tone") }, set: { s["tone"] = .str($0) })) {
                    ForEach(home.tones, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
            }
            ClipsLabeled(label: "Steps") {
                Picker("", selection: Binding(get: { s.bool("review_each_step", true) }, set: { s["review_each_step"] = .bool($0) })) {
                    Text("Stop at each step").tag(true); Text("Straight to draft").tag(false)
                }.pickerStyle(.segmented)
            }
            DisclosureGroup(isExpanded: $more) {
                ClipsStudioSettingsForm(s: $s, music: home.music ?? [], onChange: nil).padding(.top, Space.s)
            } label: { Text("More options").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text2) }
            if home.keys?["cloudflare"] != true && s.str("visuals") != "real" {
                NavigationLink(value: ClipsMoreRoute.setup) {
                    Text("AI pictures are using the free stand-in generator. For full-quality art, add the free Cloudflare key in Setup.")
                        .font(Type_.caption).foregroundStyle(Palette.warn).multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
            }
            HStack {
                Toggle("Remember these settings", isOn: $remember).font(Type_.callout).foregroundStyle(Palette.text2).fixedSize()
                Spacer()
            }
            Button { start() } label: { if starting { ProgressView().tint(Palette.bg) } else { Text("Start") } }
                .buttonStyle(PrimaryButtonStyle()).disabled(starting)
        }
        .navigationDestination(item: $path) { id in ClipsStudioProjectView(store: store, pid: id) }
    }

    private func start() {
        let p = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { store.toaster.show("Type the idea first", tone: .warn); return }
        starting = true
        Task {
            if let id = await store.studioNew(prompt: p, settings: s.any, remember: remember) {
                text = ""; Self.prompt = ""
                path = id
                await load()
            }
            starting = false
        }
    }
}

struct ClipsVoicePicker: View {
    let voices: [String: String]
    @Binding var voice: String
    var body: some View {
        Menu {
            Picker("Voice", selection: $voice) {
                ForEach(voices.sorted { $0.value < $1.value }, id: \.key) { e in Text(e.value).tag(e.key) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(voices[voice] ?? (voice.isEmpty ? "Choose" : voice)).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .font(Type_.callout)
            .frame(maxWidth: 210, alignment: .trailing)
        }
    }
}

struct ClipsProjectCard: View {
    let store: ClipsStore
    let p: CStudioHome.Proj
    @Environment(\.appAccent) private var accent
    var body: some View {
        let i = max(0, CStudio.steps.firstIndex(of: p.stage ?? "") ?? 0)
        HStack(spacing: Space.m) {
            Group {
                if p.thumb == true { ClipsMediaImage(store: store, path: "media/studio/\(p.id)/thumb?t=\(Int(p.updated_at ?? 0))") }
                else { Palette.surface3 }
            }
            .frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(p.title?.isEmpty == false ? p.title! : (p.prompt ?? "")).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 3) {
                    ForEach(CStudio.steps.indices, id: \.self) { k in
                        Capsule().fill(k < i ? Palette.ok : (k == i ? accent : Palette.surface3)).frame(width: 14, height: 4)
                    }
                    Text(CStudio.stepLabel[p.stage ?? ""] ?? "").font(Type_.caption).foregroundStyle(Palette.text3).padding(.leading, 4)
                }
                HStack(spacing: 6) {
                    if p.state == "working" { Pill(text: p.busy ?? "Working", tone: .info) }
                    else if p.state == "failed" { Pill(text: "Needs a retry", tone: .bad) }
                    else if p.stage == "published" { Pill(text: "Published", tone: .ok) }
                    else { Pill(text: "Waiting for you") }
                    Text(CFmt.ago(p.updated_at ?? p.created_at)).font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.s)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// The web app's settingsForm(): art style, speed, captions, music, footage, grade, cuts, short, platforms.
struct ClipsStudioSettingsForm: View {
    @Binding var s: CStudioSettings
    let music: [String]
    /// Called with just the changed keys (project settings save as you change them); nil for the new-video form.
    let onChange: (([String: Any]) -> Void)?

    private func set(_ k: String, _ v: CJ) {
        s[k] = v
        onChange?([k: v.any])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if s.str("visuals") != "real" {
                ClipsLabeled(label: "Art style") {
                    ClipsCommitField(placeholder: "Art style", value: s.str("art_style"), multiline: true) { set("art_style", .str($0)) }
                }
            }
            row("Voice speed") {
                Picker("", selection: Binding(get: { s.num("speed", 1) }, set: { set("speed", .num($0)) })) {
                    ForEach([0.9, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2], id: \.self) { Text("\(ClipsNum.s($0))x").tag($0) }
                }
            }
            row("Captions") { onOff("captions", "On", "Off") }
            row("Caption style") {
                Picker("", selection: Binding(get: { s.str("caption_style", "clean") }, set: { set("caption_style", .str($0)) })) {
                    Text("Clean subtitles").tag("clean"); Text("Big word-by-word").tag("bold")
                }
            }
            row("Music") { onOff("music", "On", "Off") }
            row("Music volume") {
                Picker("", selection: Binding(get: { Int(s.num("music_volume", -24)) }, set: { set("music_volume", .num(Double($0))) })) {
                    ForEach([-30, -27, -24, -21, -18, -15], id: \.self) { v in
                        Text(v == -24 ? "Normal" : (v < -24 ? "Quieter \(v + 24) dB" : "Louder +\(v + 24) dB")).tag(v)
                    }
                }
            }
            row("Track") {
                Picker("", selection: Binding(get: { s.str("music_track") }, set: { set("music_track", $0.isEmpty ? .null : .str($0)) })) {
                    Text("Picked by tone").tag("")
                    ForEach(music, id: \.self) { Text($0).tag($0) }
                }
            }
            if s.str("visuals") != "ai" {
                row("Real footage") {
                    Picker("", selection: Binding(get: { s.str("prefer", "video") }, set: { set("prefer", .str($0)) })) {
                        Text("Prefer video").tag("video"); Text("Photos only").tag("images"); Text("Either").tag("any")
                    }
                }
            }
            row("Colour grade") { onOff("grade", "On", "Off") }
            row("Cuts") {
                Picker("", selection: Binding(get: { s.bool("soft_cuts") }, set: { set("soft_cuts", .bool($0)) })) {
                    Text("Hard cuts").tag(false); Text("Soft fades").tag(true)
                }
            }
            if s.str("format") == "long" { row("Also make a short") { onOff("make_short", "Yes", "No") } }
            ClipsLabeled(label: "Post to") {
                FlowLayout(spacing: 6) {
                    ForEach(["youtube", "facebook", "instagram"], id: \.self) { k in
                        let on = s.platforms[k] ?? false
                        ClipsChip(text: CFmt.platform(k) + (k == "instagram" ? " (up to 15 min)" : ""), on: on) {
                            var pl = s.platforms; pl[k] = !on
                            set("platforms", .obj(pl.mapValues { CJ.bool($0) }))
                        }
                    }
                }
            }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            Spacer()
            c().pickerStyle(.menu)
        }
    }

    private func onOff(_ k: String, _ on: String, _ off: String) -> some View {
        Picker("", selection: Binding(get: { s.bool(k, true) }, set: { set(k, .bool($0)) })) {
            Text(on).tag(true); Text(off).tag(false)
        }
    }
}

/// A text box that saves when you leave it or press return (the web app's onchange), only if the text changed.
struct ClipsCommitField: View {
    let placeholder: String
    let value: String
    var multiline = false
    var minLines = 2
    var keyboard: UIKeyboardType = .default
    let commit: (String) -> Void
    @State private var text = ""
    @State private var seeded = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if multiline {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.text3), axis: .vertical)
                    .lineLimit(minLines...16)
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.text3))
                    .keyboardType(keyboard)
                    .onSubmit { save() }
            }
        }
        .focused($focused)
        .font(Type_.callout)
        .foregroundStyle(Palette.text)
        .padding(.horizontal, Space.m).padding(.vertical, 9)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(focused ? Palette.lineStrong : .clear, lineWidth: 1))
        .onAppear { if !seeded { text = value; seeded = true } }
        .onChange(of: value) { _, v in if !focused { text = v } }
        .onChange(of: focused) { _, f in if !f { save() } }
    }

    private func save() { if text != value { commit(text) } }
}

// MARK: - Idea check

struct ClipsIdeasPane: View {
    @ObservedObject var store: ClipsStore
    let make: (String) -> Void
    @State private var ideas: [CIdea]?
    @State private var error: String?
    @State private var text = ""
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Card {
                HStack(spacing: Space.s) {
                    ClipsField(placeholder: "What if Earth lost all its oxygen for 1 minute", text: $text)
                        .onSubmit { go() }
                    Button("Check") { go() }.buttonStyle(SecondaryButtonStyle(compact: true)).disabled(sending || text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Searches YouTube 18 ways (other wordings, other numbers, 8 languages), reads the closest videos, and looks at their thumbnails to tell AI animation from stock footage. About 2 minutes.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            if let error { Banner(tone: .bad, text: error) }
            if let ideas {
                if ideas.isEmpty { EmptyNote(text: "No checks yet.") }
                ForEach(ideas) { i in ClipsIdeaCard(i: i, make: make, remove: { remove(i) }) }
            } else if error == nil { LoadingBlock(height: 160) }
        }
        .onAppear { if ideas == nil { ideas = store.knownIdeas() } }
        .task {
            // poll every 4 s while a check is running
            while !Task.isCancelled {
                await load()
                let running = ideas?.contains { $0.status == "new" || $0.status == "checking" } ?? false
                if !running { break }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private func load() async {
        do { let v = try await store.ideas(); withAnimation(Motion.standard) { ideas = v }; error = nil }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func go() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        sending = true
        Task {
            if await store.newIdea(t) {
                text = ""
                await load()
                // keep polling while it checks
                while !Task.isCancelled, ideas?.contains(where: { $0.status == "new" || $0.status == "checking" }) == true {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    await load()
                }
            }
            sending = false
        }
    }

    private func remove(_ i: CIdea) {
        Task { if await store.deleteIdea(i.id) { await load() } }
    }
}

struct ClipsIdeaCard: View {
    let i: CIdea
    let make: (String) -> Void
    let remove: () -> Void
    @State private var closeOpen = false

    var body: some View {
        Card {
            if i.status != "done" || i.result == nil || i.result?.isNull == true {
                HStack(alignment: .top) {
                    Text(i.text).font(Type_.headline).foregroundStyle(Palette.text)
                    Spacer()
                    Pill(text: i.status == "failed" ? "Failed" : (i.stage ?? "Waiting"), tone: i.status == "failed" ? .bad : .info)
                }
                if i.status == "failed" {
                    Text(i.error ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                    Button("Remove", action: remove).buttonStyle(SecondaryButtonStyle(compact: true))
                } else {
                    ProgressView().progressViewStyle(.linear).tint(Palette.info)
                }
            } else {
                done(i.result ?? .null)
            }
        }
    }

    @ViewBuilder private func done(_ r: CJ) -> some View {
        let v = CStudio.verdicts[r["verdict"].str] ?? (r["verdict"].str, Tone.neutral)
        let vids = r["videos"].array
        let same = vids.filter { $0["same"].truthy }, close = vids.filter { !$0["same"].truthy }
        HStack(alignment: .top) {
            Text(i.text).font(Type_.headline).foregroundStyle(Palette.text)
            Spacer()
            Pill(text: v.0, tone: v.1)
        }
        if !r["summary"].str.isEmpty { Text(r["summary"].str).font(Type_.callout).foregroundStyle(Palette.text2) }
        let cov = r["coverage"]
        Text("Confidence \(r["confidence"].str). Checked \(cov["phrasings"].str) wordings, \(CFmt.full(cov["videos_seen"].int)) videos (\(cov["languages"].str)). YouTube search never shows everything, so treat \"Open\" as \"nothing findable\".")
            .font(Type_.caption).foregroundStyle(Palette.text3)
        if !same.isEmpty {
            Text("Same premise").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            ForEach(same.indices, id: \.self) { k in vrow(same[k]) }
        }
        if !close.isEmpty {
            DisclosureGroup(isExpanded: $closeOpen) {
                ForEach(close.indices, id: \.self) { k in vrow(close[k]) }
            } label: { Text("\(close.count) close variant\(close.count == 1 ? "" : "s")").font(Type_.caption).foregroundStyle(Palette.text3) }
        }
        let angles = r["angles"].strings
        if !angles.isEmpty {
            Text("Angles nobody has made").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            ForEach(angles, id: \.self) { a in
                HStack(alignment: .top) {
                    Text(a).font(Type_.callout).foregroundStyle(Palette.text2)
                    Spacer()
                    Button("Make this") { make(a) }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
        }
        HStack {
            Button("Make it anyway") { make(i.text) }.buttonStyle(SecondaryButtonStyle(compact: true))
            Button("Remove", action: remove).buttonStyle(SecondaryButtonStyle(compact: true))
        }
    }

    @ViewBuilder private func vrow(_ v: CJ) -> some View {
        let content = HStack(alignment: .top, spacing: Space.s) {
            ClipsRemoteImage(url: v["thumb"].string).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(v["title"].str).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.leading)
                Text([v["channel"].str, "\(CFmt.full(v["views"].int)) views", String(v["published"].str.prefix(10))].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                HStack(spacing: 5) {
                    Pill(text: v["same"].truthy ? "Same premise" : "Close", tone: v["same"].truthy ? .bad : .neutral)
                    if !v["style"].str.isEmpty { Pill(text: v["style"].str.replacingOccurrences(of: "_", with: " ")) }
                    if v["short"].truthy { Pill(text: "Short") }
                }
            }
            Spacer(minLength: 0)
        }
        if let u = URL(string: v["url"].str), !v["url"].str.isEmpty { Link(destination: u) { content }.buttonStyle(.plain) } else { content }
    }
}
