import MapKit
import SwiftUI

// MARK: - Root

struct SpoofRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.spoof
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if Demo.isOn, Demo.screen?.hasPrefix("spoof.widgets") == true {
                SpoofWidgetGallery(goHome: goHome)
            } else if store.gate == .open {
                SpoofHome(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .enterPin: PinEntry(appName: "SakuSpoof", creating: false) { await store.submitPin($0, creating: false) }
                        case .createPin: PinEntry(appName: "SakuSpoof", creating: true) { await store.submitPin($0, creating: true) }
                        case .unreachable(let m): UnreachableView(appName: "SakuSpoof", message: m) { Task { await store.start() } }
                        default: ConnectingView()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        .onChange(of: phase) { _, p in
            if p == .active, store.gate.needsRetry { Task { await store.start() } }
        }
    }
}

// MARK: - Home: the map, with a sheet floating over it

enum SpoofStop: Int, CaseIterable { case collapsed, half, full }

struct SpoofHome: View {
    @ObservedObject var store: SpoofStore
    @ObservedObject var trip: SpoofTripModel
    let goHome: () -> Void

    /// The map keeps the moving dot in view until a finger moves the map.
    @State private var following = true
    @StateObject private var search = SpoofSearch()
    @State private var position: MapCameraPosition
    @State private var stop: SpoofStop
    @State private var dragY: CGFloat = 0
    @State private var headerH: CGFloat = 0
    @State private var dropID = 0
    @State private var showInfo = false
    @State private var showManage = false
    @State private var confirmReplace = false
    @State private var saving = false
    @State private var saveName = ""
    @State private var searchMode = false
    @FocusState private var searchFocused: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appAccent) private var accent

    init(store: SpoofStore, goHome: @escaping () -> Void) {
        self.store = store
        self.trip = store.trip
        self.goHome = goHome
        _position = State(initialValue: SpoofHome.initialPosition(store))
        _stop = State(initialValue: store.isActive || store.draft != nil ? .collapsed : .half)
    }

    /// Map height fraction where a picked place lands (above the sheet).
    private static let focusY: Double = 0.30
    private static let placeSpan: Double = 0.018

    static func region(_ lat: Double, _ lon: Double, span: Double = placeSpan) -> MKCoordinateRegion {
        // Latitude span decides the zoom (a tall screen); the centre moves south so the place sits at focusY.
        let shift = span * (0.5 - focusY)
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: max(-85, min(85, lat - shift)), longitude: lon),
                                  span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: 0.0001))
    }

    static func initialPosition(_ store: SpoofStore) -> MapCameraPosition {
        if let a = store.activeCoordinate { return .region(region(a.lat, a.lon)) }
        if let d = store.draft { return .region(region(d.lat, d.lon)) }
        if !Demo.isOn, let c = UserDefaults.standard.array(forKey: "spoof.mapCenter") as? [Double], c.count == 3 {
            return .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c[0], longitude: c[1]),
                                              span: MKCoordinateSpan(latitudeDelta: c[2], longitudeDelta: 0.0001)))
        }
        if let r = store.places.recents.first { return .region(region(r.lat, r.lon, span: 0.06)) }
        return .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39, longitude: -97),
                                          span: MKCoordinateSpan(latitudeDelta: 40, longitudeDelta: 0.0001)))
    }

    var body: some View {
        GeometryReader { geo in
            let fullH = max(geo.size.height - 58, 200)
            let collapsedH = min(headerH + 10, fullH)
            let halfH = min(max(collapsedH + 230, geo.size.height * 0.56), fullH)
            let heights: [SpoofStop: CGFloat] = [.collapsed: collapsedH, .half: max(halfH, collapsedH), .full: fullH]
            let visible = heights[stop] ?? collapsedH

            ZStack(alignment: .bottom) {
                SpoofMapLayer(store: store, trip: trip, position: $position, dropID: $dropID, search: search,
                              onTapMap: tapMap)
                    .ignoresSafeArea()

                // Status bar legibility over bright map tiles.
                LinearGradient(colors: [Palette.bg.opacity(0.75), Palette.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.top + 70)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                topBar
                    .frame(maxHeight: .infinity, alignment: .top)

                sheet(fullH: fullH, visible: visible, heights: heights)
            }
        }
        .task(id: phase == .active) {
            guard phase == .active else { return }
            await store.poll()
        }
        .task(id: followKey) {
            guard following, phase == .active else { return }
            while !Task.isCancelled, travelling {
                if let c = store.dot(at: Date().addingTimeInterval(1)) {
                    withAnimation(reduceMotion ? nil : .linear(duration: 1)) { position = .region(Self.region(c.latitude, c.longitude)) }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        .onChange(of: position.positionedByUser) { _, byUser in if byUser { following = false } }
        .onChange(of: store.status?.trip?.plan_id) { _, id in
            guard id != nil else { return }
            following = true
            withAnimation(Motion.sheet) { stop = .collapsed }
        }
        .onChange(of: store.track?.plan.plan_id) { _, id in
            // Opened in the middle (or at the end) of a trip: go to where the dot is now.
            guard id != nil, store.draft == nil, let c = store.dot(at: Date()) else { return }
            position = .region(Self.region(c.latitude, c.longitude))
        }
        .onChange(of: trip.route?.id) { _, id in
            guard id != nil, let r = trip.route, Demo.screen != "spoof.trip.plan.nocam" else { return }
            withAnimation(.smooth(duration: 0.9)) { position = .region(r.region) }
        }
        .onChange(of: store.draft == nil) { _, none in if none { trip.reset() } }
        .onChange(of: searchFocused) { _, on in
            if on {
                withAnimation(Motion.motion(Motion.sheet, reduced: reduceMotion)) { searchMode = true; stop = .full }
            }
        }
        .onChange(of: store.isActive) { _, on in
            if on, let a = store.activeCoordinate {
                withAnimation(.smooth(duration: 0.9)) { position = .region(Self.region(a.lat, a.lon)) }
                withAnimation(Motion.sheet) { stop = .collapsed }
            }
        }
        .onChange(of: store.places.recents.first?.id) { old, new in
            // First run on this phone: no remembered map yet, so start at the latest place.
            guard old == nil, new != nil, store.draft == nil, !store.isActive,
                  Demo.isOn || UserDefaults.standard.array(forKey: "spoof.mapCenter") == nil else { return }
            position = SpoofHome.initialPosition(store)
        }
        .sheet(isPresented: $showInfo) { SpoofInfoSheet() }
        .sheet(isPresented: $showManage) { SpoofManageSheet(store: store) }
        .alert("Replace the simulated location?", isPresented: $confirmReplace) {
            Button("Replace") { startNow() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(store.status?.label ?? "The current place") ends and your iPhone moves to \(store.draft?.label ?? "the new place").")
        }
        .alert("Save to favourites", isPresented: $saving) {
            TextField("Name", text: $saveName)
            Button("Save") {
                guard let d = store.draft else { return }
                let n = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { _ = await store.addFavourite(name: n.isEmpty ? d.label : n, draft: d, minutes: store.minutes) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeps this place and the time limit you picked.")
        }
        .onAppear(perform: demoSetup)
    }

    /// A trip is on the move and nothing is being prepared over it.
    private var travelling: Bool {
        store.isActive && store.status?.trip != nil && store.draft == nil && !store.tripArrived
    }
    private var followKey: String {
        "\(following)|\(phase == .active)|\(store.status?.trip?.plan_id ?? "")|\(store.status?.trip?.phase ?? "")|\(store.draft == nil)"
    }
    private var planningTrip: Bool { store.draft != nil && trip.mode != .stay && !isSetting }

    // MARK: top bar

    private var topBar: some View {
        HStack(spacing: Space.s) {
            Button(action: goHome) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    Text("Apps").font(Type_.body)
                }
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.line.opacity(0.8), lineWidth: 1))
            }
            .buttonStyle(PressScale(amount: 0.95))
            .accessibilityLabel("Back to all apps")
            Spacer()
            floatingIcon("info", label: "How SakuSpoof works") { showInfo = true }
            if store.draft != nil || store.isActive {
                floatingIcon("scope", label: "Show the place on the map") { recenter() }.transition(.opacity)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.xs)
    }

    private func floatingIcon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Palette.line.opacity(0.8), lineWidth: 1))
        }
        .buttonStyle(PressScale(amount: 0.92))
        .accessibilityLabel(label)
    }

    // MARK: sheet

    private func sheet(fullH: CGFloat, visible: CGFloat, heights: [SpoofStop: CGFloat]) -> some View {
        let hidden = max(0, fullH - visible)
        return VStack(spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    if headerH == 0 || reduceMotion { headerH = h }
                    else { withAnimation(Motion.sheet) { headerH = h } }
                }
                .contentShape(Rectangle())
                .gesture(sheetDrag(heights: heights, visible: visible))

            ScrollView {
                SpoofSheetContent(store: store, search: search, searchMode: searchMode,
                                  pick: { pick($0, minutes: $1) }, manage: { showManage = true },
                                  info: { showInfo = true })
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.s)
                    .padding(.bottom, hidden + Space.xxl)
                    // Tucked away: nothing half-cut peeks out under the header.
                    .opacity(stop == .collapsed && dragY >= -4 ? 0 : 1)
                    .animation(Motion.quick, value: stop == .collapsed && dragY >= -4)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .scrollDisabled(stop == .collapsed)
        }
        .frame(height: fullH, alignment: .top)
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(Palette.bg)
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                        .strokeBorder(Palette.lineStrong.opacity(0.7), lineWidth: 1)
                        .frame(height: 60)
                        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                }
                .frame(height: fullH + 600)
                .allowsHitTesting(false)
        }
        .offset(y: hidden + rubber(dragY, visible: visible, heights: heights))
    }

    private var header: some View {
        VStack(spacing: Space.m) {
            Capsule().fill(Palette.lineStrong).frame(width: 38, height: 5)
                .padding(.top, Space.s)
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .contentShape(Rectangle())
                .onTapGesture { cycleStop() }
                .accessibilityLabel("Resize the panel")
                .accessibilityAddTraits(.isButton)

            SpoofStatusCard(store: store, compact: searchMode || planningTrip) { Task { await store.clear() } }

            if searchMode || !planningTrip {
                SpoofSearchField(search: search, focused: $searchFocused, active: searchMode,
                                 prompt: trip.pickingStart ? "Search for a start" : "Search for a place") { endSearch() }
            }

            if let d = store.draft, !searchMode, !isSetting {
                if let p = trip.plan, trip.mode != .stay {
                    SpoofReviewCard(store: store, trip: trip, plan: p, draft: d) { Task { await store.startTrip(d, plan: p) } }
                        .transition(.opacity)
                } else {
                SpoofDraftCard(store: store, trip: trip, draft: d, pickStart: pickStart,
                               start: { requestStart() },
                               save: { saveName = d.label; saving = true },
                               discard: { withAnimation(Motion.standard) { store.draft = nil; store.setProblem = nil } },
                               info: { showInfo = true })
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)),
                                            removal: .opacity))
                }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.bottom, Space.xs)
        .animation(Motion.motion(Motion.standard, reduced: reduceMotion), value: store.draft == nil)
        .animation(Motion.motion(Motion.standard, reduced: reduceMotion), value: searchMode)
    }

    /// While a place is being sent, the status card alone tells the story.
    private var isSetting: Bool { if case .setting = store.action { return true }; return false }

    private func rubber(_ y: CGFloat, visible: CGFloat, heights: [SpoofStop: CGFloat]) -> CGFloat {
        let maxH = heights[.full] ?? visible, minH = heights[.collapsed] ?? visible
        let target = visible - y
        if target > maxH { return -(maxH - visible) - (target - maxH) * 0.25 }
        if target < minH { return (visible - minH) + (minH - target) * 0.25 }
        return y
    }

    private func sheetDrag(heights: [SpoofStop: CGFloat], visible: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                if searchFocused { searchFocused = false }
                dragY = v.translation.height
            }
            .onEnded { v in
                let projected = visible - v.predictedEndTranslation.height
                let best = SpoofStop.allCases.min { abs((heights[$0] ?? 0) - projected) < abs((heights[$1] ?? 0) - projected) } ?? stop
                withAnimation(Motion.motion(Motion.sheet, reduced: reduceMotion)) {
                    stop = best
                    dragY = 0
                    if best != .full, searchMode, search.query.isEmpty { searchMode = false }
                }
            }
    }

    private func cycleStop() {
        withAnimation(Motion.motion(Motion.sheet, reduced: reduceMotion)) {
            switch stop {
            case .collapsed: stop = .half
            case .half: stop = .full
            case .full: stop = .collapsed; if search.query.isEmpty { searchMode = false }; searchFocused = false
            }
        }
    }

    // MARK: actions

    private func tapMap(_ lat: Double, _ lon: Double) {
        if trip.pickingStart {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            setStart(lat, lon, "Chosen point")
            search.name(lat, lon) { label, _ in
                guard let s = trip.start, s.lat == lat, s.lon == lon else { return }
                trip.start = SpoofTripStart(lat: lat, lon: lon, label: label, kind: .picked)
            }
            return
        }
        if searchMode || searchFocused {
            endSearch()
            return
        }
        guard trip.plan == nil, !store.action.busy else { return }      // reviewing: a stray tap must not lose the plan
        drop(lat, lon)
    }

    /// A pin dropped (or moved) by hand: named by reverse geocoding.
    private func drop(_ lat: Double, _ lon: Double) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        dropID += 1
        withAnimation(Motion.motion(Motion.standard, reduced: reduceMotion)) {
            store.draft = SpoofDraft(lat: lat, lon: lon, label: "", subtitle: "", resolving: true)
            store.setProblem = nil
            if stop == .full || stop == .half { stop = .collapsed }
        }
        search.name(lat, lon) { label, sub in
            guard let d = store.draft, d.lat == lat, d.lon == lon else { return }
            SpoofTelemetry.shared.log("action", ["what": "place", "how": "map", "place": SpoofTelemetry.name(label)])
            withAnimation(Motion.quick) { store.draft = SpoofDraft(lat: lat, lon: lon, label: label, subtitle: sub) }
        }
    }

    /// "Search or tap the map" for the start of a trip.
    private func pickStart() {
        trip.pickingStart = true
        withAnimation(Motion.motion(Motion.sheet, reduced: reduceMotion)) { searchMode = true; stop = .half }
    }

    private func setStart(_ lat: Double, _ lon: Double, _ label: String) {
        trip.start = SpoofTripStart(lat: lat, lon: lon, label: label, kind: .picked)
        endSearch()
    }

    private func pick(_ d: SpoofDraft, minutes: Int?) {
        if trip.pickingStart { setStart(d.lat, d.lon, d.label); return }
        SpoofTelemetry.shared.log("action", ["what": "place", "how": "list", "place": SpoofTelemetry.name(d.label)])
        searchFocused = false
        dropID += 1
        withAnimation(Motion.motion(Motion.sheet, reduced: reduceMotion)) {
            store.draft = d
            store.setProblem = nil
            if let m = minutes { store.minutes = SpoofDuration.nearest(m) }
            searchMode = false
            stop = .collapsed
        }
        search.query = ""
        withAnimation(.smooth(duration: 0.9)) { position = .region(Self.region(d.lat, d.lon)) }
    }

    private func endSearch() {
        searchFocused = false
        search.query = ""
        trip.pickingStart = false
        withAnimation(Motion.motion(Motion.sheet, reduced: reduceMotion)) {
            searchMode = false
            stop = store.draft != nil || store.isActive ? .collapsed : .half
        }
    }

    private func recenter() {
        if store.draft != nil, let r = trip.route {
            withAnimation(.smooth(duration: 0.9)) { position = .region(r.region) }
            return
        }
        if store.draft == nil, let c = store.dot(at: Date()) {
            following = true
            withAnimation(.smooth(duration: 0.9)) { position = .region(Self.region(c.latitude, c.longitude)) }
            return
        }
        let target: (Double, Double)? = store.draft.map { ($0.lat, $0.lon) } ?? store.activeCoordinate.map { ($0.lat, $0.lon) }
        guard let t = target else { return }
        withAnimation(.smooth(duration: 0.9)) { position = .region(Self.region(t.0, t.1)) }
    }

    private func requestStart() {
        guard store.draft != nil, !store.action.busy else { return }
        if store.isActive { confirmReplace = true } else { startNow() }
    }

    private func startNow() {
        guard let d = store.draft else { return }
        Task { await store.simulate(d, minutes: store.minutes) }
    }

    private func demoSetup() {
        guard Demo.isOn, let s = Demo.screen else { return }
        switch s {
        case "spoof.search":
            searchMode = true
            stop = .full
            search.query = "caf"
        case "spoof.favourites": stop = .half; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showManage = true }
        case "spoof.info": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showInfo = true }
        case "spoof.home": stop = .half
        case "spoof.replace": DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { confirmReplace = true }
        case "spoof.save":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { saveName = store.draft?.label ?? ""; saving = true }
        default: break
        }
    }
}

// MARK: - Map layer

/// The map, the simulated location (a slow pulse) and the place being prepared (a pin you can drag).
/// Its own view, so a camera move redraws only this layer, never the sheet.
struct SpoofMapLayer: View {
    @ObservedObject var store: SpoofStore
    @ObservedObject var trip: SpoofTripModel
    @Binding var position: MapCameraPosition
    @Binding var dropID: Int
    let search: SpoofSearch
    let onTapMap: (Double, Double) -> Void

    @State private var camTick = 0
    /// The moving dot and the two halves of its route, refreshed while a trip runs.
    @State private var dot: CLLocationCoordinate2D?
    @State private var done: MKPolyline?
    @State private var rest: MKPolyline?
    /// The route being prepared, as far as it is drawn.
    @State private var planned: MKPolyline?
    @State private var dragTip: CGPoint?
    @State private var grab: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appAccent) private var accent

    private static let space = "spoofMap"
    private static let noLine: MKPolyline = {
        let c = [CLLocationCoordinate2D(latitude: -60, longitude: -140), CLLocationCoordinate2D(latitude: -60, longitude: -140.00001)]
        return MKPolyline(coordinates: c, count: 2)
    }()

    var body: some View {
        MapReader { proxy in
            // Both marks are map annotations, so they stay glued to the map while it moves.
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                // Always part of the map (an empty one is a point in the ocean): a line inserted into a map that is
                // already on screen is never drawn, one that only changes is.
                MapPolyline((planned == nil ? done : nil) ?? Self.noLine).stroke(accent.opacity(0.28), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                MapPolyline(planned ?? rest ?? Self.noLine).stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                if store.draft != nil, trip.mode != .stay, let s = trip.start, Demo.screen != "spoof.trip.plan.nostart" {
                    Annotation("", coordinate: s.coordinate, anchor: .center) {
                        Circle().fill(Palette.bg).frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(Palette.text, lineWidth: 4))
                            .allowsHitTesting(false)
                    }
                    .annotationTitles(.hidden)
                }
                if let a = store.activeCoordinate {
                    Annotation("", coordinate: dot ?? CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon), anchor: .center) {
                        SpoofActiveMarker(health: store.health).allowsHitTesting(false)
                    }
                    .annotationTitles(.hidden)
                }
                if let d = store.draft, Demo.screen != "spoof.trip.plan.nopin" {
                    Annotation("", coordinate: d.coordinate, anchor: UnitPoint(x: 0.5, y: SpoofPin.tipY / SpoofPin.height)) {
                        SpoofPin(lifted: dragTip != nil, drops: true)
                            .id(dropID)
                            .opacity(dragTip == nil ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                    .annotationTitles(.hidden)
                }
            }
                .task(id: store.draft == nil ? nil : trip.route?.id) { await drawRoute() }
                .task(id: store.isActive ? store.track?.plan.plan_id : nil) { await play() }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .all))
                .onMapCameraChange(frequency: .continuous) { _ in camTick &+= 1 }
                .onMapCameraChange(frequency: .onEnd) { ctx in
                    search.bias(to: ctx.region)
                    if !Demo.isOn {
                        let c = ctx.region.center
                        UserDefaults.standard.set([c.latitude, c.longitude, ctx.region.span.latitudeDelta], forKey: "spoof.mapCenter")
                    }
                }
                .onTapGesture(coordinateSpace: .named(Self.space)) { pt in
                    if let c = proxy.convert(pt, from: .named(Self.space)) { onTapMap(c.latitude, c.longitude) }
                }
                .overlay(alignment: .topLeading) { markers(proxy) }
                .overlay(alignment: .center) {
                    if Demo.screen?.hasPrefix("spoof.trip") == true {
                        Text(verbatim: "planned \(planned?.pointCount ?? -1) rest \(rest?.pointCount ?? -1) route \(trip.route?.coords.count ?? -1) draft \(store.draft != nil) ticks \(camTick) rect \(planned.map { "\($0.boundingMapRect)" } ?? "")")
                            .font(.system(size: 14)).foregroundStyle(.white).background(.black)
                    }
                }
                // Named after the overlay, so the map and the markers share one coordinate space.
                .coordinateSpace(.named(Self.space))
        }
    }

    /// Draws the prepared route from start to destination. In steps, outside any animation.
    private func drawRoute() async {
        planned = nil
        guard store.draft != nil, let c = trip.route?.coords, c.count >= 2 else { return }
        try? await Task.sleep(nanoseconds: 350_000_000)
        let steps = reduceMotion ? 1 : 26
        for i in 1...steps {
            if Task.isCancelled { return }
            let x = Double(i) / Double(steps)
            let n = max(2, Int((Double(c.count) * x * x * (3 - 2 * x)).rounded()))
            planned = MKPolyline(coordinates: Array(c.prefix(n)), count: min(n, c.count))
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    /// Moves the dot between polls: eight small steps a second, the route split once a second.
    private func play() async {
        guard store.isActive, store.track != nil else { dot = nil; done = nil; rest = nil; return }
        var n = 0
        while !Task.isCancelled {
            let now = Date()
            dot = store.dot(at: now)
            if n % 8 == 0, let s = store.routeSplit(at: now) { done = s.done; rest = s.rest }
            n += 1
            let wait: UInt64 = store.tripArrived ? 2_000_000_000 : 125_000_000
            try? await Task.sleep(nanoseconds: wait)
            if store.tripArrived { n = 0 }
        }
    }

    @ViewBuilder private func markers(_ proxy: MapProxy) -> some View {
        let _ = camTick
        ZStack(alignment: .topLeading) {
            if let d = store.draft,
               let p = dragTip ?? proxy.convert(d.coordinate, to: .named(Self.space)) {
                // The finger target over the pin annotation; it draws the pin itself only while dragged.
                SpoofPin(lifted: true)
                    .opacity(dragTip == nil ? 0.011 : 1)
                    .offset(x: p.x - SpoofPin.width / 2, y: p.y - SpoofPin.tipY)
                    .gesture(pinDrag(proxy, from: p))
                    .accessibilityLabel("Place pin. Drag to move it.")
            }
        }
        // The map may not know its own geometry yet when a place first appears: look again for a moment.
        .task(id: dropID) {
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
                camTick &+= 1
            }
        }
    }

    private func pinDrag(_ proxy: MapProxy, from tip: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { v in
                if dragTip == nil {
                    grab = CGSize(width: tip.x - v.startLocation.x, height: tip.y - v.startLocation.y)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                // The tip sits a little above the finger, so you can see where it lands.
                let t = CGPoint(x: v.location.x + grab.width, y: v.location.y + grab.height)
                dragTip = t
                if let c = proxy.convert(t, from: .named(Self.space)), var d = store.draft {
                    d.lat = c.latitude; d.lon = c.longitude; d.resolving = true
                    store.draft = d
                }
            }
            .onEnded { _ in
                withAnimation(Motion.motion(Motion.pressUp, reduced: reduceMotion)) { dragTip = nil }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                guard let d = store.draft else { return }
                let lat = d.lat, lon = d.lon
                store.setProblem = nil
                search.name(lat, lon) { label, sub in
                    guard let cur = store.draft, cur.lat == lat, cur.lon == lon else { return }
                    SpoofTelemetry.shared.log("action", ["what": "place", "how": "map", "place": SpoofTelemetry.name(label)])
            withAnimation(Motion.quick) { store.draft = SpoofDraft(lat: lat, lon: lon, label: label, subtitle: sub) }
                }
            }
    }
}

/// The place being prepared: a light pin with an accent core. Lifts while dragged; its ground mark stays put.
struct SpoofPin: View {
    let lifted: Bool
    /// Falls into place when it first appears.
    var drops = false
    @State private var landed = false
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let height: CGFloat = tipY + 4
    static let head: CGFloat = 30
    static let width: CGFloat = 44
    /// From the view's top to the tip (the coordinate).
    static let tipY: CGFloat = 50

    var body: some View {
        ZStack(alignment: .top) {
            // ground mark at the tip
            Ellipse().fill(Color.black.opacity(lifted ? 0.25 : 0.4))
                .frame(width: lifted ? 14 : 10, height: lifted ? 5 : 4)
                .offset(y: Self.tipY - 2)
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: Self.head / 2, bottomLeadingRadius: 3,
                                       bottomTrailingRadius: Self.head / 2, topTrailingRadius: Self.head / 2,
                                       style: .continuous)
                    .fill(Palette.text)
                    .frame(width: Self.head, height: Self.head)
                    .rotationEffect(.degrees(-45))
                Circle().fill(accent).frame(width: 11, height: 11)
            }
            // rotated square: tip is head/sqrt(2) below the centre
            .offset(y: Self.tipY - Self.head / 2 - Self.head / 2 * 1.4142 - (lifted ? 12 : 0))
            .scaleEffect(lifted ? 1.08 : 1, anchor: .bottom)
        }
        .offset(y: drops && !landed && !reduceMotion ? -26 : 0)
        .opacity(drops && !landed ? 0 : 1)
        .animation(Motion.motion(Motion.pressUp, reduced: reduceMotion), value: lifted)
        .onAppear { withAnimation(Motion.motion(Motion.pressUp, reduced: reduceMotion)) { landed = true } }
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .contentShape(Rectangle())
    }
}

/// Where the phone is said to be right now: a solid accent dot that breathes slowly. Amber while not holding.
struct SpoofActiveMarker: View {
    let health: SpoofHealth
    @Environment(\.appAccent) private var accent
    static let size: CGFloat = 120

    var body: some View {
        let tint = health.holding || health == .starting ? accent : Palette.warn
        ZStack {
            SpoofPulse(color: tint, size: 20, reach: 4.2, period: 3.2, rings: 2, strength: 0.32)
            Circle().fill(Palette.text).frame(width: 24, height: 24)
            Circle().fill(tint).frame(width: 16, height: 16)
        }
        .frame(width: Self.size, height: Self.size)
    }
}

/// A slow outward ring (or two, staggered). Paused under Reduce Motion.
struct SpoofPulse: View {
    let color: Color
    var size: CGFloat = 8
    var reach: CGFloat = 2.6
    var period: Double = 2.4
    var rings = 1
    var strength = 0.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<rings, id: \.self) { i in
                    let p = ((t + period * Double(i) / Double(rings)).truncatingRemainder(dividingBy: period)) / period
                    let e = 1 - pow(1 - p, 2.4)
                    Circle().fill(color)
                        .scaleEffect(1 + (reach - 1) * e)
                        .opacity(reduceMotion ? 0 : strength * (1 - e))
                }
                Circle().fill(color)
            }
            .frame(width: size, height: size)
        }
    }
}
