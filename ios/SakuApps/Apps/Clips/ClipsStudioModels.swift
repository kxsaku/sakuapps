import Foundation

/// Studio (long videos / shorts from one prompt) and the Idea check. Shapes from studio/api.py.

struct CStudioHome: Decodable {
    struct Proj: Decodable, Identifiable, Hashable {
        let id: Int; let prompt: String?; let title: String?; let stage: String?; let state: String?
        let busy: String?; let progress: Double?; let error: String?; let updated_at: Double?; let created_at: Double?
        let thumb: Bool?
    }
    struct Character: Decodable, Hashable { let name: String? }
    let projects: [Proj]
    let voices: [String: String]
    let characters: [String: Character]?
    let tones: [String]
    let defaults: CJ
    let music: [String]?
    let keys: [String: Bool]?
}

struct CStudioProject: Decodable, Identifiable {
    struct Fact: Decodable, Hashable { let title: String?; let url: String? }
    struct Scene: Decodable, Identifiable, Hashable {
        let id: Int; let n: Int; let beat: Int?; let narration: String; let visual: String?; let queries: [String]?
        let onscreen: String?; let motion: String?; let trim_in: Double?; let locked: Bool?; let start: Double
        let sec: Double; let voiced: Bool?; let voice_dur: Double?; let asset: CJ?; let has_pic: Bool?; let alts: Int?
        let stamp: Int?; let counter: Double?; let changed: Bool?
    }
    let id: Int
    let prompt: String?
    let title: String?
    let stage: String
    let state: String?
    let busy: String?
    let progress: Double?
    let error: String?
    let settings: CJ
    let pitch: CJ?
    let meta: CJ?
    let facts: [Fact]?
    let scenes: [Scene]
    let total: Double?
    let changed: Int?
    let jobs: [CJ]?
    let draft: Bool?
    let draft_key: CJ?
    let final: Bool?
    let final_key: CJ?
    let thumb: Bool?
    let short: Bool?
    let short_clip_id: Int?
    let long_clip_id: Int?
    let posts: [CPostRef]?
    let updated_at: Double?
    let stages: [String]?

    var heading: String { [title, prompt].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Video" }
    var working: Bool { state == "working" }
}

struct CStudioStamp: Decodable { let stamp: String; let busy: String?; let progress: Double?; let state: String? }

struct CIdea: Decodable, Identifiable, Hashable {
    let id: Int
    let text: String
    let status: String
    let stage: String?
    let error: String?
    let created_at: Double?
    let updated_at: Double?
    let result: CJ?
}

enum CStudio {
    static let steps = ["pitch", "script", "storyboard", "draft", "final", "published"]
    static let stepLabel: [String: String] = ["pitch": "Pitch", "script": "Script", "storyboard": "Pictures", "draft": "Draft",
                                              "final": "Final", "published": "Published"]
    static let motions: [(String, String)] = [("auto", "Auto"), ("zoom_in", "Zoom in"), ("zoom_out", "Zoom out"), ("push", "Slow push"),
                                              ("pan_left", "Pan left"), ("pan_right", "Pan right"), ("none", "Still")]
    static let visuals: [(String, String)] = [("presenter", "Anime presenter"), ("ai", "AI animation"), ("real", "Real footage"), ("mix", "Mix")]
    static func visualLabel(_ v: String) -> String { visuals.first { $0.0 == v }?.1 ?? v }
    static let verdicts: [String: (String, Tone)] = ["taken": ("Already made", .bad), "taken_other_style": ("Made, other style", .warn),
                                                     "variants": ("Close variants exist", .warn), "open": ("Open", .ok)]
    static let presenterArt = "pixel art, PSX-era low-poly 3D game screenshot, chunky pixels, vivid colours, soft lighting, no text"
    /// 1:02:03 / 4:05 (the PWA's hms()).
    static func hms(_ s: Double?) -> String { CFmt.clock(s) }
}
