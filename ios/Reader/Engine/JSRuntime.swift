import Foundation
import JavaScriptCore
import CryptoKit

/// JavaScriptCore 执行上下文参数（兼容 Legado 书源 JS 变量）
struct JSExecutionContext {
    var baseUrl: String = ""
    var result: Any? = nil
    var key: String? = nil
    var page: Int? = nil
    var source: LegadoBookSource? = nil
    var variables: [String: String] = [:]
    var ruleEvaluator: ((String, Any?) -> String)? = nil
    var logHandler: ((String) -> Void)? = nil
}

/// Legado `java` 桥接对象（通过 JavaScriptCore JSExport 暴露给书源脚本）
@objc protocol LegadoJavaJSExport: JSExport {
    func ajax(_ url: String) -> String
    func get(_ url: String, _ headers: [String: String]?) -> String
    func post(_ url: String, _ body: String, _ headers: [String: String]?) -> String
    func put(_ key: String, _ value: String) -> String
    func getString(_ rule: String) -> String
    func base64Encode(_ str: String) -> String
    func base64Decode(_ str: String) -> String
    func md5Encode(_ str: String) -> String
    func md5Encode16(_ str: String) -> String
    func encodeURI(_ str: String, _ enc: String?) -> String
    func hexDecodeToString(_ hex: String) -> String
    func timeFormat(_ timestamp: Double) -> String
    func toURL(_ url: String) -> String
    func getCookie(_ tag: String, _ key: String?) -> String
    func log(_ msg: Any?) -> Any?
    func t2s(_ text: String) -> String
    func s2t(_ text: String) -> String
}

@objc final class LegadoJavaBridge: NSObject, LegadoJavaJSExport {
    var baseUrl: String
    var variables: [String: String]
    var currentResult: Any?
    var ruleEvaluator: ((String, Any?) -> String)?
    var logHandler: ((String) -> Void)?

    init(context: JSExecutionContext) {
        self.baseUrl = context.baseUrl
        self.variables = context.variables
        self.currentResult = context.result
        self.ruleEvaluator = context.ruleEvaluator
        self.logHandler = context.logHandler
    }

    func ajax(_ url: String) -> String {
        let resolved = URLResolver.resolve(base: baseUrl, relative: url)
        return syncRequest(urlString: resolved, method: "GET", body: nil, headers: [:])
    }

    func get(_ url: String, _ headers: [String: String]?) -> String {
        let resolved = URLResolver.resolve(base: baseUrl, relative: url)
        return syncRequest(urlString: resolved, method: "GET", body: nil, headers: headers ?? [:])
    }

    func post(_ url: String, _ body: String, _ headers: [String: String]?) -> String {
        let resolved = URLResolver.resolve(base: baseUrl, relative: url)
        return syncRequest(urlString: resolved, method: "POST", body: body, headers: headers ?? [:])
    }

    func put(_ key: String, _ value: String) -> String {
        variables[key] = value
        return value
    }

    func getString(_ rule: String) -> String {
        if let v = variables[rule] {
            return v
        }
        return ruleEvaluator?(rule, currentResult) ?? ""
    }

    func base64Encode(_ str: String) -> String {
        Data(str.utf8).base64EncodedString()
    }

    func base64Decode(_ str: String) -> String {
        guard let data = Data(base64Encoded: str) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func md5Encode(_ str: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(str.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func md5Encode16(_ str: String) -> String {
        let full = md5Encode(str)
        guard full.count >= 24 else { return full }
        let start = full.index(full.startIndex, offsetBy: 8)
        let end = full.index(full.startIndex, offsetBy: 24)
        return String(full[start..<end])
    }

    func encodeURI(_ str: String, _ enc: String?) -> String {
        CharsetDecoder.percentEncode(str, charsetName: enc ?? "UTF-8")
    }

    func hexDecodeToString(_ hex: String) -> String {
        let cleaned = hex.replacingOccurrences(of: " ", with: "")
        var bytes: [UInt8] = []
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            if let b = UInt8(cleaned[idx..<next], radix: 16) {
                bytes.append(b)
            }
            idx = next
        }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    func timeFormat(_ timestamp: Double) -> String {
        let seconds = timestamp > 10_000_000_000 ? timestamp / 1000.0 : timestamp
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.string(from: Date(timeIntervalSince1970: seconds))
    }

    func toURL(_ url: String) -> String {
        URLResolver.resolve(base: baseUrl, relative: url)
    }

    func getCookie(_ tag: String, _ key: String?) -> String {
        let cookieStr = NetworkClient.shared.cookieString(for: tag)
        guard let key, !key.isEmpty else { return cookieStr }
        for part in cookieStr.components(separatedBy: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).components(separatedBy: "=")
            if kv.first == key {
                return kv.dropFirst().joined(separator: "=")
            }
        }
        return ""
    }

    func log(_ msg: Any?) -> Any? {
        if let msg {
            logHandler?("[JS] \(msg)")
        }
        return msg
    }

    func t2s(_ text: String) -> String {
        ContentPurifier.convertChinese(text, mode: 1)
    }

    func s2t(_ text: String) -> String {
        ContentPurifier.convertChinese(text, mode: 2)
    }

    private func syncRequest(urlString: String, method: String, body: String?, headers: [String: String]) -> String {
        let semaphore = DispatchSemaphore(value: 0)
        var output = ""
        Task.detached {
            defer { semaphore.signal() }
            if let resp = try? await NetworkClient.shared.request(urlString: urlString, method: method, headers: headers, body: body) {
                output = resp.body
            }
        }
        _ = semaphore.wait(timeout: .now() + 12)
        return output
    }
}

/// 原生 JavaScriptCore 书源脚本引擎
enum JSRuntime {
    /// 剥离 `<js>...</js>` 或 `@js:` 前缀并执行脚本文本
    static func evaluateRuleJS(_ rawRule: String, context: JSExecutionContext) -> String? {
        var code = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.lowercased().hasPrefix("@js:") {
            code = String(code.dropFirst(4))
        } else if code.lowercased().hasPrefix("<js>") {
            code = String(code.dropFirst(4))
            if let endRange = code.range(of: "</js>", options: .caseInsensitive) {
                code = String(code[..<endRange.lowerBound])
            }
        }
        return evaluate(code, context: context)
    }

    static func evaluate(_ code: String, context: JSExecutionContext) -> String? {
        guard let jsContext = JSContext() else { return nil }
        var jsError: String?
        jsContext.exceptionHandler = { _, exception in
            jsError = exception?.toString()
        }

        let bridge = LegadoJavaBridge(context: context)
        jsContext.setObject(bridge, forKeyedSubscript: "java" as NSString)
        jsContext.setObject(context.baseUrl, forKeyedSubscript: "baseUrl" as NSString)
        if let result = context.result {
            jsContext.setObject(result, forKeyedSubscript: "result" as NSString)
        }
        if let key = context.key {
            jsContext.setObject(key, forKeyedSubscript: "key" as NSString)
        }
        if let page = context.page {
            jsContext.setObject(page, forKeyedSubscript: "page" as NSString)
        }

        // 提供基础 source / cookie 兼容对象
        let sourceDict: [String: Any] = [
            "bookSourceUrl": context.source?.bookSourceUrl ?? "",
            "bookSourceName": context.source?.bookSourceName ?? "",
            "bookSourceGroup": context.source?.bookSourceGroup ?? "",
            "header": context.source?.header ?? ""
        ]
        jsContext.setObject(sourceDict, forKeyedSubscript: "source" as NSString)

        // 注入书源自定义 jsLib（如果有）
        if let jsLib = context.source?.jsLib, !jsLib.isEmpty {
            jsContext.evaluateScript(jsLib)
        }

        // 注入常用全局便捷函数
        jsContext.evaluateScript("""
        var cookie = {
            getCookie: function(url, key) { return java.getCookie(url || baseUrl, key || ''); }
        };
        var cache = {
            _map: {},
            get: function(k) { return this._map[k] || ''; },
            put: function(k, v) { this._map[k] = v; }
        };
        if (typeof source !== 'undefined') {
            source.getKey = function() { return source.bookSourceUrl || ''; };
            source.getVariable = function() { return ''; };
        }
        """)

        let value = jsContext.evaluateScript(code)
        if let jsError {
            context.logHandler?("[JS 错误] \(jsError)")
            return nil
        }
        guard let value, !value.isUndefined, !value.isNull else {
            return nil
        }
        return value.toString()
    }
}
