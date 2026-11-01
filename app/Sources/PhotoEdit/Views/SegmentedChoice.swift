import SwiftUI

/// 面板里「二选一／三选一」的统一分段开关。
///
/// 以前同一个应用里混着两种：系统 `Picker(.segmented)` 只有 24pt 高、选中只是比底色亮一点，
/// 自绘的分段（选区卡的添加／减去）却是 36pt、蓝底白字。同一件事两种长相。
/// 现在这类选择一律走这里：一块深底上等宽的几格，选中那格填 `ToolAccent.blue`，
/// 高度默认 44，带第二行小字时按 54 给。
struct SegmentedChoice<Value: Hashable>: View {
    struct Option {
        var value: Value
        var title: String
        var icon: String? = nil
        /// 第二行小字：这一项会做什么。有任意一项写了，所有项都按两行排。
        var detail: String? = nil
        var help: String? = nil
    }

    var options: [Option]
    @Binding var selection: Value
    var height: CGFloat = 44
    var disabled = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                segment(option)
            }
        }
        .padding(3)
        .frame(height: height)
        .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(ToolAccent.idleBorder))
        .disabled(disabled)
    }

    private func segment(_ option: Option) -> some View {
        let active = option.value == selection
        return Button { selection = option.value } label: {
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    if let icon = option.icon {
                        Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                    }
                    Text(option.title)
                        .font(.callout.weight(active ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.72))
                if let detail = option.detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(active ? Color.white.opacity(0.8) : Color.white.opacity(0.42))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if active { RoundedRectangle(cornerRadius: 9).fill(ToolAccent.blue.fill) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .stroke(active ? ToolAccent.blue.border : Color.clear, lineWidth: active ? 1.2 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(option.help ?? option.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
