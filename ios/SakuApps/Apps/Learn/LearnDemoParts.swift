import Foundation

/// Demo handlers for the SakuLearn feature areas, each in its own file. Tried in order before the base
/// fixtures in LearnDemo; the first non-nil answer wins. Every area's handler is pure and invented data.
enum LearnDemoParts {
    typealias Part = (_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)?
    static let parts: [Part] = [
        LearnDemoWork.handle, LearnDemoQuiz.handle, LearnDemoWriter.handle, LearnDemoMail.handle, LearnDemoDash.handle,
    ]
    static func handle(_ m: String, _ p: String, _ q: [String: String], _ b: Any?) -> (Int, Any)? {
        for part in parts { if let r = part(m, p, q, b) { return r } }
        return nil
    }
}
