import Foundation
import SwiftSoup

/// 纯 Swift 实现的 XPath 解析器（基于 SwiftSoup DOM，零 C/libxml2 依赖，稳定支持 Legado 常见 XPath 书源）
final class XPathAnalyzer {
    private let rootElement: Element

    init?(htmlOrElement: Any) {
        if let el = htmlOrElement as? Element {
            self.rootElement = el
        } else if let str = htmlOrElement as? String, let doc = try? SwiftSoup.parse(str) {
            self.rootElement = doc
        } else {
            return nil
        }
    }

    func getElements(_ xpath: String) -> [Element] {
        let unions = splitUnion(xpath)
        var results: [Element] = []
        for expr in unions {
            let (els, _) = evaluatePath(expr.trimmingCharacters(in: .whitespacesAndNewlines))
            results.append(contentsOf: els)
        }
        return results
    }

    func getStringList(_ xpath: String) -> [String] {
        let unions = splitUnion(xpath)
        var results: [String] = []
        for expr in unions {
            let (els, values) = evaluatePath(expr.trimmingCharacters(in: .whitespacesAndNewlines))
            if let values {
                results.append(contentsOf: values)
            } else {
                for el in els {
                    if let t = try? el.text(), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        results.append(t.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
        return results
    }

    func getString(_ xpath: String) -> String {
        getStringList(xpath).joined(separator: "\n")
    }

    // MARK: - 路径求值

    private struct Step {
        let recursive: Bool // true = //, false = /
        let expr: String
    }

    private func evaluatePath(_ path: String) -> ([Element], [String]?) {
        let steps = tokenizeSteps(path)
        guard !steps.isEmpty else { return ([], nil) }

        var current: [Element] = [rootElement]

        for (idx, step) in steps.enumerated() {
            let isLast = idx == steps.count - 1
            let raw = step.expr.trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty else { continue }

            // 属性提取 @href / @src / @data-original
            if raw.hasPrefix("@") {
                let attrName = String(raw.dropFirst())
                let vals = current.compactMap { el -> String? in
                    let v = (try? el.attr(attrName))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return v.isEmpty ? nil : v
                }
                return (current, vals)
            }

            // 文本节点提取 text()
            if raw == "text()" || raw == "string()" {
                var vals: [String] = []
                for el in current {
                    if raw == "string()" {
                        if let t = try? el.text(), !t.isEmpty { vals.append(t) }
                    } else {
                        for node in el.textNodes() {
                            let t = node.text().trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty { vals.append(t) }
                        }
                    }
                }
                return (current, vals)
            }

            if raw == "." {
                continue
            }
            if raw == ".." {
                current = current.compactMap { $0.parent() }
                continue
            }

            // 解析 nodeTest 与谓词 [...]
            let (tagTest, predicates) = parseStepExpr(raw)
            var nextElements: [Element] = []

            for el in current {
                var candidates: [Element]
                if step.recursive {
                    if tagTest == "*" {
                        candidates = (try? el.getAllElements().array()) ?? []
                    } else {
                        candidates = (try? el.getElementsByTag(tagTest).array()) ?? []
                    }
                } else {
                    let children = el.children().array()
                    if tagTest == "*" {
                        candidates = children
                    } else {
                        candidates = children.filter { $0.tagName().lowercased() == tagTest.lowercased() }
                    }
                }

                for pred in predicates {
                    candidates = applyPredicate(pred, to: candidates)
                }
                nextElements.append(contentsOf: candidates)
            }

            // 去重保持顺序
            var seen = Set<ObjectIdentifier>()
            current = nextElements.filter { seen.insert(ObjectIdentifier($0)).inserted }

            if isLast && raw.hasSuffix("/text()") {
                let vals = current.compactMap { try? $0.text() }
                return (current, vals)
            }
        }

        return (current, nil)
    }

    private func splitUnion(_ input: String) -> [String] {
        var result: [String] = []
        var depth = 0
        var inSingle = false
        var inDouble = false
        var current = ""
        for ch in input {
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if ch == "[" || ch == "(" { depth += 1 }
                else if ch == "]" || ch == ")" { depth = max(0, depth - 1) }
                else if ch == "|" && depth == 0 {
                    result.append(current)
                    current = ""
                    continue
                }
            }
            current.append(ch)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func tokenizeSteps(_ path: String) -> [Step] {
        let chars = Array(path)
        let n = chars.count
        var steps: [Step] = []
        var i = 0
        var depth = 0
        var inSingle = false
        var inDouble = false
        var recursive = false
        var buf = ""

        while i < n {
            let c = chars[i]
            if c == "'" && !inDouble {
                inSingle.toggle()
                buf.append(c)
                i += 1
                continue
            }
            if c == "\"" && !inSingle {
                inDouble.toggle()
                buf.append(c)
                i += 1
                continue
            }
            if !inSingle && !inDouble {
                if c == "[" || c == "(" { depth += 1 }
                else if c == "]" || c == ")" { depth = max(0, depth - 1) }
                else if c == "/" && depth == 0 {
                    if !buf.isEmpty {
                        steps.append(Step(recursive: recursive, expr: buf))
                        buf = ""
                    }
                    if i + 1 < n && chars[i + 1] == "/" {
                        recursive = true
                        i += 2
                    } else {
                        recursive = false
                        i += 1
                    }
                    continue
                }
            }
            buf.append(c)
            i += 1
        }
        if !buf.isEmpty {
            steps.append(Step(recursive: recursive, expr: buf))
        }
        return steps
    }

    private func parseStepExpr(_ expr: String) -> (String, [String]) {
        var tag = ""
        var predicates: [String] = []
        var idx = expr.startIndex
        while idx < expr.endIndex && expr[idx] != "[" {
            tag.append(expr[idx])
            idx = expr.index(after: idx)
        }
        while idx < expr.endIndex {
            if expr[idx] == "[" {
                idx = expr.index(after: idx)
                var depth = 1
                var pred = ""
                while idx < expr.endIndex && depth > 0 {
                    let ch = expr[idx]
                    if ch == "[" { depth += 1 }
                    else if ch == "]" { depth -= 1 }
                    if depth > 0 { pred.append(ch) }
                    idx = expr.index(after: idx)
                }
                predicates.append(pred.trimmingCharacters(in: .whitespaces))
            } else {
                idx = expr.index(after: idx)
            }
        }
        return (tag.isEmpty ? "*" : tag, predicates)
    }

    private func applyPredicate(_ pred: String, to elements: [Element]) -> [Element] {
        guard !elements.isEmpty else { return [] }

        // 1. 纯数字索引（XPath 为 1-based）
        if let oneBased = Int(pred) {
            let idx = oneBased - 1
            return (idx >= 0 && idx < elements.count) ? [elements[idx]] : []
        }

        // 2. last() 或 last()-N
        if pred == "last()" {
            return [elements.last!]
        }
        if pred.hasPrefix("last()-"), let offset = Int(pred.dropFirst(7)) {
            let idx = elements.count - 1 - offset
            return (idx >= 0 && idx < elements.count) ? [elements[idx]] : []
        }

        // 3. position() > N / position() < N
        if pred.hasPrefix("position()") {
            let rest = pred.dropFirst(10).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix(">="), let v = Int(rest.dropFirst(2).trimmingCharacters(in: .whitespaces)) {
                return elements.enumerated().compactMap { ($0.offset + 1 >= v) ? $0.element : nil }
            }
            if rest.hasPrefix(">"), let v = Int(rest.dropFirst(1).trimmingCharacters(in: .whitespaces)) {
                return elements.enumerated().compactMap { ($0.offset + 1 > v) ? $0.element : nil }
            }
            if rest.hasPrefix("<="), let v = Int(rest.dropFirst(2).trimmingCharacters(in: .whitespaces)) {
                return elements.enumerated().compactMap { ($0.offset + 1 <= v) ? $0.element : nil }
            }
            if rest.hasPrefix("<"), let v = Int(rest.dropFirst(1).trimmingCharacters(in: .whitespaces)) {
                return elements.enumerated().compactMap { ($0.offset + 1 < v) ? $0.element : nil }
            }
        }

        // 4. not(...) 取反
        if pred.hasPrefix("not(") && pred.hasSuffix(")") {
            let inner = String(pred.dropFirst(4).dropLast())
            let matched = Set(applyPredicate(inner, to: elements).map { ObjectIdentifier($0) })
            return elements.filter { !matched.contains(ObjectIdentifier($0)) }
        }

        // 5. contains(@attr, 'val') 或 contains(text(), 'val')
        if pred.hasPrefix("contains(") && pred.hasSuffix(")") {
            let inner = String(pred.dropFirst(9).dropLast())
            let parts = inner.components(separatedBy: ",")
            if parts.count >= 2 {
                let target = parts[0].trimmingCharacters(in: .whitespaces)
                let needle = unquote(parts.dropFirst().joined(separator: ","))
                return elements.filter { el in
                    if target.hasPrefix("@") {
                        let attr = String(target.dropFirst())
                        return ((try? el.attr(attr)) ?? "").contains(needle)
                    } else {
                        return ((try? el.text()) ?? "").contains(needle)
                    }
                }
            }
        }

        // 6. @attr='val' 或 @attr
        if pred.hasPrefix("@") {
            if let eqIdx = pred.firstIndex(of: "=") {
                let attrName = String(pred[pred.index(after: pred.startIndex)..<eqIdx]).trimmingCharacters(in: .whitespaces)
                let expected = unquote(String(pred[pred.index(after: eqIdx)...]))
                return elements.filter { ((try? $0.attr(attrName)) ?? "") == expected }
            } else {
                let attrName = String(pred.dropFirst()).trimmingCharacters(in: .whitespaces)
                return elements.filter { $0.hasAttr(attrName) }
            }
        }

        return elements
    }

    private func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if (t.hasPrefix("'") && t.hasSuffix("'")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {
            return String(t.dropFirst().dropLast())
        }
        return t
    }
}
