import SwiftUI

/// The apps SakuApps hosts. Each keeps its own accent hue (one job: "you can act here / selected").
enum SakuApp: String, CaseIterable, Identifiable {
    case time, launch, tunnel, music, books, clips, learn, spoof, wol, texts
    var id: String { rawValue }

    var name: String {
        switch self {
        case .time: return "SakuTime"
        case .launch: return "SakuLaunch"
        case .tunnel: return "SakuTunnel"
        case .music: return "SakuMusic"
        case .books: return "SakuBooks"
        case .clips: return "SakuClips"
        case .learn: return "SakuLearn"
        case .spoof: return "SakuSpoof"
        case .wol: return "SakuWoL"
        case .texts: return "SakuTexts"
        }
    }

    var summary: String {
        switch self {
        case .time: return "Timesheets on UKG and Deltek"
        case .launch: return "Start a Claude Code session"
        case .tunnel: return "Send things between your devices"
        case .music: return "Find, preview and download music"
        case .books: return "Find, download and read books"
        case .clips: return "Clips pipeline, posting and stats"
        case .learn: return "Canvas courses, grades and inbox"
        case .spoof: return "Set where your iPhone says it is"
        case .wol: return "Turn your machines on and off"
        case .texts: return "Client texts, drafts and approvals"
        }
    }

    var accent: Color {
        switch self {
        case .time: return Color(hex: 0x75C0F4)     // sky
        case .launch: return Color(hex: 0x6EE0BF)   // mint
        case .tunnel: return Color(hex: 0x8E92F6)   // indigo
        case .music: return Color(hex: 0x4FCDCE)    // teal
        case .books: return Color(hex: 0xCD90E0)    // violet
        case .clips: return Color(hex: 0xFA934E)    // orange
        case .learn: return Color(hex: 0xAABBF5)    // periwinkle
        case .spoof: return Color(hex: 0xF27A97)    // rose
        case .wol: return Color(hex: 0xF2D36B)      // volt yellow
        case .texts: return Color(hex: 0xEC86CF)    // orchid (OKLCH 0.75 0.15 339: between violet and rose, clear of every status colour)
        }
    }

    /// Built and shipped in this version of SakuApps.
    var isReady: Bool { true }

    @ViewBuilder func rootView(goHome: @escaping () -> Void) -> some View {
        switch self {
        case .time: TimeRoot(goHome: goHome)
        case .launch: LaunchRoot(goHome: goHome)
        case .tunnel: TunnelRoot(goHome: goHome)
        case .music: MusicRoot(goHome: goHome)
        case .books: BooksRoot(goHome: goHome)
        case .clips: ClipsRoot(goHome: goHome)
        case .learn: LearnRoot(goHome: goHome)
        case .spoof: SpoofRoot(goHome: goHome)
        case .wol: WolRoot(goHome: goHome)
        case .texts: TextsRoot(goHome: goHome)
        }
    }
}

struct NotBuiltView: View {
    let app: SakuApp
    let goHome: () -> Void
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(app.name).font(Type_.display).foregroundStyle(Palette.text)
                Text("Not built yet. It arrives in a later SakuApps update.")
                    .font(Type_.body).foregroundStyle(Palette.text2)
                Spacer()
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.bg)
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        }
    }
}

/// Leading toolbar control in every app: back to the SakuApps list.
struct AppsButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                Text("Apps").font(Type_.body)
            }
            .foregroundStyle(Palette.text2)
        }
        .accessibilityLabel("Back to all apps")
    }
}
