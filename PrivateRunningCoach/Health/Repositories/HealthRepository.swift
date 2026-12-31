import Foundation
import SwiftData

/// One protected SwiftData store per snapshot. Only an atomic pointer file
/// selects a completed store. No ModelContext or @Model instance crosses actors.
actor HealthRepository: HealthRepositoryProtocol {

    nonisolated let pageSize = 50
    private let root: URL
    private let files = FileManager.default
    private var activeStore: ModelContainer?
    private var revision = UUID()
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

    private func metadata(in context: ModelContext) throws -> HealthReport {
        let rows = try context.fetch(FetchDescriptor<StoredHealthReport>())

        guard rows.count == 1, let row = rows.first else { throw HealthFailure.storage }

        return try JSONDecoder().decode(HealthReport.self, from: row.payload)
    }

    private func readReport(in store: ModelContainer) throws -> HealthReport {
        let context = ModelContext(store)
        let report = try metadata(in: context)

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
        fetch.fetchLimit = pageSize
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
        fetch.fetchLimit = pageSize
        let decoder = JSONDecoder()
        return try ModelContext(store).fetch(fetch)
            .map { try decoder.decode(HealthDay.self, from: $0.payload) }
    }

    func replace(
        using source: any HealthSnapshotSource,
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
            let snapshot = try source.buildSnapshot(in: folder, progress: reporter)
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
            revision = UUID()
            // A cleanup interruption after publication is recovered at next launch.
            try? clean(except: folder)
            return verified
        } catch {

            if error is CancellationError || Task.isCancelled { throw CancellationError() }

            throw HealthFailure.classify(error, fallback: .storage)
        }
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
        revision = UUID()
        do {
            try files.removeItem(at: root)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

}

extension HealthRepository {

    func analysisSnapshot() throws -> AnalysisSnapshot? {

        guard let store = try current() else { return nil }

        return try AnalysisSnapshot(metadata(in: ModelContext(store)), revision: revision)
    }

    func isCurrent(_ revision: UUID) -> Bool {
        activeStore != nil && self.revision == revision
    }

    func records(for query: AnalysisQuery) throws -> AnalysisRecords {
        try Task.checkCancellation()

        guard revision == query.revision, let store = activeStore else { throw AnalysisError.staleSnapshot }

        let context = ModelContext(store)
        let decoder = JSONDecoder()
        var workouts: [HealthWorkout] = []
        var days: [HealthDay] = []
        if let range = query.workouts {
            let start = range.lowerBound
            let end = range.upperBound
            let filter = query.sport ?? ""
            let recent = query.allSportsFrom ?? end
            var request = FetchDescriptor<StoredHealthWorkout>(
                predicate: #Predicate { row in
                    row.start >= start && row.start < end
                        && (filter == "" || row.sport == filter || row.start >= recent)
                },
                sortBy: [
                    SortDescriptor(\.start, order: .reverse), SortDescriptor(\.ordinal, order: .reverse),
                ])
            request.includePendingChanges = false
            if query.selection == .latest { request.fetchLimit = 1 }
            let rows = try context.fetch(request, batchSize: query.selection == .all ? 256 : 16)
            workouts = try query.selectWorkouts(newestFirst: rows) { row in
                try decoder.decode(HealthWorkout.self, from: row.payload)
            }
        }
        if let range = query.days {
            let start = range.lowerBound
            let end = range.upperBound
            let request = FetchDescriptor<StoredHealthDay>(
                predicate: #Predicate { row in row.date >= start && row.date < end },
                sortBy: [SortDescriptor(\.date)])
            try context.enumerate(request, batchSize: 256) { row in
                try Task.checkCancellation()
                days.append(try decoder.decode(HealthDay.self, from: row.payload))
            }
        }
        return AnalysisRecords(workouts: workouts, days: days)
    }

}
