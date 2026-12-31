import Foundation
import SwiftData

/// Query surface for summary readers. The file format and transient observations
/// are deliberately absent from this interface.
protocol HealthSummaryReading: Sendable {
    func report() async throws -> HealthReport?
    func workouts(sport: String?, on date: Date?, offset: Int) async throws -> [HealthWorkout]
    func days(through date: Date?, offset: Int) async throws -> [HealthDay]
}

@Model
final class StoredHealthReport {

    var payload: Data

    init(_ report: HealthReport) throws {
        payload = try JSONEncoder().encode(report)
    }

}

@Model
final class StoredHealthWorkout {

    var start: Date
    var ordinal: Int
    var sport: String
    var payload: Data

    init(_ workout: HealthWorkout) throws {
        start = workout.start
        ordinal = workout.id
        sport = workout.sport
        payload = try JSONEncoder().encode(workout)
    }

}

@Model
final class StoredHealthDay {

    var date: Date
    var payload: Data

    init(_ day: HealthDay) throws {
        date = day.date
        payload = try JSONEncoder().encode(day)
    }

}

/// One protected SwiftData store per snapshot. Only an atomic pointer file
/// selects a completed store. No ModelContext or @Model instance crosses actors.
actor HealthRepository: HealthSummaryReading {

    static let pageSize = 50
    private let root: URL
    private let files = FileManager.default
    private var activeStore: ModelContainer?
    private var pointer: URL { root.appending(component: "current") }

    init(
        root: URL = URL.applicationSupportDirectory.appending(
            path: "HealthSnapshots", directoryHint: .isDirectory)
    ) {
        self.root = root
    }

    private func container(in folder: URL) throws -> ModelContainer {
        let schema = Schema([StoredHealthReport.self, StoredHealthWorkout.self, StoredHealthDay.self])
        let configuration = ModelConfiguration(
            "HealthSnapshot", schema: schema,
            url: folder.appending(component: "summaries.store"), cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func selectedFolder() throws -> URL? {
        // An inaccessible protected pointer must never be treated as an empty store.
        let text: String
        do {
            text = try String(contentsOf: pointer, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw HealthFailure.storage
        }
        guard let id = UUID(uuidString: text) else { throw HealthFailure.storage }
        return root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func clean(except active: URL?) throws {
        for item in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard item.lastPathComponent != active?.lastPathComponent,
                item.lastPathComponent != pointer.lastPathComponent
            else { continue }
            // This directory belongs exclusively to the health repository.
            try files.removeItem(at: item)
        }
    }

    private func current() throws -> ModelContainer? {
        if let activeStore { return activeStore }
        guard let folder = try selectedFolder() else { return nil }
        guard files.fileExists(atPath: folder.appending(component: "summaries.store").path) else {
            throw HealthFailure.storage
        }
        let store = try container(in: folder)
        activeStore = store
        return store
    }

    func report() throws -> HealthReport? {
        guard let store = try current() else { return nil }
        return try readReport(in: store)
    }

    func recover() throws -> HealthReport? {
        let selected = try selectedFolder()
        if files.fileExists(atPath: root.path) { try clean(except: selected) }
        return try report()
    }

    private func readReport(in store: ModelContainer) throws -> HealthReport {
        let context = ModelContext(store)
        let rows = try context.fetch(FetchDescriptor<StoredHealthReport>())
        guard rows.count == 1, let row = rows.first else { throw HealthFailure.storage }
        let report = try JSONDecoder().decode(HealthReport.self, from: row.payload)
        guard try context.fetchCount(FetchDescriptor<StoredHealthDay>()) == report.days,
            try context.fetchCount(FetchDescriptor<StoredHealthWorkout>()) == report.workoutCount
        else {
            throw HealthFailure.storage
        }
        return report
    }

    func workouts(sport: String? = nil, on date: Date? = nil, offset: Int = 0) throws -> [HealthWorkout] {
        guard let store = try current() else { return [] }
        let start = date.map(HealthTime.day) ?? Date.distantPast
        let end = date.map { HealthTime.advance(HealthTime.day($0), days: 1) } ?? Date.distantFuture
        let filter = sport ?? ""
        var fetch = FetchDescriptor<StoredHealthWorkout>(
            predicate: #Predicate { row in
                row.start >= start && row.start < end && (filter == "" || row.sport == filter)
            },
            sortBy: [SortDescriptor(\.start, order: .reverse), SortDescriptor(\.ordinal, order: .reverse)])
        fetch.fetchOffset = offset
        fetch.fetchLimit = Self.pageSize
        let decoder = JSONDecoder()
        return try ModelContext(store).fetch(fetch)
            .map { try decoder.decode(HealthWorkout.self, from: $0.payload) }
    }

    func days(through date: Date? = nil, offset: Int = 0) throws -> [HealthDay] {
        guard let store = try current() else { return [] }
        let limit = date.map(HealthTime.day) ?? Date.distantFuture
        var fetch = FetchDescriptor<StoredHealthDay>(
            predicate: #Predicate { row in row.date <= limit },
            sortBy: [SortDescriptor(\.date, order: .reverse)])
        fetch.fetchOffset = offset
        fetch.fetchLimit = Self.pageSize
        let decoder = JSONDecoder()
        return try ModelContext(store).fetch(fetch)
            .map { try decoder.decode(HealthDay.self, from: $0.payload) }
    }

    func replace(
        from source: URL, period: HealthPeriod,
        progress: @escaping @Sendable (HealthProgress) -> Void = { _ in }
    ) throws -> HealthReport {
        let reporter = HealthProgressReporter(progress)
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        var published = false
        defer { if !published { try? files.removeItem(at: folder) } }
        do {
            try Task.checkCancellation()
            try HealthFiles.prepare(root)
            try clean(except: selectedFolder())
            try HealthFiles.checkSpace(root)
            try HealthFiles.prepare(folder)
            let snapshot = try buildSnapshot(source, in: folder, period: period, progress: reporter)
            try HealthFiles.checkSpace(folder)
            let store = try container(in: folder)
            try save(snapshot, in: store, progress: reporter)
            let verified = try readReport(in: store)
            guard snapshot.report == verified else { throw HealthFailure.storage }
            // SwiftData creates SQLite sidecars. Protect those as well as the directory.
            for item in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                try files.setAttributes(
                    [.protectionKey: FileProtectionType.complete], ofItemAtPath: item.path)
            }
            try Task.checkCancellation()
            try Data(folder.lastPathComponent.utf8)
                .write(to: pointer, options: [.atomic, .completeFileProtection])
            published = true
            activeStore = store
            // A cleanup interruption after publication is recovered at next launch.
            try? clean(except: folder)
            return verified
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw HealthFailure.classify(error, fallback: .storage)
        }
    }

    private func buildSnapshot(
        _ source: URL, in folder: URL, period: HealthPeriod,
        progress: HealthProgressReporter
    ) throws -> HealthSnapshot {
        let scratch = folder.appending(path: "staging", directoryHint: .isDirectory)
        try HealthFiles.prepare(scratch)
        let xml: URL
        do {
            xml = try HealthArchive(progress: progress).stage(source, in: scratch)
        } catch {
            if error is CancellationError { throw error }
            throw HealthFailure.classify(error, fallback: .unavailable)
        }
        let result = try autoreleasepool {
            let samples = try SampleStore(at: scratch.appending(component: "observations.sqlite"))
            let parser = HealthParser(
                samples: samples, period: period, directory: scratch, progress: progress)
            let parsed = try parser.parse(xml)
            try files.removeItem(at: xml)
            return try HealthAggregation.summarize(parsed, samples: samples, progress: progress)
        }
        // Never publish a folder containing a temporary XML or sample database.
        try files.removeItem(at: scratch)
        return result
    }

    private func save(_ snapshot: HealthSnapshot, in store: ModelContainer, progress: HealthProgressReporter)
        throws
    {
        try progress.update(.saving, 0)
        let total = snapshot.days.count + snapshot.workouts.count
        let batch = 250
        func persist<T>(_ rows: [T], offset: Int, insert: (T, ModelContext) throws -> Void) throws {
            for start in stride(from: 0, to: rows.count, by: batch) {
                try Task.checkCancellation()
                let end = min(start + batch, rows.count)
                try autoreleasepool {
                    let context = ModelContext(store)
                    context.autosaveEnabled = false
                    for row in rows[start..<end] { try insert(row, context) }
                    try context.save()
                }
                try progress.update(.saving, Double(offset + end) / Double(total))
            }
        }
        try persist(snapshot.workouts, offset: 0) { workout, context in
            context.insert(try StoredHealthWorkout(workout))
        }
        try persist(snapshot.days, offset: snapshot.workouts.count) { day, context in
            context.insert(try StoredHealthDay(day))
        }
        let context = ModelContext(store)
        context.insert(try StoredHealthReport(snapshot.report))
        try context.save()
    }

    func deleteAll() throws {
        activeStore = nil
        do {
            try files.removeItem(at: root)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

}
