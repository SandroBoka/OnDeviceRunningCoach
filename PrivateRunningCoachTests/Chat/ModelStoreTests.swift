import CryptoKit
import XCTest

@testable import PrivateRunningCoach

final class ModelStoreTests: XCTestCase {

    private let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
    private var folder: URL { root.appending(path: "Models", directoryHint: .isDirectory) }
    private var source: URL { root.appending(component: "test.gguf") }
    private let bytes = Data([71, 71, 85, 70, 3, 0, 0, 0, 42])

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func store(space: Int64 = .max) -> ModelStore {
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let identity = ModelIdentity(bytes: Int64(bytes.count), sha256: hash)
        return ModelStore(folder: folder, identity: identity, capacity: { _ in space })
    }

    func testImportDiscoveryBackupExclusionAndConfirmedDelete() async throws {
        try bytes.write(to: source)
        let store = store()
        let installed = try await store.install(from: source) { _ in }
        let files = try await store.discover()
        XCTAssertEqual(files, [installed])
        XCTAssertEqual(try Data(contentsOf: installed.url), bytes)
        let flags = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(flags.isExcludedFromBackup, true)
        try await store.delete(installed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let remaining = try await store.discover()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testInvalidFilesAndInsufficientSpace() async throws {
        let wrongType = source.deletingPathExtension().appendingPathExtension("txt")
        try bytes.write(to: wrongType)
        let store = store()
        await assertRejected(store, url: wrongType, contains: ".gguf")
        try Data("bad header".utf8).write(to: source)
        await assertRejected(store, url: source, contains: "header")
        try bytes.dropLast().write(to: source)
        await assertRejected(store, url: source, contains: "size")
        try bytes.write(to: source)
        await assertRejected(self.store(space: 0), url: source, contains: "storage")
    }

    func testFailedReplacementAndCancellationPreserveWorkingFile() async throws {
        try bytes.write(to: source)
        let store = store()
        let installed = try await store.install(from: source) { _ in }
        var damaged = bytes
        damaged[8] = 0
        try damaged.write(to: source)
        await assertRejected(store, url: source, contains: "Checksum")
        XCTAssertEqual(try Data(contentsOf: installed.url), bytes)
        try bytes.write(to: source)
        let source = source
        let copy = Task {
            try await store.install(from: source) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await copy.value
            XCTFail("Cancelled copy was committed")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: installed.url), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["test.gguf"])
    }

    func testRelaunchCleansOnlyOwnedPartialCopies() async throws {
        let store = store()
        _ = try await store.discover()
        let interrupted = folder.appending(component: ".coach-\(UUID()).partial")
        let unrelated = folder.appending(component: "unrelated.partial")
        try bytes.write(to: interrupted)
        try bytes.write(to: unrelated)
        let models = try await store.discover()
        XCTAssertTrue(models.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: interrupted.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    private func assertRejected(_ store: ModelStore, url: URL, contains message: String) async {
        do {
            _ = try await store.install(from: url) { _ in }
            XCTFail("Invalid copy accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(message))
        }
    }

}
