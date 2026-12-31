import Foundation
import Observation

@MainActor @Observable
final class HealthViewModel {

    enum Confirmation { case replace, unload, delete }
    enum Operation { case restoring, importing, deleting }

    private let repository: HealthRepository
    @ObservationIgnored private weak var chat: ChatViewModel?
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    private(set) var report: HealthReport?
    private(set) var activity: Operation?
    private(set) var progress = HealthProgress()
    private(set) var stopping = false
    private(set) var failure: HealthFailure?
    private(set) var restoreFailed = false
    var period: HealthPeriod = .six
    var presented = false
    var pickingFile = false
    var confirmation: Confirmation?

    init(repository: HealthRepository = HealthRepository(), chat: ChatViewModel? = nil) {
        self.repository = repository
        self.chat = chat
    }

    var reader: any HealthSummaryReading { repository }
    var busy: Bool { activity != nil }
    var modelLoaded: Bool { chat?.loaded != nil }

    func restore() {
        guard !busy else { return }
        begin(.restoring) {
            self.report = try await self.repository.recover()
            self.period = self.report?.period ?? .six
            self.restoreFailed = false
        }
    }

    func requestImport() {
        guard !busy, chat?.busy != true else { return }
        if report != nil {
            confirmation = .replace
        } else if modelLoaded {
            confirmation = .unload
        } else {
            pickingFile = true
        }
    }

    func confirmed(_ action: Confirmation) {
        confirmation = nil
        guard !busy else { return }
        switch action {
        case .replace, .unload:
            pickingFile = true
        case .delete:
            begin(.deleting) {
                try await self.repository.deleteAll()
                self.report = nil
                self.progress = HealthProgress()
                self.period = .six
                self.restoreFailed = false
            }
        }
    }

    func picked(_ result: Result<URL, Error>) {
        pickingFile = false
        guard !busy else { return }
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled, !(error is CancellationError) {
                failure = .unavailable
            }
        case .success(let url):
            startImport(url)
        }
    }

    private func startImport(_ file: URL) {
        guard chat?.busy != true else { return }
        progress = HealthProgress()
        let selected = period
        begin(.importing) {
            // The modal sheet blocks new chat actions until all import work has finished.
            if let chat = self.chat, chat.loaded != nil {
                chat.unload()
                await chat.operation?.value
            }
            try Task.checkCancellation()
            let (events, sink) = AsyncStream<HealthProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let listener = Task {
                for await update in events { self.progress = update }
            }
            let result: Result<HealthReport, Error>
            do {
                let report = try await self.repository.replace(from: file, period: selected) {
                    sink.yield($0)
                }
                result = .success(report)
            } catch {
                result = .failure(error)
            }
            sink.finish()
            await listener.value
            self.report = try result.get()
            self.failure = nil
        }
    }

    func cancel(reason: HealthFailure? = nil) {
        guard activity == .importing else { return }
        stopping = true
        failure = reason
        task?.cancel()
    }

    func retry() {
        if restoreFailed { restore() } else { requestImport() }
    }

    private func begin(_ operation: Operation, work: @escaping @MainActor () async throws -> Void) {
        activity = operation
        failure = nil
        task = Task {
            defer {
                self.stopping = false
                self.activity = nil
                self.task = nil
            }
            do {
                try await work()
            } catch is CancellationError {
                // Publication is atomic. The current report remains usable.
            } catch {
                self.failure = HealthFailure.classify(error, fallback: .storage)
                if operation == .restoring { self.restoreFailed = true }
            }
        }
    }

}

/// Navigation requests load at most one page of value types. A dismissed view
/// never retains a SwiftData context or any raw observation.
@MainActor @Observable
final class HealthHistoryModel {

    private(set) var workouts: [HealthWorkout] = []
    private(set) var days: [HealthDay] = []
    private(set) var loading = false
    private(set) var failed = false
    var offset = 0
    var sport: String? { didSet { offset = 0 } }
    var date: Date? { didSet { offset = 0 } }

    func load(_ reader: any HealthSummaryReading, daily: Bool) async {
        loading = true
        failed = false
        do {
            if daily {
                let rows = try await reader.days(through: date, offset: offset)
                try Task.checkCancellation()
                days = rows
            } else {
                let rows = try await reader.workouts(sport: sport, on: date, offset: offset)
                try Task.checkCancellation()
                workouts = rows
            }
        } catch {
            if Task.isCancelled { return }
            failed = true
        }
        loading = false
    }

    func earlier() { offset += HealthRepository.pageSize }
    func later() { offset = max(0, offset - HealthRepository.pageSize) }

}
