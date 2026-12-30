import Foundation
import SwiftSoup

/// Legado 统一规则调度引擎（支持 CSS/JSoup、XPath、JSONPath、正则、JavaScriptCore、{{内嵌规则}}、@put/@get、##正则替换##）
final class AnalyzeRule {
    var content: Any?
    var baseUrl: String
    var redirectUrl: String
    var source: LegadoBookSource?
    var variables: [String: String]
    var logHandler: ((String) -> Void)?

    private var isJSON: Bool = false

    init(
        content: Any? = nil,
        baseUrl: String = "",
        source: LegadoBookSource? = nil,
        variables: [String: String] = [:],
        logHandler: ((String) -> Void)? = nil
    ) {
        self.baseUrl = baseUrl
        self.redirectUrl = baseUrl
        self.source = source
        self.variables = variables
        self.logHandler = logHandler
        if let content {
            setContent(content, baseUrl: baseUrl)
        }
    }

    @discardableResult
    func setContent(_ content: Any, baseUrl: String? = nil) -> AnalyzeRule {
        self.content = content
        if let baseUrl, !baseUrl.isEmpty {
            self.baseUrl = baseUrl
            if self.redirectUrl.isEmpty { self.redirectUrl = baseUrl }
        }
        if content is [String: Any] || content is [Any] {
            self.isJSON = true
        } else if let str = content as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            self.isJSON = (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
        } else {
            self.isJSON = false
        }
        return self
    }

    func getElements(_ ruleStr: String?) -> [Any] {
        guard let ruleStr = ruleStr?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleStr.isEmpty, let content else {
            return []
        }

        // 处理 Legado 反转前缀 `-`（调用方也可检测，此处剥离）
        let cleanRule = ruleStr.hasPrefix("-") ? String(ruleStr.dropFirst()) : ruleStr
        let rules = RuleSplitter.parseSourceRules(cleanRule, isJSONContent: isJSON)
        var current: Any = content

        for rule in rules {
            applyPutMap(rule.putMap, on: current)
            let resolvedRule = resolveInlineRules(rule.rule, on: current)
            switch rule.mode {
            case .js:
                let ctx = makeJSContext(result: current)
                if let res = JSRuntime.evaluate(resolvedRule, context: ctx) {
                    current = res
                }
            case .json:
                if let jp = JSONPathAnalyzer(jsonOrObject: current) {
                    return jp.getList(resolvedRule)
                }
                return []
            case .xpath:
                if let xp = XPathAnalyzer(htmlOrElement: current) {
                    let els = xp.getElements(resolvedRule)
                    if rules.count == 1 { return els }
                    current = els
                }
            case .defaultCSS:
                if let css = CSSAnalyzer(htmlOrElement: current) {
                    let els = css.getElements(resolvedRule)
                    if rules.count == 1 { return els }
                    current = els
                }
            case .regex:
                let text = stringify(current)
                return regexMatches(text, pattern: resolvedRule)
            }
        }

        if let arr = current as? [Any] { return arr }
        return [current]
    }

    func getStringList(_ ruleStr: String?, isUrl: Bool = false) -> [String] {
        guard let ruleStr = ruleStr?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleStr.isEmpty, let content else {
            return []
        }

        // 检查整条规则是否包含 {{...}} 模板拼接
        if ruleStr.contains("{{") && !ruleStr.lowercased().contains("<js>") && !ruleStr.lowercased().hasPrefix("@js:") {
            let expanded = resolveInlineRules(ruleStr, on: content)
            let lines = expanded.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return isUrl ? lines.map { URLResolver.resolve(base: redirectUrl.isEmpty ? baseUrl : redirectUrl, relative: $0) } : lines
        }

        let rules = RuleSplitter.parseSourceRules(ruleStr, isJSONContent: isJSON)
        var current: Any = content

        for rule in rules {
            applyPutMap(rule.putMap, on: current)
            let resolvedRule = resolveInlineRules(rule.rule, on: current)

            if !resolvedRule.isEmpty {
                switch rule.mode {
                case .js:
                    let ctx = makeJSContext(result: current)
                    current = JSRuntime.evaluate(resolvedRule, context: ctx) ?? ""
                case .json:
                    current = JSONPathAnalyzer(jsonOrObject: current)?.getStringList(resolvedRule) ?? []
                case .xpath:
                    current = XPathAnalyzer(htmlOrElement: current)?.getStringList(resolvedRule) ?? []
                case .defaultCSS:
                    current = CSSAnalyzer(htmlOrElement: current)?.getStringList(resolvedRule) ?? []
                case .regex:
                    current = regexMatches(stringify(current), pattern: resolvedRule)
                }
            }

            if !rule.replaceRegex.isEmpty {
                if let list = current as? [String] {
                    current = list.map { applyReplace($0, rule: rule) }
                } else {
                    current = applyReplace(stringify(current), rule: rule)
                }
            }
        }

        var rawList: [String]
        if let list = current as? [String] {
            rawList = list
        } else {
            let s = stringify(current)
            rawList = s.isEmpty ? [] : s.components(separatedBy: "\n")
        }

        rawList = rawList.map { HtmlFormatter.unescape($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        if isUrl {
            let base = redirectUrl.isEmpty ? baseUrl : redirectUrl
            var unique: [String] = []
            for item in rawList {
                let abs = URLResolver.resolve(base: base, relative: item)
                if !abs.isEmpty && !unique.contains(abs) {
                    unique.append(abs)
                }
            }
            return unique
        }
        return rawList
    }

    func getString(_ ruleStr: String?, isUrl: Bool = false) -> String {
        guard let ruleStr = ruleStr?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleStr.isEmpty else {
            return ""
        }
        if isUrl {
            return getStringList(ruleStr, isUrl: true).first ?? ""
        }
        return getStringList(ruleStr, isUrl: false).joined(separator: "\n")
    }

    // MARK: - 内部辅助方法

    private func makeJSContext(result: Any?) -> JSExecutionContext {
        let stringified = result.map { stringify($0) }
        return JSExecutionContext(
            baseUrl: redirectUrl.isEmpty ? baseUrl : redirectUrl,
            result: stringified,
            source: source,
            variables: variables,
            ruleEvaluator: { [weak self] subRule, subContent in
                guard let self else { return "" }
                let child = AnalyzeRule(content: subContent ?? self.content, baseUrl: self.baseUrl, source: self.source, variables: self.variables, logHandler: self.logHandler)
                return child.getString(subRule)
            },
            logHandler: logHandler
        )
    }

    private func applyPutMap(_ putMap: [String: String], on current: Any) {
        for (k, subRule) in putMap {
            let sub = AnalyzeRule(content: current, baseUrl: baseUrl, source: source, variables: variables, logHandler: logHandler)
            variables[k] = sub.getString(subRule)
        }
    }

    private func resolveInlineRules(_ text: String, on current: Any) -> String {
        var output = text

        // 解析 @get:{key}
        if let getRegex = try? NSRegularExpression(pattern: #"@get:\{([^}]+)\}"#, options: .caseInsensitive) {
            let ns = output as NSString
            let matches = getRegex.matches(in: output, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let key = ns.substring(with: m.range(at: 1))
                if let range = Range(m.range, in: output) {
                    output.replaceSubrange(range, with: variables[key] ?? "")
                }
            }
        }

        // 解析 {{...}} 内嵌规则
        guard output.contains("{{"),
              let inlineRegex = try? NSRegularExpression(pattern: #"\{\{([\s\S]*?)\}\}"#) else {
            return output
        }
        let ns = output as NSString
        let matches = inlineRegex.matches(in: output, range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() {
            let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let value: String
            if inner.hasPrefix("@@") {
                let sub = AnalyzeRule(content: current, baseUrl: baseUrl, source: source, variables: variables, logHandler: logHandler)
                value = sub.getString(String(inner.dropFirst(2)))
            } else if inner.hasPrefix("@") || inner.hasPrefix("$.") || inner.hasPrefix("//") {
                let sub = AnalyzeRule(content: current, baseUrl: baseUrl, source: source, variables: variables, logHandler: logHandler)
                value = sub.getString(inner)
            } else {
                // 优先尝试作为规则解析，若无结果再尝试 JS
                let sub = AnalyzeRule(content: current, baseUrl: baseUrl, source: source, variables: variables, logHandler: logHandler)
                let byRule = sub.getString(inner)
                if !byRule.isEmpty {
                    value = byRule
                } else {
                    value = JSRuntime.evaluate(inner, context: makeJSContext(result: current)) ?? ""
                }
            }
            if let range = Range(m.range, in: output) {
                output.replaceSubrange(range, with: value)
            }
        }
        return output
    }

    private func applyReplace(_ text: String, rule: SourceRule) -> String {
        guard let regex = try? NSRegularExpression(pattern: rule.replaceRegex, options: []) else {
            return text.replacingOccurrences(of: rule.replaceRegex, with: rule.replacement)
        }
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        if rule.replaceFirst {
            if let match = regex.firstMatch(in: text, range: fullRange) {
                return regex.replacementString(for: match, in: text, offset: 0, template: rule.replacement)
            }
            return ""
        }
        return regex.stringByReplacingMatches(in: text, range: fullRange, withTemplate: rule.replacement)
    }

    private func regexMatches(_ text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.map { match in
            if match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound {
                return ns.substring(with: match.range(at: 1))
            }
            return ns.substring(with: match.range)
        }
    }

    private func stringify(_ obj: Any) -> String {
        if let s = obj as? String { return s }
        if let el = obj as? Element { return (try? el.outerHtml()) ?? "" }
        if let els = obj as? [Element] { return els.compactMap { try? $0.outerHtml() }.joined(separator: "\n") }
        if let strs = obj as? [String] { return strs.joined(separator: "\n") }
        return JSONPathAnalyzer.stringify(obj) ?? "\(obj)"
    }
}

/// HTML 正文排版与实体解码工具（移植自 Legado HtmlFormatter）
enum HtmlFormatter {
    static func formatContent(_ raw: String) -> String {
        var text = raw
        // 将 <br>, </p>, </div> 转为换行符
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</(p|div|li|h[1-6]|tr)>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<(script|style)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        // 移除其余 HTML 标签
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        text = unescape(text)

        // 规范化段落：去首尾空白，过滤空行，保留自然段
        let paragraphs = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                line.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}")))
            }
            .filter { !$0.isEmpty }

        return paragraphs.joined(separator: "\n")
    }

    static func unescape(_ text: String) -> String {
        var s = text
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&#160;", " "), ("&ensp;", " "), ("&emsp;", "　"),
            ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&"),
            ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
            ("&ldquo;", "“"), ("&rdquo;", "”"), ("&lsquo;", "‘"), ("&rsquo;", "’"),
            ("&mdash;", "—"), ("&hellip;", "…")
        ]
        for (entity, char) in entities {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        // 解码十进制 &#12345; 与十六进制 &#x4E2D; 数字 HTML 实体（防部分中文小说站反爬实体乱码）
        if s.contains("&#"),
           let regex = try? NSRegularExpression(pattern: #"&#(?:x([0-9a-fA-F]{1,6})|([0-9]{1,7}));"#) {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                var codePoint: UInt32? = nil
                let hexRange = match.range(at: 1)
                let decRange = match.range(at: 2)
                if hexRange.location != NSNotFound {
                    codePoint = UInt32(ns.substring(with: hexRange), radix: 16)
                } else if decRange.location != NSNotFound {
                    codePoint = UInt32(ns.substring(with: decRange), radix: 10)
                }
                if let cp = codePoint, let scalar = UnicodeScalar(cp),
                   let swiftRange = Range(match.range, in: s) {
                    s.replaceSubrange(swiftRange, with: String(scalar))
                }
            }
        }
        return s
    }
}
