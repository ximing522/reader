import Foundation
import Observation
import SwiftUI

/// 全局应用与阅读器设置（UserDefaults 自动持久化）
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

    // MARK: - 阅读器排版设置
    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: "reader_fontSize") }
    }
    var lineSpacing: Double {
        didSet { defaults.set(lineSpacing, forKey: "reader_lineSpacing") }
    }
    var paragraphSpacing: Double {
        didSet { defaults.set(paragraphSpacing, forKey: "reader_paragraphSpacing") }
    }
    var horizontalMargin: Double {
        didSet { defaults.set(horizontalMargin, forKey: "reader_horizontalMargin") }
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
    var chineseConvertMode: Int { // 0: 原文, 1: 转简体, 2: 转繁体
        didSet { defaults.set(chineseConvertMode, forKey: "reader_chineseConvertMode") }
    }
    var followSystemBrightness: Bool {
        didSet { defaults.set(followSystemBrightness, forKey: "reader_followSystemBrightness") }
    }
    var customBrightness: Double {
        didSet { defaults.set(customBrightness, forKey: "reader_customBrightness") }
    }
    var autoPageInterval: Double { // 自动翻页间隔（秒）
        didSet { defaults.set(autoPageInterval, forKey: "reader_autoPageInterval") }
    }
    var exactSearchOnly: Bool { // 精准搜索开关（对齐安卓阅读）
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
        let storedLineSpacing = defaults.double(forKey: "reader_lineSpacing")
        self.lineSpacing = storedLineSpacing > 0 ? storedLineSpacing : 10.0
        let storedParaSpacing = defaults.double(forKey: "reader_paragraphSpacing")
        self.paragraphSpacing = storedParaSpacing > 0 ? storedParaSpacing : 12.0
        let storedMargin = defaults.double(forKey: "reader_horizontalMargin")
        self.horizontalMargin = storedMargin > 0 ? storedMargin : 20.0
        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: "reader_fontFamily") ?? ReaderFontFamily.system.rawValue) ?? .system
        self.pageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: "reader_pageTurnMode") ?? PageTurnMode.slide.rawValue) ?? .slide
        self.themeId = defaults.string(forKey: "reader_themeId") ?? "parchment"
        self.useCustomColors = defaults.bool(forKey: "reader_useCustomColors")
        self.customBgHex = defaults.string(forKey: "reader_customBgHex") ?? "#F5EFE0"
        self.customTextHex = defaults.string(forKey: "reader_customTextHex") ?? "#2C261F"
        self.keepScreenAwake = defaults.object(forKey: "reader_keepScreenAwake") as? Bool ?? true
        self.indentParagraph = defaults.object(forKey: "reader_indentParagraph") as? Bool ?? true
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

    var activeTheme: ReaderTheme {
        if useCustomColors {
            return ReaderTheme(
                id: "custom",
                name: "自定义",
                backgroundHex: customBgHex,
                textHex: customTextHex,
                secondaryTextHex: customTextHex,
                isDark: false
            )
        }
        return ReaderTheme.byId(themeId)
    }

    var isNightTheme: Bool {
        !useCustomColors && (themeId == "night" || themeId == "oled")
    }

    func toggleNightMode() {
        useCustomColors = false
        if isNightTheme {
            themeId = "parchment"
        } else {
            themeId = "night"
        }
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
