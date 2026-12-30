import SwiftUI
import UIKit

// MARK: - iOS 26/27 Liquid Glass 现代原生视觉系统（兼容 iOS 17+ SDK 编译）

/// 液态玻璃卡片容器修饰符（半透明磨砂 + 顶部高光镜面描边 + 柔光深度阴影）
struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    var padding: CGFloat = 14
    var interactive: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(0.60),
                                        .white.opacity(0.18),
                                        .white.opacity(0.05)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: .black.opacity(0.08), radius: 14, x: 0, y: 6)
            }
    }
}

/// 液态玻璃胶囊按钮/筛选条修饰符
struct LiquidGlassCapsuleModifier: ViewModifier {
    var isSelected: Bool = false

    func body(content: Content) -> some View {
        content
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Color.accentColor.gradient)
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(.white.opacity(0.45), lineWidth: 0.8)
                        }
                        .shadow(color: Color.accentColor.opacity(0.28), radius: 8, x: 0, y: 4)
                } else {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(.white.opacity(0.32), lineWidth: 0.8)
                        }
                }
            }
    }
}

/// 页面柔光渐变背景（模拟 iOS 26/27 空间纵深氛围层，适配深浅色模式）
struct LiquidAmbientBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark ? Color(hex: "#0D0E12") : Color(hex: "#F4F3F0"))
                .ignoresSafeArea()

            // 顶部柔光球体透射层，衬托 Liquid Glass 磨砂折射
            GeometryReader { geo in
                Circle()
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.12))
                    .frame(width: geo.size.width * 0.85)
                    .blur(radius: 80)
                    .offset(x: -geo.size.width * 0.25, y: -geo.size.height * 0.12)

                Circle()
                    .fill(Color.blue.opacity(colorScheme == .dark ? 0.12 : 0.08))
                    .frame(width: geo.size.width * 0.75)
                    .blur(radius: 90)
                    .offset(x: geo.size.width * 0.35, y: geo.size.height * 0.55)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

/// 统一书籍封面组件（支持网络 URL、本地沙盒图片与优雅书名渐变占位封面）
struct BookCoverView: View {
    let coverUrl: String?
    let title: String
    let author: String
    var cornerRadius: CGFloat = 12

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
                .strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 4)
    }

    private var placeholderCover: some View {
        let palettes: [(String, String)] = [
            ("#C27A54", "#8D4C32"),
            ("#4E7B9C", "#2F506B"),
            ("#5A8C72", "#345E4A"),
            ("#7F649B", "#4F3B69"),
            ("#B36B78", "#7A3D49"),
            ("#607B8B", "#3A4F5C")
        ]
        let idx = abs(title.hashValue) % palettes.count
        let pair = palettes[idx]

        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(hex: pair.0), Color(hex: pair.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // 装帧装饰竖线
            HStack(spacing: 0) {
                Rectangle()
                    .fill(.white.opacity(0.16))
                    .frame(width: 6)
                    .padding(.leading, 8)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if !author.isEmpty {
                    Text(author)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .padding(.leading, 6)
        }
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 22, padding: CGFloat = 14) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, padding: padding))
    }

    func liquidGlassCapsule(isSelected: Bool = false) -> some View {
        modifier(LiquidGlassCapsuleModifier(isSelected: isSelected))
    }
}
