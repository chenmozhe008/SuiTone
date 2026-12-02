import SwiftUI

struct SharpDetailView: View {
    let store: WorkspaceStore
    let navigatorPath: String
    let ratio: CGFloat
    let point: CGPoint
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geometry in
            if let image = store.sharpDetailFrame {
                let width = CGFloat(image.width) / displayScale
                let height = CGFloat(image.height) / displayScale
                Image(image, scale: displayScale, label: Text("100% 锐化细节"))
                    .resizable().interpolation(.none)
                    .frame(width: width, height: height)
                    .position(x: alignedCenter(width, in: geometry.size.width),
                              y: alignedCenter(height, in: geometry.size.height))
            } else if store.sharpDetailFailed {
                Text("细节预览失败，点右上角小图重试")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipped()
        .overlay(alignment: .topTrailing) { navigator.padding(12) }
        .overlay(alignment: .bottomLeading) {
            let status = store.sharpDetailFailed ? " · 更新失败" : (store.sharpDetailLoading ? " · 正在更新" : "")
            Text("100% · 空格返回整图" + status)
                .font(.caption.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(.black.opacity(0.75), in: Capsule())
                .padding(12).allowsHitTesting(false)
        }
    }

    private func alignedCenter(_ dimension: CGFloat, in available: CGFloat) -> CGFloat {
        floor((available - dimension) * displayScale / 2) / displayScale + dimension / 2
    }

    private var navigator: some View {
        let width = min(134, 100 * ratio), height = width / ratio
        return LocalPhoto(path: navigatorPath).frame(width: width, height: height)
            .overlay {
                Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 10, height: 10)
                    .shadow(color: .black, radius: 2)
                    .position(x: point.x * width, y: point.y * height).allowsHitTesting(false)
            }
            .overlay { Rectangle().strokeBorder(.white.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                let selected = CGPoint(x: min(1, max(0, tap.location.x / width)),
                                       y: min(1, max(0, tap.location.y / height)))
                if selected == store.sharpDetailPoint { store.refreshSharpDetail() }
                else { store.sharpDetailPoint = selected }
            })
            .help("点击选择要查看的细节")
            .accessibilityLabel("细节定位")
    }
}
