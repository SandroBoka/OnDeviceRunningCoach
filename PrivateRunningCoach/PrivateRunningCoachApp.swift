import SwiftUI

@main
struct PrivateRunningCoachApp: App {

    @State private var chat = ChatViewModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ChatView(chat: chat)
                .task { chat.discover() }
                .onChange(of: phase) { _, value in
                    if value == .background { chat.suspend(memoryWarning: false) }
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification)
                ) { _ in
                    chat.suspend(memoryWarning: true)
                }
        }
    }

}
