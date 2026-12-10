import SwiftUI

/// Setup: YouTube / Instagram / Facebook connections, Studio keys, trending music, alerts, rules, sign out.
/// Everything here is stored only on the SakuClips server.
struct ClipsSetup: View {
    @ObservedObject var store: ClipsStore
    @State private var acc: CAccounts?
    @State private var st: CJ?
    @State private var mus: CMusic?
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                Text("Connect the accounts once. Everything here is stored only on your own server.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if let error { Banner(tone: .bad, text: error) { Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true)) } }
                if let acc, let st {
                    SectionLabel(text: "YouTube Shorts")
                    ClipsYouTubeCard(store: store, y: acc.youtube, reload: { Task { await load() } })
                    SectionLabel(text: "Instagram Reels")
                    ClipsInstagramCard(store: store, i: acc.instagram, reload: { Task { await load() } })
                    SectionLabel(text: "Facebook Page")
                    ClipsFacebookCard(store: store, f: acc.facebook, scopes: acc.instagram?.scopes ?? [], reload: { Task { await load() } })
                    SectionLabel(text: "Studio keys (free)")
                    ClipsKeysCard(store: store, k: acc.keys, reload: { Task { await load() } })
                    SectionLabel(text: "Trending music")
                    ClipsMusicCard(m: mus)
                    SectionLabel(text: "Alerts")
                    ClipsAlertsCard(store: store, st: st)
                    SectionLabel(text: "Rules")
                    ClipsRulesCard(store: store, st: st)
                    SectionLabel(text: "Session")
                    Button("Sign out", role: .destructive) { Task { await store.signOut() } }.buttonStyle(SecondaryButtonStyle())
                } else if error == nil {
                    LoadingBlock(height: 200)
                    LoadingBlock(height: 200)
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Setup")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            async let a = store.accounts()
            async let s = store.settings()
            let m = try? await store.music()
            let av = try await a
            let sv = try await s
            withAnimation(Motion.standard) { acc = av; st = sv; mus = m }
            error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}

/// Numbered setup steps.
struct ClipsSteps: View {
    let steps: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(steps.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1)").font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text2)
                        .frame(width: 18, height: 18).background(Palette.surface3, in: Circle())
                    Text(LocalizedStringKey(steps[i])).font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: YouTube

struct ClipsYouTubeCard: View {
    @ObservedObject var store: ClipsStore
    let y: CAccounts.YT?
    let reload: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var cid = ""
    @State private var secret = ""
    @State private var back = ""
    @State private var back2 = ""
    @State private var busy = false
    @State private var confirmDis = false

    var body: some View {
        Card {
            if y?.connected == true {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        let t = (y?.channel ?? .null)["title"].str
                        Text("Connected" + (t.isEmpty ? "" : ": " + t)).font(Type_.headline).foregroundStyle(Palette.text)
                        Text("Uploads post publicly via the official API.").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Button("Disconnect") { confirmDis = true }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
                if y?.can_edit != true {
                    Text(LocalizedStringKey("**One more permission needed** to change the descriptions of Shorts that are already posted. Tap **Allow editing**, sign in with the channel's Google account and allow (on \"Google hasn't verified this app\": Advanced, then Go to ... (unsafe)). The browser then lands on a page that won't load; copy that whole address into the box and tap **Finish**. If Google says the scope isn't allowed, add `.../auth/youtube.force-ssl` under Google Auth Platform > Data Access first."))
                        .font(Type_.caption).foregroundStyle(Palette.text2)
                        .padding(Space.s).background(Palette.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    Button("Allow editing") {
                        Task { if let u = await store.youtubeReauthURL() { openURL(u) } }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    HStack {
                        ClipsField(placeholder: "http://127.0.0.1:8765/?code=...", text: $back2, keyboard: .URL)
                        Button("Finish") {
                            run {
                                if await store.accountAction("youtube", "finish", ["url": back2]) != nil {
                                    store.toaster.show("YouTube can now edit posted Shorts. Their descriptions update within 15 minutes.", tone: .ok); reload()
                                }
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy || back2.isEmpty)
                    }
                }
            } else {
                ClipsSteps(steps: [
                    "At **console.cloud.google.com**, pick your project in the top bar (or create one). Open **Menu > APIs & Services > Library**, search **YouTube Data API v3**, open it, tap **Enable**.",
                    "Open **Menu > Google Auth Platform > Overview** and tap **Get started**. App information: any app name and your email, **Next**. Audience: **External**, **Next**. Contact information: your email, **Next**. Finish: tick **I agree to the Google API Services: User Data Policy**, **Continue**, **Create**.",
                    "**Branding** (left menu), App domain section: Application home page `https://rentry.co/sakuclips`, privacy policy link `https://rentry.co/sakuclips-privacy`, terms of service link `https://rentry.co/sakuclips-terms`. Authorized domains: **Add domain** `rentry.co` (remove any other domain listed there). Leave App logo empty (a logo forces Google's review). **Save**.",
                    "**Data Access** (left menu): **Add or remove scopes**, filter for `youtube`, tick `.../auth/youtube.upload` and `.../auth/youtube.readonly`, tap **Update**, then **Save**.",
                    "**Audience** (left menu): under Publishing status tap **Publish app** and confirm, so it reads **In production**. Left in Testing, Google signs the app out every 7 days. No verification needed for your own channel.",
                    "**Clients** (left menu): **Create client**, Application type **Desktop app**, any name, **Create**. Copy the **Client ID** and **Client secret** into the boxes below right away: Google shows the secret only this once (Download JSON keeps a copy).",
                    "Tap **Connect** here and sign in with the Google account that owns the channel (pick the channel if asked). On \"Google hasn't verified this app\" tap **Advanced**, then **Go to ... (unsafe)**, and allow. The browser then lands on a page that won't load at `\(y?.redirect ?? "")`; that's expected. Copy that whole address into the last box and tap **Finish**.",
                ])
                ClipsLabeled(label: "Client ID") { ClipsField(placeholder: "", text: $cid, keyboard: .URL) }
                ClipsLabeled(label: "Client secret") { ClipsField(placeholder: "", text: $secret, secure: true) }
                Button("Connect") {
                    run {
                        if let r = await store.accountAction("youtube", "creds", ["client_id": cid, "client_secret": secret]),
                           let u = URL(string: r["auth_url"].str) { openURL(u) }
                    }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(busy || cid.isEmpty || secret.isEmpty)
                ClipsLabeled(label: "Address the browser ended on") {
                    HStack {
                        ClipsField(placeholder: "http://127.0.0.1:8765/?code=...", text: $back, keyboard: .URL)
                        Button("Finish") {
                            run {
                                if let r = await store.accountAction("youtube", "finish", ["url": back]) {
                                    store.toaster.show("Connected " + r["channel"]["title"].str, tone: .ok); reload()
                                }
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy || back.isEmpty)
                    }
                }
            }
        }
        .confirmationDialog("Disconnect YouTube?", isPresented: $confirmDis, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { run { if await store.accountAction("youtube", "disconnect") != nil { reload() } } }
        } message: { Text("Nothing posts to YouTube until you connect it again.") }
    }

    private func run(_ f: @escaping () async -> Void) {
        busy = true
        Task { await f(); busy = false }
    }
}

// MARK: Instagram

struct ClipsInstagramCard: View {
    @ObservedObject var store: ClipsStore
    let i: CAccounts.IG?
    let reload: () -> Void
    @State private var app = ""
    @State private var secret = ""
    @State private var token = ""
    @State private var busy = false
    @State private var confirmDis = false

    private var scopes: String { (i?.scopes ?? []).map { "`\($0)`" }.joined(separator: " ") }

    var body: some View {
        Card {
            if i?.connected == true {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Connected: @\(i?.username ?? "")").font(Type_.headline).foregroundStyle(Palette.text)
                        Text("Page: \(i?.page ?? ""). Reels publish via the official API, campaign clips with the paid-partnership label.")
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                }
                HStack {
                    Button("Test") {
                        run {
                            if let r = await store.accountAction("instagram", "test") {
                                let q = r["quota"]
                                store.toaster.show("Token \(r["token"]["valid"].truthy ? "valid" : "INVALID") · \(q[0].int ?? 0)/\(q[1].int ?? 50) posts used",
                                                   tone: r["token"]["valid"].truthy ? .ok : .bad)
                            }
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy)
                    Button("Disconnect") { confirmDis = true }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
            } else {
                ClipsSteps(steps: [
                    "In the Instagram app: **Settings > Account type and tools > Switch to professional account** (Creator or Business). Then link it to a Facebook Page you manage: on Facebook, open the Page, **Settings > Linked accounts > Instagram > Connect account**.",
                    "At **developers.facebook.com/apps** tap **Create App**. Connect a business: skip it for now and tap **Next**. Use case: **Other**, **Next**. App type: **Business**, **Next**. App details: any name and your email, then create the app.",
                    "On the app dashboard, scroll to **Instagram**, tap **Set up**, then choose **API setup with Facebook login** (not the Instagram-login one). Leave the app in Development mode.",
                    "In **App settings > Basic** copy the **App ID** and the **App secret** (tap Show) into the boxes below.",
                    "Open **developers.facebook.com/tools/explorer**. Meta App: your app. User or Page: **Get User Access Token**. Add the permissions \(scopes), tap **Generate Access Token**, and in the popup allow your Page and your Instagram account. Copy the token into the third box below and tap **Connect**; it is swapped for a Page token that doesn't expire.",
                    "**After the first Reel posts, open it from a different Instagram account.** If others can't see it, the app has to be switched to Live, which needs Business Verification (App settings).",
                ])
                ClipsLabeled(label: "App ID") { ClipsField(placeholder: "", text: $app, keyboard: .numberPad) }
                ClipsLabeled(label: "App secret") { ClipsField(placeholder: "", text: $secret, secure: true) }
                ClipsLabeled(label: "User token from the Explorer") { ClipsField(placeholder: "", text: $token, secure: true) }
                Button("Connect") {
                    run {
                        if let r = await store.accountAction("instagram", "connect", ["app_id": app, "app_secret": secret, "user_token": token]) {
                            store.toaster.show("Connected @" + r["username"].str, tone: .ok); reload()
                        }
                    }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(busy || token.isEmpty)
            }
        }
        .confirmationDialog("Disconnect Instagram?", isPresented: $confirmDis, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { run { if await store.accountAction("instagram", "disconnect") != nil { reload() } } }
        } message: { Text("Nothing posts to Instagram until you connect it again.") }
    }

    private func run(_ f: @escaping () async -> Void) {
        busy = true
        Task { await f(); busy = false }
    }
}

// MARK: Facebook

struct ClipsFacebookCard: View {
    @ObservedObject var store: ClipsStore
    let f: CAccounts.FB?
    let scopes: [String]
    let reload: () -> Void
    @State private var token = ""
    @State private var busy = false

    private func code(_ s: [String]) -> String { s.map { "`\($0)`" }.joined(separator: " ") }

    var body: some View {
        Card {
            if f?.connected == true {
                Text("Connected: \(f?.page ?? "your Page")").font(Type_.headline).foregroundStyle(Palette.text)
                Text("Clips post as Facebook Reels, Studio videos as Facebook videos. The first post: open it logged out to confirm others can see it.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                Text(LocalizedStringKey("**Renew the token** (needed once so Reel plays can be read): at **developers.facebook.com/tools/explorer** pick your app, **Get User Access Token**, add \(code(scopes + ["read_insights"])), **Generate Access Token**, allow your Page and Instagram account, then paste the token here."))
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                tokenRow
            } else if f?.instagram_connected != true {
                Text("Connect Instagram first: Facebook uses the same Meta app and Page.").font(Type_.caption).foregroundStyle(Palette.text3)
            } else {
                Text(LocalizedStringKey("Facebook uses the same Meta app and Page as Instagram. It needs one more permission: `pages_manage_posts`."))
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                ClipsSteps(steps: [
                    "Open **developers.facebook.com/tools/explorer**, pick your app, **Get User Access Token**, add \(code(scopes)), **Generate Access Token**, allow your Page and Instagram account.",
                    "Paste the token here and tap **Reconnect**. Instagram keeps working; Facebook switches on.",
                ])
                tokenRow
                if let miss = f?.missing, !miss.isEmpty {
                    Text(LocalizedStringKey("Missing now: " + code(miss))).font(Type_.caption).foregroundStyle(Palette.warn)
                }
            }
        }
    }

    private var tokenRow: some View {
        HStack {
            ClipsField(placeholder: "User token from the Explorer", text: $token, secure: true)
            Button("Reconnect") {
                busy = true
                Task {
                    if await store.accountAction("instagram", "connect", ["user_token": token]) != nil {
                        token = ""; store.toaster.show("Reconnected", tone: .ok); reload()
                    }
                    busy = false
                }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy || token.isEmpty)
        }
    }
}

// MARK: Studio keys

struct ClipsKeysCard: View {
    @ObservedObject var store: ClipsStore
    let k: CAccounts.Keys?
    let reload: () -> Void
    @State private var acct = ""
    @State private var tok = ""
    @State private var pexels = ""
    @State private var pixabay = ""
    @State private var busy = false
    @State private var seeded = false

    var body: some View {
        Card {
            Text("All free, no card." + (k?.cloudflare == true ? "" : " Without Cloudflare the Studio draws AI pictures on the server itself: slower (about 30 s each) and a step lower in quality."))
                .font(Type_.callout).foregroundStyle(Palette.text2)
            key("Cloudflare AI pictures", k?.cloudflare == true, optional: false,
                "FLUX pictures, about 170 a day free (about 2-4 long videos). **dash.cloudflare.com** (your existing login) > the account > copy the **Account ID** (right side of the account home, or in the address bar). Then **My Profile > API Tokens > Create Token > Workers AI** template > Continue > Create, copy the token.")
            ClipsField(placeholder: "Account ID", text: $acct, keyboard: .URL)
            ClipsField(placeholder: "API token", text: $tok, secure: true)
            Divider().overlay(Palette.line)
            key("Pexels", k?.pexels == true, optional: true, "Modern stock video for real-footage videos. **pexels.com/api** > sign up > Your API key.")
            ClipsField(placeholder: "Pexels API key", text: $pexels, secure: true)
            Divider().overlay(Palette.line)
            key("Pixabay", k?.pixabay == true, optional: true, "More stock video. **pixabay.com/api/docs** > sign up, the key is shown on that page.")
            ClipsField(placeholder: "Pixabay API key", text: $pixabay, secure: true)
            Button("Save and test") {
                busy = true
                Task {
                    if let r = await store.saveKeys(["cloudflare_account": acct, "cloudflare_token": tok, "pexels": pexels, "pixabay": pixabay]) {
                        let ok = ["cloudflare", "pexels", "pixabay"].filter { r[$0].truthy }.map { $0.prefix(1).uppercased() + String($0.dropFirst()) }
                        store.toaster.show(ok.isEmpty ? "Nothing to save" : ok.joined(separator: ", ") + " saved and working", tone: ok.isEmpty ? .neutral : .ok)
                        tok = ""; pexels = ""; pixabay = ""
                        reload()
                    }
                    busy = false
                }
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(busy)
        }
        .onAppear { if !seeded { acct = k?.cloudflare_account ?? ""; seeded = true } }
    }

    private func key(_ name: String, _ on: Bool, optional: Bool, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(name).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Pill(text: on ? "Connected" : (optional ? "Optional" : "Not set"), tone: on ? .ok : .neutral)
            }
            Text(LocalizedStringKey(hint)).font(Type_.caption).foregroundStyle(Palette.text3)
        }
    }
}

// MARK: Music

struct ClipsMusicCard: View {
    let m: CMusic?
    @State private var open = false
    var body: some View {
        Card {
            let songs = m?.songs ?? []
            Text("\(songs.count) songs ready").font(Type_.headline).foregroundStyle(Palette.text)
            Text("From Spotify's phonk and Viral Hits charts, refreshed every 6 hours\(m?.refreshed.map { ", last " + CFmt.ago($0) } ?? ""). Each clip gets one, its drop timed to the big moment.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            if !songs.isEmpty {
                DisclosureGroup(isExpanded: $open) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(songs) { s in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title ?? "").font(Type_.callout).foregroundStyle(Palette.text)
                                    Text(s.artist ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                                    Text((s.lists ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) #\($0.value.str)" }.joined(separator: ", "))
                                        .font(.system(size: 10)).foregroundStyle(Palette.text3)
                                }
                                Spacer()
                                Text("\(s.used ?? 0)").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: { Text("See the songs").font(Type_.caption).foregroundStyle(Palette.text3) }
            }
        }
    }
}

// MARK: Alerts

/// Phone pushes go through the self-hosted ntfy server into SakuApps notifications (server default since Dec 10 2026);
/// Bark keys stay as the fallback the server switches back to. Discord gets the daily report and failures.
struct ClipsAlertsCard: View {
    @ObservedObject var store: ClipsStore
    let st: CJ
    @State private var dw = ""
    @State private var bk = ""
    @State private var seeded = false
    @State private var busy = false
    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text("Phone").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Pill(text: "SakuApps notifications", tone: .ok)
            }
            Text("Pushes (clips to approve, failures, strikes) arrive as SakuApps notifications through your ntfy server. They are held outside your alert hours (Rules) unless urgent.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
            ClipsLabeled(label: "Discord webhook (daily report, failures)") { ClipsField(placeholder: "", text: $dw, keyboard: .URL) }
            ClipsLabeled(label: "Bark device keys (fallback if ntfy is switched off), comma separated") { ClipsField(placeholder: "", text: $bk, keyboard: .asciiCapable) }
            HStack {
                Button("Save") {
                    busy = true
                    Task {
                        let keys = bk.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        if await store.saveSettings(["discord_webhook": dw.trimmingCharacters(in: .whitespaces), "bark_keys": keys]) {
                            store.toaster.show("Saved", tone: .ok)
                        }
                        busy = false
                    }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(busy)
                Button("Send test") { Task { await store.testAlerts() } }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            dw = st["discord_webhook"].str
            bk = st["bark_keys"].strings.joined(separator: ", ")
        }
    }
}

// MARK: Rules

struct ClipsRulesCard: View {
    @ObservedObject var store: ClipsStore
    let st: CJ
    @State private var v: [String: String] = [:]
    @State private var seeded = false
    @State private var busy = false
    @State private var confirmReview = false

    enum Kind { case text, number, list, numbers, choice([(String, String)]) }
    struct Field { let k: String; let label: String; let kind: Kind }

    static let fields: [Field] = [
        Field(k: "niche", label: "Niche", kind: .text),
        Field(k: "active_hours", label: "Phone alerts between (start hour, end hour)", kind: .numbers),
        Field(k: "rate_band", label: "Preferred rate band, $/1k (low, high)", kind: .numbers),
        Field(k: "max_budget_used", label: "Skip campaigns above budget used (0-1)", kind: .number),
        Field(k: "clips_per_source", label: "Clips per episode", kind: .number),
        Field(k: "min_score", label: "Minimum clip score (0-10)", kind: .number),
        Field(k: "sources_per_day", label: "Own-channel episodes per day", kind: .number),
        Field(k: "campaign_post_mode", label: "Campaign clips", kind: .choice([("on_tap", "Post when I tap Go live"), ("auto", "Post on schedule, ping me")])),
        Field(k: "require_review", label: "Review before posting", kind: .choice([("true", "Yes, every clip"), ("false", "No, QA-passed clips post automatically")])),
        Field(k: "own_channel_enabled", label: "Own-channel clipping", kind: .choice([("true", "On"), ("false", "Off")])),
        Field(k: "streamers_enabled", label: "Streamer clipping", kind: .choice([("true", "On"), ("false", "Off")])),
        Field(k: "stream_moments_per_day", label: "Streamer moments per day", kind: .number),
        Field(k: "stream_min_clip_views", label: "Min views for a Twitch/Kick clip to count as hot", kind: .number),
        Field(k: "sfx_enabled", label: "Sound effects (own clips)", kind: .choice([("true", "On"), ("false", "Off")])),
        Field(k: "sfx_campaign_default", label: "Sound effects when a brief doesn't say", kind: .choice([("false", "None (safest)"), ("true", "Add them")])),
        Field(k: "music_bed_enabled", label: "Trending music under clips", kind: .choice([("true", "On"), ("false", "Off")])),
        Field(k: "visuals_enabled", label: "Pop-up pictures of what is being talked about", kind: .choice([("true", "On"), ("false", "Off")])),
        Field(k: "demusic_enabled", label: "Music already in a clip", kind: .choice([("true", "Remove it under our song"), ("false", "Keep it")])),
        Field(k: "translate_foreign", label: "Foreign speech", kind: .choice([("true", "English subtitles"), ("false", "As spoken")])),
        Field(k: "caption_speaker_colors", label: "Subtitle colours", kind: .choice([("true", "One per speaker"), ("false", "All the same")])),
        Field(k: "ig_trending_audio", label: "Instagram sound on clips without music", kind: .choice([("true", "On"), ("false", "Off")])),
        Field(k: "ig_audio_volume", label: "Instagram sound volume (1-100)", kind: .number),
        Field(k: "banned_words", label: "Never post clips containing (comma separated)", kind: .list),
        Field(k: "blocked_campaign_terms", label: "Campaign terms that need approval", kind: .list),
    ]

    /// The value as the web form shows it.
    private static func show(_ j: CJ, _ kind: Kind) -> String {
        switch kind {
        case .list, .numbers: return j.array.map { $0.string ?? "" }.joined(separator: ", ")
        case .choice:
            if case .bool(let b) = j { return b ? "true" : "false" }
            return j.string ?? ""
        default: return j.string ?? ""
        }
    }

    var body: some View {
        Card {
            ForEach(Self.fields.indices, id: \.self) { i in
                let f = Self.fields[i]
                row(f)
            }
            Button("Save rules") {
                if v["require_review"] == "false" && Self.show(st["require_review"], .choice([])) == "true" { confirmReview = true } else { save() }
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(busy)
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            for f in Self.fields { v[f.k] = Self.show(st[f.k], f.kind) }
        }
        .confirmationDialog("Post without review?", isPresented: $confirmReview, titleVisibility: .visible) {
            Button("Save rules") { save() }
        } message: { Text("Clips that pass the quality check go into the posting queue without stopping in Review.") }
    }

    @ViewBuilder private func row(_ f: Field) -> some View {
        switch f.kind {
        case .choice(let opts):
            HStack {
                Text(f.label).font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Picker(f.label, selection: Binding(get: { v[f.k] ?? "" }, set: { v[f.k] = $0 })) {
                    if !opts.contains(where: { $0.0 == (v[f.k] ?? "") }) { Text("-").tag(v[f.k] ?? "") }
                    ForEach(opts.indices, id: \.self) { k in Text(opts[k].1).tag(opts[k].0) }
                }
                .pickerStyle(.menu)
            }
        case .number:
            ClipsLabeled(label: f.label) {
                ClipsField(placeholder: "", text: Binding(get: { v[f.k] ?? "" }, set: { v[f.k] = $0 }), keyboard: .decimalPad)
            }
        default:
            ClipsLabeled(label: f.label) {
                ClipsField(placeholder: "", text: Binding(get: { v[f.k] ?? "" }, set: { v[f.k] = $0 }),
                           keyboard: f.k == "niche" || f.k == "banned_words" || f.k == "blocked_campaign_terms" ? .default : .numbersAndPunctuation)
            }
        }
    }

    /// JS Number(): whole numbers go out as ints (the server keeps them ints).
    static func num(_ x: String) -> Any {
        let d = Double(x.trimmingCharacters(in: .whitespaces)) ?? 0
        return d == d.rounded() && abs(d) < 1e15 ? Int(d) as Any : d as Any
    }

    private func save() {
        var out: [String: Any] = [:]
        for f in Self.fields {
            let x = v[f.k] ?? ""
            switch f.kind {
            case .number: out[f.k] = Self.num(x)
            case .numbers: out[f.k] = x.split(separator: ",").map { Self.num(String($0)) }
            case .list: out[f.k] = x.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case .choice:
                if f.k == "campaign_post_mode" { out[f.k] = x } else if x == "true" || x == "false" { out[f.k] = x == "true" }
            case .text: out[f.k] = x
            }
        }
        busy = true
        Task {
            if await store.saveSettings(out) { store.toaster.show("Rules saved", tone: .ok) }
            busy = false
        }
    }
}
