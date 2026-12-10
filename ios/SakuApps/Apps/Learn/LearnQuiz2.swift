import SwiftUI
import Combine

// Views for SakuLearn quizzes (state + calls live in LearnQuiz.swift).
//   LQuizScreen      QuizTaker: ready -> take myself / AI auto-complete (live) / run in background, results
//   LQuizInfoCard    QuizInfoCard from the assignment page: details, previous attempts, open attempt
//   LQuizJobsWidget  QuizBgJobsWidget: floating card that follows background browser-take jobs

// MARK: - Small shared pieces

fileprivate func lqClock(_ secs: Int) -> String {
    let h = secs / 3600, m = (secs % 3600) / 60, s = secs % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

fileprivate func lqConfTone(_ c: Int) -> Tone { c >= 80 ? .ok : (c >= 60 ? .warn : .bad) }

/// The "let the AI do it" action: quieter than the primary button, clearly a different kind of action.
fileprivate struct LQAIButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type_.headline)
            .foregroundStyle(enabled ? Palette.info : Palette.text3)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Palette.info.opacity(enabled ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.info.opacity(0.35), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

fileprivate extension View {
    func lqField() -> some View {
        self.font(Type_.body)
            .foregroundStyle(Palette.text)
            .padding(Space.m)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

fileprivate struct LQStat: View {
    let value: String
    let label: String
    var color: Color = Palette.text
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
        }
        .frame(minWidth: 70)
    }
}

fileprivate struct LQSpinnerCard: View {
    let text: String
    var body: some View {
        Card {
            VStack(spacing: Space.m) {
                ProgressView().controlSize(.large).tint(Palette.text2)
                Text(text).font(Type_.callout).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.l)
        }
    }
}

// MARK: - Screen

struct LQuizScreen: View {
    @StateObject private var m: LQuizModel
    @Environment(\.dismiss) private var dismiss
    private let autostart: LQuizAutoStart?
    private let onDone: (() -> Void)?
    @State private var autostarted = false

    /// `info`: pass it when the caller already has quiz-info (skips one read). `autostart`: demo/screenshot hook.
    /// `onDone`: called ~2 s after a quiz is submitted / sent to the background (default: go back).
    init(store: LearnStore, courseId: Int, quizId: Int, assignmentId: Int?, info: LQuizInfo? = nil,
         autostart: LQuizAutoStart? = nil, onDone: (() -> Void)? = nil) {
        _m = StateObject(wrappedValue: LQuizModel(store: store, courseId: courseId, quizId: quizId,
                                                  assignmentId: assignmentId, info: info))
        self.autostart = autostart
        self.onDone = onDone
    }

    var body: some View {
        Group {
            if m.phase == .taking {
                LQuizTakingView(m: m)
                    .transition(.opacity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) { content }
                        .padding(Space.l)
                        .padding(.bottom, Space.xl)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Palette.bg)
        .navigationTitle(m.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            m.visible = true
            let done = onDone
            let back = dismiss
            m.leave = { if let done { done() } else { back() } }
        }
        .onDisappear { m.disappeared() }
        .task {
            await m.load()
            if let a = autostart, !autostarted {
                autostarted = true
                switch a {
                case .take: await m.startQuiz()
                case .ai: m.startAuto(continueAttempt: m.openSub != nil)
                }
            }
        }
        .sheet(item: $m.openURL) { SafariSheet(url: $0.url).ignoresSafeArea() }
        .confirmationDialog(unansweredTitle, isPresented: unansweredAsk, titleVisibility: .visible) {
            Button("Submit anyway", role: .destructive) {
                m.confirmUnanswered = nil
                Task { await m.submit(force: true) }
            }
            Button("Keep answering", role: .cancel) { m.confirmUnanswered = nil }
        }
    }

    private var unansweredTitle: String {
        "\(m.confirmUnanswered ?? 0) question\(m.confirmUnanswered == 1 ? " is" : "s are") still unanswered. Submit anyway?"
    }
    private var unansweredAsk: Binding<Bool> {
        Binding(get: { m.confirmUnanswered != nil }, set: { if !$0 { m.confirmUnanswered = nil } })
    }

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .ready:
            if m.infoLoading {
                LoadingBlock(height: 320)
            } else {
                LQuizReady(m: m)
            }
        case .loading:
            LQSpinnerCard(text: "Loading quiz...")
        case .submitting:
            LQSpinnerCard(text: "Submitting quiz...")
        case .error:
            Card {
                Banner(tone: .bad, text: m.error ?? "Something went wrong")
                Button("Try again") { m.backToReady() }.buttonStyle(SecondaryButtonStyle())
            }
        case .submitted:
            Card {
                VStack(spacing: Space.s) {
                    Image(systemName: "checkmark.circle").font(.system(size: 44, weight: .regular)).foregroundStyle(Palette.ok)
                        .padding(.bottom, Space.xs)
                    Text("Quiz submitted").font(Type_.title).foregroundStyle(Palette.text)
                    Text("Time taken: \(lqClock(m.elapsed))").font(Type_.callout).foregroundStyle(Palette.text2)
                    Text("\(m.answeredCount) of \(m.questions.count) questions answered").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.m)
            }
        case .autoRunning:
            LQuizAutoRunning(m: m)
        case .autoDone:
            LQuizAutoDone(m: m)
        case .autoIncomplete:
            LQuizAutoIncomplete(m: m)
        case .taking:
            EmptyView()
        }
    }
}

// MARK: - Ready

private struct LQuizReady: View {
    @ObservedObject var m: LQuizModel
    @Environment(\.appAccent) private var accent
    @State private var askBackground = false

    var body: some View {
        let quiz = m.quiz
        let open = m.openSub
        Card {
            VStack(spacing: Space.l) {
                VStack(spacing: Space.s) {
                    Image(systemName: "list.clipboard").font(.system(size: 30, weight: .regular)).foregroundStyle(accent)
                    Text("Ready to begin?").font(Type_.headline).foregroundStyle(Palette.text)
                }
                HStack(spacing: Space.l) {
                    if let n = quiz?.question_count { LQStat(value: "\(n)", label: "Questions", color: accent) }
                    if let t = quiz?.time_limit, t > 0 {
                        LQStat(value: "\(t)m", label: "Time limit", color: Palette.warn)
                    } else {
                        LQStat(value: "None", label: "Time limit", color: Palette.ok)
                    }
                    if let p = quiz?.points_possible { LQStat(value: LFmt.num(p.value), label: "Points") }
                }
                VStack(spacing: Space.xs) {
                    if let info = m.info, info.allowed > 0 {
                        Text("Attempt \(open?.attempt ?? info.used + 1) of \(info.allowed)")
                            .font(Type_.callout).foregroundStyle(Palette.text2)
                    }
                    if let s = LQuizInfo.scoring(quiz?.scoring_policy) {
                        Text(s).font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
                if m.needsAccessCode {
                    TextField("Enter access code...", text: $m.accessCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.center)
                        .lqField()
                        .frame(maxWidth: 260)
                        .transition(.opacity)
                }
                if m.canvasOnly {
                    Banner(tone: .info, text: (m.info?.oneAtATime ?? false
                        ? "Canvas shows this quiz one question at a time, so it can't be answered inside SakuLearn."
                        : "Canvas doesn't allow this quiz to be answered inside SakuLearn.")
                        + " Take it yourself on Canvas, or let AI take it through the browser.")
                }
                if let o = open {
                    Label(o.total != nil ? "Attempt in progress · \(o.answered ?? 0) of \(o.total ?? 0) answered" : "Attempt in progress · still open",
                          systemImage: "clock")
                        .font(Type_.caption.weight(.semibold))
                        .foregroundStyle(Palette.warn)
                }
                if (m.info?.allUsed ?? false) && open == nil {
                    Text("All attempts used").font(Type_.callout).foregroundStyle(Palette.text3)
                } else {
                    actions(open: open != nil)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Run in the background", isPresented: $askBackground, titleVisibility: .visible) {
            Button("Take and submit") { Task { await m.runInBackground(dryRun: false) } }
            Button("Dry run (answer, don't submit)") { Task { await m.runInBackground(dryRun: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The server takes the quiz in its own browser with AI answers. You can leave this page; the progress card follows it.")
        }
    }

    @ViewBuilder private func actions(open: Bool) -> some View {
        VStack(spacing: Space.m) {
            VStack(spacing: Space.xs) {
                SectionLabel(text: "AI answering speed")
                LQuizSpeedPicker(speed: $m.autoSpeed)
                Text(m.autoSpeed == "normal" ? "Realistic, human-like timing" : "Answer as fast as possible")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: 320)

            VStack(spacing: Space.s) {
                Button {
                    Task { await m.startQuiz() }
                } label: {
                    Text(m.canvasOnly ? (open ? "Resume on Canvas" : "Take on Canvas") : (open ? "Resume myself" : "Take quiz"))
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    m.startAuto(continueAttempt: open)
                } label: {
                    Label(open ? "Continue with AI" : "Auto-complete with AI", systemImage: "sparkles")
                }
                .buttonStyle(LQAIButtonStyle())
            }

            Text(explainer(open: open))
                .font(Type_.caption).foregroundStyle(Palette.text3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)

            Button {
                askBackground = true
            } label: {
                HStack(spacing: 6) {
                    if m.backgroundBusy { ProgressView().controlSize(.small) }
                    Label("Run in background", systemImage: "arrow.right.arrow.left")
                }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .disabled(m.backgroundBusy)
        }
    }

    private func explainer(open: Bool) -> String {
        if m.canvasOnly {
            return "\(open ? "Resume" : "Take") on Canvas = opens the quiz in Canvas · \(open ? "Continue" : "Auto-complete") with AI = the AI answers it through the browser"
        }
        return open
            ? "Resume myself = open the quiz and answer it yourself · Continue with AI = the AI fills in the remaining questions for you"
            : "Take quiz = answer it yourself · Auto-complete with AI = the AI answers every question for you"
    }
}

private struct LQuizSpeedPicker: View {
    @Binding var speed: String
    @Namespace private var ns
    @Environment(\.appAccent) private var accent
    private let values = ["lightspeed", "normal"]
    private let labels = ["Lightspeed", "Human pace"]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values.indices, id: \.self) { i in
                let on = speed == values[i]
                Button {
                    withAnimation(Motion.standard) { speed = values[i] }
                } label: {
                    Text(labels[i])
                        .font(Type_.callout.weight(.semibold))
                        .foregroundStyle(on ? Palette.bg : Palette.text2)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if on { Capsule().fill(accent).matchedGeometryEffect(id: "speed", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Palette.surface3, in: Capsule())
        .sensoryFeedback(.selection, trigger: speed)
    }
}

// MARK: - Taking

private struct LQuizTakingView: View {
    @ObservedObject var m: LQuizModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        Color.clear.frame(height: 0).id("lq-top")
                        dots
                        if m.questions.indices.contains(m.current) {
                            LQuizQuestionCard(m: m, q: m.questions[m.current])
                                .id(m.questions[m.current].id)
                                .transition(.opacity)
                        }
                        summary
                    }
                    .padding(Space.l)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: m.current) { _, _ in
                    withAnimation(Motion.standard) { proxy.scrollTo("lq-top", anchor: .top) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { navButtons }
        .onAppear { m.fetchHintIfNeeded() }
    }

    private var topBar: some View {
        let total = max(m.questions.count, 1)
        return VStack(spacing: Space.s) {
            HStack(spacing: Space.m) {
                Text("Q\(m.current + 1)/\(m.questions.count)")
                    .font(Type_.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text)
                ProgressView(value: Double(m.answeredCount), total: Double(total)).tint(accent)
                    .animation(Motion.standard, value: m.answeredCount)
                Text("\(m.answeredCount) answered").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
            HStack(spacing: Space.s) {
                Label(lqClock(m.elapsed), systemImage: "clock")
                    .font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text2)
                if let r = m.remaining {
                    Pill(text: "\(lqClock(r)) left", tone: r < 60 ? .bad : (r < 300 ? .warn : .neutral))
                }
                Spacer(minLength: 0)
                if m.hasStudySession {
                    Toggle(isOn: Binding(get: { m.autoCheck }, set: { m.setAutoCheck($0) })) {
                        Text("AI Auto-Check").font(Type_.caption.weight(.semibold))
                            .foregroundStyle(m.autoCheck ? accent : Palette.text3)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(accent)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .background(Palette.surface1)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var dots: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    ForEach(m.questions.indices, id: \.self) { i in
                        dot(i, m.questions[i]).id(i)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .onChange(of: m.current) { _, new in
                withAnimation(Motion.standard) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    private func dot(_ i: Int, _ q: LQuizQuestion) -> some View {
        let active = i == m.current
        let done = m.answered(q)
        let flag = m.flagged.contains(q.id)
        return Button { m.go(i) } label: {
            Text("\(i + 1)")
                .font(Type_.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(active ? Palette.bg : (done ? Palette.ok : Palette.text2))
                .frame(width: 36, height: 36)
                .background(Circle().fill(active ? accent : (done ? Palette.ok.opacity(0.14) : Palette.surface2)))
                .overlay(Circle().strokeBorder(flag ? Palette.warn : Color.clear, lineWidth: 2))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Question \(i + 1)\(done ? ", answered" : "")\(flag ? ", flagged" : "")")
    }

    @ViewBuilder private var summary: some View {
        let left = m.questions.count - m.answeredCount
        if left > 0 || !m.flagged.isEmpty {
            HStack(spacing: Space.l) {
                if left > 0 { Text("\(left) unanswered").foregroundStyle(Palette.text3) }
                if !m.flagged.isEmpty { Text("\(m.flagged.count) flagged").foregroundStyle(Palette.warn) }
            }
            .font(Type_.caption)
            .frame(maxWidth: .infinity)
        }
    }

    private var navButtons: some View {
        HStack(spacing: Space.s) {
            Button("Previous") { m.go(m.current - 1) }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(m.current == 0)
            if m.current < m.questions.count - 1 {
                Button("Next") { m.go(m.current + 1) }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Button("Submit quiz") { Task { await m.submit() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .environment(\.appAccent, Palette.ok)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .background(Palette.bg.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

private struct LQuizQuestionCard: View {
    @ObservedObject var m: LQuizModel
    let q: LQuizQuestion

    var body: some View {
        let flagged = m.flagged.contains(q.id)
        Card {
            HStack {
                Text("Question \(m.current + 1)" + (q.points_possible.map { " · \(LFmt.num($0.value)) pts" } ?? ""))
                    .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text3)
                Spacer()
                Button { withAnimation(Motion.quick) { m.toggleFlag(q.id) } } label: {
                    Image(systemName: flagged ? "flag.fill" : "flag")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(flagged ? Palette.warn : Palette.text3)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(flagged ? "Remove flag" : "Flag for review")
                .sensoryFeedback(.selection, trigger: flagged)
            }
            if let t = q.question_text, !t.isEmpty {
                CanvasHTML(html: t, open: { m.openURL = IdentifiedURL(url: $0) })
            }
            if m.autoCheck {
                LQuizHintBox(state: m.hints[q.id], open: m.hintOpen.contains(q.id)) { m.toggleHint(q.id) }
            }
            LQuizInput(m: m, q: q)
        }
    }
}

// MARK: - AI hint

private struct LQuizHintBox: View {
    let state: LQuizHintState?
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        switch state {
        case nil:
            EmptyView()
        case .loading?:
            HStack(spacing: Space.s) {
                Image(systemName: "sparkles").foregroundStyle(Palette.info)
                Text("Analyzing question...").font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                ProgressView().controlSize(.small)
            }
            .padding(Space.m)
            .background(Palette.info.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        case .failed(let msg)?:
            Banner(tone: .bad, text: msg)
        case .ready(let h)?:
            let conf = h.confidence?.int ?? 0
            VStack(alignment: .leading, spacing: Space.m) {
                Button(action: toggle) {
                    HStack(spacing: Space.s) {
                        Image(systemName: "sparkles").foregroundStyle(Palette.info)
                        Text("AI hint").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text)
                        Spacer()
                        Pill(text: "\(conf)%", tone: lqConfTone(conf))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open {
                    VStack(alignment: .leading, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Suggested answer").font(Type_.micro).foregroundStyle(Palette.text3)
                            Text(h.suggested_answer?.value ?? "").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                                .textSelection(.enabled)
                        }
                        if let r = h.reasoning, !r.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Reasoning").font(Type_.micro).foregroundStyle(Palette.text3)
                                Text(r).font(Type_.callout).foregroundStyle(Palette.text2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let s = h.sources?.items, !s.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Sources").font(Type_.micro).foregroundStyle(Palette.text3)
                                ForEach(s.indices, id: \.self) { i in
                                    Text(s[i].value).font(Type_.caption).foregroundStyle(Palette.info)
                                }
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(Space.m)
            .background(Palette.info.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.info.opacity(0.25), lineWidth: 1))
        }
    }
}

// MARK: - Answer inputs (every question type the web app handles)

private struct LQuizInput: View {
    @ObservedObject var m: LQuizModel
    let q: LQuizQuestion
    @Environment(\.appAccent) private var accent

    private var answer: LQAnswer? { m.answers[q.id] }

    var body: some View {
        switch q.type {
        case "multiple_choice_question":
            choices(multi: false, plainText: false)
        case "true_false_question":
            choices(multi: false, plainText: true)
        case "multiple_answers_question":
            choices(multi: true, plainText: false)
        case "short_answer_question":
            TextField("Type your answer...", text: textBinding)
                .autocorrectionDisabled()
                .lqField()
        case "numerical_question", "calculated_question":
            TextField("Enter a number...", text: textBinding)
                .keyboardType(.numbersAndPunctuation)
                .lqField()
        case "essay_question":
            editor("Write your response...", minHeight: 170)
        case "fill_in_multiple_blanks_question":
            blanksInput
        case "matching_question":
            matchingInput
        case "multiple_dropdowns_question":
            dropdownInput
        case "file_upload_question":
            Text("File upload questions must be completed on Canvas")
                .font(Type_.callout.italic()).foregroundStyle(Palette.text3)
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        case "text_only_question":
            Text("No answer required").font(Type_.callout.italic()).foregroundStyle(Palette.text3)
        default:
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Question type: \(q.type)").font(Type_.caption).foregroundStyle(Palette.text3)
                editor("Type your answer...", minHeight: 90)
            }
        }
    }

    private var textBinding: Binding<String> {
        Binding(get: { m.answers[q.id]?.string ?? "" }, set: { m.set(q.id, .text($0)) })
    }

    private func editor(_ placeholder: String, minHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: textBinding)
                .scrollContentBackground(.hidden)
                .font(Type_.body)
                .foregroundStyle(Palette.text)
                .frame(minHeight: minHeight)
                .padding(Space.s)
            if (m.answers[q.id]?.string ?? "").isEmpty {
                Text(placeholder).font(Type_.body).foregroundStyle(Palette.text3)
                    .padding(.horizontal, Space.m).padding(.vertical, Space.m + 4)
                    .allowsHitTesting(false)
            }
        }
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    // Choice lists (radio or checkbox)

    private func choices(multi: Bool, plainText: Bool) -> some View {
        VStack(spacing: Space.s) {
            ForEach(q.options) { o in
                let selected = multi ? (answer?.ids.contains(o.id) ?? false) : (answer?.choiceId == o.id)
                Button {
                    withAnimation(Motion.quick) {
                        if multi {
                            var ids = m.answers[q.id]?.ids ?? []
                            if let at = ids.firstIndex(of: o.id) { ids.remove(at: at) } else { ids.append(o.id) }
                            m.set(q.id, .multi(ids))
                        } else {
                            m.set(q.id, .choice(o.id))
                        }
                    }
                } label: {
                    HStack(alignment: .center, spacing: Space.m) {
                        indicator(multi: multi, on: selected)
                        optionLabel(o, plainText: plainText)
                        Spacer(minLength: 0)
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? accent.opacity(0.12) : Palette.surface2,
                                in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                        .strokeBorder(selected ? accent : Palette.line, lineWidth: selected ? 1.5 : 1))
                    .contentShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
                .buttonStyle(PressScale(amount: 0.985))
                .sensoryFeedback(.selection, trigger: selected)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func optionLabel(_ o: LQuizOption, plainText: Bool) -> some View {
        if plainText {
            Text(o.text ?? "").font(Type_.body).foregroundStyle(Palette.text)
        } else if LQuizHTML.needsWeb(o.markup) {
            CanvasHTML(html: o.markup, open: { _ in }).allowsHitTesting(false)
        } else {
            Text(LFmt.plain(o.markup)).font(Type_.body).foregroundStyle(Palette.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func indicator(multi: Bool, on: Bool) -> some View {
        ZStack {
            if multi {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(on ? accent : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(on ? accent : Palette.lineStrong, lineWidth: 1.5))
                if on {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.bg)
                }
            } else {
                Circle().strokeBorder(on ? accent : Palette.lineStrong, lineWidth: 1.5)
                if on { Circle().fill(accent).padding(5) }
            }
        }
        .frame(width: 22, height: 22)
    }

    // Fill in multiple blanks: one text field per [blank]

    private var blanksInput: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(q.blanks, id: \.self) { b in
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(b).font(Type_.caption).foregroundStyle(Palette.text3)
                    TextField("Answer for \(b)...", text: Binding(
                        get: { m.answers[q.id]?.map[b] ?? "" },
                        set: { v in
                            var d = m.answers[q.id]?.map ?? [:]
                            d[b] = v
                            m.set(q.id, .blanks(d))
                        }))
                        .autocorrectionDisabled()
                        .lqField()
                }
            }
        }
    }

    // Matching: each left-hand item picks one match. Dropdowns: each [blank] picks one of its options.

    private func picks() -> [String: Int] {
        var out: [String: Int] = [:]
        for (k, v) in m.answers[q.id]?.map ?? [:] { if let i = Int(v) { out[k] = i } }
        return out
    }

    private func pick(_ key: String, _ id: Int) {
        var d = picks()
        d[key] = id
        withAnimation(Motion.quick) { m.set(q.id, .picks(d)) }
    }

    private var matchingInput: some View {
        let matches = q.matches ?? []
        return VStack(alignment: .leading, spacing: Space.m) {
            ForEach(q.options) { o in
                let chosen = picks()[String(o.id)]
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(o.text ?? o.left ?? "").font(Type_.callout).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Menu {
                        ForEach(matches, id: \.match_id) { mt in
                            Button(mt.text ?? "") { pick(String(o.id), mt.match_id) }
                        }
                    } label: {
                        selectLabel(matches.first { $0.match_id == chosen }?.text)
                    }
                }
            }
        }
    }

    private var dropdownInput: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(q.blanks, id: \.self) { b in
                let opts = q.options.filter { ($0.blank_id ?? "default") == b }
                let chosen = picks()[b]
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(b).font(Type_.caption).foregroundStyle(Palette.text3)
                    Menu {
                        ForEach(opts) { o in
                            Button(o.text ?? "") { pick(b, o.id) }
                        }
                    } label: {
                        selectLabel(opts.first { $0.id == chosen }?.text)
                    }
                }
            }
        }
    }

    private func selectLabel(_ text: String?) -> some View {
        HStack {
            Text(text ?? "Select...")
                .font(Type_.body)
                .foregroundStyle(text == nil ? Palette.text3 : Palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: Space.s)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .lqField()
        .contentShape(Rectangle())
    }
}

// MARK: - AI auto-complete: live progress

private struct LQuizAutoRunning: View {
    @ObservedObject var m: LQuizModel
    @Environment(\.appAccent) private var accent

    private var phaseColor: Color {
        switch m.autoPhase {
        case "context", "browser": return Palette.info
        case "analyzing", "questions", "submitting": return accent
        case "starting": return Palette.warn
        case "answering": return Palette.ok
        default: return Palette.text3
        }
    }

    var body: some View {
        let pct = m.autoTotal > 0 ? Double(m.autoCurrent) / Double(m.autoTotal) : 0
        VStack(alignment: .leading, spacing: Space.m) {
            Card {
                VStack(spacing: Space.s) {
                    ZStack {
                        Circle().fill(Palette.info.opacity(0.14)).frame(width: 56, height: 56)
                        Image(systemName: "sparkles").font(.system(size: 24, weight: .semibold)).foregroundStyle(Palette.info)
                            .symbolEffect(.pulse, options: .repeating)
                    }
                    .padding(.bottom, Space.xs)
                    Text("AI auto-complete").font(Type_.headline).foregroundStyle(Palette.text)
                    Text(m.autoMessage).font(Type_.callout.weight(.semibold)).foregroundStyle(phaseColor)
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                if m.autoTotal > 0 {
                    VStack(spacing: 6) {
                        HStack {
                            Text("Question \(m.autoCurrent) of \(m.autoTotal)")
                            Spacer()
                            Text("\(Int((pct * 100).rounded()))%")
                        }
                        .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                        ProgressView(value: pct).tint(accent).animation(Motion.standard, value: pct)
                    }
                }
                Text("You can leave this page. The quiz keeps going on the server.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }

            if m.autoThinking && !m.autoText.isEmpty {
                HStack(alignment: .top, spacing: Space.m) {
                    Rectangle().fill(accent).frame(width: 3).clipShape(Capsule())
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("AI is thinking about Q\(m.autoCurrent)").font(Type_.caption.weight(.bold)).foregroundStyle(accent)
                        }
                        Text(m.autoText).font(Type_.callout).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            ForEach(m.autoSteps) { p in
                LQuizStepRow(p: p)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct LQuizStepRow: View {
    let p: LQuizStep
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Space.s) {
                Text("Q\(p.question)").font(Type_.caption.weight(.bold).monospacedDigit()).foregroundStyle(Palette.text3)
                    .frame(minWidth: 28)
                Text(p.skipped ? "Already answered — kept" : (p.suggested.isEmpty ? "—" : p.suggested))
                    .font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: Space.xs)
                if p.webVerified {
                    Image(systemName: "globe").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.info)
                        .accessibilityLabel("Web verified")
                }
                if !p.skipped && !p.mapped { Pill(text: "skipped", tone: .bad) }
                if !p.skipped { Pill(text: "\(p.confidence)%", tone: lqConfTone(p.confidence)) }
            }
            if !p.skipped && !p.reasoning.isEmpty {
                Text(p.reasoning).font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 36)
            }
        }
        .padding(.horizontal, Space.m).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .opacity(p.skipped ? 0.7 : 1)
    }
}

// MARK: - AI auto-complete: results

private struct LQuizAutoDone: View {
    @ObservedObject var m: LQuizModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        let r = m.autoResult
        let qs = r?.questions ?? []
        let avg = Int((r?.avg_confidence?.value ?? 0).rounded())
        VStack(alignment: .leading, spacing: Space.m) {
            Card {
                VStack(spacing: Space.s) {
                    Image(systemName: "checkmark.circle").font(.system(size: 44, weight: .regular)).foregroundStyle(Palette.ok)
                        .padding(.bottom, Space.xs)
                    Text("Quiz auto-completed").font(Type_.title).foregroundStyle(Palette.text)
                    if let s = r?.score?.value, !s.isEmpty {
                        Text("Score: \(s)").font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(accent)
                    }
                    Text("\(qs.count) questions answered · Avg confidence: \(avg)%" + (r?.method == "browser" ? " · via browser" : ""))
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                        .multilineTextAlignment(.center)
                    let high = qs.filter { $0.conf >= 80 }.count
                    let medium = qs.filter { $0.conf >= 60 && $0.conf < 80 }.count
                    let verified = qs.filter { $0.verified }.count
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.s) {
                            Pill(text: "\(high) high confidence", tone: .ok)
                            Pill(text: "\(medium) medium", tone: .warn)
                            Pill(text: "\(verified) web verified", tone: .info)
                        }
                        VStack(spacing: Space.xs) {
                            Pill(text: "\(high) high confidence", tone: .ok)
                            Pill(text: "\(medium) medium", tone: .warn)
                            Pill(text: "\(verified) web verified", tone: .info)
                        }
                    }
                    .padding(.top, Space.xs)
                }
                .frame(maxWidth: .infinity)
            }
            ForEach(qs.indices, id: \.self) { i in LQuizResultCard(r: qs[i]) }
        }
    }
}

private struct LQuizResultCard: View {
    let r: LQuizResult
    @Environment(\.appAccent) private var accent
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Q\(r.number ?? 0)").font(Type_.caption.weight(.bold)).foregroundStyle(Palette.text3)
                if r.verified { Pill(text: "verified", tone: .info) }
                Spacer()
                if !(r.skipped?.value ?? false) { Pill(text: "\(r.conf)%", tone: lqConfTone(r.conf)) }
            }
            if let qt = r.question, !qt.isEmpty {
                Text(qt).font(Type_.callout).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            }
            Text("Answer: \(r.answerText)").font(Type_.caption.weight(.semibold)).foregroundStyle(accent)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let why = r.reasoning, !why.isEmpty {
                Text(why).font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
            if let s = r.sources?.items, !s.isEmpty {
                Text("Sources: " + s.map { $0.value }.joined(separator: ", "))
                    .font(Type_.caption).foregroundStyle(Palette.info).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// Safety gate tripped: NOT submitted, attempt still open.
private struct LQuizAutoIncomplete: View {
    @ObservedObject var m: LQuizModel

    var body: some View {
        let r = m.autoResult
        let left = r?.unanswered ?? []
        VStack(alignment: .leading, spacing: Space.m) {
            Card {
                VStack(spacing: Space.s) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 40, weight: .regular)).foregroundStyle(Palette.warn)
                        .padding(.bottom, Space.xs)
                    Text("Not submitted — needs your review").font(Type_.headline).foregroundStyle(Palette.text)
                        .multilineTextAlignment(.center)
                    if let msg = r?.message, !msg.isEmpty {
                        Text(msg).font(Type_.callout).foregroundStyle(Palette.text2)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(r?.total_answerable != nil
                         ? "\(r?.answered_count ?? 0)/\(r?.total_answerable ?? 0) answered · your attempt is still open"
                         : "Your attempt is still open")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: Space.s) {
                    Button("Finish manually") { Task { await m.startQuiz() } }
                        .buttonStyle(SecondaryButtonStyle())
                    Button { m.startAuto(continueAttempt: true) } label: { Label("Retry with AI", systemImage: "sparkles") }
                        .buttonStyle(LQAIButtonStyle())
                }
            }
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.warn.opacity(0.4), lineWidth: 1))

            if !left.isEmpty {
                Card {
                    Text("Still unanswered").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.warn)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(left.indices, id: \.self) { i in
                            let v = left[i].value
                            Pill(text: v.hasPrefix("Q") ? v : "Q\(v)", tone: .warn)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Quiz details card (for the assignment page)

/// QuizInfoCard: reads quiz-info and shows questions, time limit, attempts, scoring, previous attempts and any
/// open attempt. Both "Take" and "AI" open the quiz screen (`onOpen`), exactly like the web app.
struct LQuizInfoCard: View {
    @ObservedObject var store: LearnStore
    let assignment: LAssignment
    var onOpen: () -> Void
    var onStudy: (() -> Void)? = nil
    /// Hands the loaded info up, e.g. for `LQuizInfo.displayScore(base:)` in the score card.
    var onInfo: ((LQuizInfo) -> Void)? = nil

    @State private var info: LQuizInfo?
    @State private var loading = true
    @State private var failed = false
    @State private var web: IdentifiedURL?

    private var canvasURL: URL? {
        let base = (assignment.canvas_url ?? "").replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        if !base.isEmpty, let c = assignment.course_id { return URL(string: "\(base)/courses/\(c)/assignments/\(assignment.id)") }
        return assignment.html_url.flatMap { URL(string: $0) }
    }

    var body: some View {
        Group {
            if loading {
                LoadingBlock(height: 140)
            } else if let info, let q = info.quiz {
                details(info, q)
            } else {
                unavailable
            }
        }
        .task(id: assignment.id) { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }

    private func load() async {
        do {
            let i = try await store.quizInfo(assignment.id)
            withAnimation(Motion.standard) { info = i; failed = false; loading = false }
            onInfo?(i)
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { info = nil; failed = true; loading = false }
        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Quiz")
            Card {
                Text("This assignment is a Canvas quiz." + (failed ? " Detailed quiz info unavailable." : ""))
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                HStack(spacing: Space.s) {
                    Button("Take quiz", action: onOpen).buttonStyle(PrimaryButtonStyle())
                    sideButtons
                }
            }
        }
    }

    @ViewBuilder private var sideButtons: some View {
        if let onStudy {
            Button(action: onStudy) { Label("Study", systemImage: "book") }
                .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        if let u = canvasURL {
            Button("Canvas") { web = IdentifiedURL(url: u) }
                .buttonStyle(SecondaryButtonStyle(compact: true))
        }
    }

    private func details(_ info: LQuizInfo, _ q: LQuizInfo.Quiz) -> some View {
        let open = info.open_submission
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Quiz details")
            Card {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: Space.m) {
                    if let n = q.question_count { fact("Questions", "\(n)") }
                    if let t = q.time_limit { fact("Time limit", "\(t) min") } else { fact("Time limit", "None", dim: true) }
                    fact("Attempts", info.allowed == -1 ? "Unlimited" : "\(info.used) of \(info.allowed)")
                    if let s = LQuizInfo.scoring(q.scoring_policy, best: "Best score kept") { fact("Scoring", s) }
                }

                if let list = info.attempts, !list.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Previous attempts").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                            .padding(.bottom, Space.xs)
                        ForEach(list.indices, id: \.self) { i in
                            let a = list[i]
                            HStack {
                                Text("Attempt \(a.attempt ?? i + 1)").foregroundStyle(Palette.text)
                                Spacer()
                                Text(a.score.map { "\(LFmt.num($0.value)) pts" } ?? "In progress")
                                    .fontWeight(.semibold).foregroundStyle(a.score == nil ? Palette.warn : Palette.text)
                            }
                            .font(Type_.callout.monospacedDigit())
                            .padding(.vertical, 6)
                            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
                        }
                    }
                }

                if let o = open {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Attempt in progress", systemImage: "clock")
                            .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.warn)
                        Text(o.total != nil
                             ? "\(o.answered ?? 0) of \(o.total ?? 0) answered — resume it or let AI finish it"
                             : "This quiz is still open — resume it or let AI finish it")
                            .font(Type_.caption).foregroundStyle(Palette.text2)
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.warn.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.warn.opacity(0.35), lineWidth: 1))
                }

                if info.allUsed && open == nil {
                    Text("All attempts used").font(Type_.callout).foregroundStyle(Palette.text3)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.xs)
                    HStack(spacing: Space.s) { Spacer(); sideButtons }
                } else {
                    VStack(spacing: Space.s) {
                        Button(open != nil ? "Resume quiz" : (info.used > 0 ? "Retake quiz" : "Take quiz"), action: onOpen)
                            .buttonStyle(PrimaryButtonStyle())
                        Button(action: onOpen) {
                            Label(open != nil ? "Continue with AI" : "Auto-complete with AI", systemImage: "sparkles")
                        }
                        .buttonStyle(LQAIButtonStyle())
                        HStack(spacing: Space.s) { sideButtons; Spacer(minLength: 0) }
                    }
                }
            }
        }
    }

    private func fact(_ label: String, _ value: String, dim: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            Text(value).font(Type_.callout.weight(dim ? .medium : .semibold)).foregroundStyle(dim ? Palette.text2 : Palette.text)
        }
    }
}

// MARK: - Background jobs card (QuizBgJobsWidget)

@MainActor
final class LQuizJobsModel: ObservableObject {
    let store: LearnStore
    @Published var tracked: [LQuizTracked] = []
    @Published var data: [String: LQuizJob] = [:]
    @Published var expanded: Set<String> = []
    @Published var minimized = Demo.isOn && Demo.screen != "learn.quiz.jobs"
    private var prev: [String: String] = [:]
    private var resumed = false

    init(store: LearnStore) { self.store = store }

    func reload() {
        let list = LQuizJobsBook.load()
        if list != tracked { withAnimation(Motion.standard) { tracked = list } }
    }

    var anyRunning: Bool { tracked.contains { (data[$0.job_id]?.state ?? "running") == "running" } }

    /// Once per launch: pick up jobs the server is still running (started from the web app, or before a reinstall).
    func resume() async {
        guard !resumed else { return }
        resumed = true
        guard let jobs = try? await store.quizJobs() else { return }
        let known = Set(tracked.map { $0.job_id })
        for j in jobs {
            guard let id = j.id, !known.contains(id), let c = j.course_id, let q = j.quiz_id else { continue }
            LQuizJobsBook.add(LQuizTracked(job_id: id, course_id: c, quiz_id: q, quiz_title: title(for: q),
                                           started_at: (j.started_at ?? Date().timeIntervalSince1970) * 1000))
        }
    }

    /// Jobs resumed at launch are named before the dashboard has loaded; look the name up again once it has.
    func displayTitle(_ j: LQuizTracked) -> String {
        j.quiz_title == "Quiz \(j.quiz_id)" ? title(for: j.quiz_id) : j.quiz_title
    }

    private func title(for quiz: Int) -> String {
        let all = (store.dashboard?.grouped_upcoming.values.flatMap { $0 } ?? []) + store.missingItems
        return all.first { $0.quiz_id == quiz }?.name ?? "Quiz \(quiz)"
    }

    func tick() async {
        var next: [String: LQuizJob] = [:]
        for j in tracked {
            do {
                let d = try await store.quizJob(j.job_id)
                next[j.job_id] = d
                let st = d.state ?? "running"
                if let p = prev[j.job_id], p != st, st == "incomplete" {
                    // The server stopped without submitting (unanswered questions); the attempt stays open.
                    store.toaster.show("Quiz left unsubmitted: \(displayTitle(j)). The attempt is still open on Canvas.",
                                       tone: .warn, seconds: 9)
                } else if let p = prev[j.job_id], p != st, st == "done" || st == "error" {
                    let ok = st == "done"
                    store.toaster.show("\(ok ? "Quiz complete" : "Quiz failed"): \(j.quiz_title): \(d.message ?? st)",
                                       tone: ok ? .ok : .bad, seconds: 7)
                }
                prev[j.job_id] = st
            } catch is CancellationError {
                return
            } catch {
                next[j.job_id] = LQuizJob(phase: "error", message: "Lost connection to job", state: "error")
            }
        }
        withAnimation(Motion.standard) { data = next }
    }

    func dismiss(_ id: String) async {
        await store.quizDismissJob(id)
        LQuizJobsBook.remove(id)
        data[id] = nil
        expanded.remove(id)
    }

    func toggle(_ id: String) {
        withAnimation(Motion.standard) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }
}

/// Floating card of background quiz jobs. Place it as an overlay on the Learn tabs:
/// `.overlay(alignment: .bottomTrailing) { LQuizJobsWidget(store: store) }`. It renders nothing when no job is
/// tracked, keeps its own padding, and polls every 2.5 s only while jobs exist.
struct LQuizJobsWidget: View {
    @StateObject private var m: LQuizJobsModel
    @Environment(\.appAccent) private var accent

    init(store: LearnStore) { _m = StateObject(wrappedValue: LQuizJobsModel(store: store)) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear.frame(width: 0, height: 0)
            if !m.tracked.isEmpty {
                Group {
                    if m.minimized { pill } else { card }
                }
                .padding(.horizontal, Space.l)
                .padding(.bottom, Space.l)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: m.minimized)
        .animation(Motion.standard, value: m.tracked.isEmpty)
        .task { m.reload(); await m.resume() }
        .task(id: m.tracked.map { $0.job_id }) {
            while !Task.isCancelled && !m.tracked.isEmpty {
                await m.tick()
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: LQuizJobsBook.changed)) { _ in m.reload() }
    }

    private var pill: some View {
        let n = m.tracked.count
        return Button { m.minimized = false } label: {
            HStack(spacing: Space.s) {
                if m.anyRunning { ProgressView().controlSize(.small).tint(Palette.bg) }
                Text("\(n) quiz\(n == 1 ? "" : "zes")\(m.anyRunning ? " running" : "")")
                    .font(Type_.caption.weight(.bold))
            }
            .foregroundStyle(Palette.bg)
            .padding(.horizontal, Space.l)
            .frame(height: 40)
            .background(accent, in: Capsule())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Show background quizzes")
    }

    private var card: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                if m.anyRunning { ProgressView().controlSize(.small) }
                Text("Background quizzes (\(m.tracked.count))").font(Type_.caption.weight(.bold)).foregroundStyle(Palette.text)
                Spacer()
                Button { m.minimized = true } label: {
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Minimize")
            }
            .padding(.leading, Space.m).padding(.trailing, Space.xs).padding(.vertical, Space.xs)
            .background(Palette.surface3)
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }.scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: 360)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: 420, alignment: .bottom)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(m.tracked, id: \.job_id) { j in
                LQuizJobRow(job: j, title: m.displayTitle(j), d: m.data[j.job_id], expanded: m.expanded.contains(j.job_id),
                            toggle: { m.toggle(j.job_id) }, dismiss: { Task { await m.dismiss(j.job_id) } })
                Rectangle().fill(Palette.line).frame(height: 1)
            }
        }
    }
}

private struct LQuizJobRow: View {
    let job: LQuizTracked
    let title: String
    let d: LQuizJob?
    let expanded: Bool
    let toggle: () -> Void
    let dismiss: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        let state = d?.state ?? "running"
        let running = state == "running", done = state == "done", failed = state == "error"
        let incomplete = state == "incomplete"
        let answered = d?.answered ?? []
        let cur = d?.current_question ?? 0
        let total = d?.total_questions ?? (answered.compactMap { $0.n }.max() ?? 0)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    Text(d?.message ?? (running ? "Starting..." : state)).font(Type_.micro.weight(.regular))
                        .foregroundStyle(Palette.text3).lineLimit(2)
                }
                Spacer(minLength: Space.xs)
                Pill(text: (done ? "done" : (failed ? "error" : (incomplete ? "not submitted" : (d?.phase ?? "running")))).uppercased(),
                     tone: done ? .ok : (failed ? .bad : (incomplete ? .warn : .info)))
            }
            if running && cur > 0 {
                VStack(alignment: .leading, spacing: 3) {
                    if total > 0 {
                        ProgressView(value: min(1, Double(cur) / Double(total))).tint(accent)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                    Text("Question \(cur)" + (total > 0 ? " / \(total)" : "")).font(Type_.micro.weight(.regular)).foregroundStyle(Palette.text3)
                }
            }
            if done, let r = d?.result {
                HStack(spacing: 4) {
                    if let s = r.score?.value, !s.isEmpty {
                        Text("Score: \(s)").fontWeight(.bold).foregroundStyle(Palette.ok)
                    }
                    if !(r.submitted?.value ?? true) && (r.dry_run?.value ?? false) {
                        Text("Dry run — not submitted").foregroundStyle(Palette.warn)
                    }
                    Text("· \(r.questions?.count ?? 0) answered").foregroundStyle(Palette.text2)
                }
                .font(Type_.caption)
            }
            HStack(spacing: Space.s) {
                if !answered.isEmpty {
                    Button("\(expanded ? "Hide" : "Show") answers (\(answered.count))", action: toggle)
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                if !running {
                    Button("Dismiss", action: dismiss).buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            if expanded && !answered.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(answered.indices, id: \.self) { i in
                        let a = answered[i]
                        let c = a.confidence?.int ?? 0
                        HStack(spacing: 6) {
                            Text("Q\(a.n ?? i + 1)").foregroundStyle(Palette.text3)
                            Text(a.answer?.value ?? "").foregroundStyle(Palette.text2).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(c)%").foregroundStyle(lqConfTone(c).color)
                        }
                        .font(Type_.caption.monospacedDigit())
                    }
                }
                .padding(Space.s)
                .background(Palette.bg, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 10)
    }
}
