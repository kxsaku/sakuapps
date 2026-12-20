import SwiftUI
import UIKit

// MARK: - Home entry rows

/// Bills and Unknown numbers, under the status header: one row each with its waiting count.
struct TextsMoreRows: View {
    @ObservedObject var store: TextsStore

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink(value: TextsRoute.bills(nil)) {
                row("Bills", detail: billDetail, count: store.pendingBillCount, symbol: "doc.text")
            }
            .buttonStyle(RowPressStyle())
            Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, 52)
            NavigationLink(value: TextsRoute.unknown) {
                row("Unknown numbers", detail: unknownDetail, count: store.unknownCount, symbol: "questionmark.bubble")
            }
            .buttonStyle(RowPressStyle())
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var billDetail: String {
        let n = store.pendingBillCount
        return n == 0 ? "Nothing to confirm" : (n == 1 ? "1 waiting for your confirm" : "\(n) waiting for your confirm")
    }

    private var unknownDetail: String {
        let n = store.unknownCount
        return n == 0 ? "No texts from unknown numbers" : (n == 1 ? "1 text from a number you don't know" : "\(n) texts from numbers you don't know")
    }

    private func row(_ title: String, detail: String, count: Int, symbol: String) -> some View {
        TextsEntryRow(title: title, detail: detail, count: count, symbol: symbol)
    }
}

private struct TextsEntryRow: View {
    let title: String
    let detail: String
    let count: Int
    let symbol: String
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text2)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text(detail).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            if count > 0 {
                Text("\(count)").font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.bg)
                    .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                    .background(accent, in: Capsule())
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Bills

struct TextsBillsView: View {
    @ObservedObject var store: TextsStore
    /// A deep link's bill: its list opens and the card is marked.
    let focus: String?
    @State private var status = "pending"
    @State private var paying: TextsBill?
    @State private var located = false
    @Namespace private var ns

    private var list: [TextsBill]? { store.bills[status] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    picker
                    if let e = store.billErrors[status] {
                        Banner(tone: .bad, text: e) {
                            Button("Retry") { Task { await store.loadBills(status) } }.buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    }
                    if let list {
                        if list.isEmpty { EmptyNote(text: emptyText).padding(.vertical, Space.m) }
                        ForEach(list) { b in
                            TextsBillCard(store: store, bill: b, focused: b.id == focus, markPaid: { paying = b })
                                .id(b.id)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                    } else if store.billErrors[status] == nil {
                        LoadingBlock(height: 220)
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xxl)
                .animation(Motion.standard, value: list)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .refreshable { await store.loadBills(status) }
            .onChange(of: list) { _, l in
                guard let f = focus, l?.contains(where: { $0.id == f }) == true else { return }
                withAnimation(Motion.standard) { proxy.scrollTo(f, anchor: .top) }
            }
        }
        .navigationTitle("Bills")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: status) { await store.loadBills(status) }
        .task { await locate() }
        .sheet(item: $paying) { b in TextsMarkPaidSheet(store: store, bill: b) }
        .onAppear {
            if Demo.isOn, Demo.screen == "texts.markpaid", paying == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { paying = store.bills["pending"]?.first }
            }
        }
    }

    private var emptyText: String {
        switch status {
        case "pending": return "No bills waiting for your confirm."
        case "invoiced": return "No unpaid invoices."
        default: return "No paid bills yet."
        }
    }

    private func locate() async {
        guard let f = focus, !located else { return }
        located = true
        if let st = await store.findBill(f), st != status { withAnimation(Motion.quick) { status = st } }
        else if store.bills.values.allSatisfy({ list in !list.contains(where: { bill in bill.id == f }) }) {
            store.toaster.show("That bill isn't in any list. It may have been voided.")
        }
    }

    private var picker: some View {
        HStack(spacing: 4) {
            ForEach(TextsStore.billStatuses, id: \.self) { st in
                let on = st == status
                Button { withAnimation(Motion.quick) { status = st } } label: {
                    Text(label(st)).font(Type_.callout.weight(.semibold))
                        .foregroundStyle(on ? Palette.text : Palette.text2)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if on { Capsule().fill(Palette.surface3).matchedGeometryEffect(id: "billpane", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Palette.surface1, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: status)
    }

    private func label(_ st: String) -> String {
        switch st {
        case "pending": return "To confirm"
        case "invoiced": return "Invoiced"
        default: return "Paid"
        }
    }
}

struct TextsBillCard: View {
    @ObservedObject var store: TextsStore
    let bill: TextsBill
    var focused = false
    let markPaid: () -> Void
    @State private var confirmVoid = false
    @Environment(\.appAccent) private var accent

    private var busy: Bool { store.isBusy("bill.\(bill.id)") }
    private var open: Bool { bill.status == "pending" || bill.status == "invoiced" }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("BILL").font(Type_.micro).tracking(0.8).foregroundStyle(accent)
                Text(verbatim: bill.title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Space.s)
                Pill(text: TextsWords.billStatus(bill.status), tone: tone)
            }
            if !bill.description.isEmpty {
                Text(verbatim: bill.description).font(Type_.body).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(bill.lines.enumerated()), id: \.offset) { _, l in
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text(verbatim: l.label).font(Type_.callout).foregroundStyle(Palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Space.s)
                        if let c = l.amountCents {
                            Text(TextsFormat.cents(c)).font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text)
                        }
                    }
                }
                Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 2)
                HStack(alignment: .firstTextBaseline) {
                    Text("Total").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Spacer()
                    Text(bill.totalCents.map(TextsFormat.cents) ?? "Not set")
                        .font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text)
                }
            }
            if let e = bill.error { Banner(tone: .bad, text: e) }
            if let cited = bill.citedText {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your words").font(Type_.caption).foregroundStyle(Palette.text3)
                    Text(verbatim: cited).font(Type_.callout).italic().foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if open { buttons }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
            .strokeBorder(focused ? accent : (bill.status == "pending" ? accent.opacity(0.35) : Palette.line), lineWidth: focused ? 2 : 1))
        .confirmationDialog("Void this bill?", isPresented: $confirmVoid, titleVisibility: .visible) {
            Button("Void bill", role: .destructive) { Task { await store.voidBill(bill) } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text(bill.status == "invoiced" ? "The Stripe invoice is voided and the client can no longer pay it. Needs Face ID." : "The bill is dropped and never sent. Needs Face ID.")
        }
    }

    private var tone: Tone {
        switch bill.status {
        case "pending": return .warn
        case "invoiced": return .info
        case "paid": return .ok
        case "failed", "error": return .bad
        default: return .neutral
        }
    }

    private var buttons: some View {
        VStack(spacing: Space.s) {
            if bill.status == "pending" {
                Button { Task { await store.confirmBill(bill) } } label: {
                    TextsBusyLabel(title: "Confirm and send invoice", symbol: "faceid", busy: busy)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
            }
            HStack(spacing: Space.s) {
                Button(action: markPaid) { Text("Mark paid") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
                Button { confirmVoid = true } label: { Text("Void") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
            }
        }
    }
}

struct TextsMarkPaidSheet: View {
    @ObservedObject var store: TextsStore
    let bill: TextsBill
    @State private var method = "cash"
    @State private var note = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    private var busy: Bool { store.isBusy("bill.\(bill.id)") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: bill.title).font(Type_.headline).foregroundStyle(Palette.text)
                        Spacer()
                        Text(bill.totalCents.map(TextsFormat.cents) ?? "").font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text)
                    }
                    SectionLabel(text: "Paid by")
                    VStack(spacing: Space.s) {
                        ForEach(TextsWords.payMethods.indices, id: \.self) { i in methodRow(TextsWords.payMethods[i].0, TextsWords.payMethods[i].1) }
                    }
                    SectionLabel(text: "Note (optional)")
                    TextField("", text: $note, prompt: Text("Check number, who paid...").foregroundColor(Palette.text3))
                        .font(Type_.body).foregroundStyle(Palette.text)
                        .padding(.horizontal, Space.l).frame(minHeight: 50)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    Button {
                        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task { if await store.markPaid(bill, method: method, note: n.isEmpty ? nil : n) { dismiss() } }
                    } label: {
                        TextsBusyLabel(title: "Mark paid", symbol: "faceid", busy: busy)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.bg)
            .navigationTitle("Mark paid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .interactiveDismissDisabled(busy)
    }

    private func methodRow(_ value: String, _ title: String) -> some View {
        let on = method == value
        return Button { withAnimation(Motion.quick) { method = value } } label: {
            HStack {
                Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(accent) }
            }
            .padding(.horizontal, Space.l).frame(minHeight: 48)
            .background(on ? accent.opacity(0.14) : Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(on ? accent : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Unknown numbers

struct TextsUnknownView: View {
    @ObservedObject var store: TextsStore
    let opened: (String) -> Void
    @State private var promoting: TextsUnknown?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Texts from numbers that aren't contacts. Nothing is sent to them and Claude doesn't answer. Add a number as a contact to start a conversation (Face ID).")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                if let e = store.unknownError {
                    Banner(tone: .bad, text: e) {
                        Button("Retry") { Task { await store.loadUnknown() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                if let list = store.unknown {
                    if list.isEmpty { EmptyNote(text: "No texts from unknown numbers.").padding(.vertical, Space.m) }
                    ForEach(list) { u in
                        card(u).transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                } else if store.unknownError == nil {
                    VStack(spacing: Space.s) { ForEach(0..<3, id: \.self) { _ in LoadingBlock(height: 110) } }
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xxl)
            .animation(Motion.standard, value: store.unknown)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable { await store.loadUnknown() }
        .navigationTitle("Unknown numbers")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadUnknown() }
        .sheet(item: $promoting) { u in
            TextsPromoteSheet(store: store, item: u) { id in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { opened(id) }
            }
        }
    }

    private func card(_ u: TextsUnknown) -> some View {
        let busy = store.isBusy("unknown.\(u.id)")
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: u.e164).font(Type_.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text)
                Spacer()
                if let d = u.receivedAt {
                    Text(TextsFormat.listStamp(d)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
            }
            // Untrusted: verbatim only.
            Text(verbatim: u.body).font(Type_.body).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.m)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            Button { promoting = u } label: {
                TextsBusyLabel(title: "Add as contact", symbol: "person.badge.plus", busy: busy, tint: Palette.text)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(busy)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

struct TextsPromoteSheet: View {
    @ObservedObject var store: TextsStore
    let item: TextsUnknown
    let opened: (String) -> Void
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    private var busy: Bool { store.isBusy("unknown.\(item.id)") }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.l) {
                Text(verbatim: item.e164).font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                SectionLabel(text: "Name (optional)")
                TextField("", text: $name, prompt: Text("Contact name").foregroundColor(Palette.text3))
                    .textContentType(.name)
                    .font(Type_.body).foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.l).frame(minHeight: 50)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                Text("The conversation starts in Draft mode: nothing is sent until you approve it.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        guard let r = await store.promote(item, name: n.isEmpty ? nil : n) else { return }
                        dismiss()
                        if let t = r.threadID { opened(t) }
                    }
                } label: {
                    TextsBusyLabel(title: "Add as contact", symbol: "faceid", busy: busy)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
            }
            .padding(Space.l)
            .background(Palette.bg)
            .navigationTitle("Add contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .interactiveDismissDisabled(busy)
    }
}
