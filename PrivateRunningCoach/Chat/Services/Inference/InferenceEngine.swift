import Foundation

protocol InferenceEngine: Sendable {
    func load(_ file: ModelFile, window: Int) async throws -> LoadedModel

    func resize(window: Int) async throws -> LoadedModel

    func unload() async

    func count(_ text: String) async throws -> Int

    func generate(_ request: ChatRequest, emit: @Sendable (GenerationEvent) -> Void) async throws
}
