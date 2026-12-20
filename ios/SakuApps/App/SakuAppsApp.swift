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
        SpoofDemo.install()
        WolDemo.install()
        TextsDemo.install()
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
    @Published var unlocked = Demo.isOn && Demo.screen != "lock" && Demo.screen != "lock.tour"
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
                if ok { withAnimation(Motion.reveal) { self.unlocked = true } }
                else {
                    withAnimation(Motion.standard) {
                        self.failed = (err as? LAError)?.code == .userCancel ? nil : "Face ID didn't work. Try again."
                    }
                }
            }
        }
    }
}

/// Launch warm-up progress, shown on the lock screen. Nothing here knows how apps warm up; whoever does
/// the warming calls begin / report / finish. While `holding` is true the lock screen stays up after Face ID
/// (RootView lets go at most `maxHold` seconds after unlock, finished or not), so the first screen after
/// the lock is already loaded. Never begun = never holds (demo mode, or no warm-up wired in).
@MainActor
final class LaunchProgress: ObservableObject {
    static let shared = LaunchProgress()
    static let maxHold: Double = 1.5

    @Published private(set) var fraction: Double = 0
    @Published private(set) var holding = false
    private(set) var hasRun = false

    /// Call once, as early as possible (before Face ID finishes), so the hold is in place before the unlock.
    func begin() {
        guard !hasRun, !Demo.isOn else { return }
        hasRun = true
        fraction = 0
        holding = true
    }
    func report(_ f: Double) { fraction = min(max(f, 0), 1) }
    func finish() {
        fraction = 1
        withAnimation(Motion.reveal) { holding = false }
    }
}

/// Where each home tile is (home-screen coordinates, which are also RootView's), written by HomeView as it
/// draws and read by the app zoom every frame. A plain reference: updating it never re-renders anything.
final class HeroAnchors {
    enum Face { case icon, plain, card }
    struct Source {
        var rect: CGRect
        var radius: CGFloat
        var face: Face
    }
    var boardOrigin: CGPoint = .zero
    var local: [SakuApp: Source] = [:]

    func source(for app: SakuApp) -> Source? {
        guard let s = local[app] else { return nil }
        return Source(rect: s.rect.offsetBy(dx: boardOrigin.x, dy: boardOrigin.y), radius: s.radius, face: s.face)
    }
}

struct RootView: View {
    @StateObject private var lock = AppLock()
    @ObservedObject private var warm = LaunchProgress.shared
    @AppStorage("lastApp") private var lastApp: String = ""
    @State private var current: SakuApp?
    @State private var hero = HeroAnchors()
    @Namespace private var brand
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The lock screen is up until Face ID succeeds, and (on launch only) until the warm-up finishes or
    /// LaunchProgress.maxHold seconds pass, whichever is first.
    private var lockShown: Bool { !lock.unlocked || warm.holding }

    var body: some View {
        GeometryReader { geo in
            let screen = CGRect(x: -geo.safeAreaInsets.leading, y: -geo.safeAreaInsets.top,
                                width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                                height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            ZStack {
                Palette.bg.ignoresSafeArea()

                // Home stays alive under an open app: coming back is instant and lands exactly where you left.
                HomeView(open: openApp, revealed: !lockShown, brand: reduceMotion ? nil : brand,
                         hero: hero, current: current)
                    .scaleEffect(current == nil || reduceMotion ? 1 : 0.94)
                    .overlay {
                        Color.black.opacity(current == nil ? 0 : 0.5)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                    .allowsHitTesting(current == nil)
                    .accessibilityHidden(current != nil)

                if let app = current {
                    app.rootView(goHome: goHome)
                        .environment(\.appAccent, app.accent)
                        .tint(app.accent)
                        .id(app)
                        .transition(appTransition(app, screen: screen, bounds: geo.size))
                        .zIndex(1)
                }

                if lockShown {
                    LockScreen(lock: lock, warm: warm, brand: reduceMotion ? nil : brand)
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
            .animation(Motion.motion(Motion.reveal, reduced: reduceMotion), value: lockShown)
        }
        .modifier(WarmupHook(unlocked: lock.unlocked))
        .onAppear {
            // Launch warm-up (App/AppStores.swift): starts on cold launch so it runs while Face ID is up; the lock
            // screen shows its progress and holds at most LaunchProgress.maxHold s after unlock.
            if !Demo.isOn {
                LaunchProgress.shared.begin()
                Task { @MainActor in
                    let w = AppWarmup.shared
                    let mirror = Task { @MainActor in
                        while !Task.isCancelled {
                            LaunchProgress.shared.report(w.progress)
                            try? await Task.sleep(nanoseconds: 50_000_000)
                        }
                    }
                    await w.warmAll(maxWait: 6)
                    mirror.cancel()
                    LaunchProgress.shared.finish()
                }
            }
            if let s = Demo.screen {
                if s.hasPrefix("home") { current = nil }
                else if let a = SakuApp(rawValue: String(s.split(separator: ".").first ?? "")) { current = a }
                if s == "lock" { lock.unlocked = false }
                // CI motion checks, recorded as video: the unlock into home, and opening/closing apps from tiles.
                if s == "lock.tour" {
                    lock.unlocked = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { lock.unlocked = true }
                }
                if s == "home.open" {
                    let steps: [(Double, SakuApp?)] = [(2.0, .time), (4.0, nil), (5.6, .music), (7.6, nil), (9.2, .learn), (11.2, nil)]
                    for step in steps {
                        DispatchQueue.main.asyncAfter(deadline: .now() + step.0) {
                            if let a = step.1 { openApp(a) } else { goHome() }
                        }
                    }
                }
            } else if let a = SakuApp(rawValue: lastApp), a.isReady {
                current = a                                       // reopen the app used last
            }
        }
        .onChange(of: lock.unlocked) { _, on in
            // Never hold the lock screen for warm-up longer than maxHold after Face ID.
            guard on, warm.holding else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + LaunchProgress.maxHold) {
                if LaunchProgress.shared.holding { LaunchProgress.shared.finish() }
            }
        }
        .onChange(of: phase) { _, p in
            switch p {
            case .background: lock.didBackground()
            case .active: if Demo.screen != "lock", Demo.screen != "lock.tour" { lock.didBecomeActive() }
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

    private func openApp(_ app: SakuApp) {
        withAnimation(Motion.motion(Motion.open, reduced: reduceMotion)) { current = app }
        lastApp = app.rawValue
    }

    private func goHome() {
        withAnimation(Motion.motion(Motion.close, reduced: reduceMotion)) { current = nil }
        lastApp = ""
    }

    private func appTransition(_ app: SakuApp, screen: CGRect, bounds: CGSize) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .modifier(active: HeroZoom(progress: 0, app: app, hero: hero, screen: screen, bounds: bounds),
                         identity: HeroZoom(progress: 1, app: app, hero: hero, screen: screen, bounds: bounds))
    }
}

// MARK: - App zoom

/// Opening an app grows it out of its tile (rect, corner radius and look of the tile), and closing shrinks it
/// back onto the tile, wherever that tile is now. The app is live and touchable from the first frame. The
/// tile's own face sits on top for the first ~40% so the hand-off reads as one object.
/// Progress 1 is an exact identity (scale 1, offset 0, clip = whole display, radius 0).
private struct HeroZoom: ViewModifier, Animatable {
    var progress: CGFloat
    let app: SakuApp
    let hero: HeroAnchors
    let screen: CGRect       // the whole display, in this view's coordinates (origin = safe-area top-left)
    let bounds: CGSize       // this view's own size (the safe area)

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1)
        let src = hero.source(for: app)
        // No tile to come from (shouldn't happen): a short zoom from 88% of the display.
        let from = src?.rect ?? screen.insetBy(dx: screen.width * 0.06, dy: screen.height * 0.06)
        let r0 = src?.radius ?? 38
        let cur = CGRect(x: from.minX + (screen.minX - from.minX) * p,
                         y: from.minY + (screen.minY - from.minY) * p,
                         width: from.width + (screen.width - from.width) * p,
                         height: from.height + (screen.height - from.height) * p)
        let s = max(cur.width / max(screen.width, 1), 0.01)
        // Clip, in the app's own (unscaled) coordinates: full width, the band of height that scales to cur.
        let bandH = cur.height / s
        let clip = CGRect(x: screen.minX, y: screen.midY - bandH / 2, width: screen.width, height: bandH)
        let radius = p >= 0.999 ? 0 : (r0 + (38 - r0) * p) / s
        let cover = Double(1 - min(p * 2.5, 1))
        let anchor = UnitPoint(x: screen.midX / max(bounds.width, 1), y: screen.midY / max(bounds.height, 1))
        return content
            .overlay(alignment: .topLeading) {
                HeroFace(app: app, face: src?.face ?? .card)
                    .frame(width: clip.width, height: clip.height)
                    .offset(x: clip.minX, y: clip.minY)
                    .opacity(cover)
                    .allowsHitTesting(false)
            }
            .clipShape(HeroClip(rect: clip, radius: radius))
            .scaleEffect(s, anchor: anchor)
            .offset(x: cur.midX - screen.midX, y: cur.midY - screen.midY)
            // The last stretch on the tile dissolves into the real tile underneath, so a spring's long settling
            // tail never leaves a blank stand-in where the tile is (seen in the CI motion video).
            .opacity(src == nil ? Double(min(p * 2, 1)) : Double(min(p / 0.12, 1)))
    }
}

private struct HeroClip: Shape {
    var rect: CGRect
    var radius: CGFloat
    func path(in _: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: max(radius, 0), style: .continuous)
    }
}

/// What the tile looks like, drawn at any size: the icon itself (Icons layout) or a card surface.
private struct HeroFace: View {
    let app: SakuApp
    let face: HeroAnchors.Face
    var body: some View {
        switch face {
        case .icon:
            Image("icon-\(app.rawValue)").resizable().interpolation(.high).scaledToFill()
        case .plain:
            Palette.surface1
        case .card:
            ZStack {
                Palette.surface1
                LinearGradient(colors: [app.accent.opacity(0.26), app.accent.opacity(0)], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

// MARK: - Lock screen

/// The launch moment: the wordmark where the eye lands, Face ID, and (only while apps really are warming
/// up) a hairline of progress. On unlock the wordmark glides into the home header (matched geometry) and
/// everything else dissolves.
struct LockScreen: View {
    @ObservedObject var lock: AppLock
    @ObservedObject var warm: LaunchProgress
    var brand: Namespace.ID? = nil

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            wordmark
            ZStack {
                if !lock.unlocked || lock.failed != nil {
                    Text(lock.failed ?? "Locked")
                        .font(Type_.callout)
                        .foregroundStyle(lock.failed == nil ? Palette.text3 : Palette.bad)
                        .transition(.opacity)
                } else if warm.holding {
                    ProgressHairline(fraction: warm.fraction)
                        .transition(.opacity)
                }
            }
            .frame(height: 22)
            .padding(.top, Space.m)
            Spacer()
            Button("Unlock with Face ID") { lock.unlock() }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.horizontal, Space.xl)
                .padding(.bottom, Space.xl)
                .opacity(lock.unlocked ? 0 : 1)
                .disabled(lock.unlocked)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.bg.ignoresSafeArea())
    }

    @ViewBuilder private var wordmark: some View {
        let text = Text("SakuApps").font(Type_.display).foregroundStyle(Palette.text)
        if let brand { text.matchedGeometryEffect(id: "brand", in: brand) } else { text }
    }
}

private struct ProgressHairline: View {
    let fraction: Double
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Palette.surface3)
            Capsule().fill(Palette.text2).frame(width: 120 * max(0.04, fraction))
        }
        .frame(width: 120, height: 2)
        .animation(Motion.standard, value: fraction)
        .accessibilityElement()
        .accessibilityLabel("Getting your apps ready")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}
