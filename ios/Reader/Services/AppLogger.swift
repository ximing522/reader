import Foundation
import os

/// 统一系统日志封装（使用 Apple 官方 os.Logger，零性能开销并支持 Console.app 分类检索）
enum AppLogger {
    private static let subsystem = "com.ximing522.reader"

    static let storage = Logger(subsystem: subsystem, category: "storage")
    static let network = Logger(subsystem: subsystem, category: "network")
    static let reader = Logger(subsystem: subsystem, category: "reader")
    static let sourceImport = Logger(subsystem: subsystem, category: "sourceImport")
    static let backup = Logger(subsystem: subsystem, category: "backup")
}
