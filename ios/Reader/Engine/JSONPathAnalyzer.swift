import Foundation

/// 纯 Swift 原生 JSONPath 解析器（支持 $.a.b / $..key / [*] / [0] / [0:5] / [-1] / && / || / %%）
final class JSONPathAnalyzer {
    private let rootObject: Any

    init?(jsonOrObject: Any) {
        if let str = jsonOrObject as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                return nil
            }
            self.rootObject = obj
        } else if jsonOrObject is [String: Any] || jsonOrObject is [Any] {
            self.rootObject = jsonOrObject
        } else {
            return nil
        }
    }

    func getList(_ rule: String) -> [Any] {
        let trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let (comb, parts) = RuleSplitter.splitCombinator(trimmed)
        if comb == .none {
            return evalSingle(trimmed)
        }

        var groups: [[Any]] = []
        for part in parts {
            let res = evalSingle(part.trimmingCharacters(in: .whitespacesAndNewlines))
            if comb == .or && !res.isEmpty { return res }
            groups.append(res)
        }

        switch comb {
        case .and:
            return groups.flatMap { $0 }
        case .interleave:
            let maxCount = groups.map(\.count).max() ?? 0
            var out: [Any] = []
            for i in 0..<maxCount {
                for g in groups where i < g.count { out.append(g[i]) }
            }
            return out
        case .or, .none:
            return groups.first ?? []
        }
    }

    func getStringList(_ rule: String) -> [String] {
        getList(rule).compactMap { Self.stringify($0) }.filter { !$0.isEmpty }
    }

    func getString(_ rule: String) -> String {
        getStringList(rule).joined(separator: "\n")
    }

    static func stringify(_ value: Any) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        if value is NSNull { return nil }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "\(value)"
    }

    // MARK: - Token 解析与求值

    private enum Token {
        case property(String)
        case deepProperty(String)
        case wildcard
        case index(Int)
        case slice(Int?, Int?)
    }

    private func evalSingle(_ rawPath: String) -> [Any] {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "$" { return [rootObject] }
        if path.hasPrefix("$") {
            path = String(path.dropFirst())
        }
        let tokens = tokenize(path)
        var current: [Any] = [rootObject]

        for token in tokens {
            var next: [Any] = []
            for item in current {
                switch token {
                case .property(let key):
                    if let dict = item as? [String: Any], let val = dict[key], !(val is NSNull) {
                        next.append(val)
                    } else if let arr = item as? [Any] {
                        for el in arr {
                            if let dict = el as? [String: Any], let val = dict[key], !(val is NSNull) {
                                next.append(val)
                            }
                        }
                    }
                case .deepProperty(let key):
                    collectDeep(key: key, in: item, into: &next)
                case .wildcard:
                    if let arr = item as? [Any] {
                        next.append(contentsOf: arr)
                    } else if let dict = item as? [String: Any] {
                        next.append(contentsOf: dict.values)
                    }
                case .index(let idx):
                    if let arr = item as? [Any], !arr.isEmpty {
                        let resolved = idx < 0 ? arr.count + idx : idx
                        if resolved >= 0 && resolved < arr.count {
                            next.append(arr[resolved])
                        }
                    }
                case .slice(let start, let end):
                    if let arr = item as? [Any], !arr.isEmpty {
                        let s = max(0, min(arr.count, (start ?? 0) < 0 ? arr.count + (start ?? 0) : (start ?? 0)))
                        let e = max(0, min(arr.count, (end ?? arr.count) < 0 ? arr.count + (end ?? arr.count) : (end ?? arr.count)))
                        if s < e {
                            next.append(contentsOf: arr[s..<e])
                        }
                    }
                }
            }
            current = next
            if current.isEmpty { break }
        }

        // 若结果是单个嵌套数组且用于列表获取，保留其扁平展开（如 $.data.books）
        if current.count == 1, let innerArr = current[0] as? [Any] {
            return innerArr
        }
        return current
    }

    private func collectDeep(key: String, in obj: Any, into out: inout [Any]) {
        if let dict = obj as? [String: Any] {
            if let val = dict[key], !(val is NSNull) {
                out.append(val)
            }
            for (_, v) in dict {
                collectDeep(key: key, in: v, into: &out)
            }
        } else if let arr = obj as? [Any] {
            for el in arr {
                collectDeep(key: key, in: el, into: &out)
            }
        }
    }

    private func tokenize(_ path: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(path)
        let n = chars.count
        var i = 0

        while i < n {
            if chars[i] == "." {
                if i + 1 < n && chars[i + 1] == "." {
                    i += 2
                    let name = readIdentifier(chars, &i)
                    if !name.isEmpty { tokens.append(.deepProperty(name)) }
                } else {
                    i += 1
                    if i < n && chars[i] == "*" {
                        tokens.append(.wildcard)
                        i += 1
                    } else {
                        let name = readIdentifier(chars, &i)
                        if !name.isEmpty { tokens.append(.property(name)) }
                    }
                }
            } else if chars[i] == "[" {
                i += 1
                var content = ""
                while i < n && chars[i] != "]" {
                    content.append(chars[i])
                    i += 1
                }
                if i < n && chars[i] == "]" { i += 1 }
                let trimmed = content.trimmingCharacters(in: .whitespaces)
                if trimmed == "*" {
                    tokens.append(.wildcard)
                } else if (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) || (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) {
                    tokens.append(.property(String(trimmed.dropFirst().dropLast())))
                } else if trimmed.contains(":") {
                    let parts = trimmed.components(separatedBy: ":")
                    let s = Int(parts[0])
                    let e = parts.count > 1 ? Int(parts[1]) : nil
                    tokens.append(.slice(s, e))
                } else if let idx = Int(trimmed) {
                    tokens.append(.index(idx))
                } else if !trimmed.isEmpty {
                    tokens.append(.property(trimmed))
                }
            } else {
                let name = readIdentifier(chars, &i)
                if !name.isEmpty { tokens.append(.property(name)) }
                else { i += 1 }
            }
        }
        return tokens
    }

    private func readIdentifier(_ chars: [Character], _ i: inout Int) -> String {
        var name = ""
        while i < chars.count && chars[i] != "." && chars[i] != "[" {
            name.append(chars[i])
            i += 1
        }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
