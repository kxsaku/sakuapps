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

/// The SakuApps home screen: four layouts that morph into each other, user order, app icons.
struct HomeView: View {
    let open: (SakuApp) -> Void

    @AppStorage("home.layout") private var layoutRaw = HomeLayout.list.rawValue
    @AppStorage("home.order") private var orderRaw = ""
    @State private var appeared = false
    @State private var arranging = false
    @State private var inbox = false
    @Namespace private var ns

    private var layout: HomeLayout { HomeLayout(rawValue: layoutRaw) ?? .list }
    private var apps: [SakuApp] { HomeOrder.apps(orderRaw) }

    private var dateLine: String {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"
        return f.string(from: Demo.isOn ? Demo.fixedNow : Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header
                LayoutSwitcher(selection: Binding(get: { layout }, set: { l in
                    withAnimation(.spring(response: 0.48, dampingFraction: 0.86)) { layoutRaw = l.rawValue }
                }))
                content
            }
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(HomeBackdrop(apps: apps))
        .sensoryFeedback(.selection, trigger: layoutRaw)
        .sheet(isPresented: $arranging) {
            HomeSettingsSheet(layoutRaw: $layoutRaw, orderRaw: $orderRaw)
        }
        .sheet(isPresented: $inbox) { InboxSheet(open: open) }
        .onAppear {
            if Demo.isOn, let s = Demo.screen {
                switch s {
                case "home.cards": layoutRaw = HomeLayout.cards.rawValue
                case "home.icons": layoutRaw = HomeLayout.icons.rawValue
                case "home.deck": layoutRaw = HomeLayout.deck.rawValue
                case "home.arrange": layoutRaw = HomeLayout.cards.rawValue; arranging = true
                case "home.inbox": layoutRaw = HomeLayout.list.rawValue; inbox = true
                default: layoutRaw = HomeLayout.list.rawValue
                }
            }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) { appeared = true }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(dateLine).font(Type_.callout).foregroundStyle(Palette.text3)
                Text("SakuApps").font(Type_.display).foregroundStyle(Palette.text)
            }
            Spacer()
            InboxBell { inbox = true }
            Button { arranging = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.text2)
                    .frame(width: 40, height: 40)
                    .background(Palette.surface2, in: Circle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Home screen settings")
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.l)
    }

    @ViewBuilder private var content: some View {
        switch layout {
        case .list: listLayout
        case .cards: cardsLayout
        case .icons: iconsLayout
        case .deck: DeckLayout(apps: apps, ns: ns, appeared: appeared, open: open, menu: { AnyView(menu($0)) })
        }
    }

    private func entrance(_ i: Int) -> Entrance {
        Entrance(shown: appeared, delay: Double(i) * 0.045)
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
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { orderRaw = HomeOrder.raw(list) }
    }

    // MARK: List

    private var listLayout: some View {
        VStack(spacing: 0) {
            ForEach(Array(apps.enumerated()), id: \.element) { i, app in
                if i > 0 { Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, Space.l + 46 + Space.m) }
                Button { open(app) } label: {
                    HStack(spacing: Space.m) {
                        AppIcon(app: app, size: 46)
                            .matchedGeometryEffect(id: "icon-\(app.rawValue)", in: ns)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(Type_.headline).foregroundStyle(app.isReady ? Palette.text : Palette.text3)
                                .matchedGeometryEffect(id: "name-\(app.rawValue)", in: ns)
                            Text(app.isReady ? app.summary : "Coming in a later update")
                                .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                        }
                        Spacer(minLength: Space.s)
                        if app.isReady {
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Palette.text3)
                        }
                    }
                    .padding(.horizontal, Space.l)
                    .frame(minHeight: 70)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .disabled(!app.isReady)
                .contextMenu { menu(app) }
                .modifier(entrance(i))
            }
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .padding(.horizontal, Space.l)
    }

    // MARK: Cards

    private var cardsLayout: some View {
        let cols = [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)]
        return LazyVGrid(columns: cols, spacing: Space.m) {
            ForEach(Array(apps.enumerated()), id: \.element) { i, app in
                Button { open(app) } label: { card(app) }
                    .buttonStyle(PressScale())
                    .disabled(!app.isReady)
                    .contextMenu { menu(app) }
                    .modifier(entrance(i))
            }
        }
        .padding(.horizontal, Space.l)
    }

    private func card(_ app: SakuApp) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                AppIcon(app: app, size: 50)
                    .matchedGeometryEffect(id: "icon-\(app.rawValue)", in: ns)
                Spacer()
                if !app.isReady {
                    Text("Soon").font(Type_.micro).foregroundStyle(Palette.text3)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Palette.surface3, in: Capsule())
                }
            }
            Spacer(minLength: Space.m)
            Text(app.name).font(Type_.headline).foregroundStyle(app.isReady ? Palette.text : Palette.text3)
                .matchedGeometryEffect(id: "name-\(app.rawValue)", in: ns)
            Text(app.summary).font(Type_.caption).foregroundStyle(Palette.text3)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .padding(.top, 2)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, minHeight: 172, alignment: .leading)
        .background {
            ZStack {
                Palette.surface1
                RadialGradient(colors: [app.accent.opacity(app.isReady ? 0.26 : 0.06), .clear],
                               center: .topLeading, startRadius: 4, endRadius: 190)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [app.accent.opacity(app.isReady ? 0.45 : 0.1), Palette.line],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .contentShape(shape)
    }

    // MARK: Icons

    private var iconsLayout: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: Space.m), count: 3)
        return LazyVGrid(columns: cols, spacing: Space.xl) {
            ForEach(Array(apps.enumerated()), id: \.element) { i, app in
                Button { open(app) } label: {
                    VStack(spacing: Space.s) {
                        AppIcon(app: app, size: 78)
                            .shadow(color: app.accent.opacity(app.isReady ? 0.32 : 0), radius: 18, y: 8)
                            .matchedGeometryEffect(id: "icon-\(app.rawValue)", in: ns)
                        Text(app.name).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(app.isReady ? Palette.text : Palette.text3)
                            .lineLimit(1)
                            .matchedGeometryEffect(id: "name-\(app.rawValue)", in: ns)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale(amount: 0.9))
                .disabled(!app.isReady)
                .contextMenu { menu(app) }
                .modifier(entrance(i))
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
    }
}

// MARK: - Deck (horizontal paging, cards tilt and settle as they scroll)

private struct DeckLayout: View {
    let apps: [SakuApp]
    let ns: Namespace.ID
    let appeared: Bool
    let open: (SakuApp) -> Void
    let menu: (SakuApp) -> AnyView
    @State private var focused: SakuApp?

    private var current: SakuApp? { focused ?? apps.first }

    var body: some View {
        VStack(spacing: Space.l) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: Space.m) {
                    ForEach(Array(apps.enumerated()), id: \.element) { i, app in
                        card(app)
                            .containerRelativeFrame(.horizontal) { w, _ in w * 0.8 }
                            .scrollTransition(.interactive, axis: .horizontal) { v, phase in
                                v.scaleEffect(1 - abs(phase.value) * 0.08)
                                    .rotation3DEffect(.degrees(phase.value * -14), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                                    .opacity(1 - abs(phase.value) * 0.35)
                            }
                            .modifier(Entrance(shown: appeared, delay: Double(i) * 0.06))
                            .id(app)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $focused)
            .contentMargins(.horizontal, 40, for: .scrollContent)
            .scrollIndicators(.hidden)
            .frame(height: 440)
            .sensoryFeedback(.selection, trigger: focused)

            HStack(spacing: 6) {
                ForEach(apps) { a in
                    Capsule()
                        .fill(current == a ? a.accent : Palette.lineStrong)
                        .frame(width: current == a ? 20 : 6, height: 6)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: focused)
            .frame(maxWidth: .infinity)
        }
    }

    private func card(_ app: SakuApp) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return Button { open(app) } label: {
            VStack(alignment: .leading, spacing: 0) {
                AppIcon(app: app, size: 92)
                    .shadow(color: app.accent.opacity(app.isReady ? 0.4 : 0), radius: 24, y: 10)
                    .matchedGeometryEffect(id: "icon-\(app.rawValue)", in: ns)
                Spacer()
                Text(app.name).font(.system(size: 30, weight: .bold)).foregroundStyle(app.isReady ? Palette.text : Palette.text2)
                    .matchedGeometryEffect(id: "name-\(app.rawValue)", in: ns)
                Text(app.summary).font(Type_.body).foregroundStyle(Palette.text2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                HStack(spacing: 8) {
                    Text(app.isReady ? "Open" : "Coming soon")
                        .font(Type_.callout.weight(.semibold))
                    if app.isReady { Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)) }
                }
                .foregroundStyle(app.isReady ? Palette.bg : Palette.text3)
                .padding(.horizontal, Space.l).frame(height: 42)
                .background(app.isReady ? app.accent : Palette.surface3, in: Capsule())
                .padding(.top, Space.l)
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                ZStack {
                    Palette.surface1
                    LinearGradient(colors: [app.accent.opacity(app.isReady ? 0.34 : 0.08), app.accent.opacity(0.02), .clear],
                                   startPoint: .top, endPoint: .bottom)
                    Circle().fill(app.accent.opacity(app.isReady ? 0.16 : 0.04))
                        .frame(width: 280).blur(radius: 40).offset(x: 120, y: -150)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [app.accent.opacity(0.5), Palette.line],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(PressScale(amount: 0.97))
        .disabled(!app.isReady)
        .contextMenu { menu(app) }
    }
}

// MARK: - Pieces

/// An app's own icon, clipped to the house tile shape. Apps not built yet are shown muted.
struct AppIcon: View {
    let app: SakuApp
    var size: CGFloat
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

/// Four layout buttons in a capsule; the selected one slides under a lit pill.
private struct LayoutSwitcher: View {
    @Binding var selection: HomeLayout
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            ForEach(HomeLayout.allCases) { l in
                let on = selection == l
                Button { selection = l } label: {
                    HStack(spacing: 6) {
                        Image(systemName: l.symbol).font(.system(size: 13, weight: .semibold))
                        if on {
                            Text(l.name).font(.system(size: 13, weight: .semibold))
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                    }
                    .foregroundStyle(on ? Palette.bg : Palette.text2)
                    .padding(.horizontal, on ? 14 : 12)
                    .frame(height: 34)
                    .background {
                        if on { Capsule().fill(Palette.text).matchedGeometryEffect(id: "pill", in: pill) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(l.name) layout")
            }
        }
        .padding(4)
        .background(Palette.surface1, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .padding(.horizontal, Space.l)
    }
}

/// A slow, faint wash of the first two apps' colours behind the home screen.
private struct HomeBackdrop: View {
    let apps: [SakuApp]
    @State private var drift = false

    var body: some View {
        let ready = apps.filter { $0.isReady }
        let a = ready.first?.accent ?? Palette.info
        let b = ready.dropFirst().first?.accent ?? a
        ZStack {
            Palette.bg
            Circle().fill(a.opacity(0.10)).frame(width: 420).blur(radius: 90)
                .offset(x: drift ? -120 : -60, y: drift ? -300 : -340)
            Circle().fill(b.opacity(0.07)).frame(width: 380).blur(radius: 90)
                .offset(x: drift ? 150 : 110, y: drift ? 260 : 320)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1.2), value: apps)
        .onAppear {
            guard !Demo.isOn else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

struct Entrance: ViewModifier {
    let shown: Bool
    let delay: Double
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 16)
            .animation(.spring(response: 0.55, dampingFraction: 0.85).delay(delay), value: shown)
    }
}

struct PressScale: ButtonStyle {
    var amount: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? amount : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.surface2 : Color.clear)
            .animation(Motion.quick, value: configuration.isPressed)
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
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { layoutRaw = l.rawValue }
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
                        withAnimation { order = SakuApp.allCases; orderRaw = "" }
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
