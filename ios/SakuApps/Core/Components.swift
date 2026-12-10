import SwiftUI

// MARK: - Containers

struct Card<Content: View>: View {
    var padding: CGFloat = Space.l
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(Type_.label)
            .tracking(0.8)
            .foregroundStyle(Palette.text3)
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.appAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    var destructive = false
    init(destructive: Bool = false) { self.destructive = destructive }
    func makeBody(configuration: Configuration) -> some View {
        let fill = destructive ? Palette.bad : accent
        configuration.label
            .font(Type_.headline)
            .foregroundStyle(enabled ? Palette.bg : Palette.text3)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(enabled ? fill : Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .opacity(configuration.isPressed ? 0.86 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(configuration.isPressed ? Motion.pressDown : Motion.pressUp, value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? Type_.callout.weight(.medium) : Type_.headline)
            .foregroundStyle(enabled ? Palette.text : Palette.text3)
            .padding(.horizontal, compact ? Space.m : Space.l)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 36 : 50)
            .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(configuration.isPressed ? Motion.pressDown : Motion.pressUp, value: configuration.isPressed)
    }
}

/// Scale-down press for tiles and cards. Goes in fast and comes back with a little spring, like UIKit cells.
struct PressScale: ButtonStyle {
    var amount: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? amount : 1)
            .animation(configuration.isPressed ? Motion.pressDown : Motion.pressUp, value: configuration.isPressed)
    }
}

/// Row highlight: on instantly when touched (no lag under the finger), fades out on release.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.surface2 : Color.clear)
            .animation(configuration.isPressed ? nil : Motion.standard, value: configuration.isPressed)
    }
}

/// Kept for source compatibility. One view settling in: fade and a short rise, no per-row stagger by default.
struct Entrance: ViewModifier {
    let shown: Bool
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .animation(Motion.motion(Motion.reveal, reduced: reduceMotion).delay(delay), value: shown)
    }
}

// Round 44 pt icon button (SF Symbols are UI glyphs, not decoration).
struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(width: 44, height: 44)
                .background(Palette.surface2, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(amount: 0.92))
        .accessibilityLabel(label)
    }
}

// MARK: - Status

enum Tone { case ok, warn, bad, info, neutral
    var color: Color {
        switch self {
        case .ok: return Palette.ok
        case .warn: return Palette.warn
        case .bad: return Palette.bad
        case .info: return Palette.info
        case .neutral: return Palette.text3
        }
    }
}

// A message that needs to be read: tinted surface, left rule in the tone colour.
struct Banner<Trailing: View>: View {
    let tone: Tone
    let text: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            Rectangle().fill(tone.color).frame(width: 3).clipShape(Capsule())
            Text(text)
                .font(Type_.callout)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(Space.m)
        .background(tone.color.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }
}
extension Banner where Trailing == EmptyView {
    init(tone: Tone, text: String) { self.init(tone: tone, text: text) { EmptyView() } }
}

struct Pill: View {
    let text: String
    var tone: Tone = .neutral
    var body: some View {
        Text(text)
            .font(Type_.micro)
            .foregroundStyle(tone == .neutral ? Palette.text2 : tone.color)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background((tone == .neutral ? Palette.surface3 : tone.color.opacity(0.14)), in: Capsule())
    }
}

// MARK: - Toast

@MainActor
final class Toaster: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id = UUID(); let text: String; let tone: Tone
        var actionTitle: String? = nil
        var action: (() -> Void)? = nil
        static func == (a: Item, b: Item) -> Bool { a.id == b.id }
    }
    @Published var current: Item?
    private var task: Task<Void, Never>?

    func show(_ text: String, tone: Tone = .neutral, seconds: Double = 4,
              action: String? = nil, perform: (() -> Void)? = nil) {
        // A request cancelled because its screen went away is not an error worth telling anyone about.
        if tone == .bad, text.contains("CancellationError") || text == "cancelled" { return }
        task?.cancel()
        withAnimation(Motion.standard) {
            current = Item(text: text, tone: tone, actionTitle: action, action: perform)
        }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.standard) { self?.current = nil }
        }
    }
}

struct ToastHost: ViewModifier {
    @ObservedObject var toaster: Toaster
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var transition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -16)).combined(with: .scale(scale: 0.94, anchor: .top)),
            removal: .opacity.combined(with: .offset(y: -10)).combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    private func dismiss() {
        withAnimation(Motion.standard) { toaster.current = nil }
        drag = 0
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let t = toaster.current {
                HStack(spacing: Space.s) {
                    if t.tone != .neutral { Circle().fill(t.tone.color).frame(width: 7, height: 7) }
                    Text(t.text).font(Type_.callout).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let title = t.actionTitle, let act = t.action {
                        Button {
                            dismiss()
                            act()
                        } label: {
                            Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.info)
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, Space.xs)
                    }
                }
                .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                .background(Palette.surface3, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                // Follows the finger up (to dismiss); resists going down.
                .offset(y: drag < 0 ? drag : drag * 0.2)
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { drag = $0.translation.height }
                        .onEnded { v in
                            if v.translation.height < -18 || v.predictedEndTranslation.height < -60 { dismiss() }
                            else { withAnimation(Motion.pressUp) { drag = 0 } }
                        }
                )
                .onTapGesture { dismiss() }
                .transition(transition)
                .id(t.id)
            }
        }
        .sensoryFeedback(trigger: toaster.current?.id) { (_, new) -> SensoryFeedback? in
            guard new != nil, let tone = toaster.current?.tone else { return nil }
            switch tone {
            case .bad: return SensoryFeedback.error
            case .warn: return SensoryFeedback.warning
            default: return nil
            }
        }
    }
}

// MARK: - Loading / empty

/// Reserved space for content that is loading. The spinner only appears if the load takes longer than
/// 0.4 s, so fast (warm) loads never flash a spinner.
struct LoadingBlock: View {
    var height: CGFloat = 120
    @State private var slow = false
    var body: some View {
        RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
            .fill(Palette.surface1)
            .frame(height: height)
            .overlay(ProgressView().tint(Palette.text3).opacity(slow ? 1 : 0))
            .task {
                try? await Task.sleep(nanoseconds: 400_000_000)
                withAnimation(Motion.standard) { slow = true }
            }
    }
}

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).font(Type_.callout).foregroundStyle(Palette.text3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Fixed-size skeleton placeholder: reserves the space a block will take so nothing shifts when data lands.
struct Placeholder: View {
    var width: CGFloat? = nil
    var height: CGFloat = 14
    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Palette.surface3)
            .frame(width: width, height: height)
    }
}
