import SwiftUI
import UIKit

/// 阅读排版与个性化设置面板（参考 Apple 图书 Themes & Settings + 完整对齐安卓开源阅读 ReadBookConfig）
/// 支持顶部实时排版预览，所有调整即时持久化并实时作用于阅读页。
struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = AppSettings.shared
    var isStandalone: Bool = false
    var onLayoutChanged: () -> Void = {}

    var body: some View {
        Group {
            if isStandalone {
                settingsForm
            } else {
                NavigationStack {
                    settingsForm
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private var settingsForm: some View {
        Form {
                // 实时效果预览（所见即所得）
                Section("实时排版预览") {
                    livePreviewCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                        .listRowBackground(Color.clear)
                }

                // Apple Books 经典纸感主题 + 自定义背景/字色
                Section("阅读主题与背景色") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ReaderTheme.presets) { theme in
                                let isSel = !settings.useCustomColors && settings.themeId == theme.id
                                Button {
                                    settings.useCustomColors = false
                                    settings.themeId = theme.id
                                    onLayoutChanged()
                                } label: {
                                    VStack(spacing: 6) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(theme.backgroundColor)
                                            .frame(width: 58, height: 42)
                                            .overlay {
                                                Text("Aa")
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(theme.textColor)
                                            }
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(
                                                        isSel ? Color.accentColor : Color.primary.opacity(0.18),
                                                        lineWidth: isSel ? 2.5 : 0.8
                                                    )
                                            }
                                        Text(theme.name)
                                            .font(.caption2.weight(isSel ? .bold : .regular))
                                            .foregroundStyle(isSel ? Color.accentColor : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }

                    Toggle("自定义背景与文字颜色", isOn: $settings.useCustomColors)
                        .onChange(of: settings.useCustomColors) { _, _ in onLayoutChanged() }

                    if settings.useCustomColors {
                        ColorPicker("自定义背景色", selection: Binding(
                            get: { Color(hex: settings.customBgHex) },
                            set: { settings.customBgHex = $0.toHex(); onLayoutChanged() }
                        ))
                        ColorPicker("自定义文字色", selection: Binding(
                            get: { Color(hex: settings.customTextHex) },
                            set: { settings.customTextHex = $0.toHex(); onLayoutChanged() }
                        ))
                    }
                }

                // 字体、字重与字号
                Section("字体与字号") {
                    Picker("字体样式", selection: $settings.fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.rawValue).tag(family)
                        }
                    }
                    .onChange(of: settings.fontFamily) { _, _ in onLayoutChanged() }

                    HStack {
                        Text("字重")
                        Spacer()
                        Picker("字重", selection: $settings.fontWeightLevel) {
                            Text("常规").tag(0)
                            Text("中等").tag(1)
                            Text("加粗").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                        .onChange(of: settings.fontWeightLevel) { _, _ in onLayoutChanged() }
                    }

                    HStack(spacing: 10) {
                        Button {
                            settings.fontSize = max(12, settings.fontSize - 1)
                            onLayoutChanged()
                        } label: {
                            Text("A-")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 42, height: 32)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Slider(value: $settings.fontSize, in: 12...36, step: 1)
                            .onChange(of: settings.fontSize) { _, _ in onLayoutChanged() }

                        Button {
                            settings.fontSize = min(36, settings.fontSize + 1)
                            onLayoutChanged()
                        } label: {
                            Text("A+")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 42, height: 32)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Text("\(Int(settings.fontSize))pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                // 间距与边距（完整对齐 Legado ReadBookConfig）
                Section("行距、字距、段距与页边距") {
                    liveSliderRow(title: "行距", value: $settings.lineSpacing, range: 0...28, step: 1, format: { "\(Int($0))pt" })
                    liveSliderRow(title: "字距", value: $settings.letterSpacing, range: 0...4, step: 0.2, format: { String(format: "%.1f", $0) })
                    liveSliderRow(title: "段距", value: $settings.paragraphSpacing, range: 0...32, step: 2, format: { "\(Int($0))pt" })
                    liveSliderRow(title: "左右边距", value: $settings.horizontalMargin, range: 8...48, step: 2, format: { "\(Int($0))pt" })
                    liveSliderRow(title: "上下边距", value: $settings.verticalMargin, range: 6...44, step: 2, format: { "\(Int($0))pt" })
                }

                // 段落与标题排版
                Section("段落与标题排版") {
                    Toggle("段首自动缩进两格", isOn: $settings.indentParagraph)
                        .onChange(of: settings.indentParagraph) { _, _ in onLayoutChanged() }

                    Toggle("正文两端对齐", isOn: $settings.textJustified)
                        .onChange(of: settings.textJustified) { _, _ in onLayoutChanged() }

                    HStack {
                        Text("章节标题")
                        Spacer()
                        Picker("章节标题", selection: $settings.titleAlignment) {
                            Text("左对齐").tag(0)
                            Text("居中").tag(1)
                            Text("隐藏").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                        .onChange(of: settings.titleAlignment) { _, _ in onLayoutChanged() }
                    }

                    HStack {
                        Text("简繁转换")
                        Spacer()
                        Picker("简繁转换", selection: $settings.chineseConvertMode) {
                            Text("原文").tag(0)
                            Text("简体").tag(1)
                            Text("繁体").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                        .onChange(of: settings.chineseConvertMode) { _, _ in onLayoutChanged() }
                    }
                }

                // 翻页方式与亮度
                Section("翻页方式与屏幕显示") {
                    HStack(spacing: 8) {
                        ForEach(PageTurnMode.allCases) { mode in
                            let selected = settings.pageTurnMode == mode
                            Button {
                                settings.pageTurnMode = mode
                                onLayoutChanged()
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: mode.systemImage).font(.body)
                                    Text(mode.displayName).font(.caption2.weight(.medium))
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

                    Toggle("跟随系统亮度", isOn: $settings.followSystemBrightness)
                        .onChange(of: settings.followSystemBrightness) { _, follow in
                            if !follow { UIScreen.main.brightness = CGFloat(settings.customBrightness) }
                        }

                    if !settings.followSystemBrightness {
                        HStack(spacing: 12) {
                            Image(systemName: "sun.min").foregroundStyle(.secondary)
                            Slider(value: $settings.customBrightness, in: 0.05...1.0)
                                .onChange(of: settings.customBrightness) { _, val in
                                    UIScreen.main.brightness = CGFloat(val)
                                }
                            Image(systemName: "sun.max").foregroundStyle(.secondary)
                        }
                    }

                    liveSliderRow(title: "自动翻页", value: $settings.autoPageInterval, range: 3...30, step: 1, format: { "\(Int($0))秒" })

                    Toggle("阅读时隐藏状态栏", isOn: $settings.hideStatusBar)

                    Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                        .onChange(of: settings.keepScreenAwake) { _, newValue in
                            UIApplication.shared.isIdleTimerDisabled = newValue
                        }
                }

                Section {
                    Button(role: .destructive) {
                        settings.resetTypographyDefaults()
                        onLayoutChanged()
                    } label: {
                        HStack {
                            Spacer()
                            Text("恢复默认排版与 Apple Books 纸张主题")
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("阅读排版与个性化")
            .navigationBarTitleDisplayMode(.inline)
    }

    private var livePreviewCard: some View {
        let theme = settings.activeTheme
        let sampleTitle = "第一章 山雨欲来"
        let sampleBody = ContentPurifier.convertChinese(
            "暮色四合，山间起了一层薄雾。石阶尽头的灯火在风里微微摇曳，远处隐约传来几声钟响。\n他合上手中旧卷，推开木窗，清冽的夜风顿时扑面而来。",
            mode: settings.chineseConvertMode
        )
        let indent = settings.indentParagraph ? "　　" : ""
        let paragraphs = sampleBody.components(separatedBy: "\n").map { indent + $0 }

        return VStack(alignment: settings.titleAlignment == 1 ? .center : .leading, spacing: CGFloat(settings.paragraphSpacing * 0.6)) {
            if settings.titleAlignment != 2 {
                Text(sampleTitle)
                    .font(settings.fontFamily.swiftUIFont(size: CGFloat(min(settings.fontSize + 3, 28)), weightLevel: 2))
                    .foregroundStyle(theme.textColor)
                    .frame(maxWidth: .infinity, alignment: settings.titleAlignment == 1 ? .center : .leading)
            }

            ForEach(paragraphs, id: \.self) { para in
                Text(para)
                    .font(settings.fontFamily.swiftUIFont(size: CGFloat(min(settings.fontSize, 26)), weightLevel: settings.fontWeightLevel))
                    .tracking(CGFloat(settings.letterSpacing))
                    .lineSpacing(CGFloat(settings.lineSpacing * 0.85))
                    .foregroundStyle(theme.textColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, CGFloat(min(settings.horizontalMargin, 34)))
        .padding(.vertical, CGFloat(min(settings.verticalMargin + 8, 32)))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
        }
    }

    private func liveSliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        format: @escaping (Double) -> String
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline)
                .frame(width: 68, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .onChange(of: value.wrappedValue) { _, _ in onLayoutChanged() }
            Text(format(value.wrappedValue))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }
}
