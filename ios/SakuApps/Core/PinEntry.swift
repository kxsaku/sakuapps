import SwiftUI

/// One-time sign-in for an app's own PIN or password. After it succeeds the secret lives in the Keychain
/// and the app signs itself back in when its server session expires.
struct PinEntry: View {
    let appName: String
    let creating: Bool
    var numeric = true
    /// Optional overrides (SakuWoL's setup-code step); nil keeps the normal PIN wording.
    var message: String? = nil
    var placeholder: String? = nil
    var buttonTitle: String? = nil
    let submit: (String) async -> String?
    @State private var value = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(appName).font(Type_.display).foregroundStyle(Palette.text)
            Text(message ?? (creating ? "Choose a PIN for \(appName), at least 4 digits." :
                    "Enter your \(appName) \(numeric ? "PIN" : "password"). You'll only need it once on this phone."))
                .font(Type_.body).foregroundStyle(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("", text: $value, prompt: Text(placeholder ?? (numeric ? "PIN" : "Password")).foregroundColor(Palette.text3))
                .keyboardType(numeric ? .numberPad : .default)
                .textContentType(placeholder == nil ? .password : .oneTimeCode)   // a one-time code is no password to save
                .font(.system(size: 22, weight: .medium).monospacedDigit())
                .foregroundStyle(Palette.text)
                .padding(.horizontal, Space.l)
                .frame(height: 56)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                    .strokeBorder(focused ? accent : Palette.line, lineWidth: 1))
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(go)
            Text(error ?? " ").font(Type_.callout).foregroundStyle(Palette.bad)
                .frame(height: 20, alignment: .leading)
            Button(action: go) {
                if busy { ProgressView().tint(Palette.bg) } else { Text(buttonTitle ?? (creating ? "Set PIN" : "Sign in")) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(value.count < 4 || busy)
            Spacer()
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.bg)
        .onAppear { if !Demo.isOn { focused = true } }
    }

    private func go() {
        guard value.count >= 4, !busy else { return }
        busy = true; error = nil
        Task {
            let e = await submit(value)
            busy = false
            if let e { error = e; value = ""; UINotificationFeedbackGenerator().notificationOccurred(.error) }
        }
    }
}

struct UnreachableView: View {
    let appName: String
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(appName).font(Type_.display).foregroundStyle(Palette.text)
            Banner(tone: .bad, text: message)
            Button("Try again", action: retry).buttonStyle(SecondaryButtonStyle())
            Spacer()
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.bg)
    }
}

/// First contact with an app's server. Quiet for a moment, then says what it's waiting for,
/// so a slow server never looks like a frozen app.
struct ConnectingView: View {
    @State private var slow = false
    var body: some View {
        VStack(spacing: Space.m) {
            Spacer()
            ProgressView().tint(Palette.text3)
            Text("Waiting for the server…").font(Type_.callout).foregroundStyle(Palette.text3)
                .opacity(slow ? 1 : 0)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Palette.bg)
        .task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            withAnimation(Motion.standard) { slow = true }
        }
    }
}
