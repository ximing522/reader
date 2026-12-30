import SwiftUI
import UIKit

// MARK: - 统一设计令牌（Apple Books 书房视觉体系 + 系统 iOS 蓝 #007AFF + iOS 27 Liquid Glass 功能层规范）

enum DesignTokens {
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    enum CornerRadius {
        static let cover: CGFloat = 8
        static let control: CGFloat = 12
        static let card: CGFloat = 18
        static let panel: CGFloat = 24
        static let sheet: CGFloat = 28
    }

    enum Typography {
        static let sectionTitle: Font = .title2.weight(.bold)
        static let cardTitle: Font = .headline
        static let body: Font = .subheadline
        static let caption: Font = .caption
        static let badge: Font = .caption2.weight(.semibold)
    }

    enum Colors {
        static var pageBackground: Color { Color(.systemBackground) }
        static var cardSurface: Color { Color(.secondarySystemBackground) }
        static var subtleFill: Color { Color(.tertiarySystemFill) }
        static var accent: Color { Color.accentColor } // iOS 系统蓝 #007AFF (浅色) / #0A84FF (深色)
        static var mediaScrim: Color { Color.black.opacity(0.35) }
    }
}

// MARK: - Apple Books 书房质感 + Apple Official HIG Materials / Liquid Glass 适配层
// 严格遵循 Apple Developer Documentation《Adopting Liquid Glass》与 HIG《Materials》：
// 1. Liquid Glass 仅用于功能层（导航、工具栏、标签栏、悬浮按钮、分段控件、阅读器悬浮 HUD）。
// 2. 内容层（书架、书单、详情正文、阅读画布、设置表单）严格不用玻璃，采用 Apple Books 风格纯净中性系统底色。
// 3. Regular 变体用于常规功能控件；Clear 变体仅浮于封面/媒体之上并叠加约 35% 深色保护遮罩。
// 4. 在 iOS 26+ SDK 编译与运行时调用原生 `.glassEffect(_:in:)`，低版本回退官方 Material，
//    并完整适配深色模式、Dynamic Type、Reduce Transparency 与 Increase Contrast。

enum LiquidGlassVariant {
    case regular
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

/// 功能层 Liquid Glass 胶囊控件修饰符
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
                                isHighContrast ? Color.primary : Color.white.opacity(0.24),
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

/// Apple Books 风格不透明中性内容卡片（浅色模式柔和纸感卡片 + 深色模式炭灰卡片，严禁使用玻璃）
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
                    .fill(Color(.secondarySystemBackground))
                    .overlay {
                        shape.strokeBorder(
                            contrast == .increased
                                ? Color.primary.opacity(0.38)
                                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                            lineWidth: contrast == .increased ? 1.2 : 0.5
                        )
                    }
            }
    }
}

/// Apple Books 风格纯净书房背景（浅色纯白纸感、深色沉静墨黑，无杂乱装饰）
struct NeutralPageBackground: View {
    var body: some View {
        Color(.systemBackground)
            .ignoresSafeArea()
    }
}

/// Apple Books 风格左对齐大号加粗分组标题（支持系统 Dynamic Type）
struct HIGSectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
            Spacer()
            if let trailing, !trailing.isEmpty {
                Text(trailing)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Apple Books 质感立体书籍封面（接入 ImageCacheService 二级缓存与后台降采样解码，零闪烁、120fps 顺滑滚动）
struct BookCoverView: View {
    let coverUrl: String?
    let title: String
    let author: String
    var cornerRadius: CGFloat = 8

    @State private var loadedImage: UIImage?

    var body: some View {
        let syncImage = loadedImage ?? (coverUrl.flatMap { ImageCacheService.shared.memoryCachedImage(for: $0) })

        ZStack(alignment: .leading) {
            Group {
                if let uiImage = syncImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholderCover
                }
            }

            // Apple Books 经典左侧书脊立体微光与折痕
            LinearGradient(
                colors: [
                    .black.opacity(0.18),
                    .white.opacity(0.18),
                    .black.opacity(0.08),
                    .clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 8)
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        // 使用独立实心圆角矩形承接阴影，让 CoreAnimation 走解析 shadowPath，滚动零离屏渲染开销
        .background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .shadow(color: .black.opacity(0.14), radius: 5, x: 0, y: 3)
        }
        .task(id: coverUrl) {
            guard let url = coverUrl, !url.isEmpty else {
                loadedImage = nil
                return
            }
            if let mem = ImageCacheService.shared.memoryCachedImage(for: url) {
                loadedImage = mem
                return
            }
            loadedImage = await ImageCacheService.shared.loadImage(source: url, maxPixelSize: 320)
        }
    }

    private var placeholderCover: some View {
        let palettes: [(String, String)] = [
            ("#3F4A59", "#252C36"),
            ("#5B5248", "#3A342E"),
            ("#42584D", "#283931"),
            ("#524D61", "#34303F"),
            ("#654D52", "#433135"),
            ("#455763", "#2A3740")
        ]
        let idx = abs(title.hashValue) % palettes.count
        let pair = palettes[idx]

        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(hex: pair.0), Color(hex: pair.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(.caption, design: .serif, weight: .bold))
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
            .padding(.leading, 4)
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

    /// 全 App 统一 Apple Books 列表样式（原生安全区传播 + 底部预留 28pt 防 iOS 26/27 悬浮 Liquid Glass 标签栏遮挡）
    func appleBooksListSurface() -> some View {
        self
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(NeutralPageBackground())
            .contentMargins(.bottom, 28, for: .scrollContent)
    }

    /// 全 App 统一 iOS 27 弹窗样式（大圆角 + 顶部拖拽指示条 + 统一 iOS 蓝主题色）
    func appleBooksSheetStyle() -> some View {
        self
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .tint(Color.accentColor)
    }
}
