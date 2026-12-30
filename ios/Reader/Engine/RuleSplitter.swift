import Foundation

/// 规则解析模式
enum RuleMode: Sendable {
    case defaultCSS
    case xpath
    case json
    case js
    case regex
}

/// 拆分后的单段规则（对应 Legado AnalyzeRule.SourceRule）
struct SourceRule: Sendable {
    var rule: String
    var mode: RuleMode
    var replaceRegex: String = ""
    var replacement: String = ""
    var replaceFirst: Bool = false
    var putMap: [String: String] = [:]
}

/// 平衡括号规则切分器（移植自 Legado RuleAnalyzer，安全处理 []、() 与引号内的 && / || / %% / @）
enum RuleSplitter {
    enum Combinator: String {
        case none = ""
        case and = "&&"
        case or = "||"
        case interleave = "%%"
    }

    /// 按顶层 `&&`、`||` 或 `%%` 切分规则（忽略方括号/圆括号/引号内部）
    static func splitCombinator(_ input: String) -> (combinator: Combinator, parts: [String]) {
        let chars = Array(input)
        let n = chars.count
        var depthBracket = 0
        var depthParen = 0
        var inSingle = false
        var inDouble = false
        var detected: Combinator = .none
        var parts: [String] = []
        var start = 0
        var i = 0

        while i < n {
            let c = chars[i]
            if c == "\\" && i + 1 < n {
                i += 2
                continue
            }
            if c == "'" && !inDouble {
                inSingle.toggle()
                i += 1
                continue
            }
            if c == "\"" && !inSingle {
                inDouble.toggle()
                i += 1
                continue
            }
            if !inSingle && !inDouble {
                if c == "[" { depthBracket += 1 }
                else if c == "]" { depthBracket = max(0, depthBracket - 1) }
                else if c == "(" { depthParen += 1 }
                else if c == ")" { depthParen = max(0, depthParen - 1) }
                else if depthBracket == 0 && depthParen == 0 && i + 1 < n {
                    let pair = String([c, chars[i + 1]])
                    if pair == "&&" || pair == "||" || pair == "%%" {
                        if detected == .none {
                            detected = Combinator(rawValue: pair) ?? .none
                        }
                        if pair == detected.rawValue {
                            parts.append(String(chars[start..<i]))
                            i += 2
                            start = i
                            continue
                        }
                    }
                }
            }
            i += 1
        }

        if detected == .none {
            return (.none, [input])
        }
        parts.append(String(chars[start..<n]))
        return (detected, parts)
    }

    /// 按顶层单字符 `@` 切分链式 CSS/JSoup 规则（保留引号与括号内的 `@`）
    static func splitAtChain(_ input: String) -> [String] {
        let chars = Array(input)
        let n = chars.count
        var depthBracket = 0
        var depthParen = 0
        var inSingle = false
        var inDouble = false
        var parts: [String] = []
        var start = 0
        var i = 0

        while i < n {
            let c = chars[i]
            if c == "\\" && i + 1 < n {
                i += 2
                continue
            }
            if c == "'" && !inDouble { inSingle.toggle() }
            else if c == "\"" && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if c == "[" { depthBracket += 1 }
                else if c == "]" { depthBracket = max(0, depthBracket - 1) }
                else if c == "(" { depthParen += 1 }
                else if c == ")" { depthParen = max(0, depthParen - 1) }
                else if c == "@" && depthBracket == 0 && depthParen == 0 {
                    let seg = String(chars[start..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !seg.isEmpty { parts.append(seg) }
                    start = i + 1
                }
            }
            i += 1
        }
        let tail = String(chars[start..<n]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    /// 将一条完整 Legado 规则拆分为顺序执行的 `SourceRule` 列表（拆分 `<js>...</js>` 与 `@js:` 与 `##regex##replacement`）
    static func parseSourceRules(_ rawRule: String, isJSONContent: Bool) -> [SourceRule] {
        var working = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return [] }

        var output: [SourceRule] = []
        let jsPattern = #"<js>([\s\S]*?)</js>|@js:([\s\S]*)$"#
        guard let regex = try? NSRegularExpression(pattern: jsPattern, options: .caseInsensitive) else {
            return [buildSingleRule(working, isJSONContent: isJSONContent)]
        }

        let ns = working as NSString
        let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
        var cursor = 0

        for match in matches {
            if match.range.location > cursor {
                let prefix = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty {
                    output.append(buildSingleRule(prefix, isJSONContent: isJSONContent))
                }
            }
            let jsCode: String
            if match.range(at: 1).location != NSNotFound {
                jsCode = ns.substring(with: match.range(at: 1))
            } else if match.range(at: 2).location != NSNotFound {
                jsCode = ns.substring(with: match.range(at: 2))
            } else {
                jsCode = ""
            }
            if !jsCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                output.append(SourceRule(rule: jsCode, mode: .js))
            }
            cursor = match.range.location + match.range.length
        }

        if cursor < ns.length {
            let tail = ns.substring(from: cursor).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                output.append(buildSingleRule(tail, isJSONContent: isJSONContent))
            }
        }

        return output
    }

    private static func buildSingleRule(_ raw: String, isJSONContent: Bool) -> SourceRule {
        var ruleText = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var putMap: [String: String] = [:]

        // 提取 @put:{key:rule}
        if let putRegex = try? NSRegularExpression(pattern: #"@put:\{([^}]+)\}"#, options: .caseInsensitive) {
            let ns = ruleText as NSString
            let matches = putRegex.matches(in: ruleText, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let inner = ns.substring(with: match.range(at: 1))
                if let data = "{\(inner)}".data(using: .utf8),
                   let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    for (k, v) in dict { putMap[k] = "\(v)" }
                }
                if let range = Range(match.range, in: ruleText) {
                    ruleText.removeSubrange(range)
                }
            }
        }

        // 识别模式前缀
        var mode: RuleMode = isJSONContent ? .json : .defaultCSS
        let lower = ruleText.lowercased()
        if lower.hasPrefix("@xpath:") {
            mode = .xpath
            ruleText = String(ruleText.dropFirst(7))
        } else if lower.hasPrefix("@json:") {
            mode = .json
            ruleText = String(ruleText.dropFirst(6))
        } else if lower.hasPrefix("@css:") {
            mode = .defaultCSS
            ruleText = String(ruleText.dropFirst(5))
        } else if ruleText.hasPrefix("$.") || ruleText.hasPrefix("$[") {
            mode = .json
        } else if ruleText.hasPrefix("/") || ruleText.hasPrefix("//") {
            mode = .xpath
        } else if ruleText.hasPrefix(":") {
            mode = .regex
            ruleText = String(ruleText.dropFirst(1))
        }

        // 拆分 ##regex##replacement### 后置正则替换
        var replaceRegex = ""
        var replacement = ""
        var replaceFirst = false
        if let hashRange = ruleText.range(of: "##") {
            let before = String(ruleText[..<hashRange.lowerBound])
            let after = String(ruleText[hashRange.upperBound...])
            let hashParts = after.components(separatedBy: "##")
            ruleText = before
            if hashParts.count >= 1 { replaceRegex = hashParts[0] }
            if hashParts.count >= 2 { replacement = hashParts[1] }
            if hashParts.count >= 3 { replaceFirst = true }
        }

        return SourceRule(
            rule: ruleText.trimmingCharacters(in: .whitespacesAndNewlines),
            mode: mode,
            replaceRegex: replaceRegex,
            replacement: replacement,
            replaceFirst: replaceFirst,
            putMap: putMap
        )
    }
}
