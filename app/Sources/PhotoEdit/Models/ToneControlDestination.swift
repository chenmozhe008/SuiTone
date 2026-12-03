import Foundation

enum ToneControlDestination: String, CaseIterable, Identifiable {
    case light, curves, color, hsl, wheels, texture, sharpen

    var id: Self { self }

    var group: String {
        switch self {
        case .light, .curves: "light"
        case .color, .hsl, .wheels: "color"
        case .texture, .sharpen: "texture"
        }
    }

    var title: String {
        switch self {
        case .light: "光线"
        case .curves: "曲线"
        case .color: "颜色"
        case .hsl: "八色混色"
        case .wheels: "色轮"
        case .texture: "质感"
        case .sharpen: "锐化"
        }
    }

    var icon: String {
        switch self {
        case .light: "sun.max"
        case .curves: "chart.xyaxis.line"
        case .color: "drop"
        case .hsl: "scope"
        case .wheels: "circle.lefthalf.filled"
        case .texture: "photo"
        case .sharpen: "magnifyingglass"
        }
    }

    static func changed(from before: AdjustmentParameters, to after: AdjustmentParameters) -> [Self] {
        func changed(_ keys: KeyPath<AdjustmentParameters, Double>...) -> Bool {
            keys.contains { before[keyPath: $0] != after[keyPath: $0] }
        }
        return allCases.filter { target in
            switch target {
            case .light:
                changed(\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.blackWhite, \.light)
            case .curves: before.curves != after.curves
            case .color: changed(\.temperature, \.tint, \.saturation, \.vibrance)
            case .hsl: before.hsl != after.hsl
            case .wheels:
                changed(\.shadowHue, \.shadowChroma, \.midtoneHue, \.midtoneChroma,
                        \.highlightHue, \.highlightChroma, \.colorBalance)
            case .texture:
                changed(\.texture, \.clarity, \.dehazeAmt, \.fade) || before.autoDehaze != after.autoDehaze
            case .sharpen: changed(\.sharpenAmount, \.sharpenRadius, \.sharpenDetail, \.sharpenMask)
            }
        }
    }
}

struct ToneControlFocus: Equatable {
    let id = UUID()
    let photoID: String
    let destination: ToneControlDestination
}
