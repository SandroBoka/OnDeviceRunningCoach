import Foundation

/// Future computed running facts can use the same unprivileged channel as manual notes.
protocol SessionFactsProvider {
    func facts() -> String
}
