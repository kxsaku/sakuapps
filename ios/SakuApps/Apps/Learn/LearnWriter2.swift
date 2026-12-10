import SwiftUI
import UniformTypeIdentifiers

// MARK: - Entry on the assignment page

/// The assignment page's AI row (web: AssignmentDetail.jsx type pill, "Use as Essay", "Complete with AI").
/// Shows nothing for assignments the web app offers no AI for.
struct LWriterEntry: View {
    @ObservedObject var store: LearnStore
    let assignment: LAssignment
    var onPosted: (() -> Void)? = nil
    @State private var aiType: String?
    @State private var manual: String?
    @State private var open = false
    @Environment(\.appAccent) private var accent

    private var types: [String] { assignment.submissionTypes }
    private var effective: String? {
        (manual ?? LWriterMemory.type(assignment.id)) ?? (types.contains("discussion_topic") ? "discussion" : (aiType == "essay" ? "essay" : nil))
    }
    private var canManuallySetEssay: Bool {
        effective == nil && types.contains("online_text_entry") && assignment.quiz_id == nil && !types.contains("external_tool")
    }
    private var showAI: Bool {
        guard effective != nil else { return false }
        let stillOpen = assignment.sub_state != "graded" || (assignment.isMissing && assignment.submitted_at == nil)
        return stillOpen && !(assignment.locked_for_user?.value ?? false)
    }

    var body: some View {
        Group {
            if effective != nil || canManuallySetEssay {
                Card {
                    HStack {
                        SectionLabel(text: "Write with AI")
                        Spacer()
                        if let t = effective {
                            Button {
                                let n = t == "discussion" ? "essay" : "discussion"
                                withAnimation(Motion.quick) { manual = n }
                                LWriterMemory.setType(assignment.id, n)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(t == "essay" ? "Essay" : "Discussion")
                                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                                }
                                .font(Type_.micro)
                                .foregroundStyle(t == "essay" ? Palette.info : Palette.ok)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background((t == "essay" ? Palette.info : Palette.ok).opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(PressScale())
                            .accessibilityLabel("Type: \(t == "essay" ? "Essay" : "Discussion"). Tap to switch.")
                        } else {
                            Button {
                                withAnimation(Motion.quick) { manual = "essay" }
                                LWriterMemory.setType(assignment.id, "essay")
                            } label: {
                                Label("Use as Essay", systemImage: "plus")
                                    .font(Type_.micro)
                                    .foregroundStyle(Palette.text2)
                                    .padding(.horizontal, 10).frame(height: 26)
                                    .overlay(Capsule().strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    if showAI {
                        Button { open = true } label: { Label("Complete with AI", systemImage: "bolt") }
                            .buttonStyle(PrimaryButtonStyle())
                        Text(effective == "essay"
                             ? "Writes an essay from the course material, checks it against AI detectors, and lets you review it before anything is submitted."
                             : "Writes a discussion post from the course material, checks it against AI detectors, and lets you review it before anything is posted.")
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .transition(.opacity)
            }
        }
        // Runs whenever detection matters: an open online_text_entry assignment always shows the card
        // ("Use as Essay" at least), so this modifier is always attached when it is needed.
        .task(id: assignment.id) {
            let t = types
            guard !t.contains("discussion_topic"), assignment.quiz_id == nil, !t.contains("external_tool") else { return }
            let gradedButMissing = assignment.sub_state == "graded" && assignment.isMissing && assignment.submitted_at == nil
            guard t.contains("online_text_entry"), assignment.sub_state != "graded" || gradedButMissing,
                  !(assignment.locked_for_user?.value ?? false) else { return }
            if let x = try? await store.writerAIType(assignment.id) { withAnimation(Motion.standard) { aiType = x } }
        }
        .fullScreenCover(isPresented: $open) {
            LWriterScreen(store: store, assignmentId: assignment.id, assignmentName: assignment.name,
                          assignmentType: effective ?? "discussion", submissionTypes: types, onPosted: onPosted)
        }
    }
}

// MARK: - The AI discussion / essay screen

/// Full-screen AI pipeline for one assignment (web: DiscussionAIModal). Anything not passed in is
/// loaded: the name and submission types from the assignment, the type by the web app's rules.
struct LWriterScreen: View {
    @ObservedObject var store: LearnStore
    let assignmentId: Int
    var assignmentName: String? = nil
    var assignmentType: String? = nil
    var submissionTypes: [String]? = nil
    var onPosted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    // Assignment
    @State private var name = ""
    @State private var type = "discussion"
    @State private var subTypes: [String] = []

    // Pipeline
    @State private var status: LWriterStatus?
    @State private var loaded = false
    @State private var loadError: String?
    @State private var pollOn = false
    @State private var pollGen = 0
    @State private var showLogs = false
    @State private var logs: [LWriterLog] = []

    // Start options
    @State private var profile = "casual"
    @State private var paragraphs = 2
    @State private var lengthSuggestion: String?
    @State private var format = "none"
    @State private var detectedFormat: String?
    @State private var uploads: [LWriterUpload] = []
    @State private var uploading = false
    @State private var importerOpen = false
    @State private var starting = false

    // Needs input
    @State private var answers: [Int: String] = [:]
    @State private var sendingInput = false

    // Ready
    @State private var editing = false
    @State private var editText = ""
    @State private var busy: Set<String> = []
    @State private var suggesting = false
    @State private var suggestion = ""
    @State private var postError: String?
    @State private var citations = false
    @State private var citationsSynced = false
    @State private var resetting = false
    @State private var share: LWriterShareItem?
    @State private var confirmPost = false
    @State private var confirmPDF = false
    @State private var qcAnimated = false
    @FocusState private var suggestFocus: Bool

    private var isEssay: Bool { type == "essay" }
    private var viewKey: String {
        guard let s = status?.status else { return "start" }
        return s == "pending" ? "processing" : s
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if showLogs && ["processing", "ready", "error"].contains(viewKey) {
                        LWriterLogPanel(title: "Pipeline log", logs: logs, live: viewKey == "processing", time: LWriterLogPanel.localTime)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if !loaded {
                        LoadingBlock(height: 160); LoadingBlock(height: 220)
                    } else if let e = loadError, status == nil {
                        Banner(tone: .bad, text: e)
                        Button("Try again") { Task { await firstLoad() } }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        content
                            .id(viewKey)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity))
                    }
                }
                .padding(Space.l)
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await firstLoad() }
        .task(id: pollOn ? pollGen : -1) { await pollLoop() }
        .task(id: showLogs) { await logLoop() }
        .onChange(of: viewKey) { _, _ in
            busy = []; starting = false; sendingInput = false
        }
        .fileImporter(isPresented: $importerOpen, allowedContentTypes: [.pdf]) { r in
            if case .success(let url) = r { Task { await upload(url) } }
        }
        .sheet(item: $share) { LWriterShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
        .confirmationDialog(isEssay ? "Submit to Canvas?" : "Post to Canvas?", isPresented: $confirmPost, titleVisibility: .visible) {
            Button(isEssay ? "Submit to Canvas" : "Post to Canvas") { Task { await post() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(isEssay ? "The text above is submitted as your essay on Canvas." : "The text above is posted to the discussion on Canvas.")
        }
        .confirmationDialog("Upload as PDF?", isPresented: $confirmPDF, titleVisibility: .visible) {
            Button("Upload as PDF") { Task { await uploadPDF() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A formatted PDF of the essay is submitted to Canvas as a file upload.")
        }
    }

    // MARK: toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)) }
                .accessibilityLabel("Close")
                .tint(Palette.text)
        }
        ToolbarItem(placement: .principal) {
            HStack(spacing: Space.s) {
                Text(isEssay ? "AI Essay" : "AI Discussion").font(Type_.headline).foregroundStyle(Palette.text)
                if status != nil {
                    Pill(text: LWriterOption.profileLabel(status?.profile ?? profile).uppercased(), tone: .info)
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if ["processing", "ready", "error"].contains(viewKey) {
                Button {
                    withAnimation(Motion.standard) { showLogs.toggle() }
                } label: {
                    Label("Live Log", systemImage: "doc.text")
                        .labelStyle(.titleAndIcon)
                        .font(Type_.caption.weight(.semibold))
                        .foregroundStyle(showLogs ? accent : Palette.text2)
                }
                .accessibilityAddTraits(showLogs ? .isSelected : [])
            }
        }
    }

    // MARK: views

    @ViewBuilder private var content: some View {
        switch viewKey {
        case "processing": processingView
        case "needs_input": inputView
        case "ready": readyView
        case "posted": postedView
        case "error": errorView
        default: startView
        }
    }

    private var startView: some View {
        VStack(spacing: Space.xl) {
            VStack(spacing: Space.s) {
                Image(systemName: isEssay ? "doc.text" : "bubble.left.and.text.bubble.right")
                    .font(.system(size: 40, weight: .light)).foregroundStyle(accent)
                    .padding(.bottom, Space.s)
                Text(name).font(Type_.headline).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                Text(isEssay
                     ? "AI will analyze the assignment, gather context, write an essay, humanize it, and verify it passes AI detection."
                     : "AI will analyze the assignment, gather context, write a response, humanize it, and verify it passes AI detection.")
                    .font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Space.m)

            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Profile")
                LWriterSegmented(options: LWriterOption.profiles, selection: $profile)
            }

            paragraphSection

            if isEssay {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel(text: "Format")
                    if let f = detectedFormat, f != format {
                        Banner(tone: .warn, text: "Assignment requires \(f.uppercased()) format")
                    }
                    LWriterSegmented(options: LWriterOption.formats, selection: $format)
                }
            }

            uploadSection

            LWriterActionButton(title: isEssay ? "Generate Essay" : "Generate Discussion Post", busy: starting) {
                Task { await startPipeline() }
            }
        }
    }

    private var paragraphSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Paragraphs")
            if let s = lengthSuggestion {
                Banner(tone: .warn, text: "Assignment requires: \(s)")
            }
            HStack(spacing: 0) {
                stepButton("minus", "Fewer paragraphs", enabled: paragraphs > 1) { setParagraphs(paragraphs - 1) }
                Text("\(paragraphs)")
                    .font(.system(size: 26, weight: .bold).monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .contentTransition(.numericText(value: Double(paragraphs)))
                    .frame(maxWidth: .infinity)
                stepButton("plus", "More paragraphs", enabled: paragraphs < 50) { setParagraphs(paragraphs + 1) }
            }
            .padding(Space.xs)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            Text("~\(Self.words(for: paragraphs)) words").font(Type_.caption).foregroundStyle(Palette.text3)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
        }
    }

    private func stepButton(_ symbol: String, _ label: String, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? Palette.text : Palette.text3)
                .frame(width: 52, height: 44)
                .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    static func words(for n: Int) -> Int { n <= 5 ? [80, 160, 250, 350, 450][max(0, n - 1)] : n * 80 }

    private var uploadSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button { importerOpen = true } label: {
                HStack(spacing: Space.s) {
                    if uploading { ProgressView().controlSize(.small); Text("Uploading...") }
                    else { Image(systemName: "paperclip"); Text("Upload Reference (PDF)") }
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(uploading)
            ForEach(uploads) { u in
                HStack(spacing: Space.s) {
                    Image(systemName: "doc").font(.system(size: 13)).foregroundStyle(accent)
                    Text(u.filename).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Space.s)
                    Text("\(u.pages ?? 0) pg").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    Button { Task { await removeUpload(u) } } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.text3)
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(u.filename)")
                }
                .padding(.leading, Space.m)
                .frame(minHeight: 40)
                .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var processingView: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Card { LWriterPhaseList(rows: phaseRows) }
            if let s = status, s.captchaNeeded {
                LWriterCaptchaCard(url: store.writerCaptchaURL, detector: s.captchaDetector)
                    .transition(.opacity)
            }
        }
    }

    private static let phaseLabels: [String: String] = [
        "parsing": "Analyzing Requirements", "context": "Gathering Context", "input": "Needs Your Input",
        "generating": "Writing Response", "humanizing": "Humanizing Text", "stealthwriter": "StealthWriter Humanizer",
        "detecting": "AI Detection Check", "verifying": "Quality Verification", "approval": "Ready for Review",
        "replies": "Generating Replies", "complete": "Posted!", "revising": "Applying Your Suggestion",
    ]
    private static let phaseOrder = ["parsing", "context", "generating", "humanizing", "stealthwriter", "detecting", "verifying", "approval"]

    private var phaseRows: [LWriterPhaseRow] {
        let cur = status?.phase ?? ""
        let idx = Self.phaseOrder.firstIndex(of: cur) ?? -1
        var rows: [LWriterPhaseRow] = []
        // Side jobs (replies, revising) are not steps of the main run; show them as their own current step.
        if idx < 0 && !cur.isEmpty {
            rows.append(LWriterPhaseRow(id: "x-" + cur, number: 0, label: Self.phaseLabels[cur] ?? cur.capitalized,
                                        done: false, current: true, detail: status?.phaseDetail))
        }
        for (i, p) in Self.phaseOrder.enumerated() {
            rows.append(LWriterPhaseRow(id: p, number: i + 1, label: Self.phaseLabels[p] ?? p, done: i < idx,
                                        current: p == cur, detail: p == cur ? status?.phaseDetail : nil))
        }
        return rows
    }

    private var inputView: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: 0) {
                Rectangle().fill(Palette.info).frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Personal Input Needed").font(Type_.headline).foregroundStyle(Palette.info)
                    Text("This assignment asks for personal experiences or opinions. Please answer:")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Space.l)
                Spacer(minLength: 0)
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))

            ForEach(Array((status?.questions ?? []).enumerated()), id: \.offset) { i, q in
                Card {
                    Text(q).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    LWriterEditor(text: Binding(get: { answers[i] ?? "" }, set: { answers[i] = $0 }),
                                  placeholder: "Type your answer...", height: 110)
                }
            }
            LWriterActionButton(title: "Continue Generation", busyText: "Submitting answers...", busy: sendingInput,
                                enabled: answers.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                Task { await submitInput() }
            }
        }
    }

    private var postedView: some View {
        VStack(spacing: Space.m) {
            Image(systemName: "checkmark.circle").font(.system(size: 48, weight: .light)).foregroundStyle(Palette.ok)
                .padding(.bottom, Space.s)
            Text(isEssay ? "Submitted Successfully!" : "Posted Successfully!").font(Type_.title).foregroundStyle(Palette.text)
            Text(isEssay ? "Your essay has been submitted to Canvas." : "Your discussion post has been submitted to Canvas.")
                .font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.center)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle()).padding(.top, Space.l)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.xxl)
    }

    private var errorView: some View {
        VStack(spacing: Space.m) {
            Image(systemName: "xmark.circle").font(.system(size: 44, weight: .light)).foregroundStyle(Palette.bad)
                .padding(.bottom, Space.s)
            Text(status?.error ?? "Pipeline failed").font(Type_.callout).foregroundStyle(Palette.bad)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            LWriterActionButton(title: "Try Again", busy: starting, primary: false) { Task { await startPipeline() } }
                .padding(.top, Space.m)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.xxl)
    }

    // MARK: ready

    private var readyView: some View {
        let s = status
        return VStack(alignment: .leading, spacing: Space.m) {
            previewCard(s)
            if (s?.profile ?? profile) == "formal" { citationsCard }
            details(s)
            if let r = s?.replies, !r.isEmpty { LWriterRepliesSection(replies: r) }
            if let e = postError { Banner(tone: .bad, text: e).transition(.opacity) }
            actions(s)
            if suggesting { suggestBox.transition(.opacity.combined(with: .move(edge: .top))) }
            Button { Task { await reset() } } label: {
                HStack(spacing: 6) {
                    if resetting { ProgressView().controlSize(.mini).tint(accent) }
                    Text(resetting ? "Clearing..." : "Clear & Start Over")
                }
                .font(Type_.caption.weight(.medium))
                .foregroundStyle(resetting ? accent : Palette.text2)
                .padding(.horizontal, Space.l).frame(height: 38)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            }
            .buttonStyle(PressScale())
            .disabled(resetting)
            .frame(maxWidth: .infinity)
            .padding(.top, Space.s)
        }
        .opacity(resetting ? 0 : 1)
        .scaleEffect(resetting ? 0.97 : 1)
        .offset(y: resetting ? 8 : 0)
        .animation(.easeInOut(duration: 0.4), value: resetting)
        .onAppear { animateQuality() }
    }

    /// Detection, quality, requirements, notes and context cards (the web app's details grid).
    @ViewBuilder private func details(_ s: LWriterStatus?) -> some View {
        if let d = s?.detection { LWriterDetectionCard(results: d) }
        if let q = s?.quality {
            LWriterQualityCard(quality: q, minWords: s?.requirements?.wordMin ?? 150, animated: qcAnimated)
        }
        if let r = s?.requirements { LWriterRequirementsCard(req: r) }
        if let n = s?.notes, !n.isEmpty { LWriterNotesCard(title: "Results Explained", notes: n, bullets: true) }
        if let c = s?.context, !c.modules.isEmpty { LWriterContextCard(ctx: c) }
    }

    private func previewCard(_ s: LWriterStatus?) -> some View {
        Card {
            HStack {
                SectionLabel(text: "Post Preview")
                Spacer()
                if !editing, let t = s?.finalText, !t.isEmpty {
                    Text("\(LWriterJSON.words(t)) words").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
            }
            if editing {
                LWriterEditor(text: $editText, height: 320)
                HStack(spacing: Space.s) {
                    LWriterActionButton(title: "Save & Re-check", busyText: "Re-checking...", busy: busy.contains("edit")) {
                        Task { await submitEdit() }
                    }
                    Button("Cancel") { withAnimation(Motion.standard) { editing = false } }
                        .buttonStyle(SecondaryButtonStyle())
                }
            } else {
                Text(s?.finalText ?? "").font(Type_.body).foregroundStyle(Palette.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var citationsCard: some View {
        Card {
            Toggle(isOn: Binding(get: { citations }, set: { v in Task { await toggleCitations(v) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include Citations").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Text(citations ? "AI detection skipped — citations trigger false positives" : "Add APA citations from course materials")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(accent)
        }
    }

    private func actions(_ s: LWriterStatus?) -> some View {
        let canUploadPDF = isEssay && subTypes.contains("online_upload")
        let canReplies = type == "discussion" && s?.replies == nil
        let text = s?.finalText ?? ""
        return VStack(spacing: Space.s) {
            LWriterActionButton(title: isEssay ? "Submit to Canvas" : "Post to Canvas",
                                busyText: isEssay ? "Submitting to Canvas..." : "Posting to Canvas...",
                                busy: busy.contains("post"), enabled: !text.isEmpty) { confirmPost = true }
            if canUploadPDF || isEssay {
                HStack(spacing: Space.s) {
                    if canUploadPDF {
                        Button { confirmPDF = true } label: {
                            HStack(spacing: 6) {
                                if busy.contains("uploadpdf") { ProgressView().controlSize(.small); Text("Uploading PDF...") }
                                else { Image(systemName: "square.and.arrow.up"); Text("Upload as PDF") }
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(busy.contains("uploadpdf") || text.isEmpty)
                    }
                    Button { Task { await downloadPDF() } } label: {
                        HStack(spacing: 6) {
                            if busy.contains("pdf") { ProgressView().controlSize(.small); Text("Generating PDF...") }
                            else { Image(systemName: "arrow.down.doc"); Text("Download as PDF") }
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy.contains("pdf") || text.isEmpty)
                }
            }
            HStack(spacing: Space.s) {
                Button("Edit") {
                    editText = text
                    withAnimation(Motion.standard) { editing = true }
                }
                .buttonStyle(SecondaryButtonStyle())
                LWriterActionButton(title: "Regenerate", busyText: "Regenerating...", busy: busy.contains("regen"), primary: false) {
                    Task { await regenerate() }
                }
            }
            Button {
                withAnimation(Motion.standard) { suggesting.toggle() }
                if suggesting { suggestFocus = true }
            } label: {
                Label("Suggest Changes", systemImage: "text.bubble")
            }
            .buttonStyle(SecondaryButtonStyle())
            if busy.contains("suggest") {
                LWriterActionButton(title: "Apply Suggestion", busyText: "Applying suggestion...", busy: true) {}
            }
            if canReplies {
                LWriterActionButton(title: "Generate Replies to Classmates", busyText: "Generating replies...",
                                    busy: busy.contains("replies"), primary: false) {
                    Task { await generateReplies() }
                }
            }
        }
    }

    private var suggestBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Label("What would you like changed?", systemImage: "text.bubble")
                .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
            TextField("e.g. \"Make it more straightforward\" or \"Add more detail about the second point\"",
                      text: $suggestion, axis: .vertical)
                .lineLimit(3...6)
                .font(Type_.callout)
                .foregroundStyle(Palette.text)
                .focused($suggestFocus)
                .submitLabel(.send)
                .onSubmit { Task { await submitSuggestion() } }
                .padding(Space.m)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            HStack(spacing: Space.s) {
                Button("Apply Suggestion") { Task { await submitSuggestion() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(suggestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") {
                    withAnimation(Motion.standard) { suggesting = false }
                    suggestion = ""
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        .padding(Space.l)
        .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(accent.opacity(0.2), lineWidth: 1))
    }

    // MARK: loading + polling

    private func firstLoad() async {
        if let n = assignmentName { name = n }
        if let t = assignmentType { type = t }
        if let st = submissionTypes { subTypes = st }
        paragraphs = LWriterMemory.paragraphs(assignmentId)
        if assignmentName == nil || assignmentType == nil || submissionTypes == nil {
            if let a = try? await store.assignment(assignmentId) {
                if assignmentName == nil { name = a.name }
                if submissionTypes == nil { subTypes = a.submissionTypes }
                if assignmentType == nil { type = await store.writerEffectiveType(a) ?? "discussion" }
            }
        }
        do {
            let s = try await store.writerStatus(assignmentId)
            // Opened without a type and none saved: an existing run knows what it was started as.
            if assignmentType == nil, LWriterMemory.type(assignmentId) == nil, let t = s?.assignmentType { type = t }
            apply(s, animate: false)
            loadError = nil
            if let s, s.status == "processing" || s.status == "pending" { startPolling() }
        } catch is CancellationError {
            return
        } catch {
            loadError = LFmt.clean(error)
        }
        Task { await loadSideData() }
        withAnimation(Motion.standard) { loaded = true }
    }

    private func loadSideData() async {
        if let r = try? await store.writerRequirements(assignmentId), let s = LWriterJSON.text(r["suggestion"]) {
            withAnimation(Motion.standard) { lengthSuggestion = s }
        }
        if let u = try? await store.writerUploads(assignmentId) { uploads = u }
        if isEssay, let f = try? await store.writerFormat(assignmentId) {
            let fmt = LWriterJSON.text(f["format"]) ?? "none"
            if fmt != "none" {
                detectedFormat = fmt
                if LWriterJSON.str(f["confidence"]) == "high" { format = fmt }
            }
        }
    }

    private func apply(_ s: LWriterStatus?, animate: Bool = true) {
        let oldKey = viewKey
        let newKey: String = s.map { $0.status == "pending" ? "processing" : $0.status } ?? "start"
        if animate && oldKey != newKey {
            withAnimation(Motion.standard) { status = s }
        } else if s != status {
            status = s
        }
        if let s, !citationsSynced { citations = s.citationsEnabled; citationsSynced = true }
    }

    private func startPolling() { pollGen += 1; pollOn = true }

    /// Every 2.5 s until the run settles (ready, posted, error, needs input, cancelled).
    private func pollLoop() async {
        guard pollOn else { return }
        var empty = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { return }
            let result: LWriterStatus?
            do { result = try await store.writerStatus(assignmentId) } catch { continue }
            guard let s = result else {
                // Row not written yet right after a start; give up after ~2 minutes of nothing.
                empty += 1
                if empty > 48 { pollOn = false; return }
                continue
            }
            empty = 0
            apply(s)
            if ["ready", "posted", "error", "needs_input", "cancelled"].contains(s.status) { pollOn = false; return }
        }
    }

    private func logLoop() async {
        guard showLogs else { return }
        while !Task.isCancelled {
            if let l = try? await store.writerLogs(assignmentId), l.count != logs.count {
                logs = l
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    private func animateQuality() {
        guard status?.quality != nil, !qcAnimated else { return }
        Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 1.2)) { qcAnimated = true }
        }
    }

    // MARK: actions

    private func setParagraphs(_ n: Int) {
        let v = max(1, min(50, n))
        withAnimation(Motion.quick) { paragraphs = v }
        LWriterMemory.setParagraphs(assignmentId, v)
    }

    private func upload(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { store.report(APIError.offline("Couldn't read that file.")); return }
        uploading = true
        do {
            let u = try await store.writerUpload(assignmentId, data: data, filename: url.lastPathComponent)
            withAnimation(Motion.standard) { uploads.insert(u, at: 0) }
        } catch { store.report(error) }
        uploading = false
    }

    private func removeUpload(_ u: LWriterUpload) async {
        do {
            try await store.writerDeleteUpload(assignmentId, u.id)
            withAnimation(Motion.standard) { uploads.removeAll { $0.id == u.id } }
        } catch { store.report(error) }
    }

    private func toggleCitations(_ v: Bool) async {
        withAnimation(Motion.quick) { citations = v }
        try? await store.writerCitations(assignmentId, enabled: v)
    }

    private func startPipeline() async {
        guard !starting else { return }
        starting = true
        do {
            try await store.writerStart(assignmentId, profile: profile, type: type, paragraphs: paragraphs, format: format)
            startPolling()            // `starting` clears when the view changes
        } catch {
            starting = false
            store.report(error)
        }
    }

    private func submitInput() async {
        sendingInput = true
        var body: [String: String] = [:]
        for (i, v) in answers { body["q\(i)"] = v }
        do { try await store.writerInput(assignmentId, answers: body); startPolling() }
        catch { sendingInput = false; store.report(error) }
    }

    private func submitEdit() async {
        busy.insert("edit")
        withAnimation(Motion.standard) { editing = false }
        do { try await store.writerEdit(assignmentId, text: editText); startPolling() }
        catch { busy.remove("edit"); store.report(error) }
    }

    private func regenerate() async {
        busy.insert("regen")
        do { try await store.writerRegenerate(assignmentId); startPolling() }
        catch { busy.remove("regen"); store.report(error) }
    }

    private func submitSuggestion() async {
        let t = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        withAnimation(Motion.standard) { suggesting = false }
        busy.insert("suggest")
        do { try await store.writerRevise(assignmentId, suggestion: t); suggestion = ""; startPolling() }
        catch { busy.remove("suggest"); store.report(error) }
    }

    private func post() async {
        busy.insert("post")
        withAnimation(Motion.standard) { postError = nil }
        do {
            try await store.writerPost(assignmentId)
            var d: [String: Any] = ["status": "posted", "phase": "complete"]
            if let id = status?.id { d["id"] = id }
            if let p = status?.profile { d["profile"] = p }
            withAnimation(Motion.standard) { status = LWriterStatus(d) }
            onPosted?()
        } catch {
            busy.remove("post")
            withAnimation(Motion.standard) { postError = error.localizedDescription.isEmpty ? "Failed to post" : LFmt.clean(error) }
        }
    }

    private func generateReplies() async {
        busy.insert("replies")
        do { try await store.writerReplies(assignmentId); startPolling() }
        catch { busy.remove("replies"); store.report(error) }
    }

    private func uploadPDF() async {
        busy.insert("uploadpdf")
        do {
            try await store.writerUploadPDF(assignmentId, text: status?.finalText ?? "")
            store.toaster.show("Submitted to Canvas as a PDF", tone: .ok)
            onPosted?()
            dismiss()
        } catch { store.report(error) }
        busy.remove("uploadpdf")
    }

    private func downloadPDF() async {
        busy.insert("pdf")
        do { share = LWriterShareItem(url: try await store.writerPDF(assignmentId, text: status?.finalText ?? "")) }
        catch { store.report(error) }
        busy.remove("pdf")
    }

    private func reset() async {
        guard !resetting else { return }
        resetting = true
        do {
            try await store.writerReset(assignmentId)
            try? await Task.sleep(nanoseconds: 450_000_000)
            pollOn = false
            withAnimation(Motion.standard) {
                status = nil
                logs = []; showLogs = false
                editing = false; qcAnimated = false
                suggesting = false; suggestion = ""
                postError = nil
                busy = []
            }
            citationsSynced = false
            resetting = false
        } catch {
            resetting = false
            store.report(error)
        }
    }
}
