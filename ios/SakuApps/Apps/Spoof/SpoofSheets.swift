import SwiftUI
import WidgetKit

// MARK: - How it works

struct SpoofInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                HStack {
                    Text("How SakuSpoof works").font(Type_.title).foregroundStyle(Palette.text)
                    Spacer()
                    Button("Done") { dismiss() }.font(Type_.body.weight(.semibold)).foregroundStyle(Palette.text2)
                }
                point("It is system-wide",
                      "Every app believes it: Maps, weather, photos, Find My and anyone you share your location with. An app that checks for it can tell the location is simulated.")
                point("What it needs",
                      "When you start, have your iPhone unlocked, on Wi-Fi, with Tailscale on. Starting takes up to 40 seconds. If the phone later locks or leaves Wi-Fi it may stop holding; SakuSpoof says so and keeps trying.")
                point("How it ends",
                      "At the time limit, or with Real location, here or on the widget. Apps that are already open, like Maps, keep showing the old spot until you close and reopen them.")
                point("Trips",
                      "Drive, Bike and Walk follow Apple's route at a believable speed, waiting at lights and stop signs. If the phone stops taking it on the way, the dot may show your real location, then resumes where the trip should be by then. Trips only work in Southern California.")
                point("Alerts",
                      "You get a notification five minutes before the limit, when it ends on its own, and when it stops holding.")
                point("Activity log",
                      "SakuSpoof keeps a private activity log on your own server. Your iPhone's position is logged only while a location is simulated; if the phone drops it, that can be where you really are.")
                point("App installs",
                      "While an app installs on your iPhone, the simulated location pauses and carries on afterwards.")
            }
            .padding(Space.xl)
        }
        .background(Palette.bg)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
    }

    private func point(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Type_.headline).foregroundStyle(Palette.text)
            Text(text).font(Type_.callout).foregroundStyle(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Edit favourites

struct SpoofManageSheet: View {
    @ObservedObject var store: SpoofStore
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: SpoofFavourite?
    @State private var name = ""
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.places.favourites) { f in
                        HStack(spacing: Space.m) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name).font(Type_.body.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                                Text(f.subtitle ?? "").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                            }
                            Spacer(minLength: Space.s)
                            Button {
                                name = f.name
                                renaming = f
                            } label: {
                                Text("Rename").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text2)
                                    .padding(.horizontal, 12).frame(height: 32)
                                    .background(Palette.surface3, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Palette.surface1)
                    }
                    .onMove { from, to in Task { await store.moveFavourites(from: from, to: to) } }
                    .onDelete { idx in
                        let gone = idx.compactMap { store.places.favourites.indices.contains($0) ? store.places.favourites[$0] : nil }
                        Task { for f in gone { await store.delete(f) } }
                    }
                } header: {
                    SectionLabel(text: "Favourites")
                } footer: {
                    Text(store.places.favourites.isEmpty ? "No favourites yet." : "Drag to reorder. A favourite keeps the time limit it was saved with.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                if !store.places.recents.isEmpty {
                    Section {
                        Button("Clear recent places", role: .destructive) { confirmClear = true }
                            .foregroundStyle(Palette.bad)
                            .listRowBackground(Palette.surface1)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.font(Type_.body.weight(.semibold)).foregroundStyle(Palette.text)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") {
                if let f = renaming { let n = name; Task { await store.rename(f, to: n) } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Clear recent places?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { Task { await store.clearRecents() } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - Widget gallery (demo only)

/// Draws the widget's own faces (Shared/SpoofWidgetFace.swift) at their real sizes, so CI screenshots show what
/// lands on the Home and Lock Screen. Screen id `spoof.widgets`.
struct SpoofWidgetGallery: View {
    let goHome: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if Demo.screen == "spoof.widgets.trip" { tripStates }
                    if Demo.screen == "spoof.widgets" {
                    SectionLabel(text: "Home Screen")
                    HStack(alignment: .top, spacing: Space.l) {
                        small(.sample())
                        small(.sample(minutesLeft: nil))
                    }
                    medium(.sample())
                    medium(.sample(minutesLeft: nil))
                    medium(.sample(minutesLeft: 94, total: 120, place: "Shibuya Crossing", health: "stale"))
                    }
                    if Demo.screen != "spoof.widgets.trip" {
                    HStack(alignment: .top, spacing: Space.l) {
                        small(unconfirmed)
                        small(clearing)
                    }
                    HStack(alignment: .top, spacing: Space.l) {
                        small(SpoofWidgetEntry(date: Date(), status: nil, fetchedAt: nil, problem: .notLinked))
                    }
                    SectionLabel(text: "Lock Screen")
                    HStack(alignment: .center, spacing: Space.l) {
                        lock(.accessoryCircular, .sample())
                        lock(.accessoryCircular, .sample(minutesLeft: nil))
                        lock(.accessoryRectangular, .sample())
                    }
                    HStack(alignment: .center, spacing: Space.l) {
                        lock(.accessoryRectangular, .sample(minutesLeft: nil))
                        lock(.accessoryRectangular, .sample(minutesLeft: 41, health: "stale"))
                    }
                    }
                }
                .padding(Space.xl)
            }
            .background(Palette.bg)
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
            .navigationTitle("Widgets")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func tripEntry(_ travel: String, t: Double, hold: Double = 30, health: String = "live") -> SpoofWidgetEntry {
        var e = SpoofWidgetEntry.sample(minutesLeft: 11 - t / 60 + hold, place: "Water Tower", health: health)
        e = SpoofWidgetEntry(date: e.date, status: {
            var s = e.status
            s?.mode = "route"
            s?.trip = SpoofTripStatus(travel: travel, phase: t >= 660 ? "arrived" : "moving", t: t, duration_s: 660,
                                      eta_s: max(0, 660 - t), progress: min(1, t / 660), speed_mph: 24, distance_m: 3240,
                                      start_label: "Union Station", dest_label: "Water Tower", plan_id: "demo")
            return s
        }(), fetchedAt: e.fetchedAt, problem: nil)
        return e
    }

    @ViewBuilder private var tripStates: some View {
        HStack(alignment: .top, spacing: Space.l) {
            small(tripEntry("drive", t: 260))
            small(tripEntry("walk", t: 700))
        }
        medium(tripEntry("drive", t: 260))
        medium(tripEntry("bike", t: 420, health: "stale"))
        HStack(alignment: .center, spacing: Space.l) {
            lock(.accessoryCircular, tripEntry("drive", t: 260))
            lock(.accessoryRectangular, tripEntry("drive", t: 260))
        }
    }

    private var clearing: SpoofWidgetEntry {
        var e = SpoofWidgetEntry.sample()
        e.clearing = true
        return e
    }

    private var unconfirmed: SpoofWidgetEntry {
        let t = Date().timeIntervalSince1970
        return SpoofWidgetEntry(date: Date(), status: SpoofStatus(running: false, server_time: t, ended: t - 240, clear_ok: false,
                                                                  last_label: "Piazza Navona"), fetchedAt: Date(), problem: nil)
    }

    private func small(_ e: SpoofWidgetEntry) -> some View {
        SpoofWidgetFace(entry: e, family: .systemSmall)
            .padding(16)
            .frame(width: 170, height: 170)
            .background(SpoofWidgetBackground(entry: e))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    private func medium(_ e: SpoofWidgetEntry) -> some View {
        SpoofWidgetFace(entry: e, family: .systemMedium, clear: AnyView(SpoofClearLabel()))
            .padding(16)
            .frame(width: 364, height: 170)
            .background(SpoofWidgetBackground(entry: e))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    private func lock(_ family: WidgetFamily, _ e: SpoofWidgetEntry) -> some View {
        SpoofWidgetFace(entry: e, family: family)
            .padding(family == .accessoryCircular ? 0 : 8)
            .frame(width: family == .accessoryCircular ? 76 : 172, height: 76)
            .background {
                if family == .accessoryCircular { Circle().fill(Color.white.opacity(0.14)) }
            }
            .foregroundStyle(.white)
            .padding(6)
            .background(LinearGradient(colors: [Color(hex: 0x2A3550), Color(hex: 0x3B2A44)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
