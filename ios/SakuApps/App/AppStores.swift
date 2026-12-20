import SwiftUI

/// A store that can load its app's main screen with no user interaction: no Face ID prompt, no PIN entry,
/// no pairing. Used by `AppWarmup` at launch and on return to the foreground.
@MainActor
protocol WarmableStore: AnyObject {
    /// Sign in silently if a saved credential allows it, then load the main-screen data. Must never prompt.
    /// Returns when done (or when it decided it can't without the user). Safe to call while the app is open.
    func warm() async
}

/// One store per app for the life of the process. Each app's Root observes its store from here instead of
/// owning it with @StateObject, so leaving an app and coming back shows exactly what was there (same tab,
/// same data) and only refreshes quietly.
@MainActor
final class AppStores {
    static let shared = AppStores()
    private init() {}

    lazy var time = TimeStore()
    lazy var launch = LaunchStore()
    lazy var tunnel = TunnelStore()
    lazy var music = MusicStore()
    lazy var books = BooksStore()
    lazy var clips = ClipsStore()
    lazy var learn = LearnStore()
    lazy var spoof = SpoofStore()
    lazy var wol = WolStore()
    lazy var texts = TextsStore()

    func store(for app: SakuApp) -> WarmableStore {
        switch app {
        case .time: return time
        case .launch: return launch
        case .tunnel: return tunnel
        case .music: return music
        case .books: return books
        case .clips: return clips
        case .learn: return learn
        case .spoof: return spoof
        case .wol: return wol
        case .texts: return texts
        }
    }
}

/// Loads every app's main screen in parallel right after SakuApps unlocks, so opening any app is instant.
/// The launch screen may show `progress`; nobody should wait on it for more than ~1.5 s (`warmAll` returns by
/// then and the rest carries on in the background).
@MainActor
final class AppWarmup: ObservableObject {
    static let shared = AppWarmup()
    private init() {}

    /// Apps whose warm-up finished (or gave up / timed out) in the current round.
    @Published private(set) var done: Set<SakuApp> = []
    /// True while a round is running.
    @Published private(set) var running = false
    /// 0...1 for a progress bar.
    var progress: Double { Double(done.count) / Double(SakuApp.allCases.count) }
    var isComplete: Bool { done.count == SakuApp.allCases.count }

    private var lastRound: Date?
    private var backgroundedAt: Date?
    private var round = 0

    /// Re-warm when back in the foreground after this long away.
    static let staleAfter: TimeInterval = 180

    /// Seconds an app may take before the progress counts it as done (its load keeps going in the background).
    static func timeout(for app: SakuApp) -> TimeInterval {
        switch app {
        case .learn, .clips, .music: return 12
        default: return 8
        }
    }

    /// Start (or join) a warm-up round, and return once everything is warm or `maxWait` seconds have passed,
    /// whichever is first. Never prompts for anything. No-op in demo mode (screenshots stay deterministic).
    func warmAll(maxWait: TimeInterval = 1.5) async {
        if Demo.isOn {
            done = Set(SakuApp.allCases)
            return
        }
        if !running { startRound() }
        let deadline = Date().addingTimeInterval(maxWait)
        while running && !isComplete && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func startRound() {
        round += 1
        let mine = round
        running = true
        done = []
        lastRound = Date()
        for app in SakuApp.allCases where app.isReady {
            let store = AppStores.shared.store(for: app)
            let work = Task { @MainActor in await store.warm() }
            Task { @MainActor [weak self] in
                // Whichever comes first: the warm-up finishing, or the per-app timeout.
                let timer = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(Self.timeout(for: app) * 1_000_000_000))
                }
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await work.value }
                    group.addTask { await timer.value }
                    await group.next()
                    group.cancelAll()
                }
                timer.cancel()
                self?.finish(app, round: mine)
            }
        }
        for app in SakuApp.allCases where !app.isReady { done.insert(app) }
    }

    private func finish(_ app: SakuApp, round r: Int) {
        guard r == round else { return }
        done.insert(app)
        if isComplete { running = false }
    }

    /// Call when the scene goes to the background.
    func didBackground() { backgroundedAt = Date() }

    /// Call when the scene becomes active again (after the app lock, if any, is open). Re-warms in the
    /// background when SakuApps was away longer than `staleAfter`.
    func didBecomeActive() {
        defer { backgroundedAt = nil }
        guard !Demo.isOn, !running else { return }
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        let sinceRound = lastRound.map { Date().timeIntervalSince($0) } ?? .infinity
        if away > Self.staleAfter || sinceRound > Self.staleAfter * 5 {
            Task { await warmAll(maxWait: 0) }
        }
    }
}

/// Integration hook for RootView (App/SakuAppsApp.swift): warms all apps once the SakuApps lock opens,
/// and again on return to the foreground after a few minutes away. Add to the ZStack in RootView:
///
///     .modifier(WarmupHook(unlocked: lock.unlocked))
struct WarmupHook: ViewModifier {
    let unlocked: Bool
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { if unlocked { Task { await AppWarmup.shared.warmAll() } } }
            .onChange(of: unlocked) { _, on in if on { Task { await AppWarmup.shared.warmAll() } } }
            .onChange(of: phase) { _, p in
                switch p {
                case .background: AppWarmup.shared.didBackground()
                case .active: if unlocked { AppWarmup.shared.didBecomeActive() }
                default: break
                }
            }
    }
}
