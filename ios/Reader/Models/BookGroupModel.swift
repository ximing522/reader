import Foundation
import SwiftData

/// 书架分组模型
@Model
final class BookGroupRecord {
    var groupId: Int
    var name: String
    var sortOrder: Int
    var isVisible: Bool

    init(groupId: Int, name: String, sortOrder: Int = 0, isVisible: Bool = true) {
        self.groupId = groupId
        self.name = name
        self.sortOrder = sortOrder
        self.isVisible = isVisible
    }
}
