import SwiftUI
import UIKit

/// 阅读器界面排版、亮度与主题设置面板（遵循 HIG：表单内容层用中性不透明底色，控制项采用系统标准控件）
struct ReaderSettingsSheet: View {
    @State private var settings = AppSettings.shared
    var onLayoutChanged: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                // 亮度调节
                Section("屏幕亮度") {
                    Toggle("跟随系统亮度", isOn: $settings.followSystemBrightness)
                        .onChange(of: settings.followSystemBrightness) { _, follow in
                            if !follow {
                                UIScreen.main.brightness = CGFloat(settings.customBrightness)
                            }
                        }
                    if !settings.followSystemBrightness {
                        HStack(spacing: 12) {
                            Image(systemName: "sun.min")
                                .foregroundStyle(.secondary)
                            Slider(value: $settings.customBrightness, in: 0.05...1.0)
                                .onChange(of: settings.customBrightness) { _, val in
                                    UIScreen.main.brightness = CGFloat(val)
                                }
                            Image(systemName: "sun.max")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // 翻页方式（4 种模式完整对齐安卓阅读）
                Section("翻页模式") {
                    HStack(spacing: 8) {
                        ForEach(PageTurnMode.allCases) { mode in
                            let selected = settings.pageTurnMode == mode
                            Button {
                                settings.pageTurnMode = mode
                                onLayoutChanged()
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: mode.systemImage)
                                        .font(.body)
                                    Text(mode.displayName)
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(selected ? .white : .primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(selected ? Color.accentColor : Color(.tertiarySystemFill))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)

                    HStack {
                        Text("自动翻页间隔")
                        Spacer()
                        Slider(value: $settings.autoPageInterval, in: 3...30, step: 1)
                            .frame(width: 140)
                        Text("\(Int(settings.autoPageInterval))秒")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                // 主题配色
                Section("阅读主题") {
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
                                                .frame(width: 42, height: 42)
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
                        .padding(.vertical, 4)
                    }

                    Toggle("自定义背景与文字颜色", isOn: $settings.useCustomColors)
                        .onChange(of: settings.useCustomColors) { _, _ in onLayoutChanged() }

                    if settings.useCustomColors {
                        ColorPicker("背景颜色", selection: Binding(
                            get: { Color(hex: settings.customBgHex) },
                            set: { settings.customBgHex = $0.toHex(); onLayoutChanged() }
                        ))
                        ColorPicker("文字颜色", selection: Binding(
                            get: { Color(hex: settings.customTextHex) },
                            set: { settings.customTextHex = $0.toHex(); onLayoutChanged() }
                        ))
                    }
                }

                // 字体与排版参数
                Section("字体与排版") {
                    Picker("字体", selection: $settings.fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.rawValue).tag(family)
                        }
                    }
                    .onChange(of: settings.fontFamily) { _, _ in onLayoutChanged() }

                    sliderRow(title: "字号", value: $settings.fontSize, range: 13...32, step: 1, unit: "pt")
                    sliderRow(title: "行距", value: $settings.lineSpacing, range: 2...24, step: 1, unit: "pt")
                    sliderRow(title: "段距", value: $settings.paragraphSpacing, range: 4...28, step: 2, unit: "pt")
                    sliderRow(title: "边距", value: $settings.horizontalMargin, range: 10...42, step: 2, unit: "pt")
                }

                // 简繁转换与辅助开关
                Section("阅读辅助") {
                    Picker("简繁转换", selection: $settings.chineseConvertMode) {
                        Text("原文").tag(0)
                        Text("转简体").tag(1)
                        Text("转繁体").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: settings.chineseConvertMode) { _, _ in onLayoutChanged() }

                    Toggle("段首自动缩进两格", isOn: $settings.indentParagraph)
                        .onChange(of: settings.indentParagraph) { _, _ in onLayoutChanged() }

                    Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                        .onChange(of: settings.keepScreenAwake) { _, newValue in
                            UIApplication.shared.isIdleTimerDisabled = newValue
                        }
                }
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
                .frame(width: 36, alignment: .leading)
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
