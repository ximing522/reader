import Foundation
import CoreFoundation

/// 相对 URL 与 Legado 带选项 URL 解析工具
enum URLResolver {
    /// 去除 Legado URL 末尾的 `,{"method":...}` 参数段，返回纯 URL
    static func stripOption(_ rawUrl: String) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let commaRange = trimmed.range(of: ",{") else { return trimmed }
        return String(trimmed[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func resolve(base: String?, relative: String) -> String {
        let raw = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return base ?? "" }

        // 保留 Legado 参数后缀
        var pathPart = raw
        var optionSuffix = ""
        if let commaRange = raw.range(of: ",{") {
            pathPart = String(raw[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            optionSuffix = String(raw[commaRange.lowerBound...])
        }

        if pathPart.hasPrefix("http://") || pathPart.hasPrefix("https://") || pathPart.hasPrefix("data:") {
            return pathPart + optionSuffix
        }

        let cleanBase = stripOption(base ?? "")
        if pathPart.hasPrefix("//") {
            let scheme = cleanBase.hasPrefix("http://") ? "http:" : "https:"
            return scheme + pathPart + optionSuffix
        }

        if let baseURL = URL(string: cleanBase),
           let resolved = URL(string: pathPart, relativeTo: baseURL)?.absoluteURL {
            return resolved.absoluteString + optionSuffix
        }

        // 处理包含未编码中文字符的路径
        if let encodedPath = pathPart.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let baseURL = URL(string: cleanBase),
           let resolved = URL(string: encodedPath, relativeTo: baseURL)?.absoluteURL {
            return resolved.absoluteString + optionSuffix
        }

        return raw
    }
}

/// 中文网站编码识别与解码器（支持 UTF-8 / GB18030 / GBK / GB2312 / Big5 / UTF-16）
enum CharsetDecoder {
    static func encoding(named name: String?) -> String.Encoding? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        switch raw {
        case "utf-8", "utf8":
            return .utf8
        case "gbk", "gb2312", "gb18030", "gb_2312-80", "cp936":
            let cfEnc = CFStringEncodings.GB_18030_2000
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue)))
        case "big5", "big5-hkscs", "cp950":
            let cfEnc = CFStringEncodings.big5_HKSCS_1999
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue)))
        case "utf-16", "utf16":
            return .utf16
        case "utf-16le":
            return .utf16LittleEndian
        case "utf-16be":
            return .utf16BigEndian
        case "iso-8859-1", "latin1":
            return .isoLatin1
        default:
            let cf = CFStringConvertIANACharSetNameToEncoding(raw as CFString)
            if cf != kCFStringEncodingInvalidId {
                return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            }
            return nil
        }
    }

    /// 将字符串按指定字符集（含 GBK）进行 URL Percent 编码，适配中文小说站搜索接口
    static func percentEncode(_ text: String, charsetName: String?) -> String {
        guard let enc = encoding(named: charsetName), enc != .utf8 else {
            return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        }
        guard let data = text.data(using: enc) else {
            return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        }
        var output = ""
        let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~".utf8)
        for byte in data {
            if unreserved.contains(byte) {
                output.append(Character(UnicodeScalar(byte)))
            } else if byte == 0x20 {
                output.append("+")
            } else {
                output.append(String(format: "%%%02X", byte))
            }
        }
        return output
    }

    static func decode(data: Data, charsetHint: String? = nil, httpContentType: String? = nil) -> String {
        // 1. 显式指定的 charset
        if let hint = charsetHint, let enc = encoding(named: hint), let str = String(data: data, encoding: enc) {
            return str
        }

        // 2. HTTP Content-Type 头部 charset
        if let ct = httpContentType, let headerCharset = extractCharset(from: ct),
           let enc = encoding(named: headerCharset), let str = String(data: data, encoding: enc) {
            return str
        }

        // 3. 检测 HTML <meta charset=...>（仅扫描前 4KB 字节）
        let prefixCount = min(data.count, 4096)
        if let asciiHead = String(data: data.prefix(prefixCount), encoding: .isoLatin1),
           let metaCharset = extractMetaCharset(from: asciiHead),
           let enc = encoding(named: metaCharset),
           let str = String(data: data, encoding: enc) {
            return str
        }

        // 4. 优先尝试 UTF-8 严格解码
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }

        // 5. 回退到 GB18030（兼容 GBK / GB2312）
        if let gbkEnc = encoding(named: "gb18030"), let gbk = String(data: data, encoding: gbkEnc) {
            return gbk
        }

        // 6. 回退 Big5 / Latin1
        if let big5Enc = encoding(named: "big5"), let big5 = String(data: data, encoding: big5Enc) {
            return big5
        }

        return String(decoding: data, as: UTF8.self)
    }

    private static func extractCharset(from header: String) -> String? {
        let pattern = #"charset\s*=\s*["']?([a-zA-Z0-9_\-]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = header as NSString
        guard let match = regex.firstMatch(in: header, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func extractMetaCharset(from htmlHead: String) -> String? {
        let pattern = #"<meta[^>]+charset\s*=\s*["']?([a-zA-Z0-9_\-]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = htmlHead as NSString
        guard let match = regex.firstMatch(in: htmlHead, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }
}

/// 网络响应对象
struct HTTPResponse: Sendable {
    let url: String
    let statusCode: Int
    let body: String
    let headers: [String: String]
    let elapsedMs: Int
}

/// 统一网络请求客户端（带默认移动 UA、Cookie 持久化、超时控制）
final class NetworkClient: @unchecked Sendable {
    static let shared = NetworkClient()
    static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpCookieStorage = .shared
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    func request(
        urlString: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: String? = nil,
        charset: String? = nil
    ) async throws -> HTTPResponse {
        let encodedUrlString: String
        if URL(string: urlString) != nil {
            encodedUrlString = urlString
        } else if let escaped = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            encodedUrlString = escaped
        } else {
            throw NSError(domain: "NetworkClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 URL: \(urlString)"])
        }

        guard let url = URL(string: encodedUrlString) else {
            throw NSError(domain: "NetworkClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法构建 URL: \(urlString)"])
        }

        var req = URLRequest(url: url)
        req.httpMethod = method.uppercased()
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        if let body, !body.isEmpty, req.httpMethod != "GET" {
            let enc = CharsetDecoder.encoding(named: charset) ?? .utf8
            req.httpBody = body.data(using: enc) ?? body.data(using: .utf8)
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedBody.hasPrefix("{") || trimmedBody.hasPrefix("[") {
                    req.setValue("application/json; charset=\(charset ?? "UTF-8")", forHTTPHeaderField: "Content-Type")
                } else {
                    req.setValue("application/x-www-form-urlencoded; charset=\(charset ?? "UTF-8")", forHTTPHeaderField: "Content-Type")
                }
            }
        }

        let start = Date()
        let (data, response) = try await session.data(for: req)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)

        let httpResp = response as? HTTPURLResponse
        let statusCode = httpResp?.statusCode ?? 200
        let finalURL = httpResp?.url?.absoluteString ?? urlString
        var respHeaders: [String: String] = [:]
        if let all = httpResp?.allHeaderFields {
            for (k, v) in all {
                respHeaders["\(k)"] = "\(v)"
            }
        }
        let contentType = httpResp?.value(forHTTPHeaderField: "Content-Type")
        let decoded = CharsetDecoder.decode(data: data, charsetHint: charset, httpContentType: contentType)

        return HTTPResponse(
            url: finalURL,
            statusCode: statusCode,
            body: decoded,
            headers: respHeaders,
            elapsedMs: elapsed
        )
    }

    func fetchData(urlString: String, headers: [String: String] = [:]) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "NetworkClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 URL"])
        }
        var req = URLRequest(url: url)
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, _) = try await session.data(for: req)
        return data
    }

    func cookieString(for urlString: String) -> String {
        guard let url = URL(string: urlString),
              let cookies = HTTPCookieStorage.shared.cookies(for: url) else {
            return ""
        }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}
