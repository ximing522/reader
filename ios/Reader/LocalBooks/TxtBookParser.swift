import Foundation

/// 本地 TXT 书籍解析器（内置 Legado 标准中英文章节正则 + 自动编码识别 + 字节偏移分章）
enum TxtBookParser {
    struct TxtTocRulePreset: Identifiable, Hashable {
        let id: String
        let name: String
        let pattern: String
    }

    /// 精选自安卓开源阅读 (Legado) 默认 TXT 目录正则规则
    static let defaultPresets: [TxtTocRulePreset] = [
        TxtTocRulePreset(
            id: "default_cn",
            name: "通用中文章节（第X章/回/节/卷）",
            pattern: #"^[ 　\t]{0,4}(?:序章|楔子|引子|番外|尾声|后记|第[0-9零一二两三四五六七八九十百千万亿壹贰叁肆伍陆柒捌玖拾佰仟]+[\s　]*[章节回卷集部篇话])[^\n]{0,40}$"#
        ),
        TxtTocRulePreset(
            id: "chapter_en",
            name: "英文章节（Chapter / Part）",
            pattern: #"^[ 　\t]{0,4}(?:Chapter|Part|Section|Episode)\s+[0-9IVXLCDM]+[^\n]{0,50}$"#
        ),
        TxtTocRulePreset(
            id: "numeric",
            name: "纯数字序号（1. / 001 ）",
            pattern: #"^[ 　\t]{0,4}\d{1,5}[\.、\s　]+[^\n]{1,35}$"#
        )
    ]

    /// 内存缓存已解码的本地 TXT 全文 NSString（最多保留 3 本），切换章节毫秒级切片且彻底保证编码与偏移一致
    private static let decodedTextCache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 3
        return c
    }()

    /// 自动识别本地 TXT 编码并读取文本（统一走抗乱码 CharsetDecoder，防止 GBK/UTF-8 误判）
    static func readText(from url: URL, preferredCharset: String? = nil) throws -> (text: String, detectedCharset: String) {
        let data = try Data(contentsOf: url)
        if let preferred = preferredCharset,
           !preferred.isEmpty,
           let enc = CharsetDecoder.encoding(named: preferred),
           let str = String(data: data, encoding: enc),
           !CharsetDecoder.looksCorrupted(str) {
            return (stripBOM(str), preferred)
        }

        // UTF-8 BOM
        if data.starts(with: [0xEF, 0xBB, 0xBF]), let str = String(data: data.dropFirst(3), encoding: .utf8) {
            return (str, "UTF-8")
        }
        // UTF-16 BOM
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let str = String(data: data, encoding: .utf16) {
            return (stripBOM(str), "UTF-16")
        }
        // 严格 UTF-8
        if let utf8 = String(data: data, encoding: .utf8) {
            return (stripBOM(utf8), "UTF-8")
        }
        // GB18030 / GBK
        if let gbkEnc = CharsetDecoder.encoding(named: "gb18030"),
           let gbk = String(data: data, encoding: gbkEnc) {
            return (stripBOM(gbk), "GB18030")
        }
        // Big5
        if let big5Enc = CharsetDecoder.encoding(named: "big5"),
           let big5 = String(data: data, encoding: big5Enc) {
            return (stripBOM(big5), "Big5")
        }

        return (CharsetDecoder.decode(data: data, charsetHint: preferredCharset), "UTF-8")
    }

    /// 解析 TXT 章节列表（返回带 UTF-16 字符起止偏移量的章节数组，读取毫秒级响应）
    static func parseChapters(
        bookUrl: String,
        text: String,
        customPattern: String? = nil
    ) -> [ParsedChapter] {
        let nsText = text as NSString
        let totalLength = nsText.length
        guard totalLength > 0 else { return [] }

        let patternsToTry: [String]
        if let custom = customPattern, !custom.isEmpty {
            patternsToTry = [custom]
        } else {
            patternsToTry = defaultPresets.map(\.pattern)
        }

        for pattern in patternsToTry {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines, .caseInsensitive]) else {
                continue
            }
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: totalLength))
            if matches.count >= 2 {
                var chapters: [ParsedChapter] = []

                // 首个章节标题之前的前言内容
                if matches[0].range.location > 80 {
                    chapters.append(ParsedChapter(
                        url: "txt://\(bookUrl)#0",
                        title: "前言",
                        index: 0,
                        startOffset: 0,
                        endOffset: Int64(matches[0].range.location)
                    ))
                }

                for (i, match) in matches.enumerated() {
                    let title = nsText.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
                    let start = match.range.location + match.range.length
                    let end = (i + 1 < matches.count) ? matches[i + 1].range.location : totalLength
                    chapters.append(ParsedChapter(
                        url: "txt://\(bookUrl)#\(chapters.count)",
                        title: title.isEmpty ? "第 \(chapters.count + 1) 章" : title,
                        index: chapters.count,
                        startOffset: Int64(start),
                        endOffset: Int64(max(start, end))
                    ))
                }
                return chapters
            }
        }

        // 无明确章节标题时按每 5000 字自动切分
        let chunkSize = 5000
        var chapters: [ParsedChapter] = []
        var offset = 0
        while offset < totalLength {
            var end = min(offset + chunkSize, totalLength)
            if end < totalLength {
                let searchRange = NSRange(location: end, length: min(300, totalLength - end))
                let nlRange = nsText.range(of: "\n", range: searchRange)
                if nlRange.location != NSNotFound {
                    end = nlRange.location + 1
                }
            }
            chapters.append(ParsedChapter(
                url: "txt://\(bookUrl)#\(chapters.count)",
                title: "第 \(chapters.count + 1) 节",
                index: chapters.count,
                startOffset: Int64(offset),
                endOffset: Int64(end)
            ))
            offset = end
        }
        return chapters
    }

    /// 按偏移读取指定章节正文（命中已解码全文内存缓存，毫秒级切章且杜绝编码偏移漂移）
    static func readChapterContent(from url: URL, startOffset: Int64, endOffset: Int64, charset: String?) throws -> String {
        let cacheKey = "\(url.path)|\(charset ?? "auto")" as NSString
        let ns: NSString
        if let cached = decodedTextCache.object(forKey: cacheKey) {
            ns = cached
        } else {
            let (text, _) = try readText(from: url, preferredCharset: charset)
            let boxed = text as NSString
            decodedTextCache.setObject(boxed, forKey: cacheKey)
            ns = boxed
        }
        let s = max(0, min(Int(startOffset), ns.length))
        let e = max(s, min(Int(endOffset), ns.length))
        return ns.substring(with: NSRange(location: s, length: e - s))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripBOM(_ str: String) -> String {
        str.hasPrefix("\u{FEFF}") ? String(str.dropFirst()) : str
    }
}
