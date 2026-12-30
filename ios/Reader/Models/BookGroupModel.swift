import Foundation
import SwiftData

/// 书架分组模型
@Model
final class BookGroupRecord {
    var groupId: Int = 0
    var name: String = ""
    var sortOrder: Int = 0
    var isVisible: Bool = true

    init(groupId: Int, name: String, sortOrder: Int = 0, isVisible: Bool = true) {
        self.groupId = groupId
        self.name = name
        self.sortOrder = sortOrder
        self.isVisible = isVisible
    }
}
