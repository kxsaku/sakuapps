import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A photo or video from the library, copied to a temporary file in its original format (HEIC stays HEIC).
struct PickedFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
        FileRepresentation(importedContentType: .item) { try copy($0.file) }
    }
    /// A dragged or pasted item, copied out before the provider's temporary file goes away.
    static func fromProvider(_ p: NSItemProvider) async -> URL? {
        let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true })
            ?? p.registeredTypeIdentifiers.first ?? UTType.data.identifier
        return await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else { cont.resume(returning: nil); return }
                cont.resume(returning: (try? PickedFile.copy(url))?.url)
            }
        }
    }

    /// A pasted picture gets a findable, timestamped name (the website does the same for "image.png").
    static func screenshot(_ img: UIImage) -> URL? {
        guard let data = img.pngData() else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("send-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let u = dir.appendingPathComponent("Screenshot \(f.string(from: Date())).png")
            try data.write(to: u)
            return u
        } catch { return nil }
    }

    static func copy(_ src: URL) throws -> PickedFile {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("send-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(src.lastPathComponent)
        try FileManager.default.copyItem(at: src, to: dest)
        return PickedFile(url: dest)
    }
}

struct StagedFile: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var thumb: UIImage?
    var name: String { url.lastPathComponent }
    var size: Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
}

struct Composer: View {
    @ObservedObject var store: TunnelStore
    let chatId: Int
    @Environment(\.appAccent) private var accent
    @State private var text = ""
    @State private var staged: [StagedFile] = []
    @State private var sending = false
    @State private var photosOpen = false
    @State private var photoPicks: [PhotosPickerItem] = []
    @State private var filesOpen = false
    @State private var cameraOpen = false
    @State private var loadingPicks = false
    @StateObject private var recorder = VoiceRecorder()
    @FocusState private var focused: Bool

    private var features: TFeatures? { store.settings?.features }
    private var canSend: Bool { !sending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !staged.isEmpty) }

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Palette.line)
            if let ups = store.uploads[chatId], !ups.isEmpty { uploadRows(ups) }
            if !staged.isEmpty || loadingPicks { stagedRow }
            if recorder.recording { recordingBar } else { inputRow }
        }
        .background(Palette.surface1)
        .animation(Motion.standard, value: staged)
        .animation(Motion.standard, value: recorder.recording)
        .photosPicker(isPresented: $photosOpen, selection: $photoPicks, maxSelectionCount: 30,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .onChange(of: photoPicks) { _, picks in loadPicks(picks) }
        .fileImporter(isPresented: $filesOpen, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importFiles(urls) }
        }
        .fullScreenCover(isPresented: $cameraOpen) {
            CameraPicker { url in
                cameraOpen = false
                if let url { stage([url]) }
            }
            .ignoresSafeArea()
        }
        .task { if store.settings == nil { await store.loadSettings() } }
        .onChange(of: chatId) { _, _ in staged = [] }
        .onChange(of: store.incoming[chatId]?.count ?? 0) { _, n in
            guard n > 0, let urls = store.incoming[chatId] else { return }
            store.incoming[chatId] = nil
            stage(urls)
        }
        .onReceive(recorder.$error) { e in if let e { store.toaster.show(e, tone: .bad) } }
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            Menu {
                Button { photosOpen = true } label: { Label("Photos and videos", systemImage: "photo.on.rectangle") }
                if features?.camera != false, UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { cameraOpen = true } label: { Label("Camera", systemImage: "camera") }
                }
                Button { filesOpen = true } label: { Label("Files", systemImage: "folder") }
                Button(action: paste) { Label("Paste", systemImage: "doc.on.clipboard") }
                if features?.clipboard_sync != false, staged.isEmpty,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Divider()
                    Button { store.pushClipboard(text) } label: {
                        Label("Send to every device's clipboard", systemImage: "laptopcomputer.and.iphone")
                    }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.text)
                    .frame(width: 40, height: 40).background(Palette.surface3, in: Circle())
            }
            .accessibilityLabel("Attach")

            TextField("", text: $text, prompt: Text(staged.isEmpty ? "Message" : "Add a caption").foregroundColor(Palette.text3),
                      axis: .vertical)
                .lineLimit(1...7)
                .font(Type_.body).foregroundStyle(Palette.text)
                .focused($focused)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            if text.isEmpty && staged.isEmpty && features?.voice != false {
                Button { Task { await recorder.start() } } label: {
                    Image(systemName: "mic").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.text)
                        .frame(width: 40, height: 40).background(Palette.surface3, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Record a voice note")
            } else {
                Button(action: send) {
                    Group {
                        if sending { ProgressView().tint(Palette.bg) }
                        else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)) }
                    }
                    .foregroundStyle(Palette.bg)
                    .frame(width: 40, height: 40)
                    .background(canSend || sending ? accent : Palette.surface3, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
    }

    private var recordingBar: some View {
        HStack(spacing: Space.m) {
            Button { recorder.cancel() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text)
                    .frame(width: 40, height: 40).background(Palette.surface3, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Discard recording")
            Circle().fill(Palette.bad).frame(width: 8, height: 8)
            Text("Recording \(TTime.duration(recorder.elapsed))").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text)
            Spacer()
            Button {
                if let url = recorder.finish() {
                    Task { _ = await store.send(files: [url], caption: "", to: chatId) }
                }
            } label: {
                Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.bg)
                    .frame(width: 40, height: 40).background(accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Send voice note")
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
    }

    private var stagedRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                ForEach(staged) { f in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let t = f.thumb {
                                Image(uiImage: t).resizable().scaledToFill().frame(width: 64, height: 64).clipped()
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.name).font(Type_.caption).foregroundStyle(Palette.text).lineLimit(2)
                                    Text(Bytes.text(f.size)).font(Type_.micro).foregroundStyle(Palette.text3)
                                }
                                .padding(6).frame(width: 120, height: 64, alignment: .topLeading)
                            }
                        }
                        .background(Palette.surface3)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                        Button { staged.removeAll { $0.id == f.id } } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.text)
                                .frame(width: 20, height: 20).background(Palette.surface1, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(3)
                        .accessibilityLabel("Remove \(f.name)")
                    }
                }
                if loadingPicks { ProgressView().tint(Palette.text3).frame(width: 64, height: 64) }
            }
            .padding(.horizontal, Space.m).padding(.top, Space.s)
        }
        .scrollIndicators(.hidden)
    }

    private func uploadRows(_ ups: [TunnelStore.Upload]) -> some View {
        VStack(spacing: 6) {
            ForEach(ups) { u in
                HStack(spacing: Space.s) {
                    Text(u.name).font(Type_.caption).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    if let f = u.failed {
                        Text(f).font(Type_.caption).foregroundStyle(Palette.bad).lineLimit(1)
                    } else {
                        Text("\(Int(u.progress * 100))%").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                }
                ProgressView(value: u.progress).tint(u.failed == nil ? accent : Palette.bad)
            }
            if ups.contains(where: { $0.failed != nil }) && !sending {
                Button("Dismiss") { store.clearFailedUploads(chatId) }.font(Type_.caption).foregroundStyle(Palette.text2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, Space.l).padding(.top, Space.s)
    }

    private func send() {
        guard canSend else { return }
        let caption = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = staged
        sending = true
        Task {
            if files.isEmpty {
                text = ""
                if !(await store.sendText(caption, to: chatId)) { text = caption }
            } else {
                staged = []; text = ""
                let ok = await store.send(files: files.map(\.url), caption: caption, to: chatId)
                if !ok, let failed = store.uploads[chatId] {
                    let names = Set(failed.map(\.name))
                    staged = files.filter { names.contains($0.name) }
                    if text.isEmpty { text = caption }
                }
            }
            sending = false
        }
    }

    /// Pictures on the clipboard are staged as files; text goes into the box.
    private func paste() {
        let pb = UIPasteboard.general
        if pb.hasImages, let imgs = pb.images, !imgs.isEmpty {
            stage(imgs.compactMap { PickedFile.screenshot($0) })
        } else if let t = pb.string, !t.isEmpty {
            text += t
            focused = true
        } else {
            store.toaster.show("Nothing to paste")
        }
    }

    private func loadPicks(_ picks: [PhotosPickerItem]) {
        guard !picks.isEmpty else { return }
        loadingPicks = true
        Task {
            var urls: [URL] = []
            for p in picks {
                if let f = try? await p.loadTransferable(type: PickedFile.self) { urls.append(f.url) }
                else { store.toaster.show("Couldn't read one of the items from Photos", tone: .bad) }
            }
            photoPicks = []
            loadingPicks = false
            stage(urls)
        }
    }

    private func importFiles(_ urls: [URL]) {
        var out: [URL] = []
        for u in urls {
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if let f = try? PickedFile.copy(u) { out.append(f.url) }
        }
        stage(out)
    }

    private func stage(_ urls: [URL]) {
        for u in urls {
            var f = StagedFile(url: u)
            let type = UTType(filenameExtension: u.pathExtension)
            if type?.conforms(to: .image) == true {
                f.thumb = UIImage(contentsOfFile: u.path)?.preparingThumbnail(of: CGSize(width: 160, height: 160))
            } else if type?.conforms(to: .movie) == true {
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: u))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 160, height: 160)
                if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) { f.thumb = UIImage(cgImage: cg) }
            }
            staged.append(f)
        }
    }
}

// MARK: - Voice notes (m4a, sent as audio/mp4 so the server files it as audio)

@MainActor
final class VoiceRecorder: ObservableObject {
    @Published var recording = false
    @Published var elapsed: Double = 0
    @Published var error: String?
    private var rec: AVAudioRecorder?
    private var timer: Timer?
    private var url: URL?

    func start() async {
        error = nil
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { error = "Microphone access is off for SakuApps (Settings > SakuApps)."; return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try s.setActive(true)
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("send-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let u = dir.appendingPathComponent("voice-\(f.string(from: Date())).m4a")
            let r = try AVAudioRecorder(url: u, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            guard r.record() else { error = "Couldn't start recording."; return }
            rec = r; url = u; elapsed = 0; recording = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.elapsed = self?.rec?.currentTime ?? 0 }
            }
        } catch {
            self.error = "Couldn't start recording (\(error.localizedDescription))."
        }
    }

    func finish() -> URL? {
        timer?.invalidate(); timer = nil
        rec?.stop(); rec = nil
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return url
    }

    func cancel() {
        if let u = finish() { try? FileManager.default.removeItem(at: u) }
        url = nil
    }
}

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
    let done: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        p.videoQuality = .typeHigh
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            var out: URL?
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let stamp = f.string(from: Date())
            if let movie = info[.mediaURL] as? URL {
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("Video \(stamp).\(movie.pathExtension.isEmpty ? "mov" : movie.pathExtension)")
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.copyItem(at: movie, to: dest)) != nil { out = dest }
            } else if let img = info[.originalImage] as? UIImage, let data = img.jpegData(compressionQuality: 0.9) {
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("Photo \(stamp).jpg")
                if (try? data.write(to: dest)) != nil { out = dest }
            }
            parent.done(out)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.done(nil)
        }
    }
}
