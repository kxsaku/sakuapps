import LocalAuthentication
import SwiftUI

@main
struct SakuAppsApp: App {
    init() {
        TimeDemo.install()
        LaunchDemo.install()
        TunnelDemo.install()
        MusicDemo.install()
        BooksDemo.install()
        ClipsDemo.install()
        LearnDemo.install()
        NotifyDemo.install()
        // Images loaded with AsyncImage go through URLSession.shared; serve those from the demo too.
        if Demo.isOn { URLProtocol.registerClass(DemoURLProtocol.self) }
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(Palette.bg)
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor(Palette.text)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(Palette.text)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Palette.text)
        }
    }
}

/// Face ID once to open SakuApps; again only after 5 minutes in the background.
@MainActor
final class AppLock: ObservableObject {
    @Published var unlocked = Demo.isOn
    @Published var failed: String?
    private var backgroundedAt: Date?
    private var inFlight = false

    func didBackground() { backgroundedAt = Date() }

    func didBecomeActive() {
        if let t = backgroundedAt, Date().timeIntervalSince(t) > 300, !Demo.isOn { unlocked = false }
        backgroundedAt = nil
        if !unlocked { unlock() }
    }

    func unlock() {
        guard !inFlight else { return }
        inFlight = true
        failed = nil
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "Use Passcode"
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock SakuApps") { ok, err in
            Task { @MainActor in
                self.inFlight = false
                if ok { withAnimation(Motion.standard) { self.unlocked = true } }
                else { self.failed = (err as? LAError)?.code == .userCancel ? nil : "Face ID didn't work. Try again." }
            }
        }
    }
}

struct RootView: View {
    @StateObject private var lock = AppLock()
    @AppStorage("lastApp") private var lastApp: String = ""
    @State private var current: SakuApp?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            if let app = current {
                app.rootView(goHome: { withAnimation(Motion.standard) { current = nil; lastApp = "" } })
                    .environment(\.appAccent, app.accent)
                    .tint(app.accent)
                    .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)))
                    .zIndex(1)
            } else {
                HomeView(open: { app in withAnimation(Motion.standard) { current = app; lastApp = app.rawValue } })
                    .transition(.opacity)
            }
            if !lock.unlocked {
                LockScreen(lock: lock).transition(.opacity).zIndex(10)
            }
        }
        .onAppear {
            if let s = Demo.screen {
                if s == "home" { current = nil }
                else if let a = SakuApp(rawValue: String(s.split(separator: ".").first ?? "")) { current = a }
                if s == "lock" { lock.unlocked = false }
            } else if let a = SakuApp(rawValue: lastApp), a.isReady {
                current = a                                       // reopen the app used last
            }
        }
        .onChange(of: phase) { _, p in
            switch p {
            case .background: lock.didBackground()
            case .active: if Demo.screen != "lock" { lock.didBecomeActive() }
            default: break
            }
        }
        .onOpenURL { url in                                        // sakuapps://time/...
            if let a = SakuApp(rawValue: url.host ?? "") {
                current = a; lastApp = a.rawValue
                if !DeepLink.parts(url).isEmpty { DeepLink.shared.pending = url }
            }
        }
    }
}

struct LockScreen: View {
    @ObservedObject var lock: AppLock
    var body: some View {
        VStack(spacing: Space.l) {
            Spacer()
            Text("SakuApps").font(Type_.display).foregroundStyle(Palette.text)
            Text(lock.failed ?? "Locked").font(Type_.callout)
                .foregroundStyle(lock.failed == nil ? Palette.text3 : Palette.bad)
            Spacer()
            Button("Unlock with Face ID") { lock.unlock() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.horizontal, Space.xl)
                .padding(.bottom, Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.bg.ignoresSafeArea())
    }
}
