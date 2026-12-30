import Foundation
import SwiftSoup

/// Legado JSoup / CSS 规则解析器（基于 SwiftSoup，兼容 class./id./tag./text./children/索引切片/@text/@html/@href 等全套语法）
final class CSSAnalyzer {
    private let rootElement: Element

    init?(htmlOrElement: Any) {
        if let el = htmlOrElement as? Element {
            self.rootElement = el
        } else if let els = htmlOrElement as? Elements, let first = els.first() {
            self.rootElement = first
        } else if let str = htmlOrElement as? String {
            guard let doc = try? SwiftSoup.parse(str) else { return nil }
            self.rootElement = doc
        } else {
            return nil
        }
    }

    func getElements(_ rule: String) -> [Element] {
        let trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [rootElement] }

        let (comb, parts) = RuleSplitter.splitCombinator(trimmed)
        if comb == .none {
            return evalSingleElements(trimmed, base: [rootElement])
        }

        var groupResults: [[Element]] = []
        for part in parts {
            let els = evalSingleElements(part.trimmingCharacters(in: .whitespacesAndNewlines), base: [rootElement])
            if comb == .or && !els.isEmpty {
                return els
            }
            groupResults.append(els)
        }

        switch comb {
        case .and:
            return groupResults.flatMap { $0 }
        case .interleave:
            let maxCount = groupResults.map(\.count).max() ?? 0
            var interleaved: [Element] = []
            for i in 0..<maxCount {
                for group in groupResults where i < group.count {
                    interleaved.append(group[i])
                }
            }
            return interleaved
        case .or, .none:
            return groupResults.first ?? []
        }
    }

    func getStringList(_ rule: String) -> [String] {
        let trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let (comb, parts) = RuleSplitter.splitCombinator(trimmed)
        if comb == .none {
            return evalSingleStrings(trimmed)
        }

        var groupResults: [[String]] = []
        for part in parts {
            let list = evalSingleStrings(part.trimmingCharacters(in: .whitespacesAndNewlines))
            if comb == .or && !list.isEmpty {
                return list
            }
            groupResults.append(list)
        }

        switch comb {
        case .and:
            return groupResults.flatMap { $0 }
        case .interleave:
            let maxCount = groupResults.map(\.count).max() ?? 0
            var interleaved: [String] = []
            for i in 0..<maxCount {
                for group in groupResults where i < group.count {
                    interleaved.append(group[i])
                }
            }
            return interleaved
        case .or, .none:
            return groupResults.first ?? []
        }
    }

    func getString(_ rule: String) -> String {
        let list = getStringList(rule)
        return list.joined(separator: "\n")
    }

    func getString0(_ rule: String) -> String {
        getStringList(rule).first ?? ""
    }

    // MARK: - 链式规则求值

    private func evalSingleStrings(_ rule: String) -> [String] {
        // 标准 CSS 直通（@css: 已在 RuleSplitter 剥离，但保留尾部 @attr）
        let chain = RuleSplitter.splitAtChain(rule)
        guard !chain.isEmpty else { return [] }

        // 判断最后一段是否为取值属性（text/textNodes/ownText/html/all/href/src/data-src 等）
        let lastSeg = chain.last!
        let hasAttrTail = chain.count > 1 || isPureExtractor(lastSeg)

        let selectorChain: [String]
        let extractor: String
        if hasAttrTail {
            selectorChain = Array(chain.dropLast())
            extractor = lastSeg
        } else {
            selectorChain = chain
            extractor = "text"
        }

        let elements = selectorChain.isEmpty ? [rootElement] : evalChain(selectorChain, base: [rootElement])
        return extract(from: elements, extractor: extractor)
    }

    private func evalSingleElements(_ rule: String, base: [Element]) -> [Element] {
        let chain = RuleSplitter.splitAtChain(rule)
        return evalChain(chain, base: base)
    }

    private func evalChain(_ chain: [String], base: [Element]) -> [Element] {
        var current = base
        for seg in chain {
            guard !current.isEmpty else { break }
            current = applyStep(seg, to: current)
        }
        return current
    }

    private func applyStep(_ rawStep: String, to elements: [Element]) -> [Element] {
        let step = rawStep.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !step.isEmpty else { return elements }

        // 分离索引后缀（支持 .0 / .-1 / !0:2 / [0:5] / [-1]）
        let (selectorPart, indexSpec) = splitIndexSpec(step)

        var matched: [Element] = []
        for el in elements {
            let found = selectDirect(selectorPart, in: el)
            matched.append(contentsOf: found)
        }

        if let indexSpec {
            return applyIndexFilter(matched, spec: indexSpec)
        }
        return matched
    }

    private func selectDirect(_ selector: String, in el: Element) -> [Element] {
        if selector == "children" {
            return el.children().array()
        }
        if selector.hasPrefix("class.") {
            let cls = String(selector.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            let classes = cls.split(separator: " ").map { ".\($0)" }.joined()
            return (try? el.select(classes).array()) ?? []
        }
        if selector.hasPrefix("id.") {
            let idName = String(selector.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if let found = try? el.getElementById(idName) {
                return [found]
            }
            return (try? el.select("#\(idName)").array()) ?? []
        }
        if selector.hasPrefix("tag.") {
            let tag = String(selector.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            return (try? el.getElementsByTag(tag).array()) ?? []
        }
        if selector.hasPrefix("text.") {
            let txt = String(selector.dropFirst(5))
            return (try? el.getElementsContainingOwnText(txt).array()) ?? []
        }
        // 标准 CSS 选择器
        return (try? el.select(selector).array()) ?? []
    }

    private func isPureExtractor(_ seg: String) -> Bool {
        let known: Set<String> = ["text", "textnodes", "owntext", "html", "all", "href", "src", "data-src", "data-original", "title", "alt", "content", "value"]
        return known.contains(seg.lowercased())
    }

    private func extract(from elements: [Element], extractor: String) -> [String] {
        let lower = extractor.lowercased()
        switch lower {
        case "text":
            return elements.compactMap { el in
                let t = (try? el.text())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return t.isEmpty ? nil : t
            }
        case "textnodes":
            var lines: [String] = []
            for el in elements {
                for node in el.textNodes() {
                    let t = node.text().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { lines.append(t) }
                }
            }
            return lines
        case "owntext":
            return elements.compactMap { el in
                let t = el.ownText().trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
        case "html":
            return elements.compactMap { el in
                if let outer = try? el.outerHtml(),
                   let frag = try? SwiftSoup.parseBodyFragment(outer),
                   let body = frag.body() {
                    _ = try? body.select("script, style").remove()
                    let h = (try? body.children().first()?.html()) ?? (try? body.html()) ?? ""
                    return h.isEmpty ? nil : h
                }
                return try? el.html()
            }
        case "all":
            return elements.compactMap { try? $0.outerHtml() }.filter { !$0.isEmpty }
        default:
            return elements.compactMap { el in
                let val = (try? el.attr(extractor))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return val.isEmpty ? nil : val
            }
        }
    }

    // MARK: - Legado 索引切片解析（.0 / .-1 / !0:2 / [0:5]）

    private struct IndexSpec {
        let exclude: Bool
        let expr: String
    }

    private func splitIndexSpec(_ step: String) -> (String, IndexSpec?) {
        // 1. 尾部方括号切片 `[0:5]` 或 `[!0]` 或 `[-1]`（注意排除属性选择器 `[href=...]`）
        if step.hasSuffix("]"), let open = step.lastIndex(of: "[") {
            let inside = String(step[step.index(after: open)..<step.index(before: step.endIndex)])
            if inside.range(of: #"^!?-?\d+([:,]-?\d*)*$"#, options: .regularExpression) != nil {
                let prefix = String(step[..<open])
                let exclude = inside.hasPrefix("!")
                let expr = exclude ? String(inside.dropFirst()) : inside
                return (prefix, IndexSpec(exclude: exclude, expr: expr))
            }
        }

        // 2. 排除语法 `tag.li!0:2` 或 `class.item!-1`
        if let bangIdx = step.lastIndex(of: "!") {
            let after = String(step[step.index(after: bangIdx)...])
            if after.range(of: #"^-?\d+([:,]-?\d*)*$"#, options: .regularExpression) != nil {
                return (String(step[..<bangIdx]), IndexSpec(exclude: true, expr: after))
            }
        }

        // 3. Legado 简写尾随索引 `tag.div.0` / `class.foo.-1`
        let prefixes = ["class.", "tag.", "id.", "text.", "children."]
        if prefixes.contains(where: { step.hasPrefix($0) }), let lastDot = step.lastIndex(of: ".") {
            let after = String(step[step.index(after: lastDot)...])
            if after.range(of: #"^-?\d+$"#, options: .regularExpression) != nil {
                let before = String(step[..<lastDot])
                // 确保不是把 `tag.` 自身切掉
                if before.contains(".") || before == "children" {
                    return (before, IndexSpec(exclude: false, expr: after))
                }
            }
        }

        return (step, nil)
    }

    private func applyIndexFilter(_ elements: [Element], spec: IndexSpec) -> [Element] {
        let count = elements.count
        guard count > 0 else { return [] }

        var selectedIndices: [Int] = []
        for token in spec.expr.components(separatedBy: ",") {
            let t = token.trimmingCharacters(in: .whitespaces)
            if t.contains(":") {
                let bounds = t.components(separatedBy: ":")
                let rawStart = Int(bounds[0]) ?? 0
                let rawEnd = bounds.count > 1 && !bounds[1].isEmpty ? (Int(bounds[1]) ?? (count - 1)) : (count - 1)
                let start = normalizeIndex(rawStart, count: count)
                let end = normalizeIndex(rawEnd, count: count)
                if start <= end {
                    selectedIndices.append(contentsOf: start...end)
                } else {
                    selectedIndices.append(contentsOf: stride(from: start, through: end, by: -1))
                }
            } else if let idx = Int(t) {
                let norm = normalizeIndex(idx, count: count)
                if norm >= 0 && norm < count {
                    selectedIndices.append(norm)
                }
            }
        }

        if spec.exclude {
            let excluded = Set(selectedIndices)
            return elements.enumerated().compactMap { excluded.contains($0.offset) ? nil : $0.element }
        } else {
            return selectedIndices.compactMap { ($0 >= 0 && $0 < count) ? elements[$0] : nil }
        }
    }

    private func normalizeIndex(_ idx: Int, count: Int) -> Int {
        let resolved = idx < 0 ? count + idx : idx
        return min(max(resolved, 0), max(count - 1, 0))
    }
}
