import SwiftUI

/// 脆皮卡片风（Cuipi Card UI）+ 参考图高通透极简令牌体系
/// 严格遵循：浅灰画布、纯白 20px 浮卡无实线外框、14px 浅灰分组面板 + 1px 虚线行分隔、
/// 实心胶囊控件（高度 >= 32px，每组仅主动作使用强调色）、完整浅/暗双主题。
struct CuipiPalette: Equatable {
    let canvas: Color
    let page: Color
    let ink: Color
    let mute: Color
    let group: Color
    let dash: Color
    let chip: Color
    let chipInk: Color
    let primary: Color
    let primarySolid: Color
    let primarySoft: Color
    let ctaSolid: Color
    let ctaInk: Color
    let danger: Color
    let dangerSoft: Color
    let success: Color
    let successSoft: Color
    let warning: Color
    let warningSoft: Color
    let shadowPrimary: Color
    let shadowSecondary: Color

    static let light = CuipiPalette(
        canvas: Color(hex: 0xF2F3F6),
        page: Color(hex: 0xFFFFFF),
        ink: Color(hex: 0x1F1F25),
        mute: Color(hex: 0x6E6E76),
        group: Color(hex: 0xF6F6F8),
        dash: Color(hex: 0xD8D8DF),
        chip: Color(hex: 0xECECEE),
        chipInk: Color(hex: 0x1F1F25),
        primary: Color(hex: 0x1A73E8),
        primarySolid: Color(hex: 0x1A73E8),
        primarySoft: Color(hex: 0xE8F0FE),
        ctaSolid: Color(hex: 0x15171E),
        ctaInk: Color(hex: 0xFFFFFF),
        danger: Color(hex: 0xD9575F),
        dangerSoft: Color(hex: 0xFDECEE),
        success: Color(hex: 0x16A34A),
        successSoft: Color(hex: 0xE6F6EC),
        warning: Color(hex: 0xD97706),
        warningSoft: Color(hex: 0xFEF3C7),
        shadowPrimary: Color.black.opacity(0.08),
        shadowSecondary: Color.black.opacity(0.03)
    )

    static let dark = CuipiPalette(
        canvas: Color(hex: 0x101319),
        page: Color(hex: 0x1C2029),
        ink: Color(hex: 0xEEF1F6),
        mute: Color(hex: 0x9AA4B4),
        group: Color(hex: 0x14171E),
        dash: Color(hex: 0x343B49),
        chip: Color(hex: 0x2A303C),
        chipInk: Color(hex: 0xEEF1F6),
        primary: Color(hex: 0x60A5FA),
        primarySolid: Color(hex: 0x2563EB),
        primarySoft: Color(hex: 0x1D2D4A),
        ctaSolid: Color(hex: 0xEEF1F6),
        ctaInk: Color(hex: 0x101319),
        danger: Color(hex: 0xE35D66),
        dangerSoft: Color(hex: 0x3A1F25),
        success: Color(hex: 0x22C55E),
        successSoft: Color(hex: 0x183225),
        warning: Color(hex: 0xF59E0B),
        warningSoft: Color(hex: 0x3A2B12),
        shadowPrimary: Color.black.opacity(0.42),
        shadowSecondary: Color.black.opacity(0.24)
    )

    static func forScheme(_ isDark: Bool) -> CuipiPalette {
        isDark ? .dark : .light
    }
}

extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Environment Key

private struct CuipiPaletteKey: EnvironmentKey {
    static let defaultValue: CuipiPalette = .light
}

extension EnvironmentValues {
    var palette: CuipiPalette {
        get { self[CuipiPaletteKey.self] }
        set { self[CuipiPaletteKey.self] = newValue }
    }
}

// MARK: - Core Reusable Components

/// 20px 大圆角纯白浮卡（无实线外框，两层柔光阴影）
struct CuipiCard<Content: View>: View {
    @Environment(\.palette) private var p
    var padding: CGFloat = 20
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(p.page)
                    .shadow(color: p.shadowPrimary, radius: 22, x: 0, y: 10)
                    .shadow(color: p.shadowSecondary, radius: 4, x: 0, y: 2)
            )
    }
}

/// 14px 圆角浅灰分组面板（禁止卡片套卡片，内部用虚线分隔行）
struct CuipiGroup<Content: View>: View {
    @Environment(\.palette) private var p
    var padding: CGFloat = 0
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(p.group)
            )
    }
}

/// 1px 虚线行分隔符（纯 Shape 实现，零 GeometryReader 布局开销）
private struct HorizontalLineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

struct CuipiDashedDivider: View {
    @Environment(\.palette) private var p

    var body: some View {
        HorizontalLineShape()
            .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .foregroundStyle(p.dash)
            .frame(height: 1)
    }
}

/// 实心圆角胶囊按钮（高度 >= 34px，禁止半透明糊底）
enum CuipiButtonKind {
    case cta       // 参考图标志性深墨黑胶囊主按钮
    case primary   // 脆皮蓝实心主动作
    case neutral   // 中性浅灰实心胶囊
    case selected  // 浅蓝选中态胶囊
    case danger    // 危险实心红
    case success   // 成功实心绿
}

struct CuipiPillButton: View {
    @Environment(\.palette) private var p
    let title: String
    var icon: String? = nil
    var kind: CuipiButtonKind = .neutral
    var height: CGFloat = 36
    var fullWidth: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    private var bg: Color {
        switch kind {
        case .cta: return p.ctaSolid
        case .primary: return p.primarySolid
        case .neutral: return p.chip
        case .selected: return p.primarySoft
        case .danger: return p.danger
        case .success: return p.success
        }
    }

    private var fg: Color {
        switch kind {
        case .cta: return p.ctaInk
        case .primary, .danger, .success: return .white
        case .neutral: return p.chipInk
        case .selected: return p.primary
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: max(32, height))
            .background(Capsule().fill(bg))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
    }
}

/// 单色线性标题头（无底框、无分隔线、标题防竖排）
struct CuipiSectionHeader: View {
    @Environment(\.palette) private var p
    let title: String
    var icon: String? = nil
    var trailingText: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(p.ink)
            }
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(p.ink)
                .fixedSize(horizontal: true, vertical: false)
            Spacer()
            if let trailingText {
                Text(trailingText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(p.primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }
}
