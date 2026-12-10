import SwiftUI

/// A sakuapps:// link waiting for its app to open it (from a notification tap or the inbox).
/// sakuapps://tunnel/chat/12 · sakuapps://learn/course/501/assignment/9101 · sakuapps://learn/course/501
@MainActor
final class DeepLink: ObservableObject {
    static let shared = DeepLink()
    @Published var pending: URL?

    /// Path parts after the host, e.g. ["chat", "12"].
    static func parts(_ u: URL) -> [String] { u.pathComponents.filter { $0 != "/" } }

    /// Hands the link to `app` once (clears it), or nil if it is for another app.
    func take(_ app: SakuApp) -> [String]? {
        guard let u = pending, u.scheme == "sakuapps", u.host == app.rawValue else { return nil }
        pending = nil
        return Self.parts(u)
    }
}
