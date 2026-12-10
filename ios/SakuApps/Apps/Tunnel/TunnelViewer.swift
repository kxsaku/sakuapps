import AVKit
import SwiftUI

/// Full-screen photos and videos: swipe between them, pinch or double-tap to zoom, videos stream with seeking.
struct TunnelViewer: View {
    @ObservedObject var store: TunnelStore
    let items: [TItem]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var share: ShareTarget?
    @State private var saving = false

    init(store: TunnelStore, items: [TItem], start: Int) {
        self.store = store
        self.items = items
        _index = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    Group {
                        if it.kind == .video { VideoPage(store: store, item: it, active: i == index) }
                        else { PhotoPage(store: store, item: it, active: i == index) }
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) { topBar }
        .sheet(item: $share) { ShareSheet(urls: $0.urls).ignoresSafeArea() }
        .statusBarHidden()
    }

    private var topBar: some View {
        let it = items.indices.contains(index) ? items[index] : nil
        return HStack(spacing: Space.m) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.black.opacity(0.5), in: Circle())
            }
            .accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: 1) {
                Text(it?.filename ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(.white).lineLimit(1)
                if items.count > 1 {
                    Text("\(index + 1) of \(items.count)").font(Type_.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer()
            Button {
                guard let it else { return }
                saving = true
                Task {
                    if let u = await store.original(it) { share = ShareTarget(urls: [u]) }
                    saving = false
                }
            } label: {
                Group {
                    if saving { ProgressView().tint(.white) }
                    else { Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)) }
                }
                .foregroundStyle(.white)
                .frame(width: 40, height: 40).background(.black.opacity(0.5), in: Circle())
            }
            .disabled(saving)
            .accessibilityLabel("Save or share")
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
    }
}

/// Preview first (instant, cached), then the original replaces it when it has downloaded. The original is
/// fetched only for the page on screen, so the device tracker logs one "viewed" per photo actually opened
/// (the website warms neighbours with ?pre=1 for the same reason).
struct PhotoPage: View {
    @ObservedObject var store: TunnelStore
    let item: TItem
    var active = true
    @State private var image: UIImage?
    @State private var full = false

    var body: some View {
        ZoomableImage(image: image)
            .overlay { if image == nil { ProgressView().tint(.white) } }
            .task(id: "\(item.id)|\(active)") {
                if image == nil { image = await store.images.load(item) }
                guard active, !full else { return }
                if let u = await store.original(item, view: true), let f = UIImage(contentsOfFile: u.path) {
                    image = await f.byPreparingForDisplay() ?? f
                    full = true
                }
            }
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage?

    func makeUIView(context: Context) -> UIScrollView {
        let sv = UIScrollView()
        sv.minimumZoomScale = 1
        sv.maximumZoomScale = 6
        sv.showsVerticalScrollIndicator = false
        sv.showsHorizontalScrollIndicator = false
        sv.contentInsetAdjustmentBehavior = .never
        sv.delegate = context.coordinator
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        iv.translatesAutoresizingMaskIntoConstraints = false
        sv.addSubview(iv)
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalTo: sv.frameLayoutGuide.widthAnchor),
            iv.heightAnchor.constraint(equalTo: sv.frameLayoutGuide.heightAnchor),
            iv.leadingAnchor.constraint(equalTo: sv.contentLayoutGuide.leadingAnchor),
            iv.trailingAnchor.constraint(equalTo: sv.contentLayoutGuide.trailingAnchor),
            iv.topAnchor.constraint(equalTo: sv.contentLayoutGuide.topAnchor),
            iv.bottomAnchor.constraint(equalTo: sv.contentLayoutGuide.bottomAnchor),
        ])
        context.coordinator.imageView = iv
        let dbl = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        sv.addGestureRecognizer(dbl)
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let sv = g.view as? UIScrollView else { return }
            if sv.zoomScale > 1 { sv.setZoomScale(1, animated: true); return }
            let p = g.location(in: imageView)
            let s: CGFloat = 2.5
            let size = CGSize(width: sv.bounds.width / s, height: sv.bounds.height / s)
            sv.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

struct VideoPage: View {
    @ObservedObject var store: TunnelStore
    let item: TItem
    let active: Bool
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                MediaThumb(store: store, item: item, maxWidth: UIScreen.main.bounds.width)
            }
        }
        .onAppear(perform: prepare)
        .onChange(of: active) { _, a in
            if a { player?.play() } else { player?.pause() }
        }
        .onDisappear { player?.pause() }
    }

    private func prepare() {
        guard player == nil, !Demo.isOn, let u = store.streamURL(item) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let asset = AVURLAsset(url: u, options: [AVURLAssetHTTPCookiesKey: store.cookies])
        let p = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player = p
        if active { p.play() }
    }
}
