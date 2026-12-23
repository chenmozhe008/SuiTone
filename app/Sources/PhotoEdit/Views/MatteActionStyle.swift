import SwiftUI

/// 全站统一的 macOS 26 原生 Liquid Glass 卡片（低版本自动回退 ultraThinMaterial）。
struct AppleGlassCard: ViewModifier {
    var cornerRadius: CGFloat = 14
    var tintColor: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(
                tintColor.map { Glass.regular.tint($0) } ?? .regular,
                in: shape
            )
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background(Color.white.opacity(0.05), in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        }
    }
}

/// 全站统一的 macOS 26 原生 Liquid Glass 胶囊（用于工具条、分段底座、建议芯片、菜单按钮）。
struct AppleGlassCapsule: ViewModifier {
    var tintColor: Color? = nil
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let base = tintColor.map { Glass.regular.tint($0) } ?? Glass.regular
            content.glassEffect(interactive ? base.interactive() : base, in: Capsule())
        } else {
            content
                .background(tintColor ?? Color.white.opacity(0.09), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.65))
        }
    }
}

extension View {
    func appleGlassCard(cornerRadius: CGFloat = 14, tintOpacity: Double = 0.055) -> some View {
        modifier(AppleGlassCard(cornerRadius: cornerRadius, tintColor: nil))
    }

    func appleGlassCard(cornerRadius: CGFloat = 14, tint: Color?) -> some View {
        modifier(AppleGlassCard(cornerRadius: cornerRadius, tintColor: tint))
    }

    func appleGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(AppleGlassCapsule(tintColor: tint, interactive: interactive))
    }
}

/// 统一的 Apple 细分隔线。
struct AppleHairline: View {
    var vertical = false
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.09))
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
    }
}

/// 深色画布上的次级操作：真 macOS 26 原生 Liquid Glass 胶囊按钮。
struct MatteActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(isEnabled ? (configuration.isPressed ? 1.0 : 0.90) : 0.38))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .appleGlassCapsule(
                tint: configuration.isPressed ? Color.white.opacity(0.16) : nil,
                interactive: isEnabled
            )
            .contentShape(Capsule())
    }
}

/// 主操作按钮：真 macOS 26 原生 tinted Liquid Glass 胶囊（如 生成新版本、一键本机分层、应用筛选）。
struct GlassPrimaryButtonStyle: ButtonStyle {
    var tint: Color = Color(red: 0.22, green: 0.52, blue: 0.92)
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white.opacity(isEnabled ? 1.0 : 0.55))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 34)
            .appleGlassCapsule(
                tint: tint.opacity(isEnabled ? (configuration.isPressed ? 0.92 : 0.72) : 0.34),
                interactive: isEnabled
            )
            .contentShape(Capsule())
    }
}
