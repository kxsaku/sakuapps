import SwiftUI

// MARK: - Layout + order (kept on the phone)

enum HomeLayout: String, CaseIterable, Identifiable {
    case list, cards, icons, deck
    var id: String { rawValue }
    var name: String {
        switch self {
        case .list: return "List"
        case .cards: return "Cards"
        case .icons: return "Icons"
        case .deck: return "Deck"
        }
    }
    var symbol: String {
        switch self {
        case .list: return "list.bullet"
        case .cards: return "square.grid.2x2"
        case .icons: return "circle.grid.3x3"
        case .deck: return "rectangle.stack"
        }
    }
    var blurb: String {
        switch self {
        case .list: return "Every app on one line, with what it does."
        case .cards: return "Two columns of cards in each app's colour."
        case .icons: return "Big icons, like the iPhone home screen."
        case .deck: return "One large card at a time. Swipe through."
        }
    }
}

enum HomeOrder {
    /// Saved order first (unknown ids dropped, duplicates removed), then any app the saved order does not know yet.
    static func apps(_ raw: String) -> [SakuApp] {
        var seen = Set<SakuApp>()
        var out: [SakuApp] = []
        for part in raw.split(separator: ",") {
            if let a = SakuApp(rawValue: String(part)), seen.insert(a).inserted { out.append(a) }
        }
        for a in SakuApp.allCases where !seen.contains(a) { out.append(a) }
        return out
    }
    static func raw(_ apps: [SakuApp]) -> String { apps.map(\.rawValue).joined(separator: ",") }
}

// MARK: - Home
//
// How the layouts morph: there is ONE set of tiles, one per app, that never leaves the view tree. Each
// layout is just a different set of numbers for the same tile (frame, icon size, title size and position,
// surface opacity, deck depth), computed by HomeMetrics. Switching layout changes the numbers inside one
// spring (Motion.home), so every tile glides from where it is to where it goes: no cross-fade copies, no
// re-identified views, no reflowing text. Text that only exists in some layouts (summaries, chevron,
// Open pill) is always present and fades with LateFade, which hides it early when leaving and shows it
// late when arriving. Springs retarget with velocity, so tapping another layout mid-flight just bends
// the path. The deck pages with its own drag (1:1 under the finger, velocity handed to the settle spring).

/// The SakuApps home screen: four layouts that morph into each other, user order, app icons.
struct HomeView: View {
    let open: (SakuApp) -> Void
    /// False while the lock screen is up; the content settles in as one piece when it turns true.
    var revealed: Bool = true
    /// Shared with the lock screen so the wordmark glides from there into the header.
    var brand: Namespace.ID? = nil
    /// Where each tile is, for the zoom into and out of an app.
    var hero: HeroAnchors? = nil
    /// The app open on top of the home screen, if any.
    var current: SakuApp? = nil

    @AppStorage("home.layout") private var layoutRaw = HomeLayout.list.rawValue
    @AppStorage("home.order") private var orderRaw = ""
    @State private var arranging = false
    @State private var inbox = false
    /// Deck position in cards (fractional while dragging or settling).
    @State private var page: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var dragIsHorizontal: Bool?
    @State private var suppressTap = false
    @State private var probe = ValueBox()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var layout: HomeLayout { HomeLayout(rawValue: layoutRaw) ?? .list }
    private var apps: [SakuApp] { HomeOrder.apps(orderRaw) }
    private var focusIndex: Int { Int(min(max(page.rounded(), 0), CGFloat(max(apps.count - 1, 0)))) }

    private var dateLine: String {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"
        return f.string(from: Demo.isOn ? Demo.fixedNow : Date())
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 0) {
                    LayoutSwitcher(selection: layout) { select($0, proxy: proxy) }
                        .padding(.top, Space.l)
                    GeometryReader { area in
                        board(area.size)
                    }
                    .padding(.top, Space.l)
                }
                // Launch: everything below the header settles in as one piece, not row by row.
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed || reduceMotion ? 0 : 28)
            }
        }
        .coordinateSpace(name: HomeSpace.name)
        .background(HomeBackdrop(apps: apps, page: page, deck: layout == .deck))
        .sensoryFeedback(.selection, trigger: layoutRaw)
        .sensoryFeedback(trigger: focusIndex) { (_, _) -> SensoryFeedback? in
            if layout == .deck { return SensoryFeedback.selection }
            return nil
        }
        .sheet(isPresented: $arranging) {
            HomeSettingsSheet(layoutRaw: $layoutRaw, orderRaw: $orderRaw)
        }
        .sheet(isPresented: $inbox) { InboxSheet(open: open) }
        .onAppear(perform: applyDemo)
        .onChange(of: current) { _, app in
            // Opened from somewhere other than its card (inbox, link, last app): put its card in front, unseen,
            // so closing the app lands on it.
            guard let app, layout == .deck, let i = apps.firstIndex(of: app), i != focusIndex else { return }
            setPageNow(CGFloat(i))
        }
    }

    private func applyDemo() {
        guard Demo.isOn, let s = Demo.screen else { return }
        if s.hasPrefix("home.deck") {
            layoutRaw = HomeLayout.deck.rawValue
            // home.deck.2 = deck showing the second card.
            if let n = Int(s.split(separator: ".").last ?? ""), n >= 1 { page = CGFloat(min(n - 1, apps.count - 1)) }
            return
        }
        if s == "home.tour" { runTour(); return }
        switch s {
        case "home.cards": layoutRaw = HomeLayout.cards.rawValue
        case "home.icons": layoutRaw = HomeLayout.icons.rawValue
        case "home.arrange": layoutRaw = HomeLayout.cards.rawValue; arranging = true
        case "home.inbox": layoutRaw = HomeLayout.list.rawValue; inbox = true
        default: layoutRaw = HomeLayout.list.rawValue
        }
    }

    /// CI motion check (screen id home.tour, recorded as video): every one of the 12 layout switches, a switch
    /// interrupted mid-flight, then the deck paging forward and back.
    private func runTour() {
        layoutRaw = HomeLayout.list.rawValue
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            func go(_ l: HomeLayout) { withAnimation(Motion.motion(Motion.home, reduced: reduceMotion)) { layoutRaw = l.rawValue } }
            await wait(2.0)
            let map: [Character: HomeLayout] = ["L": .list, "C": .cards, "I": .icons, "D": .deck]
            for ch in "CDCICLDIDLIL" {
                if let l = map[ch] { go(l) }
                await wait(1.6)
            }
            go(.deck); await wait(0.22); go(.cards); await wait(0.22); go(.icons); await wait(1.8)
            go(.deck); await wait(1.6)
            for p in [1, 2, 3, 2, 0] {
                withAnimation(Motion.home) { page = CGFloat(p) }
                await wait(1.2)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(dateLine).font(Type_.callout).foregroundStyle(Palette.text3)
                    .opacity(revealed ? 1 : 0)
                wordmark
            }
            Spacer()
            HStack(spacing: Space.s) {
                InboxBell { inbox = true }
                Button { arranging = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.text2)
                        .frame(width: 40, height: 40)
                        .background(Palette.surface2, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressScale(amount: 0.92))
                .accessibilityLabel("Home screen settings")
            }
            .opacity(revealed ? 1 : 0)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.l)
    }

    /// The wordmark. While the lock screen is up it is a hidden placeholder (it keeps the space); when the
    /// lock goes, it is inserted matched to the lock screen's wordmark and glides up into place.
    @ViewBuilder private var wordmark: some View {
        let text = Text("SakuApps").font(Type_.display).foregroundStyle(Palette.text)
        if let brand {
            if revealed {
                text.matchedGeometryEffect(id: "brand", in: brand).transition(.identity)
            } else {
                text.hidden()
            }
        } else {
            text
        }
    }

    // MARK: Board

    private func board(_ size: CGSize) -> some View {
        let m = HomeMetrics(size: size, count: apps.count, flat: reduceMotion)
        publishAnchors(m)
        let height = m.height(layout)
        return ScrollView(.vertical) {
            VStack(spacing: 0) {
                Color.clear.frame(height: 0).id(HomeSpace.top)
                ZStack(alignment: .topLeading) {
                    ListPanel(count: apps.count, rowH: HomeMetrics.rowH, inset: HomeMetrics.listTextX)
                        .frame(width: m.rowW, height: HomeMetrics.rowH * CGFloat(apps.count))
                        .offset(x: HomeMetrics.margin)
                        .modifier(LateFade(progress: layout == .list ? 1 : 0))
                        .allowsHitTesting(false)
                        .zIndex(-1000)          // always under the tiles (deck stacking gives them negative z)

                    ForEach(Array(apps.enumerated()), id: \.element) { i, app in
                        tile(app, index: i, metrics: m)
                    }

                    DeckIndicator(apps: apps, page: page) { i in
                        withAnimation(Motion.home) { page = CGFloat(i) }
                    }
                    .frame(width: size.width)
                    .offset(y: m.deckIndicatorY)
                    .modifier(LateFade(progress: layout == .deck ? 1 : 0))
                    .allowsHitTesting(layout == .deck)

                    // Reports the deck's on-screen position every frame, so a drag can catch it mid-settle.
                    Color.clear.frame(width: 1, height: 1)
                        .modifier(PageProbe(value: page, box: probe))
                        .allowsHitTesting(false)
                }
                .frame(width: size.width, height: height, alignment: .topLeading)
                .contentShape(Rectangle())
                .simultaneousGesture(deckDrag(m), including: layout == .deck ? .all : .subviews)
                // Under Reduce Motion a layout change is a short dissolve instead of a morph.
                .id(reduceMotion ? layoutRaw : "board")
                .transition(.opacity)
                .background(
                    GeometryReader { p in
                        Color.clear
                            .onAppear { hero?.boardOrigin = p.frame(in: CoordinateSpace.named(HomeSpace.name)).origin }
                            .onChange(of: p.frame(in: CoordinateSpace.named(HomeSpace.name)).origin) { _, o in
                                hero?.boardOrigin = o
                            }
                    }
                )
            }
            .padding(.bottom, Space.l)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDisabled(layout == .deck)
    }

    private func tile(_ app: SakuApp, index i: Int, metrics m: HomeMetrics) -> some View {
        let spec = m.spec(index: i, layout: layout, page: page, titleWidth: HomeMetrics.iconTitleWidth(app.name))
        return Button { tapped(app, index: i) } label: {
            HomeTileFace(app: app, spec: spec, layout: layout, widths: m.summaryWidths)
        }
        .buttonStyle(TileButtonStyle(layout: layout))
        .disabled(!app.isReady)
        .contextMenu { menu(app) }
        .accessibilityLabel(app.name)
        .accessibilityHint(app.summary)
        .scaleEffect(spec.scale)
        .rotation3DEffect(.degrees(spec.rotation), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
        .modifier(TileFade(value: spec.opacity))
        .offset(x: spec.frame.minX, y: spec.frame.minY)
        .zIndex(spec.z)
        .allowsHitTesting(spec.opacity > 0.3)
    }

    private func publishAnchors(_ m: HomeMetrics) {
        guard let hero else { return }
        var out: [SakuApp: HeroAnchors.Source] = [:]
        for (i, app) in apps.enumerated() {
            let s = m.spec(index: i, layout: layout, page: page, titleWidth: HomeMetrics.iconTitleWidth(app.name))
            switch layout {
            case .icons:
                let r = CGRect(x: s.frame.minX + s.iconOrigin.x, y: s.frame.minY + s.iconOrigin.y,
                               width: s.iconSize, height: s.iconSize)
                out[app] = HeroAnchors.Source(rect: r, radius: s.iconSize * 0.225, face: .icon)
            case .list:
                out[app] = HeroAnchors.Source(rect: s.frame, radius: 0, face: .plain)
            case .cards:
                out[app] = HeroAnchors.Source(rect: s.frame, radius: s.radius, face: .card)
            case .deck:
                let w = s.frame.width * s.scale, h = s.frame.height * s.scale
                let r = CGRect(x: s.frame.midX - w / 2, y: s.frame.midY - h / 2, width: w, height: h)
                out[app] = HeroAnchors.Source(rect: r, radius: s.radius * s.scale, face: .card)
            }
        }
        hero.local = out
    }

    // MARK: Actions

    private func select(_ l: HomeLayout, proxy: ScrollViewProxy) {
        guard l != layout else { return }
        withAnimation(Motion.motion(Motion.home, reduced: reduceMotion)) {
            layoutRaw = l.rawValue
            proxy.scrollTo(HomeSpace.top, anchor: .top)
        }
    }

    private func tapped(_ app: SakuApp, index i: Int) {
        if suppressTap { return }
        if layout == .deck && i != focusIndex {
            // A card at the side comes to the front first; a second tap opens it.
            withAnimation(Motion.home) { page = CGFloat(i) }
            return
        }
        open(app)
    }

    private func setPageNow(_ p: CGFloat) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { page = p }
    }

    @ViewBuilder private func menu(_ app: SakuApp) -> some View {
        if app.isReady { Button { open(app) } label: { Label("Open \(app.name)", systemImage: "arrow.up.forward.app") } }
        if let i = apps.firstIndex(of: app) {
            if i > 0 { Button { move(app, by: -1) } label: { Label("Move up", systemImage: "arrow.up") } }
            if i < apps.count - 1 { Button { move(app, by: 1) } label: { Label("Move down", systemImage: "arrow.down") } }
        }
        Button { arranging = true } label: { Label("Arrange apps", systemImage: "arrow.up.arrow.down") }
    }

    private func move(_ app: SakuApp, by d: Int) {
        var list = apps
        guard let i = list.firstIndex(of: app) else { return }
        let j = min(max(i + d, 0), list.count - 1)
        list.swapAt(i, j)
        let followFocus = layout == .deck && i == focusIndex
        withAnimation(Motion.motion(Motion.home, reduced: reduceMotion)) {
            orderRaw = HomeOrder.raw(list)
            if followFocus { page = CGFloat(j) }
        }
    }

    // MARK: Deck paging

    private func deckDrag(_ m: HomeMetrics) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .local)
            .onChanged { v in
                if dragStart == nil {
                    // Start from the card the deck is on (or settling to). The on-screen probe is not reliable
                    // on device (it stayed at 0, so every swipe was measured from the first card); `page` is
                    // the model value and always right.
                    dragStart = page.rounded()
                    dragIsHorizontal = nil
                }
                if dragIsHorizontal == nil, max(abs(v.translation.width), abs(v.translation.height)) > 8 {
                    dragIsHorizontal = abs(v.translation.width) > abs(v.translation.height)
                }
                guard dragIsHorizontal == true, let start = dragStart else { return }
                suppressTap = true
                setPageNow(rubberBand(start - v.translation.width / m.pitch))
            }
            .onEnded { v in
                let start = dragStart
                let horizontal = dragIsHorizontal == true
                dragStart = nil
                dragIsHorizontal = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { suppressTap = false }
                guard horizontal, let start else { return }
                let last = CGFloat(max(apps.count - 1, 0))
                let from = start
                // One swipe = one card (like iOS paging); speed only decides whether a short swipe counts.
                let moved = -v.translation.width / m.pitch                 // pages dragged so far
                let flung = -v.predictedEndTranslation.width / m.pitch     // pages including the flick
                var target: CGFloat
                if abs(moved) >= 1.5 {
                    target = from + (moved > 0 ? 2 : -2)                   // dragged across more than a card
                } else if abs(moved) > 0.18 || abs(flung) > 0.5 {
                    target = from + ((abs(moved) > 0.18 ? moved : flung) > 0 ? 1 : -1)   // a normal swipe: next card
                } else {
                    target = from                                          // too small: snap back
                }
                target = min(max(target, 0), last)
                let pagesPerSecond = -Double(v.velocity.width / m.pitch)
                let distance = Double(target - page)
                let relative = abs(distance) > 0.001 ? pagesPerSecond / distance : 0
                withAnimation(Motion.settle(velocity: min(max(relative, -4), 30))) { page = target }
            }
    }

    /// Past either end the deck follows the finger with growing resistance (UIScrollView-style).
    private func rubberBand(_ x: CGFloat) -> CGFloat {
        let last = CGFloat(max(apps.count - 1, 0))
        func band(_ o: CGFloat) -> CGFloat { (1 - 1 / (o * 0.55 + 1)) * 0.6 }
        if x < 0 { return -band(-x) }
        if x > last { return last + band(x - last) }
        return x
    }
}

enum HomeSpace {
    static let name = "home"
    static let top = "home.board.top"
}

// MARK: - Geometry of every layout

/// Everything about one tile that changes between layouts. All values interpolate.
struct TileSpec {
    var frame: CGRect = .zero
    var radius: CGFloat = Radius.l
    var surface: Double = 0        // the tile's own card background
    var cardGlow: Double = 0
    var deckGlow: Double = 0
    var iconSize: CGFloat = 44
    var iconOrigin: CGPoint = .zero
    var titleSize: CGFloat = 17
    var titleOrigin: CGPoint = .zero
    var summaryOrigin: CGPoint = .zero
    var chevronOrigin: CGPoint = .zero
    var pillOrigin: CGPoint = .zero
    var scale: CGFloat = 1
    var rotation: Double = 0
    var opacity: Double = 1
    var depth: CGFloat = 0         // signed distance from the deck's front card
    var focus: Double = 0          // 1 for the deck's front card
    var z: Double = 0
}

struct SummaryWidths { let list: CGFloat; let cards: CGFloat; let deck: CGFloat }

struct HomeMetrics {
    let size: CGSize
    let count: Int
    /// Reduce Motion: no 3D tilt in the deck.
    let flat: Bool

    static let margin: CGFloat = Space.l
    // List
    static let rowH: CGFloat = 72
    static let listIcon: CGFloat = 44
    static let listTextX: CGFloat = 16 + 44 + 14
    var rowW: CGFloat { size.width - 2 * Self.margin }
    // Cards
    static let gap: CGFloat = 12
    var colW: CGFloat { (size.width - 2 * Self.margin - Self.gap) / 2 }
    var cardRows: Int { (count + 1) / 2 }
    var cardH: CGFloat {
        let rows = CGFloat(max(cardRows, 1))
        return min(168, max(132, (size.height - Space.l - (rows - 1) * Self.gap) / rows))
    }
    // Icons
    static let bigIcon: CGFloat = 72
    static let iconCellH: CGFloat = 102
    static let iconRowGap: CGFloat = 18
    var cellW: CGFloat { (size.width - 2 * Self.margin) / 3 }
    var iconRows: Int { (count + 2) / 3 }
    // Deck
    static let deckGap: CGFloat = 12
    static let deckTop: CGFloat = 6
    var deckW: CGFloat { max(220, size.width - 88) }
    /// Neighbours sit tucked partly behind the front card (about 44 pt shows at each side), and a drag moves
    /// the deck exactly one pitch per page, so it still tracks the finger 1:1.
    var pitch: CGFloat { deckW - 22 }
    var deckH: CGFloat { min(600, max(300, size.height - 96)) }
    var deckIndicatorY: CGFloat { Self.deckTop + deckH + 22 }

    var summaryWidths: SummaryWidths {
        SummaryWidths(list: rowW - Self.listTextX - 36, cards: colW - 32, deck: deckW - 48)
    }

    func height(_ layout: HomeLayout) -> CGFloat {
        switch layout {
        case .list: return Self.rowH * CGFloat(count)
        case .cards: return CGFloat(cardRows) * cardH + CGFloat(max(cardRows - 1, 0)) * Self.gap
        case .icons: return 8 + CGFloat(iconRows) * Self.iconCellH + CGFloat(max(iconRows - 1, 0)) * Self.iconRowGap
        case .deck: return deckIndicatorY + 30
        }
    }

    /// Line heights of San Francisco at these sizes (about 1.19 x point size).
    private static func line(_ size: CGFloat) -> CGFloat { (size * 1.19).rounded() }

    func spec(index i: Int, layout: HomeLayout, page: CGFloat, titleWidth: CGFloat) -> TileSpec {
        var s = TileSpec()
        // Stacking order always comes from deck distance, so nothing pops in front mid-morph.
        let d = CGFloat(i) - page
        s.z = -Double(abs(d))
        switch layout {
        case .list:
            let h = Self.rowH
            s.frame = CGRect(x: Self.margin, y: CGFloat(i) * h, width: rowW, height: h)
            s.iconSize = Self.listIcon
            s.iconOrigin = CGPoint(x: 16, y: (h - Self.listIcon) / 2)
            let block = Self.line(17) + 2 + Self.line(13)
            let top = ((h - block) / 2).rounded()
            s.titleSize = 17
            s.titleOrigin = CGPoint(x: Self.listTextX, y: top)
            s.summaryOrigin = CGPoint(x: Self.listTextX, y: top + Self.line(17) + 2)
            s.chevronOrigin = CGPoint(x: rowW - 16 - 9, y: (h - 16) / 2)
            s.pillOrigin = CGPoint(x: Self.listTextX, y: h - 8)
            s.radius = Radius.l
        case .cards:
            let row = i / 2, col = i % 2
            let h = cardH
            s.frame = CGRect(x: Self.margin + CGFloat(col) * (colW + Self.gap),
                             y: CGFloat(row) * (h + Self.gap), width: colW, height: h)
            s.surface = 1
            s.cardGlow = 1
            s.radius = 20
            s.iconSize = 44
            s.iconOrigin = CGPoint(x: 16, y: 16)
            let summaryY = h - 14 - Self.line(13) * 2
            s.titleSize = 17
            s.titleOrigin = CGPoint(x: 16, y: summaryY - 2 - Self.line(17))
            s.summaryOrigin = CGPoint(x: 16, y: summaryY)
            s.chevronOrigin = CGPoint(x: colW - 16 - 9, y: 30)
            s.pillOrigin = CGPoint(x: 16, y: h - 16 - 44)
        case .icons:
            let row = i / 3, col = i % 3
            s.frame = CGRect(x: Self.margin + CGFloat(col) * cellW,
                             y: 8 + CGFloat(row) * (Self.iconCellH + Self.iconRowGap), width: cellW, height: Self.iconCellH)
            s.radius = Self.bigIcon * 0.225
            s.iconSize = Self.bigIcon
            s.iconOrigin = CGPoint(x: (cellW - Self.bigIcon) / 2, y: 0)
            s.titleSize = 13
            s.titleOrigin = CGPoint(x: ((cellW - titleWidth) / 2).rounded(), y: Self.bigIcon + 9)
            s.summaryOrigin = CGPoint(x: 12, y: Self.bigIcon + 9 + Self.line(13) + 2)
            s.chevronOrigin = CGPoint(x: cellW - 16 - 9, y: (Self.bigIcon - 16) / 2)
            s.pillOrigin = CGPoint(x: 12, y: Self.iconCellH - 44)
        case .deck:
            let ad = abs(d)
            let near = min(ad, 1)
            let far = max(0, ad - 1)
            let side: CGFloat = d < 0 ? -1 : 1
            // Neighbours peek at the sides; the rest tuck in behind them, 9 pt apart, like a fanned deck.
            let x = (size.width - deckW) / 2 + side * (near * pitch + min(far, 3) * 9)
            let h = deckH
            s.frame = CGRect(x: x, y: Self.deckTop, width: deckW, height: h)
            s.surface = 1
            s.deckGlow = 1
            s.radius = 30
            s.iconSize = 80
            s.iconOrigin = CGPoint(x: 24, y: 24)
            let pillY = h - 24 - 44
            let summaryY = pillY - 16 - Self.line(16) * 2
            s.titleSize = 30
            s.titleOrigin = CGPoint(x: 24, y: summaryY - 6 - Self.line(30))
            s.summaryOrigin = CGPoint(x: 24, y: summaryY)
            s.pillOrigin = CGPoint(x: 24, y: pillY)
            s.chevronOrigin = CGPoint(x: deckW - 24 - 9, y: 24 + 32)
            s.scale = 1 - 0.07 * near - 0.04 * min(far, 2)
            s.rotation = flat ? 0 : -Double(max(-1, min(1, d))) * 9
            s.opacity = ad <= 1 ? 1 - 0.28 * Double(ad) : max(0, 0.72 - Double(far) * 0.5)
            s.depth = max(-1, min(1, d))
            s.focus = 1 - Double(near)
        }
        return s
    }

    /// Width of an app name at the Icons size, to centre it under the icon without a layout pass.
    static func iconTitleWidth(_ name: String) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        return ceil((name as NSString).size(withAttributes: [.font: font]).width)
    }
}

// MARK: - Tile

/// One app's tile in any layout. Every element is placed explicitly from the spec, so a layout change is
/// pure interpolation of numbers.
private struct HomeTileFace: View {
    let app: SakuApp
    let spec: TileSpec
    let layout: HomeLayout
    let widths: SummaryWidths

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: spec.radius, style: .continuous)
        ZStack(alignment: .topLeading) {
            // Light the front deck card throws on the "floor" below it.
            // A circle squashed into a pool: the gradient fades to nothing before any edge, so no hard rim.
            Circle()
                .fill(RadialGradient(colors: [app.accent.opacity(0.34), app.accent.opacity(0.10), app.accent.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: spec.frame.width * 0.45))
                .frame(width: spec.frame.width * 0.9, height: spec.frame.width * 0.9)
                .scaleEffect(x: 1, y: 0.16, anchor: .center)
                .offset(x: spec.frame.width * 0.05, y: spec.frame.height - spec.frame.width * 0.45 + 18)
                .opacity(spec.deckGlow * spec.focus)
                .allowsHitTesting(false)

            ZStack {
                Palette.surface1
                RadialGradient(colors: [app.accent.opacity(0.24), app.accent.opacity(0)],
                               center: .topLeading, startRadius: 4, endRadius: 200)
                    .opacity(spec.cardGlow)
                LinearGradient(colors: [app.accent.opacity(0.30), app.accent.opacity(0.05), app.accent.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(spec.deckGlow)
                DeckSheen(depth: spec.depth)
                    .opacity(spec.deckGlow)
            }
            .frame(width: spec.frame.width, height: spec.frame.height)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(LinearGradient(colors: [app.accent.opacity(0.45), Palette.line],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            )
            .opacity(spec.surface)

            AppIcon(app: app, size: spec.iconSize)
                .offset(x: spec.iconOrigin.x, y: spec.iconOrigin.y)

            MorphLabel(text: app.name, size: spec.titleSize, color: app.isReady ? Palette.text : Palette.text3)
                .offset(x: spec.titleOrigin.x, y: spec.titleOrigin.y)

            summary(size: 13, lines: 1, width: widths.list, color: Palette.text3, shown: layout == .list)
            summary(size: 13, lines: 2, width: widths.cards, color: Palette.text3, shown: layout == .cards)
            summary(size: 16, lines: 2, width: widths.deck, color: Palette.text2, shown: layout == .deck)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.text3)
                .frame(width: 9, height: 16)
                .offset(x: spec.chevronOrigin.x, y: spec.chevronOrigin.y)
                .modifier(LateFade(progress: layout == .list && app.isReady ? 1 : 0))

            HStack(spacing: 7) {
                Text(app.isReady ? "Open" : "Coming soon").font(Type_.callout.weight(.semibold))
                if app.isReady { Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)) }
            }
            .foregroundStyle(app.isReady ? Palette.bg : Palette.text3)
            .padding(.horizontal, Space.l)
            .frame(height: 44)
            .background(app.isReady ? app.accent : Palette.surface3, in: Capsule())
            .fixedSize()
            .offset(x: spec.pillOrigin.x, y: spec.pillOrigin.y)
            .modifier(LateFade(progress: layout == .deck ? 1 : 0))
        }
        .frame(width: spec.frame.width, height: spec.frame.height, alignment: .topLeading)
        .contentShape(shape)
    }

    /// Each layout's summary is its own fixed-width text (it never re-wraps); only the one for the current
    /// layout is visible, and it rides along with the title.
    private func summary(size: CGFloat, lines: Int, width: CGFloat, color: Color, shown: Bool) -> some View {
        Text(app.isReady ? app.summary : "Coming in a later update")
            .font(.system(size: size))
            .foregroundStyle(color)
            .lineLimit(lines)
            .multilineTextAlignment(.leading)
            .frame(width: max(width, 40), alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .offset(x: spec.summaryOrigin.x, y: spec.summaryOrigin.y)
            .modifier(LateFade(progress: shown ? 1 : 0))
            .allowsHitTesting(false)
    }
}

/// Press feedback per layout: list rows highlight (instantly on, fading off), everything else scales.
private struct TileButtonStyle: ButtonStyle {
    let layout: HomeLayout
    private var amount: CGFloat {
        switch layout {
        case .list: return 0.985
        case .cards: return 0.96
        case .icons: return 0.9
        case .deck: return 0.975
        }
    }
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .background(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.surface2)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .opacity(layout == .list && pressed ? 1 : 0)
                    .animation(pressed ? nil : Motion.standard, value: pressed)
            }
            .scaleEffect(pressed ? amount : 1)
            .animation(pressed ? Motion.pressDown : Motion.pressUp, value: pressed)
    }
}

/// The List layout's grouped panel and hairlines. The tiles sit on it; it dissolves when they lift off.
private struct ListPanel: View {
    let count: Int
    let rowH: CGFloat
    let inset: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape.fill(Palette.surface1)
            ForEach(1..<max(count, 1), id: \.self) { i in
                Rectangle().fill(Palette.line)
                    .frame(height: 1)
                    .padding(.leading, inset)
                    .offset(y: CGFloat(i) * rowH)
            }
            shape.strokeBorder(Palette.line, lineWidth: 1)
        }
    }
}

// MARK: - Animatable pieces

/// An app's own icon, clipped to the house tile shape. Size interpolates frame by frame (crisp corners at
/// every size). Apps not built yet are shown muted.
struct AppIcon: View, Animatable {
    let app: SakuApp
    var size: CGFloat
    var animatableData: CGFloat {
        get { size }
        set { size = newValue }
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Image("icon-\(app.rawValue)")
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
            .saturation(app.isReady ? 1 : 0.15)
            .opacity(app.isReady ? 1 : 0.6)
            .accessibilityHidden(true)
    }
}

/// A one-line label whose point size interpolates (re-rendered sharp each frame, never scaled as a bitmap).
private struct MorphLabel: View, Animatable {
    let text: String
    var size: CGFloat
    let color: Color
    var animatableData: CGFloat {
        get { size }
        set { size = newValue }
    }
    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .tracking(size > 20 ? -(size - 20) * 0.035 : 0)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Opacity on a late curve of the same spring: leaving, it is gone in the first fifth of the motion;
/// arriving, it appears only in the last third, once things are nearly in place. One curve does both
/// because a spring is fast at the start and slow at the end.
struct LateFade: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let t = min(max((progress - 0.55) / 0.45, 0), 1)
        return content.opacity(Double(t * t * (3 - 2 * t)))
    }
}

/// A faint highlight across the deck card that slides as the card turns, so the tilt reads as light.
private struct DeckSheen: View, Animatable {
    var depth: CGFloat
    var animatableData: CGFloat {
        get { depth }
        set { depth = newValue }
    }
    var body: some View {
        let x = 0.5 - depth * 0.6
        LinearGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0)],
                       startPoint: UnitPoint(x: x - 0.35, y: 0), endPoint: UnitPoint(x: x + 0.35, y: 0.6))
    }
}

/// Writes the deck position it is drawn with (every animation frame) into a box, without causing updates.
final class ValueBox {
    var value: CGFloat = 0
}

private struct PageProbe: ViewModifier, Animatable {
    var value: CGFloat
    let box: ValueBox
    var animatableData: CGFloat {
        get { value }
        set { value = newValue }
    }
    func body(content: Content) -> some View {
        box.value = value
        return content
    }
}

// MARK: - Chrome

/// Four equal segments; one pill slides under them. The selected label colour is the pill itself: the dark
/// copy of the labels is masked by the same moving pill, so the colour change happens exactly at the
/// pill's edge, frame by frame.
private struct LayoutSwitcher: View {
    let selection: HomeLayout
    let select: (HomeLayout) -> Void

    private var index: CGFloat { CGFloat(HomeLayout.allCases.firstIndex(of: selection) ?? 0) }

    var body: some View {
        let count = CGFloat(HomeLayout.allCases.count)
        ZStack {
            labels(Palette.text2, interactive: true)
            labels(Palette.bg, interactive: false)
                .mask(alignment: .leading) { pill(count: count) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(alignment: .leading) { pill(count: count).foregroundStyle(Palette.text) }
        .padding(3)
        .background(Palette.surface1, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .padding(.horizontal, Space.l)
    }

    private func pill(count: CGFloat) -> some View {
        GeometryReader { g in
            Capsule()
                .frame(width: g.size.width / count)
                .offset(x: g.size.width / count * index)
        }
    }

    private func labels(_ color: Color, interactive: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(HomeLayout.allCases) { l in
                Button { select(l) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: l.symbol).font(.system(size: 12, weight: .semibold))
                        Text(l.name).font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(color)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(interactive)
                .accessibilityLabel("\(l.name) layout")
                .accessibilityAddTraits(l == selection ? .isSelected : [])
            }
        }
    }
}

/// Page indicator that tracks the deck continuously: the active mark stretches and takes the app's colour
/// in proportion to how close its card is to the front. Tap a mark to go to that card.
private struct DeckIndicator: View {
    let apps: [SakuApp]
    let page: CGFloat
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(apps.enumerated()), id: \.element) { i, a in
                let w = max(0, 1 - abs(CGFloat(i) - page))
                Capsule()
                    .fill(Palette.lineStrong)
                    .overlay(Capsule().fill(a.accent).opacity(Double(w)))
                    .frame(width: 6 + 16 * w, height: 6)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                    .onTapGesture { select(i) }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Card \(Int(page.rounded()) + 1) of \(apps.count)")
        .accessibilityAdjustableAction { dir in
            let i = Int(page.rounded())
            switch dir {
            case .increment: select(min(i + 1, apps.count - 1))
            case .decrement: select(max(i - 1, 0))
            default: break
            }
        }
    }
}

/// A still, faint wash of colour behind the home screen (no idle animation). In the deck it is the front
/// card's colour, cross-fading as you swipe.
private struct HomeBackdrop: View {
    let apps: [SakuApp]
    let page: CGFloat
    let deck: Bool

    var body: some View {
        let second = apps.dropFirst().first?.accent ?? Palette.info
        GeometryReader { g in
            ZStack {
                Palette.bg
                ForEach(Array(apps.enumerated()), id: \.element) { i, a in
                    let w: Double = deck ? Double(max(0, 1 - abs(CGFloat(i) - page))) : (i == 0 ? 1 : 0)
                    RadialGradient(colors: [a.accent.opacity(0.15), a.accent.opacity(0)],
                                   center: UnitPoint(x: 0.3, y: 0), startRadius: 0, endRadius: g.size.width * 1.05)
                        .opacity(w)
                }
                RadialGradient(colors: [second.opacity(0.06), second.opacity(0)],
                               center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: g.size.width)
                    .opacity(deck ? 0 : 1)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Home screen settings (layout + order)

struct HomeSettingsSheet: View {
    @Binding var layoutRaw: String
    @Binding var orderRaw: String
    @Environment(\.dismiss) private var dismiss
    @State private var order: [SakuApp] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)], spacing: Space.m) {
                        ForEach(HomeLayout.allCases) { l in
                            Button {
                                withAnimation(Motion.home) { layoutRaw = l.rawValue }
                            } label: { layoutTile(l) }
                            .buttonStyle(PressScale())
                        }
                    }
                    .listRowInsets(EdgeInsets(top: Space.s, leading: 0, bottom: Space.s, trailing: 0))
                    .listRowBackground(Color.clear)
                } header: { Text("Layout") }

                Section {
                    ForEach(order) { app in
                        HStack(spacing: Space.m) {
                            AppIcon(app: app, size: 34)
                            Text(app.name).font(Type_.body).foregroundStyle(app.isReady ? Palette.text : Palette.text3)
                            Spacer()
                        }
                        .listRowBackground(Palette.surface1)
                    }
                    .onMove { from, to in
                        order.move(fromOffsets: from, toOffset: to)
                        orderRaw = HomeOrder.raw(order)
                    }
                } header: { Text("Order") } footer: { Text("Drag the handles to reorder. You can also long-press an app on the home screen.") }

                Section {
                    Button("Reset to the original order") {
                        withAnimation(Motion.home) { order = SakuApp.allCases; orderRaw = "" }
                    }
                    .foregroundStyle(Palette.text2)
                    .listRowBackground(Palette.surface1)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Home screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .presentationCornerRadius(28)
        .onAppear { order = HomeOrder.apps(orderRaw) }
        .sensoryFeedback(.selection, trigger: layoutRaw)
    }

    private func layoutTile(_ l: HomeLayout) -> some View {
        let on = layoutRaw == l.rawValue
        return VStack(alignment: .leading, spacing: Space.s) {
            LayoutPreview(layout: l, lit: on)
                .frame(height: 78)
            HStack(spacing: 6) {
                Text(l.name).font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Palette.text : Palette.text3)
                    .contentTransition(.symbolEffect(.replace))
            }
            Text(l.blurb).font(Type_.caption).foregroundStyle(Palette.text3)
                .multilineTextAlignment(.leading)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
            .strokeBorder(on ? Palette.text.opacity(0.7) : Palette.line, lineWidth: on ? 1.5 : 1))
    }
}

/// A tiny drawing of each layout for the picker.
private struct LayoutPreview: View {
    let layout: HomeLayout
    let lit: Bool
    private var tones: [Color] { SakuApp.allCases.map { $0.accent } }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.s, style: .continuous).fill(Palette.bg)
            drawing.opacity(lit ? 1 : 0.55)
        }
    }

    @ViewBuilder private var drawing: some View {
        switch layout {
        case .list:
            VStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(tones[i]).frame(width: 12, height: 12)
                        Capsule().fill(Palette.lineStrong).frame(height: 4)
                    }
                }
            }
            .padding(.horizontal, 12)
        case .cards:
            VStack(spacing: 5) {
                ForEach(0..<2, id: \.self) { r in
                    HStack(spacing: 5) {
                        ForEach(0..<2, id: \.self) { c in
                            RoundedRectangle(cornerRadius: 4)
                                .fill(LinearGradient(colors: [tones[r * 2 + c].opacity(0.55), Palette.surface2],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(height: 26)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
        case .icons:
            VStack(spacing: 7) {
                ForEach(0..<2, id: \.self) { r in
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { c in
                            RoundedRectangle(cornerRadius: 5).fill(tones[r * 3 + c]).frame(width: 18, height: 18)
                        }
                    }
                }
            }
        case .deck:
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5).fill(tones[5].opacity(0.4)).frame(width: 14, height: 46)
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [tones[2].opacity(0.8), Palette.surface2], startPoint: .top, endPoint: .bottom))
                    .frame(width: 44, height: 58)
                RoundedRectangle(cornerRadius: 5).fill(tones[3].opacity(0.4)).frame(width: 14, height: 46)
            }
        }
    }
}


/// Tile opacity, eased per frame: above 0.72 (front and neighbour deck cards) it is linear; below that it
/// falls off cubically, so cards tucked behind the deck vanish early on the way in and appear late on the
/// way out, instead of flying as a stack of half-transparent overlapping names (seen in the CI motion video).
private struct TileFade: ViewModifier, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    func body(content: Content) -> some View {
        let v = min(max(value, 0), 1)
        let knee = 0.72
        let shown = v >= knee ? v : knee * pow(v / knee, 3)
        return content.opacity(shown)
    }
}
