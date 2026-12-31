import Foundation
import SQLite3

/// A disposable, single-import scratch database. Only numeric observations and
/// transient source numbers reach it. It is never part of a published snapshot.
final class SampleStore {

    private let db: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]
    private var ordinal = 0

    init(at url: URL) throws {
        // Apply protection before SQLite writes its first page.
        try Data().write(to: url, options: [.withoutOverwriting, .completeFileProtection])
        var handle: OpaquePointer?

        guard
            sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
            let handle
        else {
            sqlite3_close(handle)
            throw HealthFailure.storage
        }

        db = handle
        // Scratch data can be thrown away after a crash. Keep the page cache bounded.
        try run(
            """
            PRAGMA journal_mode=OFF;
            PRAGMA synchronous=OFF;
            PRAGMA cache_size=-8192;
            PRAGMA temp_store=MEMORY;
            CREATE TABLE samples(
                day INTEGER, metric INTEGER, source INTEGER, value REAL, instant REAL, ending REAL, ordinal INTEGER,
                PRIMARY KEY(day,metric,source,value,instant,ending)
            ) WITHOUT ROWID;
            CREATE TABLE sleep(a REAL,b REAL,source INTEGER,PRIMARY KEY(a,b,source)) WITHOUT ROWID;
            CREATE TABLE spans(b REAL PRIMARY KEY,a REAL) WITHOUT ROWID;
            BEGIN;
            """)
        sqlite3_progress_handler(db, 2000, { _ in Task.isCancelled ? 1 : 0 }, nil)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(db)
    }

    private func check(_ code: Int32) throws {

        if code == SQLITE_INTERRUPT { throw CancellationError() }

        if code == SQLITE_FULL { throw HealthFailure.space }

        if code != SQLITE_OK && code != SQLITE_DONE { throw HealthFailure.storage }

    }

    private func run(_ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    private func statement(_ sql: String, _ arguments: [Double]) throws -> OpaquePointer {
        if statements[sql] == nil {
            var prepared: OpaquePointer?
            try check(sqlite3_prepare_v2(db, sql, -1, &prepared, nil))
            statements[sql] = prepared
        }

        guard let stmt = statements[sql] else { throw HealthFailure.storage }

        sqlite3_reset(stmt)
        for (index, value) in arguments.enumerated() {
            try check(sqlite3_bind_double(stmt, Int32(index + 1), value))
        }
        return stmt
    }

    private func row(_ statement: OpaquePointer) throws -> Bool {
        let status = sqlite3_step(statement)

        if status == SQLITE_ROW { return true }

        try check(status)
        return false
    }

    func add(metric: HealthMetric, day: Date, source: Int, start: Date, end: Date, value: Double) throws
        -> Bool
    {
        ordinal += 1
        let stmt: OpaquePointer
        if metric == .sleep {
            stmt = try statement(
                "INSERT OR IGNORE INTO sleep VALUES(?,?,?)",
                [start.timeIntervalSince1970, end.timeIntervalSince1970, Double(source)])
        } else {
            stmt = try statement(
                "INSERT OR IGNORE INTO samples VALUES(?,?,?,?,?,?,?)",
                [
                    day.timeIntervalSince1970, Double(metric.rawValue), Double(source), value,
                    start.timeIntervalSince1970, end.timeIntervalSince1970, Double(ordinal),
                ])
        }
        try check(sqlite3_step(stmt))
        let inserted = sqlite3_changes(db) == 1
        if ordinal.isMultiple(of: 10_000) { try run("COMMIT; BEGIN;") }
        return inserted
    }

    /// The ordered cursor permits an interval union with just one pending interval.
    func mergeSleep() throws {
        let cursor = try statement("SELECT a,b FROM sleep ORDER BY a,b", [])
        var lower: Double?
        var upper = 0.0

        func flush() throws {

            guard let lower else { return }

            let insert = try statement("INSERT INTO spans VALUES(?,?)", [upper, lower])
            try check(sqlite3_step(insert))
        }

        while try row(cursor) {
            try Task.checkCancellation()
            let a = sqlite3_column_double(cursor, 0)
            let b = sqlite3_column_double(cursor, 1)
            if lower == nil || upper < a {
                try flush()
                lower = a
                upper = b
            } else {
                upper = max(upper, b)
            }
        }
        try flush()
        try run("COMMIT")
    }

    func sleepHours(day: Date, before workout: Date? = nil) throws -> Double? {
        let noon = HealthTime.noon(day)
        let low = HealthTime.advance(noon, days: -1).timeIntervalSince1970
        let high = min(noon, workout ?? noon).timeIntervalSince1970
        let cursor = try statement("SELECT a,b FROM spans WHERE b>? ORDER BY b", [low])
        var seconds = 0.0
        while try row(cursor) {
            let start = sqlite3_column_double(cursor, 0)

            if start >= high { break }

            let end = sqlite3_column_double(cursor, 1)
            seconds += min(end, high) - max(start, low)
        }
        return seconds > 0 ? seconds / 3600 : nil
    }

    func fallback(_ metric: HealthMetric, source: Int, from: Date, to: Date) throws -> (
        mean: Double, max: Double
    )? {
        let cursor = try statement(
            """
            SELECT AVG(value),MAX(value) FROM samples
            WHERE day BETWEEN ? AND ? AND metric=? AND source=? AND instant>=? AND instant<?
            """,
            [
                HealthTime.day(from).timeIntervalSince1970, HealthTime.day(to).timeIntervalSince1970,
                Double(metric.rawValue), Double(source), from.timeIntervalSince1970, to.timeIntervalSince1970,
            ])

        guard try row(cursor), sqlite3_column_type(cursor, 0) != SQLITE_NULL else { return nil }

        return (sqlite3_column_double(cursor, 0), sqlite3_column_double(cursor, 1))
    }

    func daily(_ date: Date) throws -> HealthDay {
        let day = date.timeIntervalSince1970
        var result = HealthDay(date: date)
        result.values[.sleep] = try sleepHours(day: date)
        // The sort works on source groups, never on a full in-memory sample set.
        let cursor = try statement(
            """
            SELECT metric,source,COUNT(*),SUM(value),AVG(value),MAX(value)
            FROM samples WHERE day=? GROUP BY metric,source
            ORDER BY metric,COUNT(*) DESC,MIN(ordinal)
            """, [day])
        while try row(cursor) {

            guard let metric = HealthMetric(rawValue: Int(sqlite3_column_int(cursor, 0))) else {
                throw HealthFailure.storage
            }

            if result.values[metric] != nil {
                if result.multipleSources.last != metric { result.multipleSources.append(metric) }
                continue
            }

            if metric.median {
                let count = sqlite3_column_int64(cursor, 2)
                let ordered = try statement(
                    """
                    SELECT value FROM samples WHERE day=? AND metric=? AND source=?
                    ORDER BY value LIMIT ? OFFSET ?
                    """,
                    [
                        day, Double(metric.rawValue), sqlite3_column_double(cursor, 1),
                        count.isMultiple(of: 2) ? 2 : 1, Double((count - 1) / 2),
                    ])

                guard try row(ordered) else { throw HealthFailure.storage }

                let first = sqlite3_column_double(ordered, 0)
                result.values[metric] =
                    try row(ordered) ? first / 2 + sqlite3_column_double(ordered, 0) / 2 : first
            } else {
                result.values[metric] = sqlite3_column_double(cursor, metric.additive ? 3 : 4)
                if metric == .heartRate { result.maximumHR = sqlite3_column_double(cursor, 5) }
            }
        }
        return result
    }

}
