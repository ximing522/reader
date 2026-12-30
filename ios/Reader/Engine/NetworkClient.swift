import Foundation
import CoreFoundation
import Compression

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

/// 中文网站编码识别与抗乱码解码器（支持 Gzip 兜底解压 + UTF-8 / GB18030 / GBK / GB2312 / Big5 / UTF-16 智能可读性甄别）
enum CharsetDecoder {
    static func encoding(named name: String?) -> String.Encoding? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        switch raw {
        case "utf-8", "utf8":
            return .utf8
        case "gbk", "gb2312", "gb18030", "gb_2312-80", "cp936", "x-gbk":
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

    /// 判断解码后的文本是否出现明显乱码特征（供缓存校验与编码择优使用）
    static func looksCorrupted(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let sample = text.prefix(2048)
        var replacementCount = 0
        var controlCount = 0
        var total = 0
        for scalar in sample.unicodeScalars {
            total += 1
            if scalar.value == 0xFFFD {
                replacementCount += 1
            } else if scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A && scalar.value != 0x0D {
                controlCount += 1
            }
        }
        guard total > 0 else { return false }
        return Double(replacementCount) / Double(total) > 0.03
            || Double(controlCount) / Double(total) > 0.05
    }

    /// 智能抗乱码字节解码：
    /// 1. 自动识别并解压意外未解压的 Gzip 流（0x1F 0x8B）
    /// 2. 优先处理 BOM（UTF-8 / UTF-16）
    /// 3. 永不盲信错标的 ISO-8859-1 / 错误的 <meta charset>
    /// 4. 对 UTF-8 与 GB18030/Big5 候选结果做严格字节校验与中文可读性评分，杜绝 UTF-8 被按 GBK 解成乱码或 GBK 被按 Latin1 解成乱码
    static func decode(data rawData: Data, charsetHint: String? = nil, httpContentType: String? = nil) -> String {
        guard !rawData.isEmpty else { return "" }

        // 0. Gzip 兜底解压（防止服务端强行返回 gzip 原始流导致整页乱码）
        let data = decompressGzipIfNeeded(rawData)

        // 1. BOM 精确识别
        if data.starts(with: [0xEF, 0xBB, 0xBF]), let s = String(data: data.dropFirst(3), encoding: .utf8) {
            return s
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let s = String(data: data, encoding: .utf16) {
            return stripBOM(s)
        }

        // 检查是否包含高位非 ASCII 字节
        let hasHighBytes = data.contains(where: { $0 >= 0x80 })
        if !hasHighBytes, let ascii = String(data: data, encoding: .utf8) {
            return ascii
        }

        // 2. 收集声明的编码提示（显式 > HTTP Header > HTML <meta>），过滤掉误导性的 latin1/ascii
        var declaredName: String? = nil
        if let h = charsetHint, !isMisleadingLatinName(h) {
            declaredName = h
        } else if let ct = httpContentType, let h = extractCharset(from: ct), !isMisleadingLatinName(h) {
            declaredName = h
        } else {
            let prefixCount = min(data.count, 4096)
            if let asciiHead = String(data: data.prefix(prefixCount), encoding: .isoLatin1),
               let meta = extractMetaCharset(from: asciiHead),
               !isMisleadingLatinName(meta) {
                declaredName = meta
            }
        }

        // 3. 严格 UTF-8 验证：真实 GBK 中文几乎不可能通过严格 UTF-8 字节序列校验
        let strictUTF8 = String(data: data, encoding: .utf8)

        if let declared = declaredName, let enc = encoding(named: declared) {
            if enc == .utf8 {
                if let utf8 = strictUTF8 { return stripBOM(utf8) }
            } else if let decodedDeclared = String(data: data, encoding: enc) {
                // 若站点头/meta 错标为 GBK/Big5，但实际字节严格符合 UTF-8，按中文可读性择优
                if let utf8 = strictUTF8 {
                    let utf8Score = readabilityScore(utf8)
                    let declaredScore = readabilityScore(decodedDeclared)
                    return stripBOM(utf8Score >= declaredScore ? utf8 : decodedDeclared)
                }
                return stripBOM(decodedDeclared)
            }
        }

        // 4. 无声明或声明解码失败：严格 UTF-8 优先
        if let utf8 = strictUTF8 {
            return stripBOM(utf8)
        }

        // 5. 回退中文最常见的 GB18030（超集覆盖 GBK / GB2312）
        if let gbkEnc = encoding(named: "gb18030"), let gbk = String(data: data, encoding: gbkEnc) {
            return stripBOM(gbk)
        }

        // 6. 回退 Big5
        if let big5Enc = encoding(named: "big5"), let big5 = String(data: data, encoding: big5Enc) {
            return stripBOM(big5)
        }

        return stripBOM(String(decoding: data, as: UTF8.self))
    }

    private static func stripBOM(_ s: String) -> String {
        s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }

    private static func isMisleadingLatinName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "iso-8859-1" || lower == "latin1" || lower == "latin-1" || lower == "us-ascii" || lower == "ascii"
    }

    /// 轻量中文可读性评分（用于解决 UTF-8 字节误按 GBK 解码或反向错标的问题）
    private static func readabilityScore(_ text: String) -> Int {
        var score = 0
        let sample = text.prefix(3000)
        // 常见高频中文标点与虚词在正确解码下极高频率出现
        let commonPunct: Set<UInt32> = [0x3002, 0xFF0C, 0x3001, 0xFF1F, 0xFF01, 0x201C, 0x201D, 0xFF1A, 0xFF1B, 0x3000]
        let commonChars: Set<UInt32> = [0x7684, 0x4E00, 0x662F, 0x4E86, 0x4E0D, 0x5728, 0x6709, 0x4EBA, 0x8FD9, 0x4E2D, 0x5927, 0x6765, 0x4E0A, 0x4E2A, 0x5230, 0x8BF4, 0x4EEC, 0x4ED6, 0x6211, 0x4F60]
        for scalar in sample.unicodeScalars {
            let v = scalar.value
            if v == 0xFFFD {
                score -= 20
            } else if commonChars.contains(v) {
                score += 6
            } else if commonPunct.contains(v) {
                score += 4
            } else if v >= 0x4E00 && v <= 0x9FFF {
                score += 1
            } else if v >= 0x00C0 && v <= 0x00FF {
                // Latin-1 扩展字母连续出现通常是 UTF-8 被按 Latin1 错解
                score -= 4
            } else if v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D {
                score -= 10
            }
        }
        return score
    }

    /// RFC 1952 Gzip 兜底解压（使用 Apple 原生 Compression 框架解 raw deflate）
    private static func decompressGzipIfNeeded(_ data: Data) -> Data {
        guard data.count > 18, data[0] == 0x1F, data[1] == 0x8B, data[2] == 0x08 else {
            return data
        }
        let flags = data[3]
        var offset = 10
        if (flags & 0x04) != 0 { // FEXTRA
            guard offset + 2 <= data.count else { return data }
            let xlen = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2 + xlen
        }
        if (flags & 0x08) != 0 { // FNAME
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x10) != 0 { // FCOMMENT
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x02) != 0 { // FHCRC
            offset += 2
        }
        guard offset < data.count - 8 else { return data }
        let deflated = data.subdata(in: offset..<(data.count - 8))
        return inflateRawDeflate(deflated) ?? data
    }

    private static func inflateRawDeflate(_ compressed: Data) -> Data? {
        guard !compressed.isEmpty else { return nil }
        let dummyDst = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        let dummySrc = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer {
            dummyDst.deallocate()
            dummySrc.deallocate()
        }
        var stream = compression_stream(
            dst_ptr: dummyDst,
            dst_size: 0,
            src_ptr: dummySrc,
            src_size: 0,
            state: nil
        )
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65536
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        let ok: Bool = compressed.withUnsafeBytes { rawBuf in
            guard let baseAddr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            stream.src_ptr = baseAddr
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    return true
                }
                if status == COMPRESSION_STATUS_ERROR || output.count > 32 * 1024 * 1024 {
                    return false
                }
                if produced == 0 && stream.src_size == 0 {
                    return !output.isEmpty
                }
            }
        }
        return ok && !output.isEmpty ? output : nil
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

/// 统一网络请求客户端（带默认移动 UA、Cookie 持久化、超时控制、自动防 Accept-Encoding 乱码）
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
            // 关键防乱码修复：禁止书源自定义 Accept-Encoding 绕过 URLSession 自动 gzip/br 解压
            if k.lowercased() == "accept-encoding" { continue }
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
            if k.lowercased() == "accept-encoding" { continue }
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
