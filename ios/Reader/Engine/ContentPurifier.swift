import Foundation
import CoreFoundation

/// 内容净化替换与简繁转换引擎（兼容安卓阅读 3.0 替换规则作用域与正则语法）
enum ContentPurifier {
    /// 对正文或章节标题应用所有启用的替换规则
    static func purify(
        _ text: String,
        bookName: String,
        bookOrigin: String,
        rules: [ReplaceRuleSnapshot],
        isTitle: Bool = false,
        useReplaceRule: Bool = true,
        chineseConvertMode: Int = 0
    ) -> String {
        var result = text

        if useReplaceRule {
            for rule in rules where rule.isEnabled && !rule.pattern.isEmpty {
                if isTitle && !rule.scopeTitle { continue }
                if !isTitle && !rule.scopeContent { continue }
                if !matchesScope(rule.scope, bookName: bookName, bookOrigin: bookOrigin) { continue }

                if rule.isRegex {
                    if let regex = try? NSRegularExpression(pattern: rule.pattern, options: [.anchorsMatchLines]) {
                        let ns = result as NSString
                        result = regex.stringByReplacingMatches(
                            in: result,
                            options: [],
                            range: NSRange(location: 0, length: ns.length),
                            withTemplate: rule.replacement
                        )
                    }
                } else {
                    result = result.replacingOccurrences(of: rule.pattern, with: rule.replacement)
                }
            }
        }

        if chineseConvertMode != 0 {
            result = convertChinese(result, mode: chineseConvertMode)
        }

        return result
    }

    /// 作用域匹配（逗号分隔书名或书源 URL，支持 `!` 排除语法，兼容 Legado）
    static func matchesScope(_ scope: String, bookName: String, bookOrigin: String) -> Bool {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let tokens = trimmed.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return true }

        var includes: [String] = []
        var excludes: [String] = []
        for token in tokens {
            if token.hasPrefix("!") {
                excludes.append(String(token.dropFirst()))
            } else {
                includes.append(token)
            }
        }

        for ex in excludes {
            if bookName.localizedCaseInsensitiveContains(ex) || bookOrigin.localizedCaseInsensitiveContains(ex) {
                return false
            }
        }

        if includes.isEmpty { return true }
        return includes.contains { inc in
            bookName.localizedCaseInsensitiveContains(inc) || bookOrigin.localizedCaseInsensitiveContains(inc)
        }
    }

    /// iOS 原生简繁转换（0: 原文, 1: 繁转简, 2: 简转繁）
    static func convertChinese(_ text: String, mode: Int) -> String {
        guard mode == 1 || mode == 2, !text.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        let transform: CFString = (mode == 1)
            ? ("Hant-Hans" as CFString)
            : ("Hans-Hant" as CFString)
        CFStringTransform(mutable, nil, transform, false)
        return mutable as String
    }

    /// 格式化阅读段落（支持 0~4 格全角缩进，完整对齐 Legado paragraphIndent，并清理多余空行）
    static func formatParagraphs(_ raw: String, indentCount: Int) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))) }
            .filter { !$0.isEmpty }

        let safeCount = max(0, min(indentCount, 4))
        guard safeCount > 0 else {
            return lines.joined(separator: "\n")
        }
        let prefix = String(repeating: "　", count: safeCount)
        return lines.map { prefix + $0 }.joined(separator: "\n")
    }

    /// 兼容旧布尔接口（true 等价于两格缩进）
    static func formatParagraphs(_ raw: String, indent: Bool) -> String {
        formatParagraphs(raw, indentCount: indent ? 2 : 0)
    }
}
