import SwiftUI

/// The list of apps. Typographic rows, the app's accent as a thin rule; no icon tiles.
struct HomeView: View {
    let open: (SakuApp) -> Void

    private var dateLine: String {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"
        return f.string(from: Demo.isOn ? Demo.fixedNow : Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(dateLine).font(Type_.callout).foregroundStyle(Palette.text3)
                    Text("SakuApps").font(Type_.display).foregroundStyle(Palette.text)
                }
                .padding(.top, Space.l)

                VStack(spacing: 0) {
                    ForEach(Array(SakuApp.allCases.enumerated()), id: \.element) { i, app in
                        if i > 0 { Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, Space.l + 3 + Space.m) }
                        AppRow(app: app) { open(app) }
                    }
                }
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            }
            .padding(.horizontal, Space.l)
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
    }
}

private struct AppRow: View {
    let app: SakuApp
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Capsule().fill(app.isReady ? app.accent : Palette.lineStrong).frame(width: 3, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(Type_.headline).foregroundStyle(app.isReady ? Palette.text : Palette.text3)
                    Text(app.isReady ? app.summary : "Not built yet")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: Space.s)
                if app.isReady {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.text3)
                }
            }
            .padding(.horizontal, Space.l)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .disabled(!app.isReady)
    }
}

struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.surface2 : Color.clear)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
