import SwiftUI

struct ComposerButtonStyle: ButtonStyle {

    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title)
            .frame(width: 44, height: 44)
            .foregroundStyle(
                enabled
                    ? Color.accentColor
                    : Color.secondary
                        .opacity(0.35)
            )
            .opacity(configuration.isPressed ? 0.6 : 1)
    }

}
