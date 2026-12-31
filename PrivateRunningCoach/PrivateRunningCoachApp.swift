import SwiftUI

@main
struct PrivateRunningCoachApp: App {

    @State private var chat: ChatViewModel
    @State private var health: HealthViewModel
    @Environment(\.scenePhase) private var phase

    init() {
        let chat = ChatViewModel()
        _chat = State(initialValue: chat)
        _health = State(initialValue: HealthViewModel(chat: chat))
    }

    var body: some Scene {
        WindowGroup {
            ChatView(chat: chat, health: health)
                .task {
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
