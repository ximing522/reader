import Foundation
import Observation
import SwiftUI

/// 全局应用与阅读排版个性化配置
/// 完整对照安卓开源阅读 `gedoor/legado`（ReadBookConfig + TipConfig）补齐排版项，
/// 默认排版采用 Apple Books 经典纸质阅读规范，所有修改均即时持久化至 UserDefaults 并实时生效。
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    // MARK: - 书架设置
    var bookshelfLayout: BookshelfLayout {
        didSet { defaults.set(bookshelfLayout.rawValue, forKey: "bookshelfLayout") }
    }
    var bookshelfSort: BookshelfSortOrder {
        didSet { defaults.set(bookshelfSort.rawValue, forKey: "bookshelfSort") }
    }
    var autoRefreshBookshelf: Bool {
        didSet { defaults.set(autoRefreshBookshelf, forKey: "autoRefreshBookshelf") }
    }

    // MARK: - 阅读器排版与个性化设置（对齐 Legado ReadBookConfig + Apple Books 默认值）
    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: "reader_fontSize") }
    }
    var fontWeightLevel: Int { // 0: 常规, 1: 中等, 2: 加粗
        didSet { defaults.set(fontWeightLevel, forKey: "reader_fontWeightLevel") }
    }
    var lineSpacing: Double {
        didSet { defaults.set(lineSpacing, forKey: "reader_lineSpacing") }
    }
    var letterSpacing: Double { // 字距（kern）
        didSet { defaults.set(letterSpacing, forKey: "reader_letterSpacing") }
    }
    var paragraphSpacing: Double {
        didSet { defaults.set(paragraphSpacing, forKey: "reader_paragraphSpacing") }
    }
    // 四边独立页边距（对齐 Legado paddingLeft / paddingRight / paddingTop / paddingBottom）
    var marginLeft: Double {
        didSet { defaults.set(marginLeft, forKey: "reader_marginLeft") }
    }
    var marginRight: Double {
        didSet { defaults.set(marginRight, forKey: "reader_marginRight") }
    }
    var marginTop: Double {
        didSet { defaults.set(marginTop, forKey: "reader_marginTop") }
    }
    var marginBottom: Double {
        didSet { defaults.set(marginBottom, forKey: "reader_marginBottom") }
    }
    /// 兼容属性：读写左右统一边距
    var horizontalMargin: Double {
        get { (marginLeft + marginRight) / 2.0 }
        set { marginLeft = newValue; marginRight = newValue }
    }
    /// 兼容属性：读写上下统一边距
    var verticalMargin: Double {
        get { (marginTop + marginBottom) / 2.0 }
        set { marginTop = newValue; marginBottom = newValue }
    }

    var fontFamily: ReaderFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: "reader_fontFamily") }
    }
    var pageTurnMode: PageTurnMode {
        didSet { defaults.set(pageTurnMode.rawValue, forKey: "reader_pageTurnMode") }
    }
    var themeId: String {
        didSet { defaults.set(themeId, forKey: "reader_themeId") }
    }
    /// Apple Books 风格：默认跟随系统明暗自动切换暖纸/深夜墨
    var followSystemAppearance: Bool {
        didSet { defaults.set(followSystemAppearance, forKey: "reader_followSystemAppearance") }
    }
    var useCustomColors: Bool {
        didSet { defaults.set(useCustomColors, forKey: "reader_useCustomColors") }
    }
    var customBgHex: String {
        didSet { defaults.set(customBgHex, forKey: "reader_customBgHex") }
    }
    var customTextHex: String {
        didSet { defaults.set(customTextHex, forKey: "reader_customTextHex") }
    }
    var keepScreenAwake: Bool {
        didSet { defaults.set(keepScreenAwake, forKey: "reader_keepScreenAwake") }
    }
    /// 首行缩进格数（0~4 全角空格，对齐 Legado paragraphIndent，默认 2 格）
    var paragraphIndentCount: Int {
        didSet { defaults.set(paragraphIndentCount, forKey: "reader_paragraphIndentCount") }
    }
    /// 兼容布尔属性
    var indentParagraph: Bool {
        get { paragraphIndentCount > 0 }
        set { paragraphIndentCount = newValue ? max(paragraphIndentCount, 2) : 0 }
    }
    var textJustified: Bool { // 两端对齐 vs 左对齐
        didSet { defaults.set(textJustified, forKey: "reader_textJustified") }
    }
    var titleAlignment: Int { // 0: 左对齐, 1: 居中, 2: 隐藏正文内章节标题
        didSet { defaults.set(titleAlignment, forKey: "reader_titleAlignment") }
    }
    var titleSizeDelta: Double { // 标题相对正文增量（0~12pt，默认 +5pt）
        didSet { defaults.set(titleSizeDelta, forKey: "reader_titleSizeDelta") }
    }
    var titleTopSpacing: Double { // 标题上间距（0~32pt）
        didSet { defaults.set(titleTopSpacing, forKey: "reader_titleTopSpacing") }
    }
    var titleBottomSpacing: Double { // 标题下间距（6~36pt）
        didSet { defaults.set(titleBottomSpacing, forKey: "reader_titleBottomSpacing") }
    }

    // MARK: - 页眉与页脚个性化（对齐 Legado TipConfig + Apple Books 极简默认）
    var showHeader: Bool {
        didSet { defaults.set(showHeader, forKey: "reader_showHeader") }
    }
    var showFooter: Bool {
        didSet { defaults.set(showFooter, forKey: "reader_showFooter") }
    }
    var showFooterTime: Bool {
        didSet { defaults.set(showFooterTime, forKey: "reader_showFooterTime") }
    }
    var showFooterBattery: Bool {
        didSet { defaults.set(showFooterBattery, forKey: "reader_showFooterBattery") }
    }
    var showHeaderFooterDivider: Bool {
        didSet { defaults.set(showHeaderFooterDivider, forKey: "reader_showHeaderFooterDivider") }
    }
    var headerFooterFontSize: Double { // 页眉/页脚字号（10~15pt，默认 11pt Apple Books 极简风）
        didSet { defaults.set(headerFooterFontSize, forKey: "reader_headerFooterFontSize") }
    }
    var tapZoneMode: Int { // 0: 经典左右翻页, 1: 单手全屏点击下一页, 2: 左手习惯
        didSet { defaults.set(tapZoneMode, forKey: "reader_tapZoneMode") }
    }
    var lockHorizontalMargins: Bool { // 左右页边距是否联动调节
        didSet { defaults.set(lockHorizontalMargins, forKey: "reader_lockHorizontalMargins") }
    }
    var preloadChapterCount: Int { // 切章后台预加载章数（1 / 3 / 5）
        didSet { defaults.set(preloadChapterCount, forKey: "reader_preloadChapterCount") }
    }
    var eyeCareWarmth: Double { // 护眼暖色温遮罩强度（0.0 ~ 0.45）
        didSet { defaults.set(eyeCareWarmth, forKey: "reader_eyeCareWarmth") }
    }
    var nightCustomBrightness: Double { // 夜间模式独立亮度（0.05 ~ 1.0）
        didSet { defaults.set(nightCustomBrightness, forKey: "reader_nightCustomBrightness") }
    }
    var pageTurnHapticEnabled: Bool { // 翻页轻震动反馈开关
        didSet { defaults.set(pageTurnHapticEnabled, forKey: "reader_pageTurnHapticEnabled") }
    }
    var cacheOnlyOnWiFi: Bool { // 仅 Wi-Fi 环境下自动缓存
        didSet { defaults.set(cacheOnlyOnWiFi, forKey: "cache_onlyOnWiFi") }
    }

    var hideStatusBar: Bool {
        didSet { defaults.set(hideStatusBar, forKey: "reader_hideStatusBar") }
    }
    var chineseConvertMode: Int { // 0: 原文, 1: 转简体, 2: 转繁体
        didSet { defaults.set(chineseConvertMode, forKey: "reader_chineseConvertMode") }
    }
    var followSystemBrightness: Bool {
        didSet { defaults.set(followSystemBrightness, forKey: "reader_followSystemBrightness") }
    }
    var customBrightness: Double {
        didSet { defaults.set(customBrightness, forKey: "reader_customBrightness") }
    }
    var autoPageInterval: Double {
        didSet { defaults.set(autoPageInterval, forKey: "reader_autoPageInterval") }
    }
    var exactSearchOnly: Bool {
        didSet { defaults.set(exactSearchOnly, forKey: "search_exactOnly") }
    }

    /// 5 套可自定义保存的排版方案槽位（对齐 Legado ReadBookConfig 风格列表）
    var savedStylePresets: [SavedReaderStylePreset] {
        didSet {
            if let data = try? JSONEncoder().encode(savedStylePresets) {
                defaults.set(data, forKey: "reader_savedStylePresets")
            }
        }
    }

    // MARK: - 听书 TTS 设置（支持系统语音语速/音调 + Legado 兼容自定义 HTTP TTS）
    var ttsRate: Float {
        didSet { defaults.set(ttsRate, forKey: "tts_rate") }
    }
    var ttsPitch: Float {
        didSet { defaults.set(ttsPitch, forKey: "tts_pitch") }
    }
    var ttsVoiceIdentifier: String {
        didSet { defaults.set(ttsVoiceIdentifier, forKey: "tts_voiceId") }
    }
    var customTTSEnabled: Bool {
        didSet { defaults.set(customTTSEnabled, forKey: "tts_customEnabled") }
    }
    var customTTSName: String {
        didSet { defaults.set(customTTSName, forKey: "tts_customName") }
    }
    var customTTSUrlTemplate: String {
        didSet { defaults.set(customTTSUrlTemplate, forKey: "tts_customUrl") }
    }
    var customTTSMethod: String {
        didSet { defaults.set(customTTSMethod, forKey: "tts_customMethod") }
    }
    var customTTSHeaders: String {
        didSet { defaults.set(customTTSHeaders, forKey: "tts_customHeaders") }
    }
    var customTTSBodyTemplate: String {
        didSet { defaults.set(customTTSBodyTemplate, forKey: "tts_customBody") }
    }

    // MARK: - WebDAV 配置
    var webdavURL: String {
        didSet { defaults.set(webdavURL, forKey: "webdav_url") }
    }
    var webdavUsername: String {
        didSet { defaults.set(webdavUsername, forKey: "webdav_username") }
    }
    var webdavPassword: String {
        didSet { defaults.set(webdavPassword, forKey: "webdav_password") }
    }
    var webdavSubDir: String {
        didSet { defaults.set(webdavSubDir, forKey: "webdav_subdir") }
    }
    var webdavAutoBackup: Bool {
        didSet { defaults.set(webdavAutoBackup, forKey: "webdav_autoBackup") }
    }
    var lastAutoBackupTimestamp: Double {
        didSet { defaults.set(lastAutoBackupTimestamp, forKey: "webdav_lastAutoBackupTs") }
    }

    // MARK: - 搜索历史
    var searchHistory: [String] {
        didSet { defaults.set(searchHistory, forKey: "search_history") }
    }

    private init() {
        self.bookshelfLayout = BookshelfLayout(rawValue: defaults.string(forKey: "bookshelfLayout") ?? "grid") ?? .grid
        self.bookshelfSort = BookshelfSortOrder(rawValue: defaults.string(forKey: "bookshelfSort") ?? BookshelfSortOrder.lastRead.rawValue) ?? .lastRead
        self.autoRefreshBookshelf = defaults.object(forKey: "autoRefreshBookshelf") as? Bool ?? false

        // Apple Books 原生紧凑默认排版参数（原色白纸底 + 系统字体 + 收紧边距与段行距，最大化 iPhone 17 正文阅读占比）
        let storedFontSize = defaults.double(forKey: "reader_fontSize")
        self.fontSize = storedFontSize > 0 ? storedFontSize : 18.0
        self.fontWeightLevel = defaults.integer(forKey: "reader_fontWeightLevel")
        let storedLineSpacing = defaults.object(forKey: "reader_lineSpacing") as? Double
        self.lineSpacing = storedLineSpacing ?? 6.0
        let storedLetterSpacing = defaults.object(forKey: "reader_letterSpacing") as? Double
        self.letterSpacing = storedLetterSpacing ?? 0.0
        let storedParaSpacing = defaults.object(forKey: "reader_paragraphSpacing") as? Double
        self.paragraphSpacing = storedParaSpacing ?? 8.0

        let legacyH = defaults.double(forKey: "reader_horizontalMargin")
        let legacyV = defaults.double(forKey: "reader_verticalMargin")
        let defaultH = legacyH > 0 ? legacyH : 16.0
        let defaultV = legacyV > 0 ? legacyV : 6.0
        self.marginLeft = (defaults.object(forKey: "reader_marginLeft") as? Double) ?? defaultH
        self.marginRight = (defaults.object(forKey: "reader_marginRight") as? Double) ?? defaultH
        self.marginTop = (defaults.object(forKey: "reader_marginTop") as? Double) ?? defaultV
        self.marginBottom = (defaults.object(forKey: "reader_marginBottom") as? Double) ?? defaultV

        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: "reader_fontFamily") ?? ReaderFontFamily.system.rawValue) ?? .system
        self.pageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: "reader_pageTurnMode") ?? PageTurnMode.curl.rawValue) ?? .curl
        self.themeId = defaults.string(forKey: "reader_themeId") ?? "original"
        self.followSystemAppearance = defaults.object(forKey: "reader_followSystemAppearance") as? Bool ?? true
        self.useCustomColors = defaults.bool(forKey: "reader_useCustomColors")
        self.customBgHex = defaults.string(forKey: "reader_customBgHex") ?? "#FFFFFF"
        self.customTextHex = defaults.string(forKey: "reader_customTextHex") ?? "#1D1D1F"
        self.keepScreenAwake = defaults.object(forKey: "reader_keepScreenAwake") as? Bool ?? true

        if let storedIndentCount = defaults.object(forKey: "reader_paragraphIndentCount") as? Int {
            self.paragraphIndentCount = storedIndentCount
        } else if let legacyIndent = defaults.object(forKey: "reader_indentParagraph") as? Bool {
            self.paragraphIndentCount = legacyIndent ? 2 : 0
        } else {
            self.paragraphIndentCount = 2
        }

        self.textJustified = defaults.object(forKey: "reader_textJustified") as? Bool ?? true
        self.titleAlignment = defaults.integer(forKey: "reader_titleAlignment")
        self.titleSizeDelta = (defaults.object(forKey: "reader_titleSizeDelta") as? Double) ?? 4.0
        self.titleTopSpacing = (defaults.object(forKey: "reader_titleTopSpacing") as? Double) ?? 2.0
        self.titleBottomSpacing = (defaults.object(forKey: "reader_titleBottomSpacing") as? Double) ?? 10.0

        self.showHeader = defaults.object(forKey: "reader_showHeader") as? Bool ?? true
        self.showFooter = defaults.object(forKey: "reader_showFooter") as? Bool ?? true
        self.showFooterTime = defaults.object(forKey: "reader_showFooterTime") as? Bool ?? false
        self.showFooterBattery = defaults.object(forKey: "reader_showFooterBattery") as? Bool ?? false
        self.showHeaderFooterDivider = defaults.object(forKey: "reader_showHeaderFooterDivider") as? Bool ?? false
        let storedChromeFont = defaults.double(forKey: "reader_headerFooterFontSize")
        self.headerFooterFontSize = storedChromeFont >= 10 ? storedChromeFont : 11.0
        self.tapZoneMode = defaults.integer(forKey: "reader_tapZoneMode")
        self.lockHorizontalMargins = defaults.object(forKey: "reader_lockHorizontalMargins") as? Bool ?? true
        let storedPreload = defaults.integer(forKey: "reader_preloadChapterCount")
        self.preloadChapterCount = [1, 3, 5].contains(storedPreload) ? storedPreload : 3
        self.eyeCareWarmth = defaults.double(forKey: "reader_eyeCareWarmth")
        let storedNightBright = defaults.double(forKey: "reader_nightCustomBrightness")
        self.nightCustomBrightness = storedNightBright > 0 ? storedNightBright : 0.30
        self.pageTurnHapticEnabled = defaults.bool(forKey: "reader_pageTurnHapticEnabled")
        self.cacheOnlyOnWiFi = defaults.object(forKey: "cache_onlyOnWiFi") as? Bool ?? true

        self.hideStatusBar = defaults.object(forKey: "reader_hideStatusBar") as? Bool ?? true
        self.chineseConvertMode = defaults.integer(forKey: "reader_chineseConvertMode")
        self.followSystemBrightness = defaults.object(forKey: "reader_followSystemBrightness") as? Bool ?? true
        let storedBright = defaults.double(forKey: "reader_customBrightness")
        self.customBrightness = storedBright > 0 ? storedBright : 0.6
        let storedInterval = defaults.double(forKey: "reader_autoPageInterval")
        self.autoPageInterval = storedInterval > 0 ? storedInterval : 8.0
        self.exactSearchOnly = defaults.bool(forKey: "search_exactOnly")

        if let data = defaults.data(forKey: "reader_savedStylePresets"),
           let decoded = try? JSONDecoder().decode([SavedReaderStylePreset].self, from: data),
           !decoded.isEmpty {
            self.savedStylePresets = decoded
        } else {
            self.savedStylePresets = Self.defaultStylePresets()
        }

        let storedRate = defaults.float(forKey: "tts_rate")
        self.ttsRate = storedRate > 0 ? storedRate : 0.52
        let storedPitch = defaults.float(forKey: "tts_pitch")
        self.ttsPitch = storedPitch > 0 ? storedPitch : 1.0
        self.ttsVoiceIdentifier = defaults.string(forKey: "tts_voiceId") ?? ""
        self.customTTSEnabled = defaults.bool(forKey: "tts_customEnabled")
        self.customTTSName = defaults.string(forKey: "tts_customName") ?? "自定义 HTTP TTS"
        self.customTTSUrlTemplate = defaults.string(forKey: "tts_customUrl") ?? ""
        self.customTTSMethod = defaults.string(forKey: "tts_customMethod") ?? "GET"
        self.customTTSHeaders = defaults.string(forKey: "tts_customHeaders") ?? ""
        self.customTTSBodyTemplate = defaults.string(forKey: "tts_customBody") ?? ""

        self.webdavURL = defaults.string(forKey: "webdav_url") ?? "https://dav.jianguoyun.com/dav/"
        self.webdavUsername = defaults.string(forKey: "webdav_username") ?? ""
        self.webdavPassword = defaults.string(forKey: "webdav_password") ?? ""
        self.webdavSubDir = defaults.string(forKey: "webdav_subdir") ?? "legado"
        self.webdavAutoBackup = defaults.bool(forKey: "webdav_autoBackup")
        self.lastAutoBackupTimestamp = defaults.double(forKey: "webdav_lastAutoBackupTs")

        self.searchHistory = defaults.stringArray(forKey: "search_history") ?? []

        // 一次性无损升级旧版宽松默认间距至 Apple Books 紧凑规范（仅当用户保留旧默认参数时生效，绝不覆盖手动定制）
        if defaults.integer(forKey: "reader_layoutDefaultsVersion") < 2 {
            if marginLeft == 20.0 && marginRight == 20.0 && marginTop == 16.0 && marginBottom == 16.0 {
                marginLeft = 16.0
                marginRight = 16.0
                marginTop = 6.0
                marginBottom = 6.0
            }
            if lineSpacing == 8.0 && paragraphSpacing == 12.0 {
                lineSpacing = 6.0
                paragraphSpacing = 8.0
            }
            if titleTopSpacing == 8.0 && titleBottomSpacing == 18.0 {
                titleSizeDelta = 4.0
                titleTopSpacing = 2.0
                titleBottomSpacing = 10.0
            }
            defaults.set(2, forKey: "reader_layoutDefaultsVersion")
        }
    }

    /// 排版配置签名：任意排版/配色/页眉页脚参数变化即刻变更，供阅读器 `.onChange` 实时重排生效
    var layoutSignature: String {
        "\(fontFamily.rawValue)|\(fontWeightLevel)|\(Int(fontSize * 10))|\(Int(lineSpacing * 10))|\(Int(letterSpacing * 10))|\(Int(paragraphSpacing * 10))|\(Int(marginLeft))|\(Int(marginRight))|\(Int(marginTop))|\(Int(marginBottom))|\(paragraphIndentCount)|\(textJustified)|\(titleAlignment)|\(Int(titleSizeDelta * 10))|\(Int(titleTopSpacing))|\(Int(titleBottomSpacing))|\(showHeader)|\(showFooter)|\(showFooterTime)|\(showFooterBattery)|\(showHeaderFooterDivider)|\(Int(headerFooterFontSize * 10))|\(tapZoneMode)|\(themeId)|\(followSystemAppearance)|\(useCustomColors)|\(customBgHex)|\(customTextHex)|\(chineseConvertMode)"
    }

    var activeTheme: ReaderTheme {
        if useCustomColors {
            return ReaderTheme(
                id: "custom_\(customBgHex)_\(customTextHex)",
                name: "自定义",
                subtitle: "个性化配色",
                backgroundHex: customBgHex,
                textHex: customTextHex,
                secondaryTextHex: customTextHex,
                isDark: Self.isDarkHex(customBgHex)
            )
        }
        return ReaderTheme.byId(themeId)
    }

    /// 结合系统明暗外观解析实际阅读主题（Apple Books 默认：浅色原色白，深色深夜墨）
    func resolvedTheme(for colorScheme: ColorScheme) -> ReaderTheme {
        if followSystemAppearance && !useCustomColors {
            if colorScheme == .dark {
                return activeTheme.isDark ? activeTheme : ReaderTheme.byId("night")
            } else {
                return activeTheme.isDark ? ReaderTheme.byId("original") : activeTheme
            }
        }
        return activeTheme
    }

    var isNightTheme: Bool {
        activeTheme.isDark
    }

    func toggleNightMode(currentlyDark: Bool? = nil) {
        let darkNow = currentlyDark ?? isNightTheme
        followSystemAppearance = false
        useCustomColors = false
        if darkNow {
            themeId = "original"
        } else {
            themeId = "night"
        }
    }

    func resetTypographyDefaults() {
        fontFamily = .system
        fontWeightLevel = 0
        fontSize = 18.0
        lineSpacing = 6.0
        letterSpacing = 0.0
        paragraphSpacing = 8.0
        marginLeft = 16.0
        marginRight = 16.0
        marginTop = 6.0
        marginBottom = 6.0
        paragraphIndentCount = 2
        textJustified = true
        titleAlignment = 0
        titleSizeDelta = 4.0
        titleTopSpacing = 2.0
        titleBottomSpacing = 10.0
        showHeader = true
        showFooter = true
        showFooterTime = false
        showFooterBattery = false
        showHeaderFooterDivider = false
        headerFooterFontSize = 11.0
        tapZoneMode = 0
        lockHorizontalMargins = true
        eyeCareWarmth = 0.0
        followSystemAppearance = true
        useCustomColors = false
        themeId = "original"
        chineseConvertMode = 0
    }

    /// 将当前排版与主题保存到指定风格槽位（0~4）
    func saveCurrentStyle(toSlot slotId: Int, customName: String? = nil) {
        var list = savedStylePresets
        let name = customName ?? list.first(where: { $0.id == slotId })?.name ?? "风格 \(slotId + 1)"
        let snapshot = SavedReaderStylePreset(
            id: slotId,
            name: name,
            fontFamilyRaw: fontFamily.rawValue,
            fontWeightLevel: fontWeightLevel,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            letterSpacing: letterSpacing,
            paragraphSpacing: paragraphSpacing,
            marginLeft: marginLeft,
            marginRight: marginRight,
            marginTop: marginTop,
            marginBottom: marginBottom,
            paragraphIndentCount: paragraphIndentCount,
            textJustified: textJustified,
            titleAlignment: titleAlignment,
            titleSizeDelta: titleSizeDelta,
            titleTopSpacing: titleTopSpacing,
            titleBottomSpacing: titleBottomSpacing,
            themeId: themeId,
            useCustomColors: useCustomColors,
            customBgHex: customBgHex,
            customTextHex: customTextHex,
            followSystemAppearance: followSystemAppearance,
            showHeader: showHeader,
            showFooter: showFooter,
            showFooterTime: showFooterTime,
            showFooterBattery: showFooterBattery,
            showHeaderFooterDivider: showHeaderFooterDivider
        )
        if let idx = list.firstIndex(where: { $0.id == slotId }) {
            list[idx] = snapshot
        } else {
            list.append(snapshot)
            list.sort { $0.id < $1.id }
        }
        savedStylePresets = list
    }

    /// 一键应用已保存的排版风格槽位并即时生效
    func applyStylePreset(_ preset: SavedReaderStylePreset) {
        fontFamily = ReaderFontFamily(rawValue: preset.fontFamilyRaw) ?? .system
        fontWeightLevel = preset.fontWeightLevel
        fontSize = preset.fontSize
        lineSpacing = preset.lineSpacing
        letterSpacing = preset.letterSpacing
        paragraphSpacing = preset.paragraphSpacing
        marginLeft = preset.marginLeft
        marginRight = preset.marginRight
        marginTop = preset.marginTop
        marginBottom = preset.marginBottom
        paragraphIndentCount = preset.paragraphIndentCount
        textJustified = preset.textJustified
        titleAlignment = preset.titleAlignment
        titleSizeDelta = preset.titleSizeDelta
        titleTopSpacing = preset.titleTopSpacing
        titleBottomSpacing = preset.titleBottomSpacing
        themeId = preset.themeId
        useCustomColors = preset.useCustomColors
        customBgHex = preset.customBgHex
        customTextHex = preset.customTextHex
        followSystemAppearance = preset.followSystemAppearance
        showHeader = preset.showHeader
        showFooter = preset.showFooter
        showFooterTime = preset.showFooterTime
        showFooterBattery = preset.showFooterBattery
        showHeaderFooterDivider = preset.showHeaderFooterDivider
    }

    private static func defaultStylePresets() -> [SavedReaderStylePreset] {
        [
            SavedReaderStylePreset(
                id: 0, name: "Apple Books",
                fontFamilyRaw: ReaderFontFamily.system.rawValue, fontWeightLevel: 0,
                fontSize: 18, lineSpacing: 6, letterSpacing: 0.0, paragraphSpacing: 8,
                marginLeft: 16, marginRight: 16, marginTop: 6, marginBottom: 6,
                paragraphIndentCount: 2, textJustified: true,
                titleAlignment: 0, titleSizeDelta: 4, titleTopSpacing: 2, titleBottomSpacing: 10,
                themeId: "original", useCustomColors: false, customBgHex: "#FFFFFF", customTextHex: "#1D1D1F",
                followSystemAppearance: true, showHeader: true, showFooter: true,
                showFooterTime: false, showFooterBattery: false, showHeaderFooterDivider: false
            ),
            SavedReaderStylePreset(
                id: 1, name: "典雅宋体",
                fontFamilyRaw: ReaderFontFamily.songti.rawValue, fontWeightLevel: 0,
                fontSize: 19, lineSpacing: 8, letterSpacing: 0.2, paragraphSpacing: 10,
                marginLeft: 18, marginRight: 18, marginTop: 8, marginBottom: 8,
                paragraphIndentCount: 2, textJustified: true,
                titleAlignment: 1, titleSizeDelta: 5, titleTopSpacing: 4, titleBottomSpacing: 12,
                themeId: "calm", useCustomColors: false, customBgHex: "#EFE6D5", customTextHex: "#332B22",
                followSystemAppearance: false, showHeader: true, showFooter: true,
                showFooterTime: false, showFooterBattery: false, showHeaderFooterDivider: true
            ),
            SavedReaderStylePreset(
                id: 2, name: "护眼豆沙",
                fontFamilyRaw: ReaderFontFamily.system.rawValue, fontWeightLevel: 0,
                fontSize: 18.5, lineSpacing: 7, letterSpacing: 0.1, paragraphSpacing: 9,
                marginLeft: 16, marginRight: 16, marginTop: 6, marginBottom: 6,
                paragraphIndentCount: 2, textJustified: true,
                titleAlignment: 0, titleSizeDelta: 4, titleTopSpacing: 2, titleBottomSpacing: 10,
                themeId: "focus", useCustomColors: false, customBgHex: "#DDE8D8", customTextHex: "#223022",
                followSystemAppearance: false, showHeader: true, showFooter: true,
                showFooterTime: true, showFooterBattery: true, showHeaderFooterDivider: false
            ),
            SavedReaderStylePreset(
                id: 3, name: "大字舒适",
                fontFamilyRaw: ReaderFontFamily.heiti.rawValue, fontWeightLevel: 1,
                fontSize: 22, lineSpacing: 9, letterSpacing: 0.3, paragraphSpacing: 12,
                marginLeft: 16, marginRight: 16, marginTop: 6, marginBottom: 6,
                paragraphIndentCount: 2, textJustified: false,
                titleAlignment: 0, titleSizeDelta: 4, titleTopSpacing: 2, titleBottomSpacing: 10,
                themeId: "original", useCustomColors: false, customBgHex: "#FFFFFF", customTextHex: "#1D1D1F",
                followSystemAppearance: true, showHeader: true, showFooter: true,
                showFooterTime: false, showFooterBattery: false, showHeaderFooterDivider: false
            ),
            SavedReaderStylePreset(
                id: 4, name: "深夜沉浸",
                fontFamilyRaw: ReaderFontFamily.system.rawValue, fontWeightLevel: 0,
                fontSize: 18.5, lineSpacing: 7, letterSpacing: 0.1, paragraphSpacing: 9,
                marginLeft: 16, marginRight: 16, marginTop: 6, marginBottom: 6,
                paragraphIndentCount: 2, textJustified: true,
                titleAlignment: 0, titleSizeDelta: 4, titleTopSpacing: 2, titleBottomSpacing: 10,
                themeId: "night", useCustomColors: false, customBgHex: "#1C1C1E", customTextHex: "#D1D1D6",
                followSystemAppearance: false, showHeader: true, showFooter: true,
                showFooterTime: true, showFooterBattery: false, showHeaderFooterDivider: false
            )
        ]
    }

    func addSearchHistory(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = searchHistory.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        if list.count > 16 {
            list = Array(list.prefix(16))
        }
        searchHistory = list
    }

    func clearSearchHistory() {
        searchHistory = []
    }

    private static func isDarkHex(_ hex: String) -> Bool {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        guard cleaned.count == 6 else { return false }
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        return luminance < 0.45
    }
}

/// 本地沙盒文件目录管理
enum AppFileManager {
    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var localBooksDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("LocalBooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var coversDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var epubCacheDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("EpubExtracted", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
