import SwiftUI

@main
struct PrivateRunningCoachApp: App {

    @State private var chat: ChatViewModel
    @State private var health: HealthViewModel
    @State private var showingHealth = false
    @Environment(\.scenePhase) private var phase

    init() {
        let repository = HealthRepository()
        let chat = ChatViewModel(reader: repository)
        _chat = State(initialValue: chat)
        _health = State(initialValue: HealthViewModel(repository: repository, model: chat))
    }

    var body: some Scene {
        WindowGroup {
            ChatView(chat: chat) { showingHealth = true }
                .sheet(isPresented: $showingHealth) {
                    HealthDataView(health: health)
                        #if DEBUG
                    .environment(chat)
                        #endif
                }
                .task {
                    #if DEBUG
                    // Hosted tests supply isolated repositories and discover any seeded model explicitly.

                    guard NSClassFromString("XCTestCase") == nil,
                        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
                    else { return }

                    #endif
                    chat.discover()
                    health.restore()
                }
                .onChange(of: phase) { _, value in
                    if value == .background {
                        health.cancel(reason: .interrupted)
                        chat.suspend(memoryWarning: false)
                    }
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification)
                ) { _ in
                    health.cancel(reason: .memory)
                    chat.suspend(memoryWarning: true)
                }
        }
    }

}
