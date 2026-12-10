import SwiftUI
import UIKit

// SakuLearn Settings: a 1:1 port of the web app's pages/Settings.jsx (General / Data / About),
// pages/Setup.jsx (first-run Canvas token) and components/CourseLifecycle.jsx (active / completed / hidden).

// MARK: - Models

struct LSetConfig: Decodable {
    let canvas_url: String?
    let has_token: Bool?
    let api_key: String?
    let setup_complete: Bool?
}

struct LSetStatus: Decodable {
    struct Sync: Decodable { let status: String?; let step: String?; let percent: Double? }
    let setup_complete: Bool?
    let has_token: Bool?
    let course_count: Int?
    let db_size_bytes: Int?
    let sync_status: Sync?
}

/// A number that may arrive as a number, a numeric string or null.
struct LSetNum: Decodable, Hashable {
    let value: Double?
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let v = try? c.decode(Double.self) { value = v }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
}

/// Course row from /api/courses with the lifecycle fields.
struct LSetCourse: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let code: String?
    let term_name: String?
    let color: String?
    let status: String?
    let excluded: FlexBool?
    let is_service: FlexBool?
    let looks_finished: FlexBool?
    let current_score: LSetNum?
    let current_grade: String?
    let final_pct: LSetNum?
    let final_letter: String?
    let final_letter_manual: FlexBool?
    let completed_at: String?
    let grade_changed_at: String?
    let grade_change_prev: LSetNum?

    var st: String { status ?? "active" }
    var isService: Bool { is_service?.value ?? false }
    var isExcluded: Bool { excluded?.value ?? false }
    var looksFinished: Bool { looks_finished?.value ?? false }
    var manualLetter: Bool { final_letter_manual?.value ?? false }
    var score: Double? { current_score?.value }
    var finalPct: Double? { final_pct?.value }

    /// finalGradeText(): "A (93.5%)"
    var finalText: String {
        let l = (final_letter ?? "").isEmpty ? nil : final_letter
        if let l, let p = finalPct { return "\(l) (\(LSetFmt.num(p))%)" }
        if let l { return l }
        if let p = finalPct { return "\(LSetFmt.num(p))%" }
        return "No final grade"
    }
}

struct LSetDevice: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let endpoint_hint: String?
    let created_at: String?
}

struct LSetProfile: Decodable, Hashable { let name: String?; let login_id: String?; let primary_email: String? }

struct LSetSapling: Decodable {
    struct Key: Decodable, Hashable { let key: String?; let status: String?; let days_left: FlexInt? }
    let active: Int?
    let config_keys: Int?
    let next_expiry: String?
    let pipeline_running: Bool?
    let keys: [Key]?
}
struct LSetSaplingLog: Decodable, Hashable { let ts: String?; let type: String?; let msg: String? }
struct LSetSaplingTest: Decodable {
    struct Row: Decodable, Hashable { let key: String?; let type: String?; let working: Bool?; let status_code: Int?; let error: String? }
    let keys: [Row]?
    let working: Int?
    let total: Int?
}

/// Local display preferences (the web app keeps these in localStorage).
enum LSetPrefs {
    /// "Sync status: show sync indicator in the header". Default on.
    static let showSyncKey = "learn.showSync"
    static var showSync: Bool { UserDefaults.standard.object(forKey: showSyncKey) as? Bool ?? true }
}

enum LSetFmt {
    static func num(_ v: Double) -> String {
        if v.rounded() == v { return String(Int(v)) }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
    static func gradeColor(_ score: Double?) -> Color {
        guard let s = score else { return Palette.text3 }
        if s >= 90 { return Palette.ok }
        if s >= 80 { return Palette.info }
        if s >= 70 { return Palette.warn }
        if s >= 60 { return Palette.warn }
        return Palette.bad
    }
    static func statusLabel(_ s: String) -> String {
        switch s { case "completed": return "Completed"; case "hidden": return "Hidden"; default: return "Active" }
    }
    private static let longDay: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.timeZone = LTime.zone; f.dateFormat = "MMM d, yyyy"; return f
    }()
    private static let numDay: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = LTime.zone; f.dateFormat = "M/d/yyyy"; return f
    }()
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.timeZone = LTime.zone; f.dateFormat = "M/d/yyyy, h:mm:ss a"; return f
    }()
    private static let hm: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = LTime.zone; f.dateFormat = "HH:mm"; return f
    }()
    /// formatDate(): "Dec 9, 2026"
    static func date(_ s: String?) -> String { LTime.parse(s).map { longDay.string(from: $0) } ?? "" }
    static func shortDate(_ s: String?) -> String { LTime.parse(s).map { numDay.string(from: $0) } ?? "" }
    static func stampText(_ s: String?) -> String { LTime.parse(s).map { stamp.string(from: $0) } ?? "" }
    static func timeDate(_ s: String) -> Date? { s.isEmpty ? nil : hm.date(from: s) }
    static func hhmm(_ d: Date) -> String { hm.string(from: d) }
}

// MARK: - Store calls

extension LearnStore {
    func settingsConfig() async throws -> LSetConfig { try await fetch("api/config") }
    func settingsStatus() async throws -> LSetStatus { try await fetch("api/status") }
    func settingsCourses() async throws -> [LSetCourse] {
        struct W: Decodable { let courses: [LSetCourse] }
        let w: W = try await fetch("api/courses", timeout: 45)
        return w.courses
    }
    func settingsCourse(_ id: Int) async throws -> LSetCourse { try await fetch("api/courses/\(id)") }

    /// true / false from /api/status, nil when the server can't be read. The web app shows Setup when false.
    func settingsSetupComplete() async -> Bool? { (try? await settingsStatus())?.setup_complete }

    func settingsNotifications() async throws -> [String: Any] {
        let (d, _) = try await api.raw("GET", "api/notifications/settings")
        return (try JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
    func settingsSaveNotifications(_ s: [String: Any]) async throws {
        try await api.raw("POST", "api/notifications/settings", json: s)
    }
    /// Sends a Web Push test to every subscribed browser. Returns how many it reached.
    func settingsTestNotification() async throws -> Int {
        struct R: Decodable { let sent: Int? }
        let (d, _) = try await api.raw("POST", "api/notifications/test", json: [String: Any](), timeout: 45)
        return (try? api.decodeJSON(d, as: R.self))?.sent ?? 0
    }
    func settingsDevices() async throws -> [LSetDevice] { try await fetch("api/notifications/devices") }
    func settingsRemoveDevice(_ id: Int) async throws { try await api.raw("DELETE", "api/notifications/devices/\(id)") }

    func settingsAutoComplete() async throws -> [Int] {
        struct R: Decodable { let course_ids: [Int]? }
        let r: R = try await fetch("api/auto-complete/courses")
        return r.course_ids ?? []
    }
    func settingsSetAutoComplete(_ ids: [Int]) async throws {
        try await api.raw("POST", "api/auto-complete/courses", json: ["course_ids": ids])
    }

    func settingsStartSync(_ type: String) async throws {
        try await api.raw("POST", "api/sync/start", json: ["type": type])
    }

    /// Follows a running sync (the web app gets this over Socket.IO) and refreshes the dashboard when done.
    func settingsWatchSync() async {
        for i in 0..<150 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let s: LSyncStatus = try? await fetch("api/sync/status") else { continue }
            withAnimation(Motion.standard) { sync = s }
            let st = s.progress?.status
            if st != "running" && st != "syncing" && i > 0 { break }
        }
        await refresh(force: true)
    }

    func settingsTestToken(token: String, url: String) async throws -> LSetProfile? {
        struct R: Decodable { let profile: LSetProfile? }
        let (d, _) = try await api.raw("POST", "api/setup/test-token", json: ["token": token, "base_url": url], timeout: 45)
        return try api.decodeJSON(d, as: R.self).profile
    }
    func settingsSaveToken(token: String, url: String) async throws {
        try await api.raw("POST", "api/setup/save-token", json: ["token": token, "base_url": url], timeout: 45)
    }

    // Course lifecycle (CourseLifecycle.jsx useCourseStatus).
    func settingsChangeStatus(_ id: Int, to status: String) async -> (ok: Bool, course: LSetCourse?) {
        let toasts = ["active": "Course is active again. Syncing it now.",
                      "completed": "Course marked completed. Taking a final grade refresh.",
                      "hidden": "Course hidden."]
        do {
            let (d, _) = try await api.raw("POST", "api/courses/\(id)/status", json: ["status": status])
            struct R: Decodable { let course: LSetCourse? }
            let c = (try? api.decodeJSON(d, as: R.self))?.course
            toaster.show(toasts[status] ?? "Saved", tone: .ok)
            Task { await refresh(force: true) }
            return (true, c)
        } catch is CancellationError {
            return (false, nil)
        } catch {
            let m = LFmt.clean(error)
            toaster.show(m.isEmpty ? "Could not change the course status" : m, tone: .bad, seconds: 6)
            return (false, nil)
        }
    }

    func settingsFinalGrade(_ id: Int, grade: String?) async -> (ok: Bool, course: LSetCourse?) {
        var p: [String: Any] = [:]
        p["grade"] = grade.map { $0 as Any } ?? NSNull()
        do {
            let (d, _) = try await api.raw("POST", "api/courses/\(id)/final-grade", json: p)
            struct R: Decodable { let course: LSetCourse? }
            toaster.show(grade.map { "Final grade set to \($0)" } ?? "Final grade reset to the Canvas grade", tone: .ok)
            return (true, (try? api.decodeJSON(d, as: R.self))?.course)
        } catch {
            let m = LFmt.clean(error)
            toaster.show(m.isEmpty ? "Could not save the final grade" : m, tone: .bad, seconds: 6)
            return (false, nil)
        }
    }

    func settingsAckGradeChange(_ id: Int) async -> LSetCourse? {
        do {
            let (d, _) = try await api.raw("POST", "api/courses/\(id)/grade-change/ack")
            struct R: Decodable { let course: LSetCourse? }
            return (try? api.decodeJSON(d, as: R.self))?.course
        } catch {
            let m = LFmt.clean(error)
            toaster.show(m.isEmpty ? "Could not dismiss the notice" : m, tone: .bad, seconds: 6)
            return nil
        }
    }

    // Sapling AI-detection key pipeline.
    func settingsSapling() async -> LSetSapling? { try? await fetch("api/sapling/status") }
    func settingsSaplingLogs() async -> [LSetSaplingLog] { (try? await fetch("api/sapling/logs?limit=30")) ?? [] }
    func settingsSaplingTest() async throws -> LSetSaplingTest {
        let (d, _) = try await api.raw("POST", "api/sapling/test", json: [String: Any](), timeout: 120)
        return try api.decodeJSON(d, as: LSetSaplingTest.self)
    }
    /// Runs the key-renewal pipeline (can take minutes). Returns the toast text and tone.
    func settingsSaplingRun(force: Bool) async -> (String, Tone) {
        do {
            let (d, _) = try await api.raw("POST", "api/sapling/run", json: ["force": force], timeout: 600)
            let o = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any]) ?? [:]
            if let e = o["error"] as? String { return (e, .bad) }
            let st = o["status"] as? String
            if st == "skipped" { return ("No refresh needed: all keys still active", .neutral) }
            if st == "error" { return ((o["reason"] as? String) ?? "Pipeline failed", .bad) }
            let n = (o["keys_added"] as? Int) ?? 0
            return ("Pipeline complete: \(n) new key(s) added", .ok)
        } catch {
            let m = LFmt.clean(error)
            return (m.isEmpty ? "Pipeline failed" : m, .bad)
        }
    }
}

// MARK: - Small shared pieces

private struct LSetSmall: ButtonStyle {
    var primary = false
    var color: Color? = nil
    var full = false
    @Environment(\.appAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let fg: Color = primary ? Palette.bg : (color ?? Palette.text)
        let bg: Color = primary ? accent : (color.map { $0.opacity(0.14) } ?? Palette.surface3)
        configuration.label
            .font(Type_.caption.weight(.semibold))
            .foregroundStyle(enabled ? fg : Palette.text3)
            .lineLimit(1)
            .padding(.horizontal, Space.m)
            .frame(maxWidth: full ? .infinity : nil, minHeight: 34)
            .background(enabled ? bg : Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// Three-way switch: Active | Completed | Hidden.
struct LSetStatusSwitch: View {
    let status: String
    let disabled: Bool
    let onChange: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(["active", "completed", "hidden"], id: \.self) { s in
                let on = status == s
                Button { if !on { onChange(s) } } label: {
                    Text(LSetFmt.statusLabel(s))
                        .font(Type_.micro)
                        .foregroundStyle(on ? Palette.text : Palette.text3)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 30)
                        .background(on ? Palette.surface3 : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                if s != "hidden" { Rectangle().fill(Palette.line).frame(width: 1, height: 30) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .opacity(disabled ? 0.5 : 1)
        .disabled(disabled)
        .animation(Motion.standard, value: status)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Course status")
    }
}

private struct LSetBlock<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface1)
            .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

private struct LSetDivider: View {
    var body: some View { Rectangle().fill(Palette.line).frame(height: 1) }
}

// MARK: - Settings screen

/// Settings with General / Data / About. Expects to sit inside a NavigationStack (see `LSetSheet`).
struct LSetScreen: View {
    @ObservedObject var store: LearnStore
    @State private var tab: String
    @AppStorage(LSetPrefs.showSyncKey) private var showSync = true
    @Environment(\.appAccent) private var accent
    @Environment(\.dismiss) private var dismiss

    @State private var loaded = false
    @State private var config: LSetConfig?
    @State private var history: [LSyncLog] = []
    @State private var status: LSetStatus?
    @State private var courses: [LSetCourse] = []
    @State private var notif: [String: Any]?
    @State private var devices: [LSetDevice] = []
    @State private var autoIds: [Int] = []
    @State private var watching = false

    // Canvas token form
    @State private var tokenForm = false
    @State private var tokenInput = ""
    @State private var urlInput = ""
    @State private var tokenTesting = false
    @State private var tokenSaving = false
    @State private var tokenProfile: LSetProfile?

    @State private var busyCourse: Int?
    @State private var notifOpen = false
    @State private var notifSave: Task<Void, Never>?
    @State private var testing = false
    @State private var removeDevice: LSetDevice?

    // Sapling
    @State private var sapling: LSetSapling?
    @State private var saplingLoaded = false
    @State private var saplingLogs: [LSetSaplingLog] = []
    @State private var saplingRunning = false
    @State private var saplingKeysOpen = false
    @State private var saplingLogsOpen = false
    @State private var saplingTest: LSetSaplingTest?
    @State private var saplingTesting = false

    @State private var debugOpen = false
    @State private var confirmSignOut = false

    init(store: LearnStore, tab: String = "general") {
        _store = ObservedObject(wrappedValue: store)
        _tab = State(initialValue: tab)
    }

    private var academic: [LSetCourse] { courses.filter { !$0.isService } }
    private var active: [LSetCourse] { academic.filter { $0.st == "active" } }
    private var completed: [LSetCourse] { academic.filter { $0.st == "completed" } }
    private var hidden: [LSetCourse] { academic.filter { $0.st == "hidden" } }
    private var syncRunning: Bool {
        let s = store.sync?.progress?.status
        return s == "running" || s == "syncing"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                LMailSegmented(items: [LMailSegmented.Item(id: "general", label: "General"),
                                       LMailSegmented.Item(id: "data", label: "Data"),
                                       LMailSegmented.Item(id: "about", label: "About")],
                               selection: $tab)
                if !loaded {
                    HStack(spacing: Space.m) { LoadingBlock(height: 110); LoadingBlock(height: 110) }
                    LoadingBlock(height: 64)
                    LoadingBlock(height: 130)
                } else if tab == "general" {
                    general.transition(.opacity)
                } else if tab == "data" {
                    data.transition(.opacity)
                } else {
                    about.transition(.opacity)
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xl)
            .animation(Motion.standard, value: tab)
            .animation(Motion.standard, value: tokenForm)
            .animation(Motion.standard, value: notifOpen)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAll(); withAnimation(Motion.standard) { loaded = true } }
        .task(id: tab) { if tab == "data" { await loadSapling() } }
        .refreshable {
            await loadAll()
            if tab == "data" { await loadSapling() }
        }
        .confirmationDialog("Remove this device?", isPresented: Binding(get: { removeDevice != nil }, set: { if !$0 { removeDevice = nil } }),
                            titleVisibility: .visible, presenting: removeDevice) { d in
            Button("Remove", role: .destructive) { Task { await remove(d) } }
        } message: { d in
            Text("\(d.name ?? "This device") stops getting SakuLearn notifications.")
        }
        .confirmationDialog("Sign out of SakuLearn?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { dismiss(); await store.signOut() } }
        } message: { Text("You'll need your SakuLearn PIN to open it again.") }
    }

    // MARK: General

    private var general: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.m) {
                half { connection }
                half { syncCard }
            }
            .fixedSize(horizontal: false, vertical: true)
            if tokenForm { tokenCard.transition(.opacity.combined(with: .move(edge: .top))) }
            displayCard
            notificationsCard
            if !academic.isEmpty {
                autoCompleteCard
                finishedSuggestion
                coursesCard
            }
        }
    }

    private func half<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.s) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    @ViewBuilder private var connection: some View {
        let has = config?.has_token == true
        SectionLabel(text: "Connection")
        HStack(spacing: Space.s) {
            Circle().fill(has ? Palette.ok : Palette.bad).frame(width: 8, height: 8)
            Text(has ? "Connected" : "Not connected").font(Type_.callout).foregroundStyle(Palette.text)
        }
        if store.tokenExpired {
            Text("Canvas token expired").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.bad)
        }
        if let u = config?.canvas_url, !u.isEmpty {
            Text(u).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1).truncationMode(.middle)
        }
        Spacer(minLength: 0)
        Button(tokenForm ? "Cancel" : "Update token") { tokenForm ? closeTokenForm() : openTokenForm() }
            .font(Type_.callout.weight(.semibold)).foregroundStyle(accent)
            .buttonStyle(.plain)
    }

    @ViewBuilder private var syncCard: some View {
        SectionLabel(text: "Sync")
        if syncRunning, let p = store.sync?.progress {
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small).tint(Palette.text2)
                Text("\(p.step ?? "Syncing") (\(p.percent ?? 0)%)").font(Type_.caption).foregroundStyle(Palette.text2)
                    .lineLimit(2).contentTransition(.numericText())
            }
        } else if let s = status {
            Text("\(s.course_count ?? 0) courses · \(Int((Double(s.db_size_bytes ?? 0) / 1024).rounded())) KB")
                .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
        }
        Spacer(minLength: 0)
        HStack(spacing: 6) {
            Button("Full") { startSync("full") }.buttonStyle(LSetSmall(primary: true, full: true))
            Button("Quick") { startSync("quick") }.buttonStyle(LSetSmall(full: true))
        }
    }

    private var tokenCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "Update Canvas token")
                Text("In Canvas: Account, Settings, Approved Integrations, + New Access Token. Paste the token below.")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Canvas URL").font(Type_.caption).foregroundStyle(Palette.text2)
                TextField("", text: $urlInput, prompt: Text("https://canvas.example.edu").foregroundColor(Palette.text3))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .lmailField()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Access Token").font(Type_.caption).foregroundStyle(Palette.text2)
                SecureField("", text: $tokenInput, prompt: Text("Paste your new Canvas access token").foregroundColor(Palette.text3))
                    .textContentType(.password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .lmailField()
                    .onChange(of: tokenInput) { _, _ in tokenProfile = nil }
            }
            if let p = tokenProfile {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verified: \(p.name ?? "Canvas user")").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    Text(p.login_id ?? p.primary_email ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.ok.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .transition(.opacity)
            }
            let empty = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            HStack(spacing: Space.s) {
                Button("Cancel") { closeTokenForm() }.buttonStyle(LSetSmall(full: true))
                    .disabled(tokenSaving)
                Button(tokenTesting ? "Testing..." : "Test") { Task { await testToken() } }
                    .buttonStyle(LSetSmall(full: true))
                    .disabled(tokenTesting || tokenSaving || empty)
                Button(tokenSaving ? "Saving..." : "Save & Sync") { Task { await saveToken() } }
                    .buttonStyle(LSetSmall(primary: true, full: true))
                    .disabled(tokenSaving || empty)
            }
        }
    }

    private var displayCard: some View {
        LSetBlock {
            SectionLabel(text: "Display").padding(.horizontal, 14).padding(.top, 12)
            Toggle(isOn: $showSync) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync status").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    Text("Show sync indicator in the header").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            .tint(accent)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private var notificationsCard: some View {
        LSetBlock {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    SectionLabel(text: "Notifications")
                    Circle().fill(devices.isEmpty ? Palette.text3 : Palette.ok).frame(width: 7, height: 7)
                    Spacer()
                    Text(devices.isEmpty ? "No devices" : "\(devices.count) device\(devices.count == 1 ? "" : "s")")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Text("SakuLearn sends Web Push alerts to browsers where you turned them on in SakuLearn on the web. The app can't subscribe this iPhone to Web Push; these options and the test apply to every device listed under Data.")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                if notif != nil {
                    Button(notifOpen ? "Hide options" : "Customize...") { notifOpen.toggle() }
                        .font(Type_.callout.weight(.semibold)).foregroundStyle(accent).buttonStyle(.plain)
                        .padding(.top, 2)
                }
            }
            .padding(14)
            if notifOpen, notif != nil {
                LSetDivider()
                ForEach(Self.notifKeys.indices, id: \.self) { i in
                    let key = Self.notifKeys[i].0
                    Toggle(isOn: Binding(get: { (notif?[key] as? Bool) != false }, set: { updateNotif([key: $0]) })) {
                        Text(Self.notifKeys[i].1).font(Type_.callout).foregroundStyle(Palette.text)
                    }
                    .tint(accent)
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    LSetDivider()
                }
                quietHours
                LSetDivider()
                Button { Task { await sendTest() } } label: {
                    HStack(spacing: Space.s) {
                        if testing { ProgressView().controlSize(.small) }
                        Text("Send Test Notification")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(testing)
                .padding(14)
            }
        }
    }

    private static let notifKeys: [(String, String)] = [
        ("due_24h", "Due in 24 hours"), ("due_6h", "Due in 6 hours"), ("due_1h", "Due in 1 hour"),
        ("new_grades", "New grades"), ("new_announcements", "New announcements"), ("new_messages", "New messages"),
    ]

    private var quietOn: Bool {
        !((notif?["quiet_start"] as? String) ?? "").isEmpty && !((notif?["quiet_end"] as? String) ?? "").isEmpty
    }

    private var quietHours: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Toggle(isOn: Binding(get: { quietOn }, set: { on in
                if on {
                    let s = (notif?["quiet_start"] as? String) ?? ""
                    let e = (notif?["quiet_end"] as? String) ?? ""
                    updateNotif(["quiet_start": s.isEmpty ? "22:00" : s, "quiet_end": e.isEmpty ? "07:00" : e])
                } else {
                    updateNotif(["quiet_start": "", "quiet_end": ""])
                }
            })) {
                Text("Quiet hours").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
            }
            .tint(accent)
            if quietOn {
                HStack(spacing: Space.s) {
                    DatePicker("", selection: timeBinding("quiet_start", fallback: "22:00"), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text("to").font(Type_.callout).foregroundStyle(Palette.text3)
                    DatePicker("", selection: timeBinding("quiet_end", fallback: "07:00"), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Spacer()
                }
                .environment(\.timeZone, LTime.zone)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .animation(Motion.standard, value: quietOn)
    }

    private var autoCompleteCard: some View {
        LSetBlock {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "Auto-Complete courses")
                Text("Select which courses show up in Auto-Complete Readings. If none are selected, all courses are included.")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            ForEach(academic.filter { !$0.isExcluded }) { c in
                LSetDivider()
                Toggle(isOn: Binding(get: { autoIds.contains(c.id) }, set: { _ in toggleAuto(c.id) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                        if let code = c.code, !code.isEmpty {
                            Text(code).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                        }
                    }
                }
                .tint(accent)
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private var finishedSuggestion: some View {
        let list = active.filter { $0.looksFinished }
        if !list.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.count == 1 ? "A course looks finished" : "\(list.count) courses look finished")
                        .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Text("The term ended more than a week ago. Marking a course completed archives it with its final grade and takes it off the dashboard, calendar and automations.")
                        .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(list) { c in
                    HStack(spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                            Text(c.term_name ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Mark completed") { Task { await setStatus(c.id, "completed") } }
                            .buttonStyle(LSetSmall())
                            .disabled(busyCourse == c.id)
                    }
                }
            }
        }
    }

    private var coursesCard: some View {
        LSetBlock {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "Courses")
                Text("Active courses are synced every couple of minutes and appear everywhere. Completed courses are archived with their final grade and count toward the cumulative GPA, but leave the dashboard, calendar, automations and notifications. Hidden courses are only kept out of view. Nothing is deleted, and any course can be switched back.")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            courseGroup("Active", active)
            courseGroup("Completed", completed)
            courseGroup("Hidden", hidden)
        }
    }

    @ViewBuilder private func courseGroup(_ label: String, _ list: [LSetCourse]) -> some View {
        if !list.isEmpty {
            LSetDivider()
            Text("\(label) (\(list.count))").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 2)
            ForEach(list) { c in
                let done = c.st == "completed"
                let sub: [String?] = done
                    ? [c.term_name, "Final \(c.finalText)", c.grade_changed_at != nil ? "grade changed" : nil]
                    : [c.code, c.score.map { "\(LSetFmt.num($0))%" }, c.looksFinished ? "term ended" : nil]
                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                        Text(sub.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                    }
                    LSetStatusSwitch(status: c.st, disabled: busyCourse == c.id) { st in Task { await setStatus(c.id, st) } }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }

    // MARK: Data

    private var data: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if !history.isEmpty {
                SectionLabel(text: "Sync history")
                LSetBlock {
                    ForEach(Array(history.prefix(10).enumerated()), id: \.offset) { i, s in
                        if i > 0 { LSetDivider() }
                        HStack(spacing: Space.s) {
                            Text(s.status ?? "unknown").font(Type_.caption.weight(.semibold))
                                .foregroundStyle(s.status == "completed" ? Palette.ok : (s.status == "error" || s.status == "failed" ? Palette.bad : Palette.info))
                            Text("\(s.items_synced ?? 0) items").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                            Spacer()
                            Text(LTime.ago(s.completed_at ?? s.started_at)).font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 40)
                    }
                }
            }
            if !devices.isEmpty {
                SectionLabel(text: "Devices").padding(.top, Space.s)
                LSetBlock {
                    ForEach(Array(devices.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { LSetDivider() }
                        HStack(spacing: Space.m) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name ?? "Unknown device").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                                Text("Added \(LTime.ago(d.created_at))").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer()
                            Button("Remove") { removeDevice = d }
                                .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.bad).buttonStyle(.plain)
                                .frame(minHeight: 36)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .transition(.opacity)
                    }
                }
            }
            if let key = config?.api_key, !key.isEmpty {
                SectionLabel(text: "API access").padding(.top, Space.s)
                Card {
                    Text("API Key").font(Type_.caption).foregroundStyle(Palette.text3)
                    Text(key).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.text2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    Text("Use header: X-SakuLearn-Key").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            SectionLabel(text: "AI detection keys").padding(.top, Space.s)
            saplingCard
            if history.isEmpty && devices.isEmpty && (config?.api_key ?? "").isEmpty && sapling == nil && saplingLoaded {
                Text("No data yet. Sync your courses first.")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
    }

    private var saplingCard: some View {
        LSetBlock {
            HStack(alignment: .center, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sapling API Keys").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    if let s = sapling {
                        let exp = LSetFmt.shortDate(s.next_expiry)
                        Text("\(s.active ?? 0) active · \(s.config_keys ?? 0) in rotation" + (exp.isEmpty ? "" : " · expires \(exp)"))
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    } else if !saplingLoaded {
                        Placeholder(width: 150, height: 11)
                    }
                }
                Spacer(minLength: Space.s)
            }
            .padding(.horizontal, 14).padding(.top, 12)
            LMailFlow(spacing: 6) {
                Button(saplingRunning ? "Running..." : "Refresh Keys") { Task { await runSapling(force: false) } }
                    .buttonStyle(LSetSmall()).disabled(saplingRunning)
                Button("Force") { Task { await runSapling(force: true) } }
                    .buttonStyle(LSetSmall()).disabled(saplingRunning)
                    .accessibilityHint("Create new keys even if current ones are still active")
                Button(saplingTesting ? "Testing..." : "Test keys") { Task { await testSapling() } }
                    .buttonStyle(LSetSmall()).disabled(saplingTesting || saplingRunning)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            if let t = saplingTest {
                LSetDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(t.working ?? 0) of \(t.total ?? 0) keys working").font(Type_.caption.weight(.semibold))
                        .foregroundStyle((t.working ?? 0) == (t.total ?? 0) && (t.total ?? 0) > 0 ? Palette.ok : Palette.warn)
                    ForEach(Array((t.keys ?? []).enumerated()), id: \.offset) { _, r in
                        HStack {
                            Text(r.key ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text2)
                            if let ty = r.type { Text(ty).font(Type_.micro).foregroundStyle(Palette.text3) }
                            Spacer()
                            Text(r.working == true ? "Working" : (r.error != nil ? "Error" : "Failed (\(r.status_code ?? 0))"))
                                .font(Type_.micro).foregroundStyle(r.working == true ? Palette.ok : Palette.bad)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .transition(.opacity)
            }
            if let keys = sapling?.keys, !keys.isEmpty {
                LSetDivider()
                Button { withAnimation(Motion.standard) { saplingKeysOpen.toggle() } } label: {
                    disclosureRow("\(keys.count) key(s)", open: saplingKeysOpen)
                }
                .buttonStyle(RowPressStyle())
                if saplingKeysOpen {
                    VStack(spacing: 0) {
                        ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                            HStack {
                                Text(k.key ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text2)
                                Spacer()
                                Text(k.status == "active" ? "\(k.days_left?.value ?? 0)d left" : (k.status ?? ""))
                                    .font(Type_.micro)
                                    .foregroundStyle(k.status == "active" ? Palette.ok : (k.status == "expired" ? Palette.bad : Palette.text3))
                            }
                            .padding(.vertical, 5)
                            .overlay(alignment: .bottom) { if i < keys.count - 1 { LSetDivider() } }
                        }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 10)
                    .transition(.opacity)
                }
            }
            if !saplingLogs.isEmpty {
                LSetDivider()
                Button { withAnimation(Motion.standard) { saplingLogsOpen.toggle() } } label: {
                    disclosureRow("Pipeline logs", open: saplingLogsOpen)
                }
                .buttonStyle(RowPressStyle())
                if saplingLogsOpen {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(saplingLogs.reversed().enumerated()), id: \.offset) { _, e in
                                logLine(e)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200)
                    .padding(.horizontal, 14).padding(.bottom, 10)
                    .transition(.opacity)
                }
            }
            LSetDivider()
            Text("Auto-renewal runs daily at 4AM · Keys refresh 3 days before expiry")
                .font(Type_.micro).foregroundStyle(Palette.text3)
                .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }

    private func logLine(_ e: LSetSaplingLog) -> some View {
        let tone: Color = e.type == "error" ? Palette.bad : (e.type == "pipeline" ? Palette.info : Palette.text3)
        var line = AttributedString("[\(e.type ?? "")] ")
        line.swiftUI.foregroundColor = tone
        var msg = AttributedString(e.msg ?? "")
        msg.swiftUI.foregroundColor = Palette.text2
        var ts = AttributedString(e.ts.map { "  " + LSetFmt.stampText($0) } ?? "")
        ts.swiftUI.foregroundColor = Palette.text3
        return Text(line + msg + ts)
            .font(.system(size: 10, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func disclosureRow(_ title: String, open: Bool) -> some View {
        HStack {
            Text(title).font(Type_.caption).foregroundStyle(Palette.text3)
            Spacer()
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.text3)
                .rotationEffect(.degrees(open ? 180 : 0))
        }
        .padding(.horizontal, 14).frame(minHeight: 38)
        .contentShape(Rectangle())
    }

    // MARK: About

    private var about: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Card {
                Button("Clear Cache & Reload") { Task { await clearCache() } }
                    .buttonStyle(SecondaryButtonStyle())
                Text("Forgets cached server replies and loads everything fresh")
                    .font(Type_.caption).foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
            }
            VStack(spacing: 4) {
                Text("SakuLearn v1.0").font(Type_.callout).foregroundStyle(Palette.text3)
                Text("Build \(Self.build)").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.m)
            LSetBlock {
                Button { withAnimation(Motion.standard) { debugOpen.toggle() } } label: {
                    disclosureRow("Debug info", open: debugOpen)
                }
                .buttonStyle(RowPressStyle())
                if debugOpen {
                    Text(debugLines.joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.bottom, 12)
                        .transition(.opacity)
                }
            }
            Button("Sign out of SakuLearn") { confirmSignOut = true }
                .foregroundStyle(Palette.bad).font(Type_.callout.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.top, Space.s)
        }
    }

    private static var build: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    private var debugLines: [String] {
        let screen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
        let size = screen.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height)) @\(Int($0.scale))x" } ?? "-"
        return [
            "server: \(store.api.base.host ?? "-")",
            "ios: \(UIDevice.current.systemVersion)",
            "screen: \(size)",
            "device tz: \(TimeZone.current.identifier) · dates shown in \(LTime.zone.identifier)",
            "token: \(store.sync?.token_status ?? "-")",
            "last sync: \(LMailFmt.dateTime(store.sync?.last_sync?.completed_at))",
            "demo: \(Demo.isOn ? "on" : "off")",
        ]
    }

    // MARK: Actions

    private func loadAll() async {
        async let cfg: LSetConfig? = try? await store.settingsConfig()
        async let hist: [LSyncLog] = await store.syncHistory()
        async let st: LSetStatus? = try? await store.settingsStatus()
        async let cs: [LSetCourse]? = try? await store.settingsCourses()
        async let ns: [String: Any]? = try? await store.settingsNotifications()
        async let devs: [LSetDevice]? = try? await store.settingsDevices()
        async let ac: [Int]? = try? await store.settingsAutoComplete()
        let (a, b, c, d, e, f, g) = await (cfg, hist, st, cs, ns, devs, ac)
        withAnimation(Motion.standard) {
            if let a { config = a }
            history = b
            if let c { status = c }
            if let d { courses = d }
            if let e { notif = e }
            if let f { devices = f }
            if let g { autoIds = g }
        }
    }

    private func loadSapling() async {
        async let s: LSetSapling? = await store.settingsSapling()
        async let l: [LSetSaplingLog] = await store.settingsSaplingLogs()
        let (st, logs) = await (s, l)
        withAnimation(Motion.standard) {
            sapling = st
            saplingLogs = logs
            if let st { saplingRunning = st.pipeline_running ?? false }
            saplingLoaded = true
        }
    }

    private func reloadCourses() async {
        if let c = try? await store.settingsCourses() { withAnimation(Motion.standard) { courses = c } }
    }

    private func openTokenForm() {
        urlInput = config?.canvas_url ?? store.canvasBase?.absoluteString ?? ""
        tokenInput = ""
        tokenProfile = nil
        tokenForm = true
    }

    private func closeTokenForm() {
        tokenForm = false
        tokenInput = ""
        tokenProfile = nil
    }

    private func testToken() async {
        tokenTesting = true
        tokenProfile = nil
        defer { tokenTesting = false }
        do {
            let p = try await store.settingsTestToken(token: tokenInput.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      url: urlInput.trimmingCharacters(in: .whitespacesAndNewlines))
            withAnimation(Motion.standard) { tokenProfile = p }
            store.toaster.show("Connection successful", tone: .ok)
        } catch {
            let m = LFmt.clean(error)
            store.toaster.show(m.isEmpty ? "Token test failed" : m, tone: .bad, seconds: 6)
        }
    }

    private func saveToken() async {
        tokenSaving = true
        defer { tokenSaving = false }
        do {
            try await store.settingsSaveToken(token: tokenInput.trimmingCharacters(in: .whitespacesAndNewlines),
                                              url: urlInput.trimmingCharacters(in: .whitespacesAndNewlines))
            store.toaster.show("Canvas token updated. Syncing fresh grades.", tone: .ok)
            closeTokenForm()
            await loadAll()
            Task { await store.settingsWatchSync() }
        } catch {
            let m = LFmt.clean(error)
            store.toaster.show(m.isEmpty ? "Failed to save token" : m, tone: .bad, seconds: 6)
        }
    }

    private func startSync(_ type: String) {
        Task { @MainActor in
            do {
                try await store.settingsStartSync(type)
                store.toaster.show("\(type.prefix(1).uppercased() + type.dropFirst()) sync started", tone: .ok)
                guard !watching else { return }
                watching = true
                await store.settingsWatchSync()
                watching = false
                history = await store.syncHistory()
                if let s = try? await store.settingsStatus() { status = s }
            } catch {
                store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
            }
        }
    }

    private func updateNotif(_ changes: [String: Any]) {
        guard var s = notif else { return }
        for (k, v) in changes { s[k] = v }
        notif = s
        let snapshot = s
        notifSave?.cancel()
        notifSave = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            do { try await store.settingsSaveNotifications(snapshot) }
            catch is CancellationError {}
            catch { store.report(error) }
        }
    }

    private func timeBinding(_ key: String, fallback: String) -> Binding<Date> {
        Binding(get: { LSetFmt.timeDate((notif?[key] as? String) ?? "") ?? LSetFmt.timeDate(fallback) ?? Date() },
                set: { updateNotif([key: LSetFmt.hhmm($0)]) })
    }

    private func sendTest() async {
        testing = true
        defer { testing = false }
        do {
            let n = try await store.settingsTestNotification()
            store.toaster.show("Test sent to \(n) device\(n != 1 ? "s" : "")", tone: .ok)
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func remove(_ d: LSetDevice) async {
        do {
            try await store.settingsRemoveDevice(d.id)
            withAnimation(Motion.standard) { devices.removeAll { $0.id == d.id } }
            store.toaster.show("Device removed", tone: .ok)
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func toggleAuto(_ id: Int) {
        let before = autoIds
        let updated = before.contains(id) ? before.filter { $0 != id } : before + [id]
        autoIds = updated
        Task { @MainActor in
            do { try await store.settingsSetAutoComplete(updated) }
            catch {
                autoIds = before
                store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
            }
        }
    }

    private func setStatus(_ id: Int, _ st: String) async {
        busyCourse = id
        let r = await store.settingsChangeStatus(id, to: st)
        busyCourse = nil
        guard r.ok else { return }
        if let c = r.course, let i = courses.firstIndex(where: { $0.id == c.id }) {
            withAnimation(Motion.standard) { courses[i] = c }
        }
        await reloadCourses()
        if let ac = try? await store.settingsAutoComplete() { autoIds = ac }
        // The follow-up Canvas refresh runs in the background; pick up its result.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await reloadCourses()
        }
    }

    private func runSapling(force: Bool) async {
        saplingRunning = true
        store.toaster.show("Pipeline started...")
        let r = await store.settingsSaplingRun(force: force)
        store.toaster.show(r.0, tone: r.1, seconds: 6)
        saplingRunning = false
        await loadSapling()
    }

    private func testSapling() async {
        saplingTesting = true
        defer { saplingTesting = false }
        do {
            let t = try await store.settingsSaplingTest()
            withAnimation(Motion.standard) { saplingTest = t }
            store.toaster.show("\(t.working ?? 0) of \(t.total ?? 0) keys working", tone: (t.working ?? 0) > 0 ? .ok : .bad)
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func clearCache() async {
        URLCache.shared.removeAllCachedResponses()
        store.api.session.configuration.urlCache?.removeAllCachedResponses()
        store.toaster.show("Cache cleared. Reloading.", tone: .ok)
        await store.refresh(force: true)
        await loadAll()
        if tab == "data" { await loadSapling() }
    }
}

/// Settings presented as a sheet: its own navigation stack, Done button and toasts.
struct LSetSheet: View {
    @ObservedObject var store: LearnStore
    var tab: String = "general"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LSetScreen(store: store, tab: tab)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .modifier(ToastHost(toaster: store.toaster))
    }
}

// MARK: - First-run setup

/// Shown when /api/status says setup_complete is false (`store.settingsSetupComplete() == false`).
struct LSetSetupScreen: View {
    @ObservedObject var store: LearnStore
    var onDone: (() -> Void)? = nil
    @State private var token = ""
    @State private var baseUrl = ""
    @State private var testing = false
    @State private var profile: LSetProfile?
    @State private var saving = false

    private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedUrl: String { baseUrl.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(spacing: Space.xs) {
                    Text("SakuLearn").font(Type_.display).foregroundStyle(Palette.text)
                    Text("Connect your Canvas account").font(Type_.callout).foregroundStyle(Palette.text2)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, Space.xxl).padding(.bottom, Space.l)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Canvas URL").font(Type_.caption).foregroundStyle(Palette.text2)
                    TextField("", text: $baseUrl, prompt: Text("https://canvas.example.edu").foregroundColor(Palette.text3))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .lmailField()
                        .onChange(of: baseUrl) { _, _ in profile = nil }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Personal Access Token").font(Type_.caption).foregroundStyle(Palette.text2)
                    SecureField("", text: $token, prompt: Text("Paste your Canvas access token").foregroundColor(Palette.text3))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .lmailField()
                        .onChange(of: token) { _, _ in profile = nil }
                }
                Text("To get a token: Canvas Settings, Approved Integrations, + New Access Token")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)

                if let p = profile {
                    Card {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connected as \(p.name ?? "Canvas user")").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                            Text(p.login_id ?? p.primary_email ?? "").font(Type_.caption).foregroundStyle(Palette.text2)
                        }
                    }
                    .transition(.opacity)
                    Button(saving ? "Setting up..." : "Complete Setup") { Task { await save() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(saving)
                } else {
                    Button(testing ? "Testing..." : "Test Connection") { Task { await test() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(testing || trimmedToken.isEmpty || trimmedUrl.isEmpty)
                }
            }
            .padding(Space.xl)
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
            .animation(Motion.standard, value: profile)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if baseUrl.isEmpty, let b = store.canvasBase { baseUrl = b.absoluteString } }
    }

    private func test() async {
        testing = true
        profile = nil
        defer { testing = false }
        do {
            let p = try await store.settingsTestToken(token: trimmedToken, url: trimmedUrl)
            withAnimation(Motion.standard) { profile = p ?? LSetProfile(name: nil, login_id: nil, primary_email: nil) }
            store.toaster.show("Connection successful", tone: .ok)
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await store.settingsSaveToken(token: trimmedToken, url: trimmedUrl)
            store.toaster.show("Setup complete. Syncing data.", tone: .ok)
            onDone?()
            Task { await store.settingsWatchSync() }
        } catch {
            store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6)
        }
    }
}

// MARK: - Course lifecycle panel (course page)

/// The course page's status section: completed / hidden / active, final grade, grade-change notice,
/// Reopen / Show again / Mark completed (with confirmation). Loads the lifecycle fields itself.
struct LSetCourseLifecycle: View {
    @ObservedObject var store: LearnStore
    let course: LCourse
    var onChanged: (() -> Void)? = nil
    @State private var c: LSetCourse?
    @State private var busy = false
    @State private var confirmComplete = false
    @Environment(\.appAccent) private var accent

    private static let letters = ["A", "B", "C", "D", "F", "P", "NP", "W", "I"]

    var body: some View {
        Group {
            if let c {
                content(c)
            } else {
                VStack(alignment: .leading, spacing: 6) { Placeholder(width: 220, height: 12); Placeholder(width: 120, height: 30) }
            }
        }
        .animation(Motion.standard, value: c)
        .animation(Motion.standard, value: confirmComplete)
        .task(id: course.id) { await load() }
    }

    @ViewBuilder private func content(_ c: LSetCourse) -> some View {
        switch c.st {
        case "completed": completedView(c)
        case "hidden": hiddenView(c)
        default: if !c.isService { activeView(c) }
        }
    }

    private func completedView(_ c: LSetCourse) -> some View {
        var line = "Completed\(c.completed_at.map { " " + LSetFmt.date($0) } ?? ""). Final grade \(c.finalText)"
        if c.manualLetter { line += ", letter entered by you" }
        line += "."
        if let cur = c.score, let fin = c.finalPct, cur != fin { line += " Graded work only: \(LSetFmt.num(cur))%." }
        return VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line).font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                Text("Off the dashboard, calendar, automations and notifications. Counts toward your cumulative GPA.")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
            if let changed = c.grade_changed_at {
                let delta = (c.grade_change_prev?.value).flatMap { prev in c.finalPct.map { ": \(LSetFmt.num(prev))% to \(LSetFmt.num($0))%" } } ?? ""
                Banner(tone: .warn, text: "The final grade changed after completion\(delta) (\(LSetFmt.date(changed))).") {
                    Button("Dismiss") { Task { await ack(c.id) } }
                        .buttonStyle(LSetSmall())
                }
                .transition(.opacity)
            }
            HStack(spacing: Space.s) {
                Button("Reopen course") { Task { await setStatus("active") } }
                    .buttonStyle(LSetSmall()).disabled(busy)
                Menu {
                    Button { Task { await setGrade(nil) } } label: {
                        if !c.manualLetter { Label("From Canvas", systemImage: "checkmark") } else { Text("From Canvas") }
                    }
                    ForEach(Self.letters, id: \.self) { l in
                        Button { Task { await setGrade(l) } } label: {
                            if c.manualLetter && c.final_letter == l { Label(l, systemImage: "checkmark") } else { Text(l) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Letter: \(c.manualLetter ? (c.final_letter ?? "-") : "From Canvas")")
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.m).frame(minHeight: 34)
                    .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                .disabled(busy)
                .accessibilityLabel("Final letter grade")
            }
        }
    }

    private func hiddenView(_ c: LSetCourse) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Hidden. Not on the dashboard or calendar, and not in any GPA.")
                .font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                Button("Show again") { Task { await setStatus("active") } }
                    .buttonStyle(LSetSmall()).disabled(busy)
                if !c.isService {
                    Button("Mark completed") { Task { await setStatus("completed") } }
                        .buttonStyle(LSetSmall()).disabled(busy)
                }
            }
        }
    }

    private func activeView(_ c: LSetCourse) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if c.looksFinished {
                Text("This term ended more than a week ago.").font(Type_.caption).foregroundStyle(Palette.text2)
            }
            if !confirmComplete {
                Button("Mark completed") { confirmComplete = true }
                    .buttonStyle(LSetSmall())
            } else {
                Text("Mark this course completed? It is archived with its final grade and leaves the dashboard, calendar, automations and notifications. Nothing is deleted and you can reopen it at any time.")
                    .font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
                HStack(spacing: Space.s) {
                    Button("Yes, mark completed") {
                        Task { await setStatus("completed"); confirmComplete = false }
                    }
                    .buttonStyle(LSetSmall(primary: true)).disabled(busy)
                    Button("Cancel") { confirmComplete = false }.buttonStyle(LSetSmall())
                }
                .transition(.opacity)
            }
        }
    }

    private func load() async {
        if let x = try? await store.settingsCourse(course.id) { c = x }
    }

    private func changed(_ x: LSetCourse?) async {
        if let x { c = x }
        onChanged?()
        // The follow-up Canvas refresh runs in the background; reload once more a few seconds later.
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        await load()
        onChanged?()
    }

    private func setStatus(_ st: String) async {
        busy = true
        let r = await store.settingsChangeStatus(course.id, to: st)
        busy = false
        if r.ok { await changed(r.course) }
    }

    private func setGrade(_ g: String?) async {
        busy = true
        let r = await store.settingsFinalGrade(course.id, grade: g)
        busy = false
        if r.ok { await changed(r.course) }
    }

    private func ack(_ id: Int) async {
        if let x = await store.settingsAckGradeChange(id) { c = x; onChanged?() }
        else { await load() }
    }
}
