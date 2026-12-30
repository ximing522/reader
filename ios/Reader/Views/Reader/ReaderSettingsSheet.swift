import SwiftUI
import UIKit

/// 阅读排版与个性化设置面板（默认遵循 Apple Books 纸感规范 + 完整对照安卓开源阅读 ReadBookConfig & TipConfig）
/// 支持顶部实时预览、5 套自定义风格方案槽位、四边独立边距、缩进格数、标题样式与页眉页脚自定义，全部持久化并即时生效。
struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var settings = AppSettings.shared
    @State private var presetToast: String? = nil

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
            // 1. 实时效果预览（所见即所得，同步页眉/页脚/边距/字号/缩进/主题）
            Section("实时排版预览") {
                livePreviewCard
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    .listRowBackground(Color.clear)
            }

            // 2. Legado 5 套快捷风格方案（点击应用，长按保存当前排版到该槽位）
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(settings.savedStylePresets) { preset in
                            let previewTheme = preset.useCustomColors
                                ? ReaderTheme(id: "p_\(preset.id)", name: preset.name, subtitle: "", backgroundHex: preset.customBgHex, textHex: preset.customTextHex, secondaryTextHex: preset.customTextHex, isDark: false)
                                : ReaderTheme.byId(preset.themeId)
                            VStack(spacing: 5) {
                                Button {
                                    settings.applyStylePreset(preset)
                                    onLayoutChanged()
                                    showPresetFeedback("已切换方案「\(preset.name)」")
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(preset.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(previewTheme.textColor)
                                            .lineLimit(1)
                                        Text("\(Int(preset.fontSize))pt")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(previewTheme.textColor.opacity(0.72))
                                    }
                                    .frame(width: 74, height: 46)
                                    .background(previewTheme.backgroundColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button("存为此套") {
                                    settings.saveCurrentStyle(toSlot: preset.id)
                                    showPresetFeedback("已将当前排版保存到「\(preset.name)」")
                                }
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let presetToast {
                    Text(presetToast)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            } header: {
                Text("排版风格方案（Legado 5 槽位）")
            } footer: {
                Text("点击卡片一键套用，点击下方“存为此套”可持久化保存你当前的字体、间距、边距与主题配色。")
            }

            // 3. Apple Books 经典纸感主题 + 自动明暗 + 自定义颜色
            Section("阅读主题与背景色") {
                Toggle("跟随系统明暗（Apple Books 自动日夜纸色）", isOn: $settings.followSystemAppearance)
                    .onChange(of: settings.followSystemAppearance) { _, _ in onLayoutChanged() }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(ReaderTheme.presets) { theme in
                            let isSel = !settings.useCustomColors && settings.themeId == theme.id
                            Button {
                                settings.useCustomColors = false
                                settings.followSystemAppearance = false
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
                    .onChange(of: settings.useCustomColors) { _, on in
                        if on { settings.followSystemAppearance = false }
                        onLayoutChanged()
                    }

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

            // 4. 字体、字重与字号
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

            // 5. 间距与四边独立页边距（完整对齐 Legado ReadBookConfig）
            Section("行距、字距、段距与四边页边距") {
                liveSliderRow(title: "行距", value: $settings.lineSpacing, range: 0...28, step: 1, format: { "\(Int($0))pt" })
                liveSliderRow(title: "字距", value: $settings.letterSpacing, range: 0...4, step: 0.2, format: { String(format: "%.1f", $0) })
                liveSliderRow(title: "段距", value: $settings.paragraphSpacing, range: 0...32, step: 2, format: { "\(Int($0))pt" })
                liveSliderRow(title: "左边距", value: $settings.marginLeft, range: 8...48, step: 2, format: { "\(Int($0))pt" })
                liveSliderRow(title: "右边距", value: $settings.marginRight, range: 8...48, step: 2, format: { "\(Int($0))pt" })
                liveSliderRow(title: "上边距", value: $settings.marginTop, range: 6...44, step: 2, format: { "\(Int($0))pt" })
                liveSliderRow(title: "下边距", value: $settings.marginBottom, range: 6...44, step: 2, format: { "\(Int($0))pt" })
            }

            // 6. 段落缩进与章节标题样式
            Section("段落与章节标题") {
                HStack {
                    Text("段首缩进")
                    Spacer()
                    Picker("段首缩进", selection: $settings.paragraphIndentCount) {
                        Text("无").tag(0)
                        Text("1格").tag(1)
                        Text("2格").tag(2)
                        Text("3格").tag(3)
                        Text("4格").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 215)
                    .onChange(of: settings.paragraphIndentCount) { _, _ in onLayoutChanged() }
                }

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

                if settings.titleAlignment != 2 {
                    liveSliderRow(title: "标题加大", value: $settings.titleSizeDelta, range: 0...12, step: 1, format: { "+\(Int($0))pt" })
                    liveSliderRow(title: "标题上距", value: $settings.titleTopSpacing, range: 0...32, step: 2, format: { "\(Int($0))pt" })
                    liveSliderRow(title: "标题下距", value: $settings.titleBottomSpacing, range: 6...36, step: 2, format: { "\(Int($0))pt" })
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

            // 7. 页眉与页脚信息（对齐 Legado TipConfig + Apple Books 极简风）
            Section("页眉与页脚信息") {
                Toggle("显示顶部页眉（书名 / 章节名）", isOn: $settings.showHeader)
                    .onChange(of: settings.showHeader) { _, _ in onLayoutChanged() }
                Toggle("显示底部页脚（进度 / 页码）", isOn: $settings.showFooter)
                    .onChange(of: settings.showFooter) { _, _ in onLayoutChanged() }
                if settings.showFooter {
                    Toggle("页脚显示当前时间", isOn: $settings.showFooterTime)
                        .onChange(of: settings.showFooterTime) { _, _ in onLayoutChanged() }
                    Toggle("页脚显示电池电量", isOn: $settings.showFooterBattery)
                        .onChange(of: settings.showFooterBattery) { _, _ in onLayoutChanged() }
                }
                if settings.showHeader || settings.showFooter {
                    Toggle("显示页眉/页脚细分割线", isOn: $settings.showHeaderFooterDivider)
                        .onChange(of: settings.showHeaderFooterDivider) { _, _ in onLayoutChanged() }
                }
            }

            // 8. 5 种翻页方式与屏幕显示
            Section("翻页方式与屏幕显示") {
                HStack(spacing: 6) {
                    ForEach(PageTurnMode.allCases) { mode in
                        let selected = settings.pageTurnMode == mode
                        Button {
                            settings.pageTurnMode = mode
                            onLayoutChanged()
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: mode.systemImage).font(.subheadline)
                                Text(mode.displayName).font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(selected ? .white : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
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
                    showPresetFeedback("已恢复 Apple Books 默认纸感排版")
                } label: {
                    HStack {
                        Spacer()
                        Text("恢复 Apple Books 默认排版与纸张主题")
                        Spacer()
                    }
                }
            }
        }
        .navigationTitle("阅读排版与个性化")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var livePreviewCard: some View {
        let theme = settings.resolvedTheme(for: systemColorScheme)
        let sampleTitle = ContentPurifier.convertChinese("第一章 山雨欲来", mode: settings.chineseConvertMode)
        let sampleBody = ContentPurifier.convertChinese(
            "暮色四合，山间起了一层薄雾。石阶尽头的灯火在风里微微摇曳，远处隐约传来几声钟响。\n他合上手中旧卷，推开木窗，清冽的夜风顿时扑面而来。",
            mode: settings.chineseConvertMode
        )
        let formatted = ContentPurifier.formatParagraphs(sampleBody, indentCount: settings.paragraphIndentCount)
        let paragraphs = formatted.components(separatedBy: "\n")
        let chrome = ReaderPageChromeConfig(from: settings)

        return VStack(alignment: .leading, spacing: 0) {
            if settings.showHeader {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sampleTitle)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                        .lineLimit(1)
                    if settings.showHeaderFooterDivider {
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.2))
                            .frame(height: 0.5)
                    }
                }
                .padding(.bottom, 8)
            }

            VStack(alignment: settings.titleAlignment == 1 ? .center : .leading, spacing: CGFloat(settings.paragraphSpacing * 0.55)) {
                if settings.titleAlignment != 2 {
                    Text(sampleTitle)
                        .font(settings.fontFamily.swiftUIFont(size: CGFloat(min(settings.fontSize + settings.titleSizeDelta * 0.75, 28)), weightLevel: 2))
                        .foregroundStyle(theme.textColor)
                        .frame(maxWidth: .infinity, alignment: settings.titleAlignment == 1 ? .center : .leading)
                        .padding(.top, CGFloat(settings.titleTopSpacing * 0.4))
                        .padding(.bottom, CGFloat(settings.titleBottomSpacing * 0.35))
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

            if settings.showFooter {
                VStack(spacing: 4) {
                    if settings.showHeaderFooterDivider {
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.2))
                            .frame(height: 0.5)
                    }
                    HStack {
                        Text(ReaderChromeFormatter.leftFooterText(progressText: "12.8%", chrome: chrome))
                        Spacer()
                        Text("1 / 6")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                }
                .padding(.top, 10)
            }
        }
        .padding(.leading, CGFloat(min(settings.marginLeft, 34)))
        .padding(.trailing, CGFloat(min(settings.marginRight, 34)))
        .padding(.top, CGFloat(min(settings.marginTop, 28)))
        .padding(.bottom, CGFloat(min(settings.marginBottom, 28)))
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

    private func showPresetFeedback(_ msg: String) {
        presetToast = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                if presetToast == msg { presetToast = nil }
            }
        }
    }
}
