import Foundation
import Observation

@MainActor @Observable
final class HealthViewModel {

    enum Confirmation { case replace, unload, delete }
    enum Operation { case restoring, importing, deleting }

    private let repository: any HealthRepositoryProtocol
    private let model: (any ModelLifecycle)?
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    #if DEBUG
    let playground: AnalysisPlaygroundModel
    #endif
    private(set) var report: HealthReport? {
        didSet {
            model?.snapshotChanged(available: report != nil)
            #if DEBUG
            playground.updateSnapshot(report)
            #endif
        }
    }
    private(set) var activity: Operation?
    private(set) var progress = HealthProgress()
    private(set) var stopping = false
    private(set) var failure: HealthFailure?
    private(set) var restoreFailed = false
    var period: HealthPeriod = .six
    var pickingFile = false
    var confirmation: Confirmation?

    init(repository: any HealthRepositoryProtocol, model: (any ModelLifecycle)? = nil) {
        self.repository = repository
        self.model = model
        #if DEBUG
        playground = AnalysisPlaygroundModel(imported: AnalysisService(reader: repository))
        #endif
    }

    var busy: Bool { activity != nil }
    var modelLoaded: Bool { model?.isLoaded == true }

    func workoutList(for report: HealthReport) -> WorkoutListViewModel {
        WorkoutListViewModel(report: report, reader: repository)
    }

    func dailyList(for report: HealthReport) -> DailyListViewModel {
        DailyListViewModel(report: report, reader: repository)
    }

    func restore() {

        guard !busy else { return }

        begin(.restoring) {
            self.report = try await self.repository.recover()
            self.period = self.report?.period ?? .six
            self.restoreFailed = false
        }
    }

    func requestImport() {

        guard !busy, model?.busy != true else { return }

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

        guard model?.busy != true else { return }

        progress = HealthProgress()
        let selected = period
        begin(.importing) {
            try Task.checkCancellation()
            await self.model?.unloadIfNeeded()
            try Task.checkCancellation()
            let (events, sink) = AsyncStream<HealthProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let listener = Task {
                for await update in events { self.progress = update }
            }
            do {
                self.report = try await self.repository.replace(from: file, period: selected) {
                    sink.yield($0)
                }
            } catch {
                sink.finish()
                await listener.value
                throw error
            }
            sink.finish()
            await listener.value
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
