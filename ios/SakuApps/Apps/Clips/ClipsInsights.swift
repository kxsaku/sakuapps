import Charts
import SwiftUI

/// Today page drill-downs (the web app's insight panels): every number on Today opens the detail behind it.
enum ClipsInsight: String, Identifiable {
    case views, posted, earnings, paid, sources, rendering, scheduled, clips
    var id: String { rawValue }
    var title: String {
        switch self {
        case .views: return "Tracked views"
        case .posted: return "Posted"
        case .earnings: return "Campaign earnings"
        case .paid: return "Paid out"
        case .sources: return "Sources in progress"
        case .rendering: return "Clips rendering"
        case .scheduled: return "Posts scheduled"
        case .clips: return "Clips made, 7 days"
        }
    }
}

enum ClipsColors {
    static func platform(_ p: String?) -> Color {
        switch p {
        case "youtube": return Color(hex: 0xFF4E45)
        case "instagram": return Color(hex: 0xE1306C)
        case "facebook": return Color(hex: 0x4A8CFF)
        default: return Palette.text3
        }
    }
    static func lane(_ l: String?) -> Color {
        switch l {
        case "politics": return Color(hex: 0x7AA7FF)
        case "exposed": return Color(hex: 0xFF8A3D)
        case "news": return Color(hex: 0xF0B440)
        case "comedy": return Color(hex: 0x49C28A)
        case "creators": return Color(hex: 0xC792EA)
        case "streamers": return Color(hex: 0x25F4EE)
        case "podcast", "podcasts": return Color(hex: 0xA59A93)
        case "world": return Color(hex: 0x5FC7B8)
        default: return Color(hex: 0x6F6560)
        }
    }
}

struct ClipsInsightSheet: View {
    @ObservedObject var store: ClipsStore
    let kind: ClipsInsight
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    switch kind {
                    case .views: InsightViews(store: store)
                    case .posted: InsightPosted(store: store)
                    case .earnings: InsightEarnings(store: store, paid: false)
                    case .paid: InsightEarnings(store: store, paid: true)
                    case .sources: InsightSources(store: store)
                    case .rendering: InsightRendering(store: store)
                    case .scheduled: InsightScheduled(store: store)
                    case .clips: InsightClips(store: store)
                    }
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
    }
}

/// A big number with its label (the panels' KPI row).
struct ClipsKPI: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            Text(value).font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                .lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ClipsKPIRow: View {
    let items: [(String, String)]
    var body: some View {
        Card {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: Space.m) {
                ForEach(items.indices, id: \.self) { i in ClipsKPI(label: items[i].0, value: items[i].1) }
            }
        }
    }
}

struct ClipsBarH: View {
    let fraction: Double
    var color: Color = Palette.info
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surface3)
                Capsule().fill(color).frame(width: max(height / 2, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

// MARK: views

struct InsightViews: View {
    @ObservedObject var store: ClipsStore
    @AppStorage("clips.insVRange") private var range = "24h"
    @AppStorage("clips.insVSplit") private var split = false
    @State private var d: CViews?
    @State private var error: String?
    @Environment(\.appAccent) private var accent

    private struct P: Identifiable { let id: String; let t: Date; let v: Int; let series: String }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Picker("Range", selection: $range) {
                ForEach(["1h", "6h", "12h", "24h", "7d", "30d"], id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            if let error { Banner(tone: .bad, text: error) }
            if let d {
                ClipsKPIRow(items: [("Total views", CFmt.full(d.total)), ("Gained, last \(range)", ((d.gain ?? 0) > 0 ? "+" : "") + CFmt.full(d.gain)),
                                    ("Average per post", CFmt.full(d.avg)), ("Posts tracked", CFmt.full(d.tracked_posts))])
                Card {
                    HStack {
                        Text("Views over time").font(Type_.headline).foregroundStyle(Palette.text)
                        Spacer()
                        Toggle("By platform", isOn: $split).font(Type_.caption).fixedSize()
                    }
                    chart(d)
                    Text("Updated hourly for posts under 3 days old, daily after that\(d.checked_at.map { " · last check " + CFmt.ago($0) } ?? "").")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Card {
                    Text("By platform").font(Type_.headline).foregroundStyle(Palette.text)
                    let plats = (d.platforms ?? [:]).sorted { $0.key < $1.key }
                    ForEach(plats.indices, id: \.self) { i in
                        let k = plats[i].key, n = plats[i].value.last ?? 0
                        HStack(spacing: Space.s) {
                            Text(CFmt.platform(k)).font(Type_.callout).foregroundStyle(Palette.text2).frame(width: 84, alignment: .leading)
                            ClipsBarH(fraction: (d.total ?? 0) > 0 ? Double(n) / Double(d.total ?? 1) : 0, color: ClipsColors.platform(k), height: 8)
                            Text(CFmt.full(n)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text).frame(width: 70, alignment: .trailing)
                        }
                    }
                }
                Card {
                    Text("Most views gained, last \(range)").font(Type_.headline).foregroundStyle(Palette.text)
                    if (d.top ?? []).isEmpty { EmptyNote(text: "No new views in this range yet.") }
                    ForEach(Array((d.top ?? []).enumerated()), id: \.offset) { _, t in
                        let row = HStack(spacing: Space.m) {
                            ClipThumb(store: store, clipId: t.clip_id ?? 0, width: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title ?? "").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(CFmt.platform(t.platform)).font(Type_.micro).foregroundStyle(ClipsColors.platform(t.platform))
                                    Text("posted \(CFmt.ago(t.posted_at))").font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("+\(CFmt.full(t.gain))").font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                                Text("\(CFmt.full(t.views)) total").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                        }
                        if let s = t.url, let u = URL(string: s) { Link(destination: u) { row }.buttonStyle(.plain) } else { row }
                    }
                }
            } else if error == nil { LoadingBlock(height: 260) }
        }
        .onAppear { if d == nil { d = store.known(ClipsStore.viewsPath(range)) } }
        .task(id: range) {
            if let k: CViews = store.known(ClipsStore.viewsPath(range)) { d = k }
            do { let v = try await store.views(range); withAnimation(Motion.standard) { d = v }; error = nil }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func points(_ d: CViews) -> [P] {
        var out = d.series.map { P(id: "all\($0.t)", t: Date(timeIntervalSince1970: $0.t), v: $0.v, series: "All") }
        if split {
            for (k, vals) in (d.platforms ?? [:]) {
                for (i, v) in vals.enumerated() where i < d.series.count {
                    out.append(P(id: "\(k)\(i)", t: Date(timeIntervalSince1970: d.series[i].t), v: v, series: CFmt.platform(k)))
                }
            }
        }
        return out
    }

    @ViewBuilder private func chart(_ d: CViews) -> some View {
        if d.series.count > 1 {
            let pts = points(d)
            Chart(pts) { p in
                if p.series == "All" {
                    AreaMark(x: .value("Time", p.t), y: .value("Views", p.v))
                        .foregroundStyle(LinearGradient(colors: [accent.opacity(0.3), accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                }
                LineMark(x: .value("Time", p.t), y: .value("Views", p.v), series: .value("Series", p.series))
                    .foregroundStyle(p.series == "All" ? accent : seriesColor(p.series))
                    .lineStyle(StrokeStyle(lineWidth: p.series == "All" ? 2 : 1.5))
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel().foregroundStyle(Palette.text3) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.line); AxisValueLabel().foregroundStyle(Palette.text3) } }
            .frame(height: 200)
        } else {
            EmptyNote(text: "Not enough data yet.")
        }
    }

    private func seriesColor(_ name: String) -> Color {
        switch name {
        case "YouTube": return ClipsColors.platform("youtube")
        case "Instagram": return ClipsColors.platform("instagram")
        case "Facebook": return ClipsColors.platform("facebook")
        default: return Palette.text3
        }
    }
}

// MARK: posted

struct InsightPosted: View {
    @ObservedObject var store: ClipsStore
    @AppStorage("clips.insPRange") private var range = "7d"
    @State private var plat = "all"
    @State private var sort = "new"
    @State private var d: CPosted?
    @State private var error: String?

    private struct Bar: Identifiable { let id: String; let t: Date; let n: Int; let plat: String }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Picker("Range", selection: $range) {
                Text("24h").tag("24h"); Text("7 days").tag("7d"); Text("30 days").tag("30d"); Text("All").tag("all")
            }
            .pickerStyle(.segmented)
            if let error { Banner(tone: .bad, text: error) }
            if let d { content(d) } else if error == nil { LoadingBlock(height: 260) }
        }
        .onAppear { if d == nil { d = store.known(ClipsStore.postedPath(range)) } }
        .task(id: range) {
            if let k: CPosted = store.known(ClipsStore.postedPath(range)) { d = k }
            do { let v = try await store.posted(range); withAnimation(Motion.standard) { d = v }; error = nil }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func totals(_ d: CPosted) -> CPosted.Totals {
        if plat != "all" { return d.platforms?[plat] ?? CPosted.Totals(count: 0, views: 0, likes: 0, comments: 0) }
        var c = 0, v = 0, l = 0, m = 0
        for t in (d.platforms ?? [:]).values { c += t.count ?? 0; v += t.views ?? 0; l += t.likes ?? 0; m += t.comments ?? 0 }
        return CPosted.Totals(count: c, views: v, likes: l, comments: m)
    }

    private func list(_ d: CPosted) -> [CPosted.Post] {
        let l = d.posts.filter { plat == "all" || $0.platform == plat }
        switch sort {
        case "views": return l.sorted { ($0.views ?? 0) > ($1.views ?? 0) }
        case "likes": return l.sorted { ($0.likes ?? 0) > ($1.likes ?? 0) }
        case "comments": return l.sorted { ($0.comments ?? 0) > ($1.comments ?? 0) }
        case "long": return l.sorted { ($0.duration ?? 0) > ($1.duration ?? 0) }
        default: return l.sorted { ($0.posted_at ?? 0) > ($1.posted_at ?? 0) }
        }
    }

    private func bars(_ d: CPosted) -> [Bar] {
        var out: [Bar] = []
        for day in d.days ?? [] {
            let t = Date(timeIntervalSince1970: day.t)
            out.append(Bar(id: "y\(day.t)", t: t, n: day.youtube ?? 0, plat: "YouTube"))
            out.append(Bar(id: "i\(day.t)", t: t, n: day.instagram ?? 0, plat: "Instagram"))
            out.append(Bar(id: "f\(day.t)", t: t, n: day.facebook ?? 0, plat: "Facebook"))
        }
        return out
    }

    @ViewBuilder private func content(_ d: CPosted) -> some View {
        let all = totals(CPosted(posts: d.posts, platforms: d.platforms, days: d.days))
        Picker("Platform", selection: $plat) {
            Text("All").tag("all")
            ForEach(["youtube", "instagram", "facebook"], id: \.self) { k in
                Text("\(CFmt.platform(k)) \(d.platforms?[k]?.count ?? 0)").tag(k)
            }
        }
        .pickerStyle(.segmented)
        ClipsKPIRow(items: [("Posts", CFmt.full(all.count)), ("Views", CFmt.full(all.views)), ("Likes", CFmt.full(all.likes)), ("Comments", CFmt.full(all.comments))])
        Card {
            Text("Posts per day, last 14 days").font(Type_.headline).foregroundStyle(Palette.text)
            Chart(bars(d)) { b in
                BarMark(x: .value("Day", b.t, unit: .day), y: .value("Posts", b.n))
                    .foregroundStyle(by: .value("Platform", b.plat))
                    .cornerRadius(3)
            }
            .chartForegroundStyleScale(["YouTube": ClipsColors.platform("youtube"), "Instagram": ClipsColors.platform("instagram"),
                                        "Facebook": ClipsColors.platform("facebook")])
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.day()).foregroundStyle(Palette.text3) } }
            .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(Palette.line); AxisValueLabel().foregroundStyle(Palette.text3) } }
            .frame(height: 170)
        }
        let posts = list(d)
        Card {
            HStack {
                Text("\(posts.count) post\(posts.count == 1 ? "" : "s")").font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                Picker("Sort", selection: $sort) {
                    Text("Newest").tag("new"); Text("Most views").tag("views"); Text("Most likes").tag("likes")
                    Text("Most comments").tag("comments"); Text("Longest").tag("long")
                }
                .pickerStyle(.menu)
            }
            if posts.isEmpty { EmptyNote(text: "Nothing posted here in this range.") }
            ForEach(posts.prefix(150)) { p in
                HStack(alignment: .top, spacing: Space.m) {
                    ClipThumb(store: store, clipId: p.clip_id ?? 0, width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.title ?? "").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                        HStack(spacing: 6) {
                            Text(CFmt.platform(p.platform)).font(Type_.micro).foregroundStyle(ClipsColors.platform(p.platform))
                            Text("\(CFmt.ago(p.posted_at)) · \(p.duration.map { "\(Int($0.rounded()))s" } ?? "-")").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        Text("\(p.views == nil ? "-" : CFmt.full(p.views)) views · \(p.likes == nil ? "-" : CFmt.full(p.likes)) likes · \(p.comments == nil ? "-" : CFmt.full(p.comments)) comments")
                            .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let s = p.url, let u = URL(string: s) {
                        Link(destination: u) { Text("Open").font(Type_.caption.weight(.semibold)) }
                    }
                }
            }
        }
    }
}

// MARK: earnings / paid

struct InsightEarnings: View {
    @ObservedObject var store: ClipsStore
    let paid: Bool
    @State private var d: CEarnings?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let error { Banner(tone: .bad, text: error) }
            if let d {
                if paid {
                    let list = d.earnings.filter { $0.kind == "actual" }
                    ClipsKPIRow(items: [("Paid out", CFmt.money(list.reduce(0) { $0 + ($1.amount ?? 0) })), ("Payouts logged", "\(list.count)")])
                    Card {
                        Text("Payouts").font(Type_.headline).foregroundStyle(Palette.text)
                        if list.isEmpty { EmptyNote(text: "No payouts logged yet. They show up here once a campaign pays.") }
                        ForEach(list) { e in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.campaign ?? e.source ?? "Payout").font(Type_.callout).foregroundStyle(Palette.text)
                                    Text([CFmt.when(e.at), e.note ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                                Spacer()
                                Text(CFmt.money(e.amount)).font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                            }
                        }
                    }
                } else {
                    ClipsKPIRow(items: [("Estimated", CFmt.money(d.campaigns.reduce(0) { $0 + ($1.estimate ?? 0) })),
                                        ("Campaigns", "\(d.campaigns.count)"),
                                        ("Campaign views", CFmt.full(d.campaigns.reduce(0) { $0 + ($1.views ?? 0) }))])
                    Card {
                        Text("By campaign").font(Type_.headline).foregroundStyle(Palette.text)
                        if d.campaigns.isEmpty { EmptyNote(text: "No campaigns yet. Paste one on the Campaigns page; its estimate here is views times the campaign's rate.") }
                        ForEach(d.campaigns) { c in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name ?? "Campaign").font(Type_.callout).foregroundStyle(Palette.text)
                                    Text("\(c.marketplace ?? "") · \(c.cpm.map { "$\(ClipsNum.s($0)) per 1k views" } ?? "rate unknown") · \(c.status ?? "")")
                                        .font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(CFmt.money(c.estimate)).font(Type_.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Palette.text)
                                    Text("\(CFmt.full(c.views)) views").font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                            }
                        }
                    }
                }
            } else if error == nil { LoadingBlock(height: 200) }
        }
        .onAppear { if d == nil { d = store.known("api/insights/earnings") } }
        .task {
            do { let v = try await store.earnings(); withAnimation(Motion.standard) { d = v } }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

enum ClipsNum {
    /// 2 -> "2", 2.5 -> "2.5"
    static func s(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
}

// MARK: pipeline lists

struct InsightSources: View {
    @ObservedObject var store: ClipsStore
    @State private var items: [CSource]?
    @State private var error: String?
    private let steps = ["queued", "fetched", "transcribed", "selected"]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let error { Banner(tone: .bad, text: error) }
            if let items {
                let lanes = laneCounts(items)
                Card {
                    Text("The mix right now").font(Type_.headline).foregroundStyle(Palette.text)
                    GeometryReader { g in
                        HStack(spacing: 2) {
                            ForEach(lanes.indices, id: \.self) { i in
                                Rectangle().fill(ClipsColors.lane(lanes[i].0))
                                    .frame(width: max(2, g.size.width * Double(lanes[i].1) / Double(max(1, items.count)) - 2))
                            }
                        }
                    }
                    .frame(height: 10).clipShape(Capsule())
                    FlowLayout(spacing: 8) {
                        ForEach(lanes.indices, id: \.self) { i in
                            HStack(spacing: 4) {
                                Circle().fill(ClipsColors.lane(lanes[i].0)).frame(width: 7, height: 7)
                                Text("\(lanes[i].0) \(lanes[i].1)").font(Type_.caption).foregroundStyle(Palette.text2)
                            }
                        }
                    }
                }
                Card {
                    Text("\(items.count) source\(items.count == 1 ? "" : "s"), next first").font(Type_.headline).foregroundStyle(Palette.text)
                    if items.isEmpty { EmptyNote(text: "Nothing in progress: the queue is full, or the pipeline is paused.") }
                    ForEach(items) { s in
                        let row = VStack(alignment: .leading, spacing: 4) {
                            Text(s.title ?? "").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                            HStack(spacing: 6) {
                                Text(s.lane ?? "").font(Type_.micro).foregroundStyle(ClipsColors.lane(s.lane))
                                Text("added \(CFmt.ago(s.at))\(s.views.map { " · \(CFmt.n($0)) views" } ?? "")").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            HStack(spacing: 4) {
                                let at = steps.firstIndex(of: s.status ?? "") ?? -1
                                ForEach(steps.indices, id: \.self) { j in
                                    Capsule().fill(j <= at ? Palette.ok : Palette.surface3).frame(width: 18, height: 4)
                                }
                                Text(s.status ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let u = s.url.flatMap({ URL(string: $0) }) { Link(destination: u) { row }.buttonStyle(.plain) } else { row }
                    }
                }
            } else if error == nil { LoadingBlock(height: 200) }
        }
        .onAppear { if items == nil { items = store.knownPipeline("sources") } }
        .task {
            do { let v = try await store.pipeline("sources"); withAnimation(Motion.standard) { items = v } }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func laneCounts(_ items: [CSource]) -> [(String, Int)] {
        var n: [String: Int] = [:]
        for s in items { n[s.lane ?? "other", default: 0] += 1 }
        return n.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }
}

struct InsightRendering: View {
    @ObservedObject var store: ClipsStore
    @State private var items: [CSource]?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let error { Banner(tone: .bad, text: error) }
            if let items {
                Card {
                    Text("\(items.count) clip\(items.count == 1 ? "" : "s") waiting to render or rendering").font(Type_.headline).foregroundStyle(Palette.text)
                    if items.isEmpty { EmptyNote(text: "Nothing rendering right now.") }
                    ForEach(items) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title ?? "Clip \(c.id)").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                            Text("from \(String((c.source ?? "").prefix(70)))\(c.status_note.map { " · " + String($0.prefix(80)) } ?? "")")
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                    Text("A clip takes about 3-5 minutes: cut, framing, captions, sound, then the quality check.").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            } else if error == nil { LoadingBlock(height: 160) }
        }
        .onAppear { if items == nil { items = store.knownPipeline("rendering") } }
        .task {
            do { let v = try await store.pipeline("rendering"); withAnimation(Motion.standard) { items = v } }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

struct InsightScheduled: View {
    @ObservedObject var store: ClipsStore
    @State private var items: [CSource]?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let error { Banner(tone: .bad, text: error) }
            if let items {
                ClipsKPIRow(items: [("In the queue", "\(items.count)"), ("Next post", items.first(where: { $0.at != nil }).map { CFmt.slot($0.at) } ?? "-")])
                Card {
                    Text("Posting order").font(Type_.headline).foregroundStyle(Palette.text)
                    if items.isEmpty { EmptyNote(text: "The queue is empty.") }
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
                        HStack(spacing: Space.m) {
                            ClipThumb(store: store, clipId: c.id, width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(i + 1). \(c.title ?? "")").font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                                Text("\(c.at.map { CFmt.slot($0) } ?? "no slot yet")\(c.duration.map { " · \(Int($0.rounded()))s" } ?? "")")
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                        }
                    }
                }
            } else if error == nil { LoadingBlock(height: 160) }
        }
        .onAppear { if items == nil { items = store.knownPipeline("scheduled") } }
        .task {
            do { let v = try await store.pipeline("scheduled"); withAnimation(Motion.standard) { items = v } }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

struct InsightClips: View {
    @ObservedObject var store: ClipsStore
    @State private var d: CClipsMade?
    @State private var error: String?

    private struct Bar: Identifiable { let id: String; let t: Date; let n: Int; let kind: String }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let error { Banner(tone: .bad, text: error) }
            if let d {
                let total = d.days.reduce(0) { $0 + ($1.posted ?? 0) + ($1.review ?? 0) + ($1.rejected ?? 0) + ($1.other ?? 0) }
                let kept = d.kept ?? 0, rej = d.rejected ?? 0
                let keep = kept + rej > 0 ? Int((Double(kept) / Double(kept + rej) * 100).rounded()) : 0
                ClipsKPIRow(items: [("Clips made", "\(total)"), ("You kept", "\(kept)"), ("You rejected", "\(rej)"), ("Keep rate", "\(keep)%")])
                Card {
                    Text("Per day, by what happened to them").font(Type_.headline).foregroundStyle(Palette.text)
                    Chart(bars(d)) { b in
                        BarMark(x: .value("Day", b.t, unit: .day), y: .value("Clips", b.n))
                            .foregroundStyle(by: .value("Outcome", b.kind)).cornerRadius(3)
                    }
                    .chartForegroundStyleScale(["Approved / posted": Palette.ok, "In review": Palette.info, "Rejected": Palette.bad,
                                                "Held / dropped": Color(hex: 0x6F6560)])
                    .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated)).foregroundStyle(Palette.text3) } }
                    .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(Palette.line); AxisValueLabel().foregroundStyle(Palette.text3) } }
                    .frame(height: 180)
                }
                Card {
                    Text("Keep rate").font(Type_.headline).foregroundStyle(Palette.text)
                    ClipsBarH(fraction: Double(keep) / 100, color: Palette.ok, height: 10)
                    Text("Every verdict teaches the picker; see What it learned under More.").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            } else if error == nil { LoadingBlock(height: 220) }
        }
        .onAppear { if d == nil { d = store.known(ClipsStore.pipelinePath("clips")) } }
        .task {
            do { let v = try await store.clipsMade(); withAnimation(Motion.standard) { d = v } }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func bars(_ d: CClipsMade) -> [Bar] {
        var out: [Bar] = []
        for day in d.days {
            let t = Date(timeIntervalSince1970: day.t)
            out.append(Bar(id: "p\(day.t)", t: t, n: day.posted ?? 0, kind: "Approved / posted"))
            out.append(Bar(id: "r\(day.t)", t: t, n: day.review ?? 0, kind: "In review"))
            out.append(Bar(id: "x\(day.t)", t: t, n: day.rejected ?? 0, kind: "Rejected"))
            out.append(Bar(id: "o\(day.t)", t: t, n: day.other ?? 0, kind: "Held / dropped"))
        }
        return out
    }
}
