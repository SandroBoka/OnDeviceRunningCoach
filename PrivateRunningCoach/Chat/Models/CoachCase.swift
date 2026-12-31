#if DEBUG
import Foundation

struct CoachCase: Decodable, Sendable {

    let id: String
    let question: String
    let previous: String?
    let expected: [CoachRoute]

    static func bank() throws -> [Self] {
        try JSONDecoder().decode([Self].self, from: CoachResources.data("cases", "json"))
    }

    /// The routing-only bank supplies a synthetic previous question, never a personal session.
    var prior: CoachContext? {

        guard let previous, let scopes = try? CoachScope.resolve(previous, previous: nil),
            scopes.count == 1, let scope = scopes.first
        else { return nil }

        return CoachContext(question: previous, scope: scope, revision: UUID())
    }

    func matches(_ routes: [CoachRoute]) -> Bool {
        func normalized(_ routes: [CoachRoute]) -> [String] {
            routes.map { route in
                var period = route.period
                if period.hasSuffix("w"), let n = Int(period.dropLast()) { period = "\(7 * n)d" }
                return [route.intent.rawValue, period] + route.metrics.map(\.rawValue).sorted()
            }
            .map { $0.joined(separator: "/") }.sorted()
        }

        return normalized(routes) == normalized(expected)
    }

}
#endif
