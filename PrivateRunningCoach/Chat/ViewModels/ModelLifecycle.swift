/// Import needs exclusive access to memory, but has no access to conversations.
@MainActor
protocol ModelLifecycle: AnyObject {
    var busy: Bool { get }
    var isLoaded: Bool { get }

    func unloadIfNeeded() async
}

// The app connects the two features through model availability alone.
extension ChatViewModel: ModelLifecycle {

    var isLoaded: Bool { loaded != nil }

    func unloadIfNeeded() async {

        guard isLoaded else { return }

        unload()
        await operation?.value
    }

}
