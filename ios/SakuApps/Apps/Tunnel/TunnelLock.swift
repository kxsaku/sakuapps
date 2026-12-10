import SwiftUI
import UIKit

// MARK: - In-app lock (the website's Lock screen with `relock`)

/// Covers SakuTunnel after Settings > Auto-lock minutes without a touch, or Lock now. Unlock with Face ID
/// (this app's stand-in for the website's passkey), the SakuTunnel PIN when one is set, or the password.
struct TunnelLockView: View {
    @ObservedObject var store: TunnelStore
    @State private var usePin = false
    @State private var value = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.s) {
                Image(systemName: "lock.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(accent)
                Text("SakuTunnel").font(Type_.display).foregroundStyle(Palette.text)
            }
            Text("Locked. Unlock to continue.").font(Type_.body).foregroundStyle(Palette.text2)

            Button { faceID() } label: {
                Label("Unlock with Face ID", systemImage: "faceid")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy)

            SecureField("", text: $value, prompt: Text(usePin ? "PIN" : "Password").foregroundColor(Palette.text3))
                .keyboardType(usePin ? .numberPad : .default)
                .textContentType(.password)
                .font(.system(size: 20, weight: .medium).monospacedDigit())
                .foregroundStyle(Palette.text)
                .padding(.horizontal, Space.l)
                .frame(height: 54)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                    .strokeBorder(focused ? accent : Palette.line, lineWidth: 1))
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(submit)
                .accessibilityLabel(usePin ? "PIN" : "Password")

            Text(error ?? " ").font(Type_.callout).foregroundStyle(Palette.bad)
                .frame(minHeight: 20, alignment: .leading)

            Button(action: submit) {
                if busy { ProgressView().tint(Palette.text) } else { Text("Unlock") }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(value.isEmpty || busy)

            if store.hasPin {
                Button(usePin ? "Use password instead" : "Use PIN instead") {
                    withAnimation(Motion.quick) { usePin.toggle(); value = ""; error = nil }
                }
                .font(Type_.callout).foregroundStyle(Palette.text2)
                .frame(maxWidth: .infinity)
            }
            Spacer()
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.bg.ignoresSafeArea())
        .onAppear {
            usePin = store.hasPin
            if !Demo.isOn { faceID() }
        }
    }

    private func faceID() {
        guard !busy else { return }
        busy = true; error = nil
        Task {
            error = await store.unlockWithDevice()
            busy = false
        }
    }

    private func submit() {
        guard !value.isEmpty, !busy else { return }
        busy = true; error = nil
        let v = value
        Task {
            let e: String?
            if usePin { e = await store.unlock(pin: v) } else { e = await store.unlock(password: v) }
            busy = false
            if let e {
                error = e; value = ""
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }
}

// MARK: - Activity (what keeps the auto-lock from firing)

/// Notes every touch anywhere in the window without taking part in it (no gesture is blocked or delayed),
/// the native version of the website's click / keydown / touchstart listeners.
struct ActivityWatcher: UIViewRepresentable {
    let onActivity: () -> Void

    func makeUIView(context: Context) -> WatcherView {
        let v = WatcherView()
        v.onActivity = onActivity
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: WatcherView, context: Context) { v.onActivity = onActivity }
    static func dismantleUIView(_ v: WatcherView, coordinator: ()) { v.detach() }

    final class WatcherView: UIView, UIGestureRecognizerDelegate {
        var onActivity: (() -> Void)?
        private var recognizer: UILongPressGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let r = UILongPressGestureRecognizer(target: self, action: #selector(touched(_:)))
            r.minimumPressDuration = 0
            r.cancelsTouchesInView = false
            r.delaysTouchesBegan = false
            r.delaysTouchesEnded = false
            r.delegate = self
            window.addGestureRecognizer(r)
            recognizer = r
        }

        func detach() {
            if let r = recognizer { r.view?.removeGestureRecognizer(r) }
            recognizer = nil
        }

        @objc private func touched(_ r: UIGestureRecognizer) {
            if r.state == .began { onActivity?() }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { false }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
    }
}

// MARK: - Sign in with a pairing link

/// The website signs a new device in from the QR code another device shows (Pair a device). Here the link is
/// pasted (copy it from the other device, or scan the code with the Camera and copy the link).
struct PairClaimSheet: View {
    @ObservedObject var store: TunnelStore
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("On a device that is already signed in, open Pair a device and make a code. Copy its link and paste it here. It works once and expires in 10 minutes.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    TextField("", text: $link, prompt: Text("Pairing link").foregroundColor(Palette.text3))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(Type_.body).foregroundStyle(Palette.text)
                        .padding(.horizontal, Space.l).frame(height: 50)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    Button("Paste") { if let s = UIPasteboard.general.string { link = s } }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                if let error { Banner(tone: .bad, text: error) }
                Button(action: claim) {
                    if busy { ProgressView().tint(Palette.bg) } else { Text("Sign in with this link") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                Spacer()
            }
            .padding(Space.xl)
            .background(Palette.bg)
            .navigationTitle("Pairing link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func claim() {
        busy = true; error = nil
        Task {
            if let e = await store.claimPair(link) { error = e } else { dismiss() }
            busy = false
        }
    }
}

// MARK: - New chat (the website's New chat modal: reports failures instead of silently doing nothing)

struct NewChatSheet: View {
    @ObservedObject var store: TunnelStore
    let created: (TChat) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    private let maxLength = 120

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Name")
                TextField("", text: $title, prompt: Text("Receipts").foregroundColor(Palette.text3))
                    .font(Type_.body).foregroundStyle(Palette.text)
                    .autocorrectionDisabled()
                    .padding(.horizontal, Space.l).frame(height: 50)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .disabled(busy)
                    .onChange(of: title) { _, t in
                        if t.count > maxLength { title = String(t.prefix(maxLength)) }
                        if error != nil { error = nil }
                    }
                Text(error ?? (title.count > maxLength - 20 ? "\(maxLength - title.count) characters left" : " "))
                    .font(Type_.caption).foregroundStyle(error == nil ? Palette.text3 : Palette.bad)
                    .frame(minHeight: 18, alignment: .leading)
                Button(action: submit) {
                    if busy {
                        HStack(spacing: Space.s) { ProgressView().tint(Palette.bg); Text("Creating") }
                    } else { Text("Create chat") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                .padding(.top, Space.s)
                Spacer()
            }
            .padding(Space.xl)
            .background(Palette.bg)
            .navigationTitle("New chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
            }
        }
        .presentationDetents([.height(300)])
        .interactiveDismissDisabled(busy)
        .onAppear { if !Demo.isOn { focused = true } }
    }

    private func submit() {
        let name = title.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !busy else { return }
        busy = true; error = nil
        Task {
            switch await store.createChat(String(name.prefix(maxLength))) {
            case .success(let c):
                dismiss()
                created(c)
            case .failure(let e):
                error = e.localizedDescription.isEmpty ? "Could not create the chat. Try again." : e.localizedDescription
                busy = false
                focused = true
            }
        }
    }
}
