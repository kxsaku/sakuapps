import SwiftUI

/// Charge codes the bot types in. They change between option years, so they're editable here.
/// Same fields, labels and rules as the website's Charge codes card and ~/sakutime/backend/codes.py.
struct CodesView: View {
    @ObservedObject var store: TimeStore
    @State private var draft: Codes?
    @State private var busy = false
    @State private var failed: String?

    init(store: TimeStore) {
        self.store = store
        _draft = State(initialValue: store.codes?.codes)     // loaded before: show at once, refresh below
    }

    private static let ukgFields: [(String, String)] = [
        ("activity", "Activity"), ("job", "Job"), ("time_code", "Time code"),
        ("hour_type", "Hour type"), ("start", "Start time")]
    private static let deltekFields: [(String, String)] = [
        ("project", "Project"), ("acct", "Acct"), ("loc", "Loc"), ("glc", "GLC"), ("plc", "PLC"),
        ("org", "Org"), ("po", "New PO"), ("po_line", "New PO line"), ("pay_type", "Pay type")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("What the bot types in. Change these when your charge line changes; the next run uses the new values.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if draft != nil {
                    section("UKG", fields: Self.ukgFields, site: \.ukg, siteKey: "ukg")
                    section("Deltek", fields: Self.deltekFields, site: \.deltek, siteKey: "deltek")
                    if let p = problem ?? failed {
                        Banner(tone: .bad, text: p).transition(.opacity)
                    }
                    Text(store.codes?.updatedText ?? " ").font(Type_.caption).foregroundStyle(Palette.text3)
                    Button(action: save) {
                        if busy { ProgressView().tint(Palette.bg) } else { Text("Save codes") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || problem != nil || draft == store.codes?.codes)
                } else if let failed {
                    Banner(tone: .bad, text: failed) {
                        Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                } else {
                    LoadingBlock(height: 260)
                }
            }
            .padding(Space.l)
            .animation(Motion.standard, value: problem)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle("Charge codes")
        .task { await load() }
    }

    private func load() async {
        failed = nil
        let shown = draft
        await store.loadCodes()
        if let c = store.codes?.codes {
            if draft == shown { draft = c }          // don't overwrite edits made while it refreshed
        } else if draft == nil { failed = "Couldn't load the charge codes." }
    }

    private func section(_ title: String, fields: [(String, String)], site: WritableKeyPath<Codes, [String: String]>,
                         siteKey: String) -> some View {
        Card {
            SectionLabel(text: title)
            ForEach(Array(fields.enumerated()), id: \.offset) { i, f in
                if i > 0 { Divider().overlay(Palette.line) }
                HStack {
                    Text(f.1).font(Type_.callout).foregroundStyle(bad(siteKey, f.0) ? Palette.bad : Palette.text2)
                        .frame(width: 110, alignment: .leading)
                    TextField("", text: binding(site, f.0), prompt: Text("Required").foregroundColor(Palette.text3))
                        .font(.system(size: 15, design: .monospaced))
                        .foregroundStyle(Palette.text)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .keyboardType(f.0 == "start" ? .numbersAndPunctuation : .asciiCapable)
                        .multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 32)
            }
        }
    }

    private func binding(_ site: WritableKeyPath<Codes, [String: String]>, _ key: String) -> Binding<String> {
        Binding(get: { draft?[keyPath: site][key] ?? "" },
                set: { v in draft?[keyPath: site][key] = String(v.prefix(40)); failed = nil })
    }

    // MARK: validation (mirrors codes.py so a bad value is caught before the server says no)

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._ -:")

    private func message(_ siteKey: String, _ key: String, _ label: String) -> String? {
        let site: [String: String] = (siteKey == "ukg" ? draft?.ukg : draft?.deltek) ?? [:]
        let v = (site[key] ?? "").trimmingCharacters(in: .whitespaces)
        let siteName = siteKey == "ukg" ? "UKG" : "Deltek"
        if v.isEmpty { return "\(siteName) \(label) can't be empty." }
        if v.count > 40 { return "\(siteName) \(label) is longer than 40 characters." }
        if v.unicodeScalars.contains(where: { !Self.allowed.contains($0) }) {
            return "\(siteName) \(label): use letters, digits and . _ - : only."
        }
        if key == "start" {
            let p = v.split(separator: ":")
            let ok = v.count == 5 && p.count == 2 && (Int(p[0]).map { (0...23).contains($0) } ?? false)
                && (Int(p[1]).map { (0...59).contains($0) } ?? false)
            if !ok { return "Start must be HH:MM, for example 08:00." }
        }
        return nil
    }
    private func bad(_ siteKey: String, _ key: String) -> Bool { message(siteKey, key, "") != nil }

    private var problem: String? {
        guard draft != nil else { return nil }
        for f in Self.ukgFields { if let m = message("ukg", f.0, f.1) { return m } }
        for f in Self.deltekFields { if let m = message("deltek", f.0, f.1) { return m } }
        return nil
    }

    private func save() {
        guard var d = draft else { return }
        d.ukg = d.ukg.mapValues { $0.trimmingCharacters(in: .whitespaces) }
        d.deltek = d.deltek.mapValues { $0.trimmingCharacters(in: .whitespaces) }
        busy = true
        Task {
            if await store.saveCodes(d) { draft = store.codes?.codes }
            busy = false
        }
    }
}
