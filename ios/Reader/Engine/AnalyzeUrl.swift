import Foundation

/// Legado URL 模板与请求配置解析器（支持 {{key}} / {{page}} / @js: / <js> / ,{"method":"POST",...}）
struct AnalyzeUrl {
    let rawUrl: String
    let key: String?
    let page: Int?
    let baseUrl: String
    let source: LegadoBookSource?
    let variables: [String: String]

    struct RequestSpec {
        var url: String
        var method: String = "GET"
        var body: String? = nil
        var headers: [String: String] = [:]
        var charset: String? = nil
    }

    init(
        url: String,
        key: String? = nil,
        page: Int? = 1,
        baseUrl: String = "",
        source: LegadoBookSource? = nil,
        variables: [String: String] = [:]
    ) {
        self.rawUrl = url
        self.key = key
        self.page = page
        self.baseUrl = baseUrl.isEmpty ? (source?.bookSourceUrl ?? "") : baseUrl
        self.source = source
        self.variables = variables
    }

    func buildRequestSpec() -> RequestSpec {
        var working = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. 处理顶层 @js: 或 <js>...</js>
        if working.lowercased().hasPrefix("@js:") {
            let ctx = JSExecutionContext(baseUrl: baseUrl, result: nil, key: key, page: page, source: source, variables: variables)
            working = JSRuntime.evaluateRuleJS(working, context: ctx) ?? ""
        } else if working.lowercased().contains("<js>") {
            working = replaceJSTags(in: working)
        }

        // 2. 分离末尾 Legado JSON 选项 ,{"method":"POST","body":...,"charset":"gbk","headers":{...}}
        var urlPart = working
        var optionJSON: [String: Any] = [:]

        if let splitIdx = findOptionCommaIndex(in: working) {
            urlPart = String(working[..<splitIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let jsonPart = String(working[working.index(after: splitIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let replacedJson = substituteTemplate(jsonPart, charset: nil, encodeKey: false)
            if let data = replacedJson.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                optionJSON = dict
            }
        }

        let charset = (optionJSON["charset"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let method = (optionJSON["method"] as? String)?.uppercased() ?? "GET"

        // 3. 替换 URL 中的 {{key}} / {{page}} / {{jsExpr}}
        var finalUrl = substituteTemplate(urlPart, charset: charset, encodeKey: true)
        finalUrl = URLResolver.resolve(base: baseUrl, relative: finalUrl)

        // 4. 合并请求头（书源全局 Header + URL 单次选项 Header）
        var headers = source?.parsedHeaderMap() ?? [:]
        if let optHeaders = optionJSON["headers"] as? [String: Any] {
            for (k, v) in optHeaders {
                headers[k] = "\(v)"
            }
        } else if let optHeaderStr = optionJSON["headers"] as? String,
                  let data = optHeaderStr.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in dict {
                headers[k] = "\(v)"
            }
        }

        // 5. 处理 POST body
        var bodyStr: String? = nil
        if let rawBody = optionJSON["body"] as? String {
            let isJsonBody = rawBody.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
            bodyStr = substituteTemplate(rawBody, charset: charset, encodeKey: !isJsonBody)
        } else if let bodyDict = optionJSON["body"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: bodyDict),
                  let jsonStr = String(data: data, encoding: .utf8) {
            bodyStr = substituteTemplate(jsonStr, charset: charset, encodeKey: false)
        }

        return RequestSpec(url: finalUrl, method: method, body: bodyStr, headers: headers, charset: charset)
    }

    func fetch() async throws -> HTTPResponse {
        let spec = buildRequestSpec()
        return try await NetworkClient.shared.request(
            urlString: spec.url,
            method: spec.method,
            headers: spec.headers,
            body: spec.body,
            charset: spec.charset
        )
    }

    // MARK: - 内部模板替换

    private func findOptionCommaIndex(in str: String) -> String.Index? {
        // 查找最后一个 `,{` 并且能构成合法 JSON 对象尾部的逗号
        guard let range = str.range(of: ",{") else { return nil }
        return range.lowerBound
    }

    private func replaceJSTags(in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<js>([\s\S]*?)</js>"#, options: .caseInsensitive) else {
            return text
        }
        var output = text
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let code = ns.substring(with: match.range(at: 1))
            let ctx = JSExecutionContext(baseUrl: baseUrl, result: output, key: key, page: page, source: source, variables: variables)
            let evaluated = JSRuntime.evaluate(code, context: ctx) ?? ""
            if let range = Range(match.range, in: output) {
                output.replaceSubrange(range, with: evaluated)
            }
        }
        return output
    }

    private func substituteTemplate(_ template: String, charset: String?, encodeKey: Bool) -> String {
        var result = template

        // 处理分页选择语法 <page1,page2,page3>
        if let pageRegex = try? NSRegularExpression(pattern: #"<([^<>]+)>"#) {
            let ns = result as NSString
            let matches = pageRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let inner = ns.substring(with: match.range(at: 1))
                // 避免误伤 HTML/JS 标签
                if inner.contains(",") && !inner.contains(" ") {
                    let parts = inner.components(separatedBy: ",")
                    let idx = max(0, (page ?? 1) - 1)
                    let chosen = idx < parts.count ? parts[idx] : (parts.last ?? "")
                    if let range = Range(match.range, in: result) {
                        result.replaceSubrange(range, with: chosen)
                    }
                }
            }
        }

        // 处理 {{...}} 表达式
        guard let exprRegex = try? NSRegularExpression(pattern: #"\{\{([\s\S]*?)\}\}"#) else {
            return result
        }
        let ns = result as NSString
        let matches = exprRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let expr = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement: String
            if expr == "key" {
                let rawKey = key ?? ""
                replacement = encodeKey ? CharsetDecoder.percentEncode(rawKey, charsetName: charset) : rawKey
            } else if expr == "page" {
                replacement = String(page ?? 1)
            } else if expr.hasPrefix("@get:{") && expr.hasSuffix("}") {
                let varName = String(expr.dropFirst(6).dropLast())
                replacement = variables[varName] ?? ""
            } else {
                // 作为 JS 表达式求值，如 {{page-1}}, {{encodeURI(key)}}
                let ctx = JSExecutionContext(baseUrl: baseUrl, result: nil, key: key, page: page, source: source, variables: variables)
                replacement = JSRuntime.evaluate(expr, context: ctx) ?? ""
            }
            if let range = Range(match.range, in: result) {
                result.replaceSubrange(range, with: replacement)
            }
        }

        // 兼容旧版 searchKey / searchPage 占位符
        if let key {
            let encoded = encodeKey ? CharsetDecoder.percentEncode(key, charsetName: charset) : key
            result = result.replacingOccurrences(of: "searchKey", with: encoded)
        }
        if let page {
            result = result.replacingOccurrences(of: "searchPage", with: String(page))
        }
        return result
    }
}
