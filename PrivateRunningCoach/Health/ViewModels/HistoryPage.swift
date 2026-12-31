import Observation

/// Shared paging state. Only the current request may update a list after a filter change.
@MainActor @Observable
final class HistoryPage<Row: Sendable> {

    private let size: Int
    private(set) var total: Int
    private(set) var offset = 0
    private(set) var requestID = 0
    private(set) var rows: [Row] = []
    private(set) var loading = false
    private(set) var failed = false

    init(total: Int, size: Int) {
        self.total = total
        self.size = size
    }

    var hasNewer: Bool { offset > 0 }
    var hasOlder: Bool { offset + size < total }
    var rangeDescription: String { "\(offset + 1)–\(min(total, offset + size)) of \(total)" }

    func reset(total: Int) {
        self.total = total
        move(to: 0)
    }

    func newer() {

        guard hasNewer else { return }

        move(to: max(0, offset - size))
    }

    func older() {

        guard hasOlder else { return }

        move(to: offset + size)
    }

    private func move(to offset: Int) {
        self.offset = offset
        requestID += 1
        rows = []
        failed = false
        loading = false
    }

    func load(_ fetch: @MainActor (Int) async throws -> [Row]) async {
        let request = requestID
        loading = true
        failed = false
        defer {
            if request == requestID { loading = false }
        }
        do {
            let result = try await fetch(offset)

            guard request == requestID, !Task.isCancelled else { return }

            rows = result
        } catch {

            guard request == requestID, !Task.isCancelled else { return }

            failed = true
        }
    }

}
