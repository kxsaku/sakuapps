import SwiftUI

/// Charge codes the bot types in. They change between option years, so they're editable here.
struct CodesView: View {
    @ObservedObject var store: TimeStore
    @State private var draft: Codes?
    @State private var busy = false

    private static let ukgFields: [(String, String)] = [
        ("time_code", "Time code"), ("hour_type", "Hour type"), ("job", "Job"),
        ("activity", "Activity"), ("start", "Default start")]
    private static let deltekFields: [(String, String)] = [
        ("project", "Project"), ("acct", "Account"), ("org", "Org"), ("loc", "Location"),
        ("glc", "GLC"), ("plc", "PLC"), ("po", "PO"), ("po_line", "PO line"), ("pay_type", "Pay type")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if draft != nil {
                    section("UKG", fields: Self.ukgFields, site: \.ukg)
                    section("Deltek", fields: Self.deltekFields, site: \.deltek)
                    if let u = store.codes?.updated_at {
                        Text("Last changed \(u)").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Button(action: save) {
                        if busy { ProgressView().tint(Palette.bg) } else { Text("Save codes") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || draft == store.codes?.codes)
                } else {
                    LoadingBlock(height: 260)
                }
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle("Charge codes")
        .task {
            await store.loadCodes()
            draft = store.codes?.codes
        }
    }

    private func section(_ title: String, fields: [(String, String)], site: WritableKeyPath<Codes, [String: String]>) -> some View {
        Card {
            SectionLabel(text: title)
            ForEach(Array(fields.enumerated()), id: \.offset) { i, f in
                if i > 0 { Divider().overlay(Palette.line) }
                HStack {
                    Text(f.1).font(Type_.callout).foregroundStyle(Palette.text2).frame(width: 110, alignment: .leading)
                    TextField("", text: binding(site, f.0))
                        .font(.system(size: 15, design: .monospaced))
                        .foregroundStyle(Palette.text)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 32)
            }
        }
    }

    private func binding(_ site: WritableKeyPath<Codes, [String: String]>, _ key: String) -> Binding<String> {
        Binding(get: { draft?[keyPath: site][key] ?? "" },
                set: { draft?[keyPath: site][key] = $0 })
    }

    private func save() {
        guard let d = draft else { return }
        busy = true
        Task { if await store.saveCodes(d) { draft = store.codes?.codes }; busy = false }
    }
}
