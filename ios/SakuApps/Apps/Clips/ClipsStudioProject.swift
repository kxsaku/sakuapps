import AVKit
import SwiftUI

/// One Studio video: Pitch -> Script -> Pictures -> Draft -> Final -> Published, every step editable.
/// Polls its own small stamp every 2.5 s; the progress bar updates in place and the page refetches when the project changes.
struct ClipsStudioProjectView: View {
    @ObservedObject var store: ClipsStore
    let pid: Int
    @Environment(\.dismiss) private var dismiss
    @State private var p: CStudioProject?
    @State private var home: CStudioHome?
    @State private var error: String?
    @State private var step: String?
    @State private var stamp: String?
    @State private var busyText: String?
    @State private var progress: Double = 0
    @State private var settingsOpen = false
    @State private var confirmArchive = false
    @State private var note = ""
    @State private var sendingNote = false
    @State private var picking: CStudioProject.Scene?
    @State private var share: ClipsURL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let error, p == nil {
                    Banner(tone: .bad, text: error) { Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true)) }
                }
                if let p {
                    header(p)
                    status(p)
                    stepBody(p)
                    notesBox(p)
                } else if error == nil {
                    LoadingBlock(height: 90)
                    LoadingBlock(height: 300)
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle(p?.heading ?? "Studio")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { settingsOpen = true } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                    Button { confirmArchive = true } label: { Label("Archive", systemImage: "archivebox") }
                } label: { Image(systemName: "ellipsis.circle") }
                .disabled(p == nil)
            }
        }
        .onAppear {
            // This session's last copy of the project (memory only: its steps seed edit fields once, so an old
            // disk copy could seed stale text) and the Studio home first; load() refreshes it in place.
            if p == nil, let k = ScreenMemo.get("clips.api/studio/\(pid)", as: CStudioProject.self) {
                p = k; busyText = k.busy; progress = k.progress ?? 0
            }
            if home == nil { home = store.known("api/studio") }
        }
        .task { await load(); await poll() }
        .refreshable { await load() }
        .onDisappear { store.stopAudio() }
        .sheet(isPresented: $settingsOpen, onDismiss: { Task { await load() } }) {
            if let p, let home { ClipsStudioSettingsSheet(store: store, p: p, home: home) }
        }
        .sheet(item: $picking, onDismiss: { Task { await load() } }) { sc in
            if let p { ClipsScenePicker(store: store, p: p, sc: sc) }
        }
        .sheet(item: $share) { s in ShareSheet(urls: [s.url]) }
        .confirmationDialog("Archive this video?", isPresented: $confirmArchive, titleVisibility: .visible) {
            Button("Archive") { Task { if await store.studioArchive(pid) { dismiss() } } }
        } message: { Text("It leaves the list. Nothing is deleted.") }
    }

    // MARK: loading

    private func load() async {
        do {
            if home == nil { home = try? await store.studioHome() }
            let fresh = try await store.studioProject(pid)
            // follow the project to its next stage if you were looking at the stage it just finished
            if let old = p, fresh.stage != old.stage, step == old.stage { step = fresh.stage }
            withAnimation(Motion.standard) { p = fresh }
            busyText = fresh.busy; progress = fresh.progress ?? 0
            error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func apply(_ fresh: CStudioProject?) {
        guard let fresh else { return }
        ScreenMemo.set("clips.api/studio/\(pid)", fresh)     // reopening shows the latest, not the last GET
        withAnimation(Motion.standard) { p = fresh }
        busyText = fresh.busy; progress = fresh.progress ?? 0
        stamp = nil
    }

    private func poll() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { break }
            guard let st = try? await store.studioStamp(pid) else { continue }   // offline for a moment
            if let b = st.busy { busyText = b; withAnimation(Motion.quick) { progress = st.progress ?? 0 } }
            if stamp == nil { stamp = st.stamp; continue }
            if st.stamp != stamp, picking == nil, !settingsOpen {
                stamp = st.stamp
                await load()
            }
        }
    }

    private func go(_ stepName: String, _ args: [String: Any] = [:], _ msg: String?) {
        Task {
            if let fresh = await store.studioGo(pid, step: stepName, args: args) {
                if let msg { store.toaster.show(msg) }
                apply(fresh)
            }
        }
    }

    private func current(_ p: CStudioProject) -> String { step ?? p.stage }

    // MARK: header / status / notes

    private func header(_ p: CStudioProject) -> some View {
        let s = CStudioSettings(p.settings)
        let len = s.str("format") == "short" ? "\(Int(s.num("short_seconds"))) s short" : "\(ClipsNum.s(s.num("minutes"))) min"
        let voice = home?.voices[s.str("voice")] ?? s.str("voice")
        let stages = p.stages ?? CStudio.steps
        let reach = stages.firstIndex(of: p.stage) ?? 0
        return VStack(alignment: .leading, spacing: Space.m) {
            Text(p.heading).font(Type_.title).foregroundStyle(Palette.text)
            Text([p.prompt ?? "", len, CStudio.visualLabel(s.str("visuals")), voice, (p.total ?? 0) > 0 ? "now \(CStudio.hms(p.total)) long" : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Type_.caption).foregroundStyle(Palette.text3)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(stages.indices, id: \.self) { k in
                        let st = stages[k]
                        ClipsStepButton(n: k + 1, label: CStudio.stepLabel[st] ?? st, on: st == current(p), done: k < reach, later: k > reach) {
                            withAnimation(Motion.standard) { step = st }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func status(_ p: CStudioProject) -> some View {
        if p.working {
            let queued = (p.jobs ?? []).filter { $0["status"].str == "new" }.count
            Card {
                HStack {
                    Text(busyText ?? p.busy ?? "Starting").font(Type_.headline).foregroundStyle(Palette.text)
                        .contentTransition(.opacity)
                    Spacer()
                    Button("Stop") {
                        Task { if let f = await store.studio(pid, "cancel") { store.toaster.show("Stopped"); apply(f) } }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                ProgressView(value: min(1, max(0, progress))).tint(Palette.info)
                if queued > 1 {
                    Text("\(queued - 1) more step\(queued > 2 ? "s" : "") queued after this.").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
        } else if p.state == "failed" {
            Banner(tone: .bad, text: "Something went wrong. " + (p.error ?? "")) {
                Button("Retry") { Task { apply(await store.studio(pid, "retry")) } }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        } else if let e = p.error, !e.isEmpty {
            Banner(tone: .warn, text: e)
        }
    }

    @ViewBuilder private func notesBox(_ p: CStudioProject) -> some View {
        if !(p.stage == "pitch" && (p.pitch == nil || p.pitch?.isNull == true)) {
            let lr = p.meta?["last_reply"] ?? .null
            Card {
                HStack {
                    Text("Tell it what to change").font(Type_.headline).foregroundStyle(Palette.text)
                    Spacer()
                    if !lr.isNull { Text("Last: \(CFmt.ago(lr["at"].double))").font(Type_.caption).foregroundStyle(Palette.text3) }
                }
                if !lr.isNull {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("You: \(lr["note"].str)").font(Type_.caption).foregroundStyle(Palette.text3)
                        Text(lr["reply"].str).font(Type_.callout).foregroundStyle(Palette.text2)
                    }
                    .padding(Space.m).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                ClipsField(placeholder: p.stage == "pitch" ? "Make it darker and more scientific, focus on the first 10 seconds"
                           : "Scene 4 should show the ocean instead. Make the intro punchier. Slightly slower voice.", text: $note, multiline: true, minLines: 2)
                HStack {
                    Text("Changes only what you mention." + (p.stage == "draft" || p.stage == "final" ? " The draft updates by itself, re-making only the scenes that changed." : ""))
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    Spacer()
                    Button("Apply") { sendNote(note) }.buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(sendingNote || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func sendNote(_ text: String) {
        let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        sendingNote = true
        Task {
            if let f = await store.studio(pid, "notes", ["note": n]) {
                store.toaster.show("Working on it"); note = ""; apply(f)
            }
            sendingNote = false
        }
    }

    // MARK: steps

    @ViewBuilder private func stepBody(_ p: CStudioProject) -> some View {
        switch current(p) {
        case "script":
            ClipsScriptStep(store: store, p: p, apply: apply, go: go, rewriteScene: { n, text in sendNote("Scene \(n): \(text)") })
        case "storyboard":
            ClipsBoardStep(store: store, p: p, apply: apply, go: go, pick: { picking = $0 })
        case "draft":
            ClipsDraftStep(store: store, p: p, apply: apply, go: go, pick: { picking = $0 }, share: downloadShare(_:_:))
        case "final":
            ClipsFinalStep(store: store, p: p, apply: apply, go: go, share: downloadShare(_:_:))
        case "published":
            ClipsPublishedStep(store: store, p: p, back: { withAnimation(Motion.standard) { step = "final" } })
        default:
            ClipsPitchStep(store: store, p: p, apply: apply, go: go)
        }
    }

    private func downloadShare(_ path: String, _ name: String) {
        store.toaster.show("Downloading")
        Task { if let u = await store.download(path, as: name) { share = ClipsURL(url: u) } }
    }
}

struct ClipsStepButton: View {
    let n: Int
    let label: String
    let on: Bool
    let done: Bool
    let later: Bool
    let action: () -> Void
    @Environment(\.appAccent) private var accent
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("\(n)").font(Type_.micro.monospacedDigit())
                    .frame(width: 18, height: 18)
                    .background(done ? Palette.ok.opacity(0.25) : (on ? accent.opacity(0.3) : Palette.surface3), in: Circle())
                Text(label).font(Type_.caption.weight(.medium))
            }
            .foregroundStyle(later ? Palette.text3.opacity(0.5) : (on ? Palette.text : Palette.text2))
            .padding(.horizontal, 10).frame(minHeight: 32)
            .background(on ? accent.opacity(0.14) : Palette.surface1, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? accent.opacity(0.5) : Palette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(later)
        .animation(Motion.quick, value: on)
    }
}

/// The big buttons at the end of a step: a secondary on the left, the main one on the right.
struct ClipsStepActions<L: View, R: View>: View {
    @ViewBuilder var left: L
    @ViewBuilder var right: R
    var body: some View {
        VStack(spacing: Space.s) {
            right
            left
        }
        .padding(.top, Space.s)
    }
}

// MARK: - Settings sheet (project)

struct ClipsStudioSettingsSheet: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let home: CStudioHome
    @Environment(\.dismiss) private var dismiss
    @State private var s = CStudioSettings(.obj([:]))

    private func save(_ changes: [String: Any]) {
        Task { if await store.studio(p.id, "settings", ["changes": changes]) != nil { store.toaster.show("Saved") } }
    }
    private func set(_ k: String, _ v: CJ) { s[k] = v; save([k: v.any]) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack {
                        Text("Voice").font(Type_.caption).foregroundStyle(Palette.text3)
                        Spacer()
                        ClipsVoicePicker(voices: home.voices, voice: Binding(get: { s.str("voice") }, set: { set("voice", .str($0)) }))
                        Button("Play") { store.playAudio("media/studio/voice/\(s.str("voice"))") }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    HStack {
                        Text("Tone").font(Type_.caption).foregroundStyle(Palette.text3)
                        Spacer()
                        Picker("Tone", selection: Binding(get: { s.str("tone") }, set: { set("tone", .str($0)) })) {
                            ForEach(home.tones, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.menu)
                    }
                    HStack {
                        Text("Look").font(Type_.caption).foregroundStyle(Palette.text3)
                        Spacer()
                        Picker("Look", selection: Binding(get: { s.str("visuals") }, set: { set("visuals", .str($0)) })) {
                            ForEach(CStudio.visuals.indices, id: \.self) { i in Text(CStudio.visuals[i].1).tag(CStudio.visuals[i].0) }
                        }.pickerStyle(.menu)
                    }
                    if s.str("format") == "long" {
                        HStack {
                            Text("Target length").font(Type_.caption).foregroundStyle(Palette.text3)
                            Spacer()
                            Picker("Target length", selection: Binding(get: { Int(s.num("minutes", 8)) }, set: { set("minutes", .num(Double($0))) })) {
                                ForEach([1, 3, 5, 8, 10, 12, 15, 20, 25, 30], id: \.self) { Text("\($0) min").tag($0) }
                            }.pickerStyle(.menu)
                        }
                    }
                    HStack {
                        Text("Steps").font(Type_.caption).foregroundStyle(Palette.text3)
                        Spacer()
                        Picker("Steps", selection: Binding(get: { s.bool("review_each_step", true) }, set: { set("review_each_step", .bool($0)) })) {
                            Text("Stop at each step").tag(true); Text("Straight to draft").tag(false)
                        }.pickerStyle(.menu)
                    }
                    Divider().overlay(Palette.line)
                    ClipsStudioSettingsForm(s: $s, music: home.music ?? [], onChange: save)
                    Text("Saved as you change them. Voice, captions and look apply to scenes re-made from now on; music changes re-mix only the sound, no video is re-rendered.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .onAppear { s = CStudioSettings(p.settings) }
        }
    }
}

// MARK: - Step 1: pitch

struct ClipsPitchStep: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let apply: (CStudioProject?) -> Void
    let go: (String, [String: Any], String?) -> Void

    struct Beat: Equatable { var beat: String; var seconds: Double; var summary: String }
    @State private var titles: [String] = []
    @State private var pick = 0
    @State private var angle = ""
    @State private var hook = ""
    @State private var look = ""
    @State private var cl = ""
    @State private var cu = ""
    @State private var cs = ""
    @State private var outline: [Beat] = []
    @State private var factsOpen = false
    @State private var newPitch = false
    @State private var newNote = ""
    @State private var confirmRewrite = false
    @State private var seededAt: Double?

    var body: some View {
        let pt = p.pitch ?? .null
        if pt.isNull {
            EmptyNote(text: p.working ? "Researching and writing the pitch." : "No pitch yet.")
        } else {
            content(pt)
                .onAppear { seed(pt) }
                .onChange(of: p.updated_at) { _, _ in seed(pt) }
                .alert("New pitch", isPresented: $newPitch) {
                    TextField("More shocking, focus on what happens to people", text: $newNote)
                    Button("Cancel", role: .cancel) {}
                    Button("Re-pitch") {
                        let n = newNote.trimmingCharacters(in: .whitespacesAndNewlines)
                        go("pitch", ["note": n.isEmpty ? "a different angle" : n], "Re-pitching"); newNote = ""
                    }
                } message: { Text("What should be different? (Leave empty for a fresh angle.)") }
                .confirmationDialog("Write the script again?", isPresented: $confirmRewrite, titleVisibility: .visible) {
                    Button("Rewrite", role: .destructive) { go("script", [:], "Writing the script") }
                } message: { Text("The current script, pictures and draft are replaced.") }
        }
    }

    private func seed(_ pt: CJ) {
        if seededAt == p.updated_at && !titles.isEmpty { return }
        seededAt = p.updated_at
        titles = pt["titles"].strings; pick = 0
        angle = pt["angle"].str; hook = pt["hook"].str; look = pt["look"].str
        let c = pt["counter"]
        cl = c["label"].str; cu = c["unit"].str; cs = c["start"].isNull ? "" : c["start"].str
        outline = pt["outline"].array.map { Beat(beat: $0["beat"].str, seconds: $0["seconds"].double ?? 60, summary: $0["summary"].str) }
    }

    private func collect() -> [String: Any] {
        var t = titles.map { $0.trimmingCharacters(in: .whitespaces) }
        if pick > 0, pick < t.count, !t[pick].isEmpty { let x = t.remove(at: pick); t.insert(x, at: 0) }
        t = t.filter { !$0.isEmpty }
        var out: [String: Any] = ["titles": t, "angle": angle, "hook": hook, "look": look,
                                  "outline": outline.map { ["beat": $0.beat, "seconds": $0.seconds, "summary": $0.summary] as [String: Any] }]
        let label = cl.trimmingCharacters(in: .whitespaces)
        if label.isEmpty { out["counter"] = NSNull() }
        else {
            out["counter"] = ["label": label, "unit": cu.trimmingCharacters(in: .whitespaces), "start": Double(cs) ?? 0,
                              "decimals": (p.pitch ?? .null)["counter"]["decimals"].int ?? 0] as [String: Any]
        }
        return out
    }

    private func save(reload: Bool = false) async {
        if let f = await store.studio(p.id, "pitch", collect()), reload { seededAt = nil; apply(f) }
    }
    private func saveSoon() { Task { await save() } }

    @ViewBuilder private func content(_ pt: CJ) -> some View {
        let sum = outline.reduce(0) { $0 + $1.seconds }
        Card {
            ClipsLabeled(label: "Title") {
                VStack(spacing: 6) {
                    ForEach(titles.indices, id: \.self) { i in
                        HStack(spacing: Space.s) {
                            Button { pick = i; saveSoon() } label: {
                                Image(systemName: pick == i ? "largecircle.fill.circle" : "circle").foregroundStyle(pick == i ? Palette.info : Palette.text3)
                            }.buttonStyle(.plain)
                            ClipsCommitField(placeholder: "Title", value: titles[i]) { v in if i < titles.count { titles[i] = v; saveSoon() } }
                        }
                    }
                }
            }
            ClipsLabeled(label: "The promise") { ClipsCommitField(placeholder: "", value: angle, multiline: true) { angle = $0; saveSoon() } }
            ClipsLabeled(label: "First 10 seconds") { ClipsCommitField(placeholder: "", value: hook, multiline: true) { hook = $0; saveSoon() } }
            ClipsLabeled(label: "Look of the whole video") { ClipsCommitField(placeholder: "", value: look, multiline: true) { look = $0; saveSoon() } }
            ClipsLabeled(label: "Running counter: one number on screen the whole video (empty label = none)") {
                HStack(spacing: 6) {
                    ClipsCommitField(placeholder: "Label, e.g. ALTITUDE", value: cl) { cl = $0; saveSoon() }
                    ClipsCommitField(placeholder: "Unit", value: cu) { cu = $0; saveSoon() }.frame(width: 80)
                    ClipsCommitField(placeholder: "Start", value: cs, keyboard: .numbersAndPunctuation) { cs = $0; saveSoon() }.frame(width: 90)
                }
            }
            if !pt["why"].str.isEmpty { Text(pt["why"].str).font(Type_.caption).foregroundStyle(Palette.text3) }
        }
        HStack(alignment: .firstTextBaseline) {
            SectionLabel(text: "Chapters")
            Text("\(ClipsNum.s((sum / 60 * 10).rounded() / 10)) min planned").font(Type_.caption).foregroundStyle(Palette.text3)
        }
        Card {
            ForEach(outline.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("\(i + 1)").font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 22)
                        ClipsCommitField(placeholder: "Chapter", value: outline[i].beat) { v in if i < outline.count { outline[i].beat = v; saveSoon() } }
                        ClipsCommitField(placeholder: "s", value: ClipsNum.s(outline[i].seconds), keyboard: .numberPad) { v in
                            if i < outline.count { outline[i].seconds = Double(v) ?? 60; saveSoon() }
                        }
                        .frame(width: 64)
                        Menu {
                            if i > 0 { Button { move(i, -1) } label: { Label("Up", systemImage: "arrow.up") } }
                            if i < outline.count - 1 { Button { move(i, 1) } label: { Label("Down", systemImage: "arrow.down") } }
                            Button(role: .destructive) { remove(i) } label: { Label("Remove", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32).foregroundStyle(Palette.text2) }
                    }
                    ClipsCommitField(placeholder: "What happens in it", value: outline[i].summary, multiline: true) { v in
                        if i < outline.count { outline[i].summary = v; saveSoon() }
                    }
                }
                if i < outline.count - 1 { Divider().overlay(Palette.line) }
            }
            Button("Add chapter") {
                outline.append(Beat(beat: "New chapter", seconds: 60, summary: ""))
                Task { await save(reload: true) }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        if let facts = p.facts, !facts.isEmpty {
            Card {
                DisclosureGroup(isExpanded: $factsOpen) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(facts.indices, id: \.self) { k in
                            if let u = URL(string: facts[k].url ?? "") {
                                Link(facts[k].title ?? facts[k].url ?? "", destination: u).font(Type_.caption)
                            } else { Text(facts[k].title ?? "").font(Type_.caption).foregroundStyle(Palette.text2) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                } label: { Text("Research it stands on (\(facts.count))").font(Type_.caption).foregroundStyle(Palette.text3) }
            }
        }
        ClipsStepActions {
            Button("New pitch") { newPitch = true }.buttonStyle(SecondaryButtonStyle())
        } right: {
            Button("Write the script") {
                Task {
                    await save()
                    if p.stage != "pitch" { confirmRewrite = true } else { go("script", [:], "Writing the script") }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func move(_ i: Int, _ d: Int) {
        let j = i + d
        guard j >= 0, j < outline.count else { return }
        outline.swapAt(i, j)
        Task { await save(reload: true) }
    }
    private func remove(_ i: Int) {
        guard i < outline.count else { return }
        outline.remove(at: i)
        Task { await save(reload: true) }
    }
}

// MARK: - Scene editor (script / board)

struct ClipsSceneEditor: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let sc: CStudioProject.Scene
    let compact: Bool
    let apply: (CStudioProject?) -> Void
    let rewrite: (Int, String) -> Void
    @State private var open: Bool
    @State private var markChanged = false
    @State private var confirmDelete = false
    @State private var rewriting = false
    @State private var rewriteText = ""

    init(store: ClipsStore, p: CStudioProject, sc: CStudioProject.Scene, compact: Bool,
         apply: @escaping (CStudioProject?) -> Void, rewrite: @escaping (Int, String) -> Void) {
        _store = ObservedObject(wrappedValue: store); self.p = p; self.sc = sc; self.compact = compact; self.apply = apply; self.rewrite = rewrite
        _open = State(initialValue: !compact)
    }

    private var changed: Bool { markChanged || sc.changed == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("\(sc.n)").font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text)
                Text("\(CStudio.hms(sc.start)) · \(String(format: "%.1f", sc.sec)) s").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                if changed { Pill(text: "changed", tone: .warn) }
                Spacer()
                ClipsSceneMenu(compact: compact, op: op, rewrite: { rewriting = true }, delete: { confirmDelete = true })
            }
            ClipsCommitField(placeholder: "Narration", value: sc.narration, multiline: true) { field("narration", $0) }
            DisclosureGroup(isExpanded: $open) {
                VStack(alignment: .leading, spacing: 6) {
                    ClipsCommitField(placeholder: "What is on screen", value: sc.visual ?? "", multiline: true) { field("visual", $0) }
                    HStack(spacing: 6) {
                        ClipsCommitField(placeholder: "On-screen text (optional)", value: sc.onscreen ?? "") { field("onscreen", $0) }
                        let label = (p.pitch ?? .null)["counter"]["label"].str
                        if !label.isEmpty {
                            ClipsCommitField(placeholder: label, value: sc.counter.map { ClipsNum.s($0) } ?? "", keyboard: .numbersAndPunctuation) { field("counter", $0) }
                                .frame(width: 100)
                        }
                    }
                    ClipsMotionPicker(motion: sc.motion ?? "auto") { field("motion", $0) }
                    if CStudioSettings(p.settings).str("visuals") != "ai" {
                        ClipsCommitField(placeholder: "Footage searches, comma separated", value: (sc.queries ?? []).joined(separator: ", ")) { v in
                            post(["queries": v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }])
                        }
                    }
                }
                .padding(.top, 6)
            } label: { Text("Picture, on-screen text, camera").font(Type_.caption).foregroundStyle(Palette.text3) }
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(changed ? Palette.warn.opacity(0.5) : Palette.line, lineWidth: 1))
        .confirmationDialog("Delete this scene?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { op("delete") }
        }
        .alert("Rewrite scene \(sc.n)", isPresented: $rewriting) {
            TextField("Make it scarier and add a real number", text: $rewriteText)
            Button("Cancel", role: .cancel) { rewriteText = "" }
            Button("Rewrite") {
                let t = rewriteText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { rewrite(sc.n, t) }
                rewriteText = ""
            }
        }
    }

    private func field(_ k: String, _ v: String) { post([k: v]) }

    private func post(_ body: [String: Any]) {
        Task {
            if await store.studio(p.id, "scene/\(sc.id)", body) != nil { withAnimation(Motion.quick) { markChanged = true } }
        }
    }

    private func op(_ name: String) {
        Task { apply(await store.studio(p.id, "scene/\(sc.id)/op", ["op": name])) }
    }
}

struct ClipsSceneMenu: View {
    let compact: Bool
    let op: (String) -> Void
    let rewrite: () -> Void
    let delete: () -> Void
    var body: some View {
        Menu {
            if !compact {
                Button { op("up") } label: { Label("Up", systemImage: "arrow.up") }
                Button { op("down") } label: { Label("Down", systemImage: "arrow.down") }
                Button { op("split") } label: { Label("Split", systemImage: "scissors") }
                Button { op("merge_next") } label: { Label("Join next", systemImage: "arrow.down.to.line") }
                Button { op("insert_after") } label: { Label("Add after", systemImage: "plus") }
            }
            Button(action: rewrite) { Label("Rewrite", systemImage: "wand.and.stars") }
            Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text2)
                .frame(width: 36, height: 32).contentShape(Rectangle())
        }
    }
}

struct ClipsMotionPicker: View {
    let motion: String
    let set: (String) -> Void
    var body: some View {
        HStack {
            Text("Camera").font(Type_.caption).foregroundStyle(Palette.text3)
            Spacer()
            Picker("Camera", selection: Binding(get: { motion }, set: { set($0) })) {
                ForEach(CStudio.motions.indices, id: \.self) { i in Text(CStudio.motions[i].1).tag(CStudio.motions[i].0) }
            }
            .pickerStyle(.menu)
        }
    }
}

// MARK: - Step 2: script

struct ClipsScriptStep: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let apply: (CStudioProject?) -> Void
    let go: (String, [String: Any], String?) -> Void
    let rewriteScene: (Int, String) -> Void
    @State private var confirmRewrite = false

    var body: some View {
        if p.scenes.isEmpty {
            EmptyNote(text: p.working ? "Writing the script." : "No script yet.")
        } else {
            let s = CStudioSettings(p.settings)
            let words = p.scenes.reduce(0) { $0 + $1.narration.split(whereSeparator: { $0.isWhitespace }).count }
            let est = Double(words) / (2.55 * max(0.1, s.num("speed", 1)))
            let beats = (p.pitch ?? .null)["outline"].array
            Text("\(p.scenes.count) scenes · \(CFmt.full(words)) words · about \(CStudio.hms(est)) spoken\(s.str("format") == "long" ? " (target \(ClipsNum.s(s.num("minutes"))) min)" : ""). Edits save when you leave a box.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            ForEach(p.scenes.indices, id: \.self) { i in
                let sc = p.scenes[i]
                if i == 0 || p.scenes[i - 1].beat != sc.beat {
                    let b = sc.beat ?? 0
                    let name = beats.indices.contains(b) ? beats[b]["beat"].str : ""
                    SectionLabel(text: name.isEmpty ? "Chapter \(b + 1)" : name).padding(.top, Space.s)
                }
                ClipsSceneEditor(store: store, p: p, sc: sc, compact: false, apply: apply, rewrite: rewriteScene)
                    .id("\(sc.id)-\(sc.stamp ?? 0)")
            }
            ClipsStepActions {
                Button("Rewrite the whole script") { confirmRewrite = true }.buttonStyle(SecondaryButtonStyle())
            } right: {
                Button(p.stage == "script" ? "Make pictures and voice" : "Update pictures and voice") {
                    go("visuals", [:], "Making pictures and voices")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .confirmationDialog("Rewrite the whole script?", isPresented: $confirmRewrite, titleVisibility: .visible) {
                Button("Rewrite", role: .destructive) { go("script", [:], "Rewriting") }
            } message: { Text("Every scene is written again from the pitch. Your edits to this script are lost.") }
        }
    }
}

// MARK: - Step 3: pictures

struct ClipsBoardCard: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let sc: CStudioProject.Scene
    let pick: () -> Void
    var watch: (() -> Void)? = nil
    @State private var markChanged = false

    var body: some View {
        let a = sc.asset ?? .null
        let src: String = a["source"].str == "ai" ? (a["standin"].truthy ? "AI stand-in" : "AI") : a["source"].str
        VStack(alignment: .leading, spacing: Space.s) {
            Button(action: pick) {
                ZStack(alignment: .topLeading) {
                    if sc.has_pic == true {
                        ClipsMediaImage(store: store, path: "media/studio/scene/\(sc.id)/pic?t=\(sc.stamp ?? 0)")
                    } else {
                        ZStack {
                            Palette.surface3
                            Text(p.working ? "Making" : "No picture").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                    HStack {
                        Text("\(sc.n)").font(Type_.micro.monospacedDigit()).foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule())
                        Spacer()
                        if a["kind"].str == "video" {
                            Text("Video").font(Type_.micro).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule())
                        }
                    }
                    .padding(6)
                }
                .aspectRatio(CStudioSettings(p.settings).str("format") == "short" ? 9.0 / 16.0 : 16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 360)
                .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            }
            .buttonStyle(PressScale())
            HStack(spacing: 6) {
                if let watch { Button("Watch", action: watch).buttonStyle(SecondaryButtonStyle(compact: true)) }
                Text([CStudio.hms(sc.start), String(format: "%.1f s", sc.sec), src, sc.locked == true ? "yours" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                if markChanged || sc.changed == true { Pill(text: "changed", tone: .warn) }
                Spacer()
                if sc.voiced == true {
                    Button("Voice") { store.playAudio("media/studio/scene/\(sc.id)/voice?t=\(Int(Date().timeIntervalSince1970))") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            ClipsCommitField(placeholder: "Narration", value: sc.narration, multiline: true, minLines: 3) { post(["narration": $0]) }
            HStack(spacing: 6) {
                Picker("Camera", selection: Binding(get: { sc.motion ?? "auto" }, set: { post(["motion": $0]) })) {
                    ForEach(CStudio.motions.indices, id: \.self) { i in Text(CStudio.motions[i].1).tag(CStudio.motions[i].0) }
                }
                .pickerStyle(.menu)
                ClipsCommitField(placeholder: "On-screen text", value: sc.onscreen ?? "") { post(["onscreen": $0]) }
            }
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
            .strokeBorder(markChanged || sc.changed == true ? Palette.warn.opacity(0.5) : Palette.line, lineWidth: 1))
    }

    private func post(_ body: [String: Any]) {
        Task { if await store.studio(p.id, "scene/\(sc.id)", body) != nil { withAnimation(Motion.quick) { markChanged = true } } }
    }
}

struct ClipsBoardStep: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let apply: (CStudioProject?) -> Void
    let go: (String, [String: Any], String?) -> Void
    let pick: (CStudioProject.Scene) -> Void
    @State private var confirmRemake = false

    var body: some View {
        if p.scenes.isEmpty {
            EmptyNote(text: "No scenes yet.")
        } else {
            let missing = p.scenes.filter { $0.has_pic != true }.count
            let standin = p.scenes.filter { ($0.asset ?? .null)["standin"].truthy }.count
            Text("\(p.scenes.count) scenes\(missing > 0 ? " · \(missing) still without a picture" : "")\(standin > 0 ? " · \(standin) stand-in pictures (add the Cloudflare key in Setup for full quality)" : ""). Tap a picture to change it.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            ForEach(p.scenes) { sc in
                ClipsBoardCard(store: store, p: p, sc: sc, pick: { pick(sc) }).id("\(sc.id)-\(sc.stamp ?? 0)")
            }
            ClipsStepActions {
                Button("Re-make every picture") { confirmRemake = true }.buttonStyle(SecondaryButtonStyle())
            } right: {
                Button(p.draft == true ? "Update the draft" : "Make the draft") { go("draft", [:], "Making the draft") }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .confirmationDialog("Re-make every picture?", isPresented: $confirmRemake, titleVisibility: .visible) {
                Button("Re-make") { go("visuals", ["force": true], "Re-making pictures") }
            } message: { Text("Pictures you picked yourself stay.") }
        }
    }
}

// MARK: - Picture picker

struct ClipsScenePicker: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let sc: CStudioProject.Scene
    @Environment(\.dismiss) private var dismiss
    @State private var visual = ""
    @State private var q = ""
    @State private var kind = ""
    @State private var alts: [CJ]?
    @State private var searching = false
    @State private var note: String?
    @State private var link = ""
    @State private var trim = ""
    @State private var busy = false

    private var ai: Bool { CStudioSettings(p.settings).str("visuals") != "real" }
    private var isVideo: Bool { (sc.asset ?? .null)["kind"].str == "video" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text(sc.narration).font(Type_.callout).foregroundStyle(Palette.text2)
                    if sc.has_pic == true {
                        if isVideo {
                            ClipsInlinePlayer(store: store, path: "media/studio/scene/\(sc.id)/clip", height: 200)
                        } else {
                            ClipsMediaImage(store: store, path: "media/studio/scene/\(sc.id)/pic?t=\(sc.stamp ?? 0)", fit: true)
                                .frame(maxWidth: .infinity).frame(height: 200)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        }
                    }
                    ClipsLabeled(label: "Describe the picture") { ClipsField(placeholder: "", text: $visual, multiline: true, minLines: 2) }
                    VStack(spacing: Space.s) {
                        if ai {
                            Button("New AI picture") { Task { await saveVis(); await op(["op": "new_picture"], "Making a new picture") } }
                                .buttonStyle(PrimaryButtonStyle())
                            Button("New AI picture from this description") {
                                Task { await saveVis(); await op(["op": "new_picture", "seed": Int.random(in: 1...90000)], "Making a new picture") }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                        Button("Re-record voice") { Task { await op(["op": "revoice"], "Re-recording") } }.buttonStyle(SecondaryButtonStyle())
                    }
                    .disabled(busy)
                    SectionLabel(text: "Real footage and photos")
                    HStack(spacing: 6) {
                        ClipsField(placeholder: "Search archives: Apollo launch, coral reef...", text: $q).onSubmit { search() }
                        Picker("", selection: $kind) { Text("Both").tag(""); Text("Video").tag("video"); Text("Photos").tag("image") }
                            .pickerStyle(.menu).fixedSize()
                        Button("Search") { search() }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    grid
                    ClipsLabeled(label: "Or paste a link to any image or video") {
                        HStack(spacing: 6) {
                            ClipsField(placeholder: "https://...", text: $link, keyboard: .URL)
                            Button("Use") {
                                let u = link.trimmingCharacters(in: .whitespaces)
                                if !u.isEmpty { Task { await op(["op": "use_url", "url": u], "Using your link") } }
                            }
                            .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy)
                        }
                    }
                    if isVideo {
                        ClipsLabeled(label: "Start the clip at (seconds into the source)") {
                            HStack(spacing: 6) {
                                ClipsField(placeholder: "0", text: $trim, keyboard: .decimalPad)
                                Button("Set") {
                                    Task {
                                        busy = true
                                        if await store.studio(p.id, "scene/\(sc.id)", ["trim_in": Double(trim) ?? 0]) != nil {
                                            await op(["op": "use_alt", "asset": (sc.asset ?? .null).any], "Moved the start")
                                        }
                                        busy = false
                                    }
                                }
                                .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy)
                            }
                        }
                    }
                }
                .padding(Space.l)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Palette.bg)
            .navigationTitle("Scene \(sc.n): picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            .task {
                visual = sc.visual ?? ""; q = sc.queries?.first ?? ""; trim = ClipsNum.s(sc.trim_in ?? 0)
                if (sc.alts ?? 0) > 0 {
                    note = "Loading the other options it found."
                    if let a = try? await store.sceneAlts(p.id, sc.id) { alts = a; note = nil }
                } else { note = "Search to see options." }
            }
        }
    }

    @ViewBuilder private var grid: some View {
        if searching {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Searching the archives.").font(Type_.caption).foregroundStyle(Palette.text3) }
        } else if let alts {
            if alts.isEmpty { Text("Nothing found. Try other words.").font(Type_.caption).foregroundStyle(Palette.text3) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                ForEach(alts.indices, id: \.self) { i in
                    let c = alts[i]
                    Button { Task { await op(["op": "use_alt", "asset": c.any], "Using that one") } } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            ClipsRemoteImage(url: c["thumb"].string).frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            Text((c["kind"].str == "video" ? "Video" + (c["dur"].double.map { " \(Int($0.rounded()))s" } ?? "") : "Photo") + " · " + c["source"].str)
                                .font(.system(size: 10)).foregroundStyle(Palette.text3).lineLimit(1)
                        }
                    }
                    .buttonStyle(PressScale())
                    .disabled(busy)
                }
            }
        } else if let note {
            Text(note).font(Type_.caption).foregroundStyle(Palette.text3)
        }
    }

    private func saveVis() async {
        if visual != (sc.visual ?? "") { _ = await store.studio(p.id, "scene/\(sc.id)", ["visual": visual]) }
    }

    private func op(_ body: [String: Any], _ msg: String) async {
        busy = true
        if await store.studio(p.id, "scene/\(sc.id)/op", body, timeout: 120) != nil {
            store.toaster.show(msg); dismiss()
        }
        busy = false
    }

    private func search() {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        searching = true
        Task {
            do { alts = try await store.sceneSearch(p.id, sc.id, q: t, kind: kind) } catch { store.report(error) }
            searching = false
        }
    }
}

// MARK: - Step 4: draft

struct ClipsDraftStep: View {
    private func watchAction(_ sc: CStudioProject.Scene) -> (() -> Void)? {
        guard p.draft == true else { return nil }
        return { seek = nil; DispatchQueue.main.async { seek = sc.start } }
    }

    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let apply: (CStudioProject?) -> Void
    let go: (String, [String: Any], String?) -> Void
    let pick: (CStudioProject.Scene) -> Void
    let share: (String, String) -> Void
    @State private var seek: Double?
    @State private var confirmFinal = false

    var body: some View {
        let changed = p.changed ?? 0
        let update = { go("draft", [:], changed > 0 ? "Re-making \(changed) scene\(changed == 1 ? "" : "s")" : "Rendering") }
        if p.draft == true {
            ClipsInlinePlayer(store: store, path: "media/studio/\(p.id)/draft?k=\(p.draft_key?.str ?? "")",
                              height: CStudioSettings(p.settings).str("format") == "short" ? 420 : 210, seek: seek)
            Text("Draft quality (480p) so it is quick. The final is made at 1080p only when you say it looks right.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
        } else {
            EmptyNote(text: p.working ? "Rendering the draft." : "No draft yet.")
        }
        if changed > 0 {
            Banner(tone: .warn, text: "\(changed) scene\(changed == 1 ? "" : "s") changed since this draft. Only those scenes are re-made.") {
                Button("Update the draft", action: update).buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        SectionLabel(text: "Scenes")
        ForEach(p.scenes) { sc in
            ClipsBoardCard(store: store, p: p, sc: sc, pick: { pick(sc) }, watch: watchAction(sc))
                .id("\(sc.id)-\(sc.stamp ?? 0)")
        }
        ClipsStepActions {
            VStack(spacing: Space.s) {
                if p.draft == true {
                    Button("Download draft") { share("media/studio/\(p.id)/draft?dl=1", "\(p.heading.prefix(60)) draft.mp4") }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Button(changed > 0 ? "Update the draft" : "Render the draft again", action: update).buttonStyle(SecondaryButtonStyle())
            }
        } right: {
            Button("Looks right: make the final") {
                if changed > 0 { confirmFinal = true } else { go("final", [:], "Making the final at full quality") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(p.draft != true)
        }
        .confirmationDialog("Some scenes changed", isPresented: $confirmFinal, titleVisibility: .visible) {
            Button("Make the final anyway") { go("final", [:], "Making the final at full quality") }
        } message: { Text("\(changed) scene(s) changed since this draft. The final will include the changes, which you have not watched yet.") }
    }
}

// MARK: - Step 5: final

struct ClipsFinalStep: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let apply: (CStudioProject?) -> Void
    let go: (String, [String: Any], String?) -> Void
    let share: (String, String) -> Void
    @State private var thumbText = ""
    @State private var thumbScene = 0
    @State private var title = ""
    @State private var desc = ""
    @State private var tags = ""
    @State private var hashtags = ""
    @State private var later = false
    @State private var at = Date().addingTimeInterval(3600)
    @State private var confirmPublish = false
    @State private var chaptersOpen = false
    @State private var creditsOpen = false
    @State private var seeded = false
    @State private var platforms: [String: Bool] = [:]
    @State private var thumbStamp = Int(Date().timeIntervalSince1970)

    private var short: Bool { CStudioSettings(p.settings).str("format") == "short" }

    var body: some View {
        let m = p.meta ?? .null
        Group {
            if p.final == true {
                ClipsInlinePlayer(store: store, path: "media/studio/\(p.id)/final?k=\(p.final_key?.str ?? "")", height: short ? 420 : 210)
            } else {
                EmptyNote(text: p.working ? "Rendering the final." : "No final yet.")
            }
            thumbCard
            textCard(m)
            if !short { shortCard }
            publishCard
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            thumbText = m["thumbnail_text"].str
            title = m["title"].str.isEmpty ? (p.title ?? "") : m["title"].str
            desc = m["description"].str
            tags = m["tags"].strings.joined(separator: ", ")
            hashtags = m["hashtags"].strings.joined(separator: " ")
            thumbScene = p.scenes.first?.id ?? 0
            platforms = CStudioSettings(p.settings).platforms
        }
        .onChange(of: p.updated_at) { _, _ in thumbStamp = Int(Date().timeIntervalSince1970) }
        .confirmationDialog(later ? "Schedule it?" : "Publish now?", isPresented: $confirmPublish, titleVisibility: .visible) {
            Button(later ? "Schedule" : "Publish") {
                let plats: [String: Any] = platforms.mapValues { $0 as Any }
                let when: Any = later ? at.timeIntervalSince1970 as Any : NSNull()
                go("publish", ["platforms": plats, "at": when], later ? "Scheduled" : "Publishing")
            }
        } message: {
            Text("\(title.isEmpty ? p.heading : title) goes to \(targets)\(later ? " at " + CFmt.dateTime(at.timeIntervalSince1970) : " right away").")
        }
    }

    private var targets: String {
        ["youtube", "facebook", "instagram"].filter { platforms[$0] == true }.map { CFmt.platform($0) }.joined(separator: ", ")
    }

    private var thumbCard: some View {
        Card {
            Text("Thumbnail").font(Type_.headline).foregroundStyle(Palette.text)
            if p.thumb == true {
                ClipsMediaImage(store: store, path: "media/studio/\(p.id)/thumb?t=\(thumbStamp)", fit: true)
                    .frame(maxWidth: .infinity).frame(height: short ? 300 : 180)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            } else {
                Text("Made with the final.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            ClipsLabeled(label: "Words on it") { ClipsField(placeholder: "", text: $thumbText) }
            HStack {
                Text("Picture from scene").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Picker("Picture from scene", selection: $thumbScene) {
                    ForEach(p.scenes) { sc in Text("\(sc.n). \(String(sc.narration.prefix(40)))").tag(sc.id) }
                }
                .pickerStyle(.menu)
            }
            HStack {
                Button("Make thumbnail") {
                    Task {
                        await saveText(quiet: true)
                        go("thumb", ["text": thumbText.trimmingCharacters(in: .whitespaces), "scene_id": thumbScene], "Making the thumbnail")
                    }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(!(p.final == true || p.draft == true))
                if p.thumb == true {
                    Button("Download") { share("media/studio/\(p.id)/thumb?dl=1", "\(p.heading.prefix(60)).jpg") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    private func textCard(_ m: CJ) -> some View {
        Card {
            Text("Post text").font(Type_.headline).foregroundStyle(Palette.text)
            ClipsLabeled(label: "Title  \(title.count)/100") {
                ClipsField(placeholder: "", text: Binding(get: { title }, set: { title = String($0.prefix(100)) }))
            }
            ClipsLabeled(label: "Description") { ClipsField(placeholder: "", text: $desc, multiline: true, minLines: 5) }
            ClipsLabeled(label: "Tags") { ClipsField(placeholder: "", text: $tags) }
            ClipsLabeled(label: "Hashtags") { ClipsField(placeholder: "", text: $hashtags) }
            let chapters = m["chapters"].array
            if !chapters.isEmpty {
                DisclosureGroup(isExpanded: $chaptersOpen) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(chapters.indices, id: \.self) { k in
                            Text("\(CStudio.hms(chapters[k][0].double)) \(chapters[k][1].str)").font(Type_.caption).foregroundStyle(Palette.text2)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("Chapters added to the description (\(chapters.count))").font(Type_.caption).foregroundStyle(Palette.text3) }
            }
            let credits = m["credits"].strings
            if !credits.isEmpty {
                DisclosureGroup(isExpanded: $creditsOpen) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(credits.indices, id: \.self) { k in Text(credits[k]).font(Type_.caption).foregroundStyle(Palette.text2) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("Footage credits (\(credits.count))").font(Type_.caption).foregroundStyle(Palette.text3) }
            }
            Button("Save text") { Task { await saveText(quiet: false) } }.buttonStyle(SecondaryButtonStyle(compact: true))
        }
    }

    @ViewBuilder private var shortCard: some View {
        Card {
            HStack {
                Text("Short from this video").font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                if p.short_clip_id != nil {
                    NavigationLink(value: ClipsMoreRoute.review) { Text("In Review").font(Type_.caption.weight(.semibold)) }
                }
            }
            if p.short == true {
                ClipsInlinePlayer(store: store, path: "media/studio/\(p.id)/short?t=\(thumbStamp)", height: 380)
            } else {
                Text(p.final == true ? "It picks the strongest 30-60 seconds, makes it vertical with big captions and puts it in Review with your other clips."
                     : "Made after the final.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Button(p.short == true ? "Pick a different part" : "Make the short") { go("short", [:], "Cutting the short") }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(p.final != true)
        }
    }

    private var publishCard: some View {
        Card {
            Text("Publish").font(Type_.headline).foregroundStyle(Palette.text)
            FlowLayout(spacing: 6) {
                ForEach(["youtube", "facebook", "instagram"], id: \.self) { k in
                    ClipsChip(text: CFmt.platform(k) + (k == "instagram" ? " (15 min max)" : ""), on: platforms[k] == true) {
                        platforms[k] = !(platforms[k] == true)
                        let pl: [String: Any] = platforms.mapValues { $0 as Any }
                        Task { _ = await store.studio(p.id, "settings", ["changes": ["platforms": pl]]) }
                    }
                }
            }
            Picker("", selection: $later) { Text("Now").tag(false); Text("Schedule").tag(true) }.pickerStyle(.segmented)
            if later {
                DatePicker("When", selection: $at, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .font(Type_.callout)
            }
            VStack(spacing: Space.s) {
                Button("Publish") {
                    Task {
                        await saveText(quiet: true)
                        if targets.isEmpty { store.toaster.show("Pick where to post", tone: .warn); return }
                        confirmPublish = true
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(p.final != true)
                if p.final == true {
                    Button("Download video") { share("media/studio/\(p.id)/final?dl=1", "\(p.heading.prefix(60)).mp4") }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private func saveText(quiet: Bool) async {
        let body: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespaces), "description": desc,
            "tags": tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            "hashtags": hashtags.split(whereSeparator: { $0.isWhitespace }).map { String($0).hasPrefix("#") ? String($0.dropFirst()) : String($0) }.filter { !$0.isEmpty },
            "thumbnail_text": thumbText.trimmingCharacters(in: .whitespaces),
        ]
        if await store.studio(p.id, "meta", body) != nil, !quiet { store.toaster.show("Saved") }
    }
}

// MARK: - Step 6: published

struct ClipsPublishedStep: View {
    @ObservedObject var store: ClipsStore
    let p: CStudioProject
    let back: () -> Void
    var body: some View {
        if p.final == true {
            ClipsInlinePlayer(store: store, path: "media/studio/\(p.id)/final", height: CStudioSettings(p.settings).str("format") == "short" ? 420 : 210)
        }
        Card {
            Text("Where it is").font(Type_.headline).foregroundStyle(Palette.text)
            let posts = p.posts ?? []
            if posts.isEmpty { Text("Nothing posted yet.").font(Type_.caption).foregroundStyle(Palette.text3) }
            ForEach(posts.indices, id: \.self) { i in
                let x = posts[i]
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(CFmt.platform(x.platform)).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        Spacer()
                        Pill(text: CFmt.status(x.status), tone: x.status == "posted" ? .ok : (x.status == "failed" ? .bad : .neutral))
                        if let s = x.url, let u = URL(string: s) { Link("Open", destination: u).font(Type_.caption.weight(.semibold)) }
                        if let v = x.views { Text("\(CFmt.full(v)) views").font(Type_.caption).foregroundStyle(Palette.text3) }
                    }
                    if let e = x.error, !e.isEmpty { Text(e).font(Type_.caption).foregroundStyle(Palette.warn) }
                }
            }
        }
        Button("Change something and re-publish", action: back).buttonStyle(SecondaryButtonStyle())
    }
}
