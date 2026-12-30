import Foundation
import Observation
import SwiftUI

/// 全局应用与阅读排版个性化配置（完整对齐安卓开源阅读 ReadBookConfig，UserDefaults 实时持久化）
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

    // MARK: - 阅读器排版与个性化设置（对齐 Legado ReadBookConfig）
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
    var horizontalMargin: Double {
        didSet { defaults.set(horizontalMargin, forKey: "reader_horizontalMargin") }
    }
    var verticalMargin: Double {
        didSet { defaults.set(verticalMargin, forKey: "reader_verticalMargin") }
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
    var indentParagraph: Bool {
        didSet { defaults.set(indentParagraph, forKey: "reader_indentParagraph") }
    }
    var textJustified: Bool { // 两端对齐 vs 左对齐
        didSet { defaults.set(textJustified, forKey: "reader_textJustified") }
    }
    var titleAlignment: Int { // 0: 左对齐, 1: 居中, 2: 隐藏正文内章节标题
        didSet { defaults.set(titleAlignment, forKey: "reader_titleAlignment") }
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

    // MARK: - 听书 TTS 设置
    var ttsRate: Float {
        didSet { defaults.set(ttsRate, forKey: "tts_rate") }
    }
    var ttsVoiceIdentifier: String {
        didSet { defaults.set(ttsVoiceIdentifier, forKey: "tts_voiceId") }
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

    // MARK: - 搜索历史
    var searchHistory: [String] {
        didSet { defaults.set(searchHistory, forKey: "search_history") }
    }

    private init() {
        self.bookshelfLayout = BookshelfLayout(rawValue: defaults.string(forKey: "bookshelfLayout") ?? "grid") ?? .grid
        self.bookshelfSort = BookshelfSortOrder(rawValue: defaults.string(forKey: "bookshelfSort") ?? BookshelfSortOrder.lastRead.rawValue) ?? .lastRead
        self.autoRefreshBookshelf = defaults.object(forKey: "autoRefreshBookshelf") as? Bool ?? false

        let storedFontSize = defaults.double(forKey: "reader_fontSize")
        self.fontSize = storedFontSize > 0 ? storedFontSize : 19.0
        self.fontWeightLevel = defaults.integer(forKey: "reader_fontWeightLevel")
        let storedLineSpacing = defaults.object(forKey: "reader_lineSpacing") as? Double
        self.lineSpacing = storedLineSpacing ?? 10.0
        self.letterSpacing = defaults.double(forKey: "reader_letterSpacing")
        let storedParaSpacing = defaults.object(forKey: "reader_paragraphSpacing") as? Double
        self.paragraphSpacing = storedParaSpacing ?? 12.0
        let storedMargin = defaults.double(forKey: "reader_horizontalMargin")
        self.horizontalMargin = storedMargin > 0 ? storedMargin : 22.0
        let storedVMargin = defaults.double(forKey: "reader_verticalMargin")
        self.verticalMargin = storedVMargin > 0 ? storedVMargin : 14.0
        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: "reader_fontFamily") ?? ReaderFontFamily.system.rawValue) ?? .system
        self.pageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: "reader_pageTurnMode") ?? PageTurnMode.curl.rawValue) ?? .curl
        self.themeId = defaults.string(forKey: "reader_themeId") ?? "paper"
        self.useCustomColors = defaults.bool(forKey: "reader_useCustomColors")
        self.customBgHex = defaults.string(forKey: "reader_customBgHex") ?? "#F7F3E9"
        self.customTextHex = defaults.string(forKey: "reader_customTextHex") ?? "#26231F"
        self.keepScreenAwake = defaults.object(forKey: "reader_keepScreenAwake") as? Bool ?? true
        self.indentParagraph = defaults.object(forKey: "reader_indentParagraph") as? Bool ?? true
        self.textJustified = defaults.object(forKey: "reader_textJustified") as? Bool ?? true
        self.titleAlignment = defaults.integer(forKey: "reader_titleAlignment")
        self.hideStatusBar = defaults.object(forKey: "reader_hideStatusBar") as? Bool ?? true
        self.chineseConvertMode = defaults.integer(forKey: "reader_chineseConvertMode")
        self.followSystemBrightness = defaults.object(forKey: "reader_followSystemBrightness") as? Bool ?? true
        let storedBright = defaults.double(forKey: "reader_customBrightness")
        self.customBrightness = storedBright > 0 ? storedBright : 0.6
        let storedInterval = defaults.double(forKey: "reader_autoPageInterval")
        self.autoPageInterval = storedInterval > 0 ? storedInterval : 8.0
        self.exactSearchOnly = defaults.bool(forKey: "search_exactOnly")

        let storedRate = defaults.float(forKey: "tts_rate")
        self.ttsRate = storedRate > 0 ? storedRate : 0.52
        self.ttsVoiceIdentifier = defaults.string(forKey: "tts_voiceId") ?? ""

        self.webdavURL = defaults.string(forKey: "webdav_url") ?? "https://dav.jianguoyun.com/dav/"
        self.webdavUsername = defaults.string(forKey: "webdav_username") ?? ""
        self.webdavPassword = defaults.string(forKey: "webdav_password") ?? ""
        self.webdavSubDir = defaults.string(forKey: "webdav_subdir") ?? "legado"

        self.searchHistory = defaults.stringArray(forKey: "search_history") ?? []
    }

    /// 排版配置签名：任意排版参数变化即刻变更，供阅读器 `.onChange` 实时重排生效
    var layoutSignature: String {
        "\(fontFamily.rawValue)|\(fontWeightLevel)|\(Int(fontSize * 10))|\(Int(lineSpacing * 10))|\(Int(letterSpacing * 10))|\(Int(paragraphSpacing * 10))|\(Int(horizontalMargin))|\(Int(verticalMargin))|\(indentParagraph)|\(textJustified)|\(titleAlignment)|\(themeId)|\(useCustomColors)|\(customBgHex)|\(customTextHex)|\(chineseConvertMode)"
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

    var isNightTheme: Bool {
        activeTheme.isDark
    }

    func toggleNightMode() {
        useCustomColors = false
        if isNightTheme {
            themeId = "paper"
        } else {
            themeId = "night"
        }
    }

    func resetTypographyDefaults() {
        fontFamily = .system
        fontWeightLevel = 0
        fontSize = 19.0
        lineSpacing = 10.0
        letterSpacing = 0.0
        paragraphSpacing = 12.0
        horizontalMargin = 22.0
        verticalMargin = 14.0
        indentParagraph = true
        textJustified = true
        titleAlignment = 0
        useCustomColors = false
        themeId = "paper"
        chineseConvertMode = 0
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
