import SwiftUI
import UIKit

// MARK: - Apple Official HIG Materials / Liquid Glass 适配层
// 严格遵循 Apple Developer Documentation《Adopting Liquid Glass》与 HIG《Materials》：
// 1. Liquid Glass 仅用于功能层（导航、工具栏、标签栏、悬浮按钮、分段控件、阅读器悬浮 HUD）。
// 2. 内容层（列表、卡片正文、详情内容、设置项）不使用玻璃，采用系统语义化中性不透明表面。
// 3. Regular 变体用于常规功能控件；Clear 变体仅浮于照片/封面上，且亮背景叠加约 35% 深色遮罩确保可读性。
// 4. 在 iOS 26+ SDK 编译与运行时优先使用系统原生 `.glassEffect(_:in:)`，低版本回退到系统 Material，
//    并完整响应深色模式、动态字体（Dynamic Type）、Reduce Transparency 与 Increase Contrast。

enum LiquidGlassVariant {
    /// 常规功能层液态玻璃（导航、工具栏、悬浮控件、分段控件）
    case regular
    /// 透明玻璃变体（仅用于叠加在照片/封面媒体上，自动在亮背景叠加 ~35% 深色遮罩）
    case clearOverMedia
}

/// 功能层 Liquid Glass 圆角容器修饰符
struct LiquidGlassSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var variant: LiquidGlassVariant = .regular
    var cornerRadius: CGFloat = 26
    var padding: CGFloat = 14
    var interactive: Bool = false

    private var isHighContrast: Bool { contrast == .increased }

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            switch variant {
            case .regular:
                content
                    .padding(padding)
                    .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            case .clearOverMedia:
                content
                    .padding(padding)
                    .background(shape.fill(Color.black.opacity(0.35)))
                    .glassEffect(interactive ? .clear.interactive() : .clear, in: shape)
            }
        } else {
            fallbackSurface(content: content, shape: shape)
        }
        #else
        fallbackSurface(content: content, shape: shape)
        #endif
    }

    private func fallbackSurface(content: Content, shape: RoundedRectangle) -> some View {
        content
            .padding(padding)
            .background {
                ZStack {
                    switch variant {
                    case .regular:
                        if reduceTransparency {
                            shape.fill(Color(.secondarySystemBackground))
                        } else {
                            shape.fill(.regularMaterial)
                        }
                    case .clearOverMedia:
                        if reduceTransparency {
                            shape.fill(Color.black.opacity(0.78))
                        } else {
                            shape.fill(Color.black.opacity(0.35))
                            shape.fill(.ultraThinMaterial)
                        }
                    }

                    shape.strokeBorder(
                        LinearGradient(
                            colors: borderColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isHighContrast ? 1.5 : 0.85
                    )
                }
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.34 : 0.10),
                    radius: 14,
                    x: 0,
                    y: 5
                )
            }
    }

    private var borderColors: [Color] {
        if isHighContrast {
            return [Color.primary.opacity(0.60), Color.primary.opacity(0.38)]
        }
        switch variant {
        case .clearOverMedia:
            return [.white.opacity(0.42), .white.opacity(0.14)]
        case .regular:
            return colorScheme == .dark
                ? [.white.opacity(0.24), .white.opacity(0.06)]
                : [.white.opacity(0.75), .black.opacity(0.08)]
        }
    }
}

/// 功能层 Liquid Glass 胶囊控件修饰符（用于分段筛选、悬浮按钮、媒体上角标）
struct LiquidGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var isSelected: Bool = false
    var variant: LiquidGlassVariant = .regular
    var interactive: Bool = true

    private var isHighContrast: Bool { contrast == .increased }

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = Capsule(style: .continuous)
        if isSelected {
            content
                .background {
                    shape
                        .fill(Color.accentColor)
                        .overlay {
                            shape.strokeBorder(
                                isHighContrast ? Color.primary.opacity(0.75) : Color.white.opacity(0.28),
                                lineWidth: isHighContrast ? 1.5 : 0.8
                            )
                        }
                }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), !reduceTransparency {
                switch variant {
                case .regular:
                    content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                case .clearOverMedia:
                    content
                        .background(shape.fill(Color.black.opacity(0.35)))
                        .glassEffect(interactive ? .clear.interactive() : .clear, in: shape)
                }
            } else {
                fallbackCapsule(content: content, shape: shape)
            }
            #else
            fallbackCapsule(content: content, shape: shape)
            #endif
        }
    }

    private func fallbackCapsule(content: Content, shape: Capsule) -> some View {
        content
            .background {
                ZStack {
                    switch variant {
                    case .regular:
                        if reduceTransparency {
                            shape.fill(Color(.tertiarySystemBackground))
                        } else {
                            shape.fill(.regularMaterial)
                        }
                    case .clearOverMedia:
                        if reduceTransparency {
                            shape.fill(Color.black.opacity(0.78))
                        } else {
                            shape.fill(Color.black.opacity(0.35))
                            shape.fill(.ultraThinMaterial)
                        }
                    }

                    shape.strokeBorder(
                        isHighContrast
                            ? Color.primary.opacity(0.58)
                            : (variant == .clearOverMedia
                               ? Color.white.opacity(0.38)
                               : (colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.10))),
                        lineWidth: isHighContrast ? 1.4 : 0.8
                    )
                }
            }
    }
}

/// 内容层不透明中性卡片修饰符（遵循 HIG：内容层不使用玻璃，保证阅读与浏览清晰度）
struct ContentSurfaceCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var cornerRadius: CGFloat = 20
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                shape
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay {
                        shape.strokeBorder(
                            contrast == .increased
                                ? Color.primary.opacity(0.38)
                                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                            lineWidth: contrast == .increased ? 1.2 : 0.6
                        )
                    }
            }
    }
}

/// 中性语义化页面底色（遵循 HIG 自动适配深浅色模式）
struct NeutralPageBackground: View {
    var body: some View {
        Color(.systemGroupedBackground)
            .ignoresSafeArea()
    }
}

/// 左对齐大号加粗分组标题（支持系统 Dynamic Type 缩放）
struct HIGSectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Spacer()
            if let trailing, !trailing.isEmpty {
                Text(trailing)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 统一书籍封面组件（支持网络 URL、本地沙盒图片与中性装帧占位封面）
struct BookCoverView: View {
    let coverUrl: String?
    let title: String
    let author: String
    var cornerRadius: CGFloat = 14

    var body: some View {
        Group {
            if let coverUrl, !coverUrl.isEmpty {
                if coverUrl.hasPrefix("http://") || coverUrl.hasPrefix("https://"),
                   let url = URL(string: coverUrl) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            placeholderCover
                        }
                    }
                } else if FileManager.default.fileExists(atPath: coverUrl),
                          let uiImage = UIImage(contentsOfFile: coverUrl) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholderCover
                }
            } else {
                placeholderCover
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)
    }

    private var placeholderCover: some View {
        let palettes: [(String, String)] = [
            ("#4A5568", "#2D3748"),
            ("#5C544B", "#3B352F"),
            ("#4A6157", "#2F4239"),
            ("#575266", "#393545"),
            ("#6B5358", "#473539"),
            ("#4B5F6B", "#2F3E47")
        ]
        let idx = abs(title.hashValue) % palettes.count
        let pair = palettes[idx]

        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(hex: pair.0), Color(hex: pair.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            HStack(spacing: 0) {
                Rectangle()
                    .fill(.white.opacity(0.14))
                    .frame(width: 5)
                    .padding(.leading, 8)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if !author.isEmpty {
                    Text(author)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .padding(.leading, 5)
        }
    }
}

extension View {
    func liquidGlassSurface(
        variant: LiquidGlassVariant = .regular,
        cornerRadius: CGFloat = 26,
        padding: CGFloat = 14,
        interactive: Bool = false
    ) -> some View {
        modifier(LiquidGlassSurfaceModifier(variant: variant, cornerRadius: cornerRadius, padding: padding, interactive: interactive))
    }

    func liquidGlassCapsule(
        isSelected: Bool = false,
        variant: LiquidGlassVariant = .regular,
        interactive: Bool = true
    ) -> some View {
        modifier(LiquidGlassCapsuleModifier(isSelected: isSelected, variant: variant, interactive: interactive))
    }

    func contentSurfaceCard(cornerRadius: CGFloat = 20, padding: CGFloat = 14) -> some View {
        modifier(ContentSurfaceCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}
