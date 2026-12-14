import SwiftUI

/// 深色画布上的次级操作。不依赖系统强调色，避免蓝字叠在暗底上。
struct MatteActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color.white.opacity(isEnabled ? 0.94 : 0.42))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(minHeight: 28)
            .background(Color(white: configuration.isPressed ? 0.31 : 0.22),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.13)))
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}
