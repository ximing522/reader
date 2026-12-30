import Foundation
import SwiftData

/// 正文替换净化规则（兼容安卓阅读 3.0 ReplaceRule JSON）
@Model
final class ReplaceRuleRecord {
    var ruleId: Int64 = 0
    var name: String = ""
    var groupName: String = ""
    var pattern: String = ""
    var replacement: String = ""
    var scope: String = ""
    var isEnabled: Bool = true
    var isRegex: Bool = true
    var scopeTitle: Bool = false
    var scopeContent: Bool = true
    var sortOrder: Int = 0

    init(
        ruleId: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        name: String,
        groupName: String = "",
        pattern: String,
        replacement: String = "",
        scope: String = "",
        isEnabled: Bool = true,
        isRegex: Bool = true,
        scopeTitle: Bool = false,
        scopeContent: Bool = true,
        sortOrder: Int = 0
    ) {
        self.ruleId = ruleId
        self.name = name
        self.groupName = groupName
        self.pattern = pattern
        self.replacement = replacement
        self.scope = scope
        self.isEnabled = isEnabled
        self.isRegex = isRegex
        self.scopeTitle = scopeTitle
        self.scopeContent = scopeContent
        self.sortOrder = sortOrder
    }

    func toSnapshot() -> ReplaceRuleSnapshot {
        ReplaceRuleSnapshot(
            name: name,
            pattern: pattern,
            replacement: replacement,
            scope: scope,
            isEnabled: isEnabled,
            isRegex: isRegex,
            scopeTitle: scopeTitle,
            scopeContent: scopeContent
        )
    }
}

struct ReplaceRuleSnapshot: Sendable, Hashable {
    var name: String
    var pattern: String
    var replacement: String
    var scope: String
    var isEnabled: Bool
    var isRegex: Bool
    var scopeTitle: Bool
    var scopeContent: Bool
}

struct LegadoReplaceRuleDTO: Codable {
    var id: Int64?
    var name: String
    var group: String?
    var pattern: String
    var replacement: String?
    var scope: String?
    var isEnabled: Bool?
    var isRegex: Bool?
    var scopeTitle: Bool?
    var scopeContent: Bool?
    var order: Int?

    init(from record: ReplaceRuleRecord) {
        self.id = record.ruleId
        self.name = record.name
        self.group = record.groupName.isEmpty ? nil : record.groupName
        self.pattern = record.pattern
        self.replacement = record.replacement
        self.scope = record.scope.isEmpty ? nil : record.scope
        self.isEnabled = record.isEnabled
        self.isRegex = record.isRegex
        self.scopeTitle = record.scopeTitle
        self.scopeContent = record.scopeContent
        self.order = record.sortOrder
    }

    func toRecord() -> ReplaceRuleRecord {
        ReplaceRuleRecord(
            ruleId: id ?? Int64(Date().timeIntervalSince1970 * 1000) + Int64.random(in: 1...9999),
            name: name,
            groupName: group ?? "",
            pattern: pattern,
            replacement: replacement ?? "",
            scope: scope ?? "",
            isEnabled: isEnabled ?? true,
            isRegex: isRegex ?? true,
            scopeTitle: scopeTitle ?? false,
            scopeContent: scopeContent ?? true,
            sortOrder: order ?? 0
        )
    }
}
