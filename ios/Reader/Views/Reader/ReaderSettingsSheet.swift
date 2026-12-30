import SwiftUI
import UIKit

/// 阅读器界面排版与主题设置面板（iOS 26/27 Liquid Glass 视觉风格）
struct ReaderSettingsSheet: View {
    @State private var settings = AppSettings.shared
    var onLayoutChanged: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // 翻页方式
                    VStack(alignment: .leading, spacing: 10) {
                        Text("翻页模式")
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 8) {
                            ForEach(PageTurnMode.allCases) { mode in
                                let selected = settings.pageTurnMode == mode
                                Button {
                                    settings.pageTurnMode = mode
                                    onLayoutChanged()
                                } label: {
                                    VStack(spacing: 5) {
                                        Image(systemName: mode.systemImage)
                                            .font(.title3)
                                        Text(mode.displayName)
                                            .font(.caption.weight(.medium))
                                    }
                                    .foregroundStyle(selected ? .white : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(selected ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.thinMaterial))
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .liquidGlassCard(cornerRadius: 20, padding: 14)

                    // 主题配色
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("阅读主题")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Toggle("自定义配色", isOn: $settings.useCustomColors)
                                .labelsHidden()
                                .onChange(of: settings.useCustomColors) { _, _ in onLayoutChanged() }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(ReaderTheme.presets) { theme in
                                    let isSel = !settings.useCustomColors && settings.themeId == theme.id
                                    Button {
                                        settings.useCustomColors = false
                                        settings.themeId = theme.id
                                        onLayoutChanged()
                                    } label: {
                                        VStack(spacing: 5) {
                                            ZStack {
                                                Circle()
                                                    .fill(theme.backgroundColor)
                                                    .frame(width: 44, height: 44)
                                                    .overlay {
                                                        Circle()
                                                            .strokeBorder(isSel ? Color.accentColor : Color.gray.opacity(0.35), lineWidth: isSel ? 2.5 : 1)
                                                    }
                                                Text("阅")
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(theme.textColor)
                                            }
                                            Text(theme.name)
                                                .font(.caption2)
                                                .foregroundStyle(isSel ? Color.accentColor : .secondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if settings.useCustomColors {
                            HStack(spacing: 20) {
                                ColorPicker("背景色", selection: Binding(
                                    get: { Color(hex: settings.customBgHex) },
                                    set: { settings.customBgHex = $0.toHex(); onLayoutChanged() }
                                ))
                                ColorPicker("文字色", selection: Binding(
                                    get: { Color(hex: settings.customTextHex) },
                                    set: { settings.customTextHex = $0.toHex(); onLayoutChanged() }
                                ))
                            }
                            .font(.caption)
                        }
                    }
                    .liquidGlassCard(cornerRadius: 20, padding: 14)

                    // 字体与排版参数
                    VStack(alignment: .leading, spacing: 14) {
                        Text("字体与排版")
                            .font(.subheadline.weight(.semibold))

                        // 字体族选择
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(ReaderFontFamily.allCases) { family in
                                    let isSel = settings.fontFamily == family
                                    Button {
                                        settings.fontFamily = family
                                        onLayoutChanged()
                                    } label: {
                                        Text(family.rawValue)
                                            .font(family.swiftUIFont(size: 13))
                                            .foregroundStyle(isSel ? .white : .primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .liquidGlassCapsule(isSelected: isSel)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        sliderRow(title: "字号", value: $settings.fontSize, range: 13...32, step: 1, unit: "pt")
                        sliderRow(title: "行距", value: $settings.lineSpacing, range: 2...24, step: 1, unit: "pt")
                        sliderRow(title: "段距", value: $settings.paragraphSpacing, range: 4...28, step: 2, unit: "pt")
                        sliderRow(title: "边距", value: $settings.horizontalMargin, range: 10...42, step: 2, unit: "pt")
                    }
                    .liquidGlassCard(cornerRadius: 20, padding: 14)

                    // 简繁转换与辅助开关
                    VStack(spacing: 12) {
                        HStack {
                            Text("简繁转换")
                                .font(.subheadline)
                            Spacer()
                            Picker("", selection: $settings.chineseConvertMode) {
                                Text("原文").tag(0)
                                Text("简体").tag(1)
                                Text("繁体").tag(2)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 170)
                            .onChange(of: settings.chineseConvertMode) { _, _ in onLayoutChanged() }
                        }

                        Divider()

                        Toggle("段首自动缩进两格", isOn: $settings.indentParagraph)
                            .font(.subheadline)
                            .onChange(of: settings.indentParagraph) { _, _ in onLayoutChanged() }

                        Divider()

                        Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                            .font(.subheadline)
                            .onChange(of: settings.keepScreenAwake) { _, newValue in
                                UIApplication.shared.isIdleTimerDisabled = newValue
                            }
                    }
                    .liquidGlassCard(cornerRadius: 20, padding: 14)
                }
                .padding(16)
            }
            .navigationTitle("阅读排版设置")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.medium))
                .frame(width: 34, alignment: .leading)
            Slider(value: value, in: range, step: step) { editing in
                if !editing { onLayoutChanged() }
            }
            Text("\(Int(value.wrappedValue))\(unit)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }
}
