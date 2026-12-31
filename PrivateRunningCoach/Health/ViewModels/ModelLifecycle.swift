/// Import needs exclusive access to memory, but has no access to conversations.
@MainActor
protocol ModelLifecycle: AnyObject {
    var busy: Bool { get }
    var isLoaded: Bool { get }
    func unloadIfNeeded() async
}
