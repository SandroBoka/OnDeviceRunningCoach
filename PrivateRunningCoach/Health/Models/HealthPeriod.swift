import Foundation

enum HealthPeriod: Int, CaseIterable, Codable, Sendable {
    case three = 3, six = 6, twelve = 12, all = 0

    var title: String { self == .all ? "All history" : "\(rawValue) months" }
}
