import SwiftUI
import UIKit

/// Humanizer (web: pages/Humanizer.jsx): paste text, pick a profile, run it through StealthWriter and the
/// AI detectors, then copy, edit and re-check, regenerate or start over. One job at a time (the latest row).
/// A top-level screen: put it inside a NavigationStack.
struct LHumanizerScreen: View {
    @ObservedObject var store: LearnStore
    @State private var job: LWriterHumanJob?
    @State private var loading = true
    @State private var input = ""
    @State private var profile = "casual"
    @State private var logs: [LWriterLog] = []
    @State private var showLogs = false
    @State private var editing = false
    @State private var editText = ""
    @State private var saving = false
    @State private var resetting = false
    @Environment(\.appAccent) private var accent

    private static let maxChars = 50_000
    private var viewKey: String {
        guard let j = job else { return loading ? "loading" : "input" }
        switch j.status {
        case "processing", "pending": return "processing"
        case "error": return "error"
        default: return "result"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                switch viewKey {
                case "loading": LoadingBlock(height: 260)
                case "input": inputView.transition(.opacity)
                case "processing": processingView.transition(.opacity)
                case "error": errorView.transition(.opacity)
                default: resultView.transition(.opacity)
                }
            }
            .animation(Motion.standard, value: viewKey)
            .padding(Space.l)
            .padding(.bottom, Space.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Humanizer")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await fetchStatus() }
        .task { await fetchStatus() }
        .task(id: viewKey == "processing") { await pollLoop() }
        .task(id: showLogs && job != nil) { await logLoop() }
    }

    // MARK: input

    private var inputView: some View {
        Card {
            LWriterEditor(text: $input, placeholder: "Paste your text here...", height: 260)
            HStack {
                Text("\(LWriterJSON.words(input)) words / \(input.count.formatted()) chars")
                    .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                Spacer()
                if input.count > Self.maxChars {
                    Text("Max 50,000 characters").font(Type_.caption).foregroundStyle(Palette.bad)
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Profile")
                LWriterSegmented(options: LWriterOption.profiles, selection: $profile)
            }
            .padding(.top, Space.s)
            Button("Humanize") { Task { await start() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || input.count > Self.maxChars)
                .padding(.top, Space.s)
        }
    }

    // MARK: processing

    private static let phaseLabels: [String: String] = [
        "stealthwriter": "StealthWriter Humanizer", "detecting": "AI Detection Check", "rewriting": "Targeted Rewrite", "done": "Complete",
    ]
    private static let phaseOrder = ["stealthwriter", "detecting", "rewriting"]

    /// The server (humanizer.py) reports its Claude rewrite passes as "humanizing". The one exception is the
    /// phase-1 fallback when StealthWriter is down, which still belongs to step 1.
    private var currentPhase: String {
        let raw = job?.phase ?? "stealthwriter"
        guard raw == "humanizing" else { return raw }
        let detail = job?.phaseDetail ?? ""
        if detail.contains("StealthWriter unavailable") || detail.contains("(fallback)") { return "stealthwriter" }
        return "rewriting"
    }

    private var phaseRows: [LWriterPhaseRow] {
        let cur = currentPhase
        let idx = Self.phaseOrder.firstIndex(of: cur) ?? -1
        return Self.phaseOrder.enumerated().map { pair -> LWriterPhaseRow in
            let i = pair.offset, p = pair.element
            let done = i < idx || (cur == "detecting" && p == "stealthwriter")
            let current = p == cur || (p == "detecting" && cur == "rewriting")
            return LWriterPhaseRow(id: p, number: i + 1, label: Self.phaseLabels[p] ?? p, done: done, current: current,
                                   detail: current ? job?.phaseDetail : nil)
        }
    }

    private var processingView: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Card { LWriterPhaseList(rows: phaseRows) }
            logSection
        }
    }

    @ViewBuilder private var logSection: some View {
        LWriterLogToggle(shown: $showLogs)
        if showLogs {
            LWriterLogPanel(title: "Pipeline log", logs: logs, live: viewKey == "processing", time: LWriterLogPanel.localTime)
                .transition(.opacity)
        }
    }

    // MARK: error

    private var errorView: some View {
        Card {
            VStack(spacing: Space.m) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 40, weight: .light)).foregroundStyle(Palette.bad)
                Text("Pipeline Error").font(Type_.headline).foregroundStyle(Palette.bad)
                Text(job?.error ?? "Unknown error").font(Type_.callout).foregroundStyle(Palette.text2)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await reset() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(resetting)
                    .padding(.top, Space.s)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: result

    private var resultView: some View {
        let text = job?.finalText ?? ""
        let inWords = LWriterJSON.words(job?.inputText)
        let outWords = LWriterJSON.words(text)
        return VStack(alignment: .leading, spacing: Space.m) {
            outputCard(text)
            statsRow(inWords, outWords)
            if let d = job?.detection { LWriterDetectionCard(results: d, infoRows: true) }
            if let n = job?.notes, !n.isEmpty { LWriterNotesCard(title: "Pipeline Notes", notes: n, bullets: false) }
            actionRow(text)
            logSection
        }
    }

    private func outputCard(_ text: String) -> some View {
        Card {
            HStack {
                SectionLabel(text: "Output")
                Spacer()
                Button("Copy") { copy(text) }
                    .font(Type_.micro)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(accent.opacity(0.14), in: Capsule())
                    .buttonStyle(PressScale())
            }
            if editing {
                LWriterEditor(text: $editText, height: 300)
                HStack(spacing: Space.s) {
                    Button {
                        Task { await saveEdit() }
                    } label: {
                        HStack(spacing: 6) {
                            if saving { ProgressView().controlSize(.small) }
                            Text("Save & Re-check")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(saving || editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") { withAnimation(Motion.standard) { editing = false } }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            } else {
                Text(text).font(Type_.body).foregroundStyle(Palette.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func statsRow(_ inW: Int, _ outW: Int) -> some View {
        let change: String
        let tone: Color
        if inW > 0 {
            let ratio = Double(outW - inW) / Double(inW)
            let pct = Int((ratio * 100 + 0.5).rounded(.down))       // Math.round
            change = "\(outW > inW ? "+" : "")\(pct)%"
            tone = abs(ratio) < 0.15 ? Palette.ok : Palette.bad
        } else {
            change = "-"; tone = Palette.text3
        }
        return HStack(spacing: Space.s) {
            stat("\(inW)", "Input words", accent)
            stat("\(outW)", "Output words", accent)
            stat(change, "Change", tone)
        }
    }

    private func stat(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 18, weight: .bold).monospacedDigit()).foregroundStyle(tint)
            Text(label).font(.system(size: 11)).foregroundStyle(Palette.text3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func actionRow(_ text: String) -> some View {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                Button("Copy") { copy(text) }.buttonStyle(PrimaryButtonStyle())
                Button { Task { await regenerate() } } label: { Text("Regenerate") }
                    .buttonStyle(LHumanizerWarnButtonStyle())
            }
            HStack(spacing: Space.s) {
                Button("Edit & Re-check") {
                    editText = text
                    withAnimation(Motion.standard) { editing = true }
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("New") { Task { await reset() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(resetting)
            }
        }
        .padding(.top, Space.s)
    }

    // MARK: data

    private func fetchStatus() async {
        do {
            let j = try await store.humanizerStatus()
            withAnimation(Motion.standard) { job = j; loading = false }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { loading = false }
        }
    }

    private func pollLoop() async {
        guard viewKey == "processing" else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { return }
            await fetchStatus()
        }
    }

    private func logLoop() async {
        guard showLogs, job != nil else { return }
        while !Task.isCancelled {
            if let l = try? await store.humanizerLogs(), l.count != logs.count { logs = l }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    // MARK: actions

    private func start() async {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        // Show progress at once; polling picks up the real job.
        withAnimation(Motion.standard) { job = .pending(input: t, profile: profile) }
        do {
            try await store.humanizerStart(text: t, profile: profile)
        } catch {
            store.toaster.show(Self.message(error, "Failed to start"), tone: .bad)
            withAnimation(Motion.standard) { job = nil }
        }
    }

    private func reset() async {
        resetting = true
        do {
            try await store.humanizerReset()
            withAnimation(Motion.standard) {
                job = nil; input = ""; editing = false; logs = []; showLogs = false
            }
            store.toaster.show("Reset", tone: .ok)
        } catch {
            store.toaster.show("Failed to reset", tone: .bad)
        }
        resetting = false
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        store.toaster.show("Copied to clipboard", tone: .ok)
    }

    private func regenerate() async {
        let src = job?.inputText ?? ""
        let prof = job?.profile ?? "casual"
        withAnimation(Motion.standard) {
            job = .pending(input: src, profile: prof)
            logs = []; showLogs = false; editing = false
        }
        do {
            try await store.humanizerRegenerate()
            await fetchStatus()                 // pick up the new job's id and phase right away
        } catch {
            store.toaster.show(Self.message(error, "Failed to regenerate"), tone: .bad)
            await fetchStatus()
        }
    }

    private func saveEdit() async {
        let t = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        saving = true
        do {
            try await store.humanizerEdit(text: t, jobId: job?.id)
            withAnimation(Motion.standard) { editing = false }
            store.toaster.show("Re-checking detection...", tone: .ok)
            await fetchStatus()
        } catch {
            store.toaster.show(Self.message(error, "Failed to save"), tone: .bad)
        }
        saving = false
    }

    /// The server's own message when it sent one (400s like "Text too long"), else the web app's wording.
    private static func message(_ e: Error, _ fallback: String) -> String {
        if let api = e as? APIError, case .server(let status, let m) = api, status < 500, !m.isEmpty { return m }
        return fallback
    }
}

/// The Humanizer's amber Regenerate button.
struct LHumanizerWarnButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type_.headline)
            .foregroundStyle(enabled ? Palette.bg : Palette.text3)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(enabled ? Palette.warn : Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
