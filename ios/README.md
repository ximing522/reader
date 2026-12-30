# 阅读 (Reader) — iOS 原生版

基于 **Swift 5.9 + SwiftUI + SwiftData + TextKit + JavaScriptCore + PDFKit + AVFoundation** 完全重写的 iOS 17.0+ 原生阅读应用，核心功能全面对齐安卓开源阅读 ([gedoor/legado](https://github.com/gedoor/legado))，视觉交互严格遵循 **Apple 官方 Developer Documentation《Adopting Liquid Glass》与 Human Interface Guidelines（Materials / Liquid Glass）**。

## Apple HIG / iOS 26–27 视觉适配规范

- **原生系统容器**：采用原生 SwiftUI `TabView`、`NavigationStack`、`.toolbar`、`.searchable` 与系统分组列表，在 iOS 26/27 SDK 下自动获得系统级 Liquid Glass 导航与悬浮底栏。
- **功能层与内容层严格分离**：Liquid Glass 仅用于功能层（导航栏、工具栏、标签栏、悬浮按钮、分组胶囊、阅读器悬浮 HUD、听书控制条），内容层（书架列表卡片、详情简介、搜索结果、阅读正文、设置页）不使用玻璃，采用语义化中性系统底色。
- **Regular 与 Clear 变体分工**：常规功能控件使用 `regular` 变体；`clear` 变体仅叠加于封面/媒体之上并附带约 35% 深色保护遮罩。
- **深色模式与无障碍**：原生支持深浅色模式、动态字体（Dynamic Type）、`Reduce Transparency`（降低透明度自动降级为不透明高对比表面）与 `Increase Contrast`（增强对比度自动强化边框与字色）。
- **SDK 渐进适配**：在 Xcode 26 / Swift 6.2+ (`#if compiler(>=6.2)`) 下优先调用官方 `.glassEffect(_:in:)`，低版本系统平滑回退至官方 `Material`。

## 安卓开源阅读 (Legado 3.0) 功能对齐清单

- **书架管理与分组**：自定义分组（新建/重命名/显隐/删除）、网格/列表视图、下拉并发刷新未读角标、置顶、排序、书架内筛选、**书架批量管理（多选移动分组/批量删除）**、网址添书、离线缓存。
- **发现、并发搜书与 RSS 订阅**：多书源并发聚合搜书、**精准搜索开关**、**多源书源选择弹窗**、搜索历史、发现频道（`exploreUrl` 过滤与分页浏览）、**原生 RSS 2.0 / Atom 订阅阅读器**。
- **书源管理与调试**：网络 URL / 剪贴板 / 本地 `.json` 导入、**导出 `bookSource.json` 文件**、分组过滤与批量设置分组、批量校验失效源、可视化编辑、JSON 源码编辑、**实时调试器（支持搜索词 / 发现 URL / 详情 URL 三种模式）**。
- **沉浸式原生阅读器**：
  - **4 种翻页模式**：左右平滑、**覆盖翻页**、仿真翻页、上下滚动
  - **排版与显示**：TextKit 精准分页、字体族/字号/行距/段距/边距、段首缩进、简繁转换、多套护眼/夜间预设与自定义配色、**屏幕亮度调节**、常亮开关
  - **阅读增强**：**自动翻页（3–30 秒可调）**、**书内全文搜索**、一键并发换源（自动对齐进度）、章节目录抽屉（正倒序/搜索/书签）、直达替换净化规则、自动预读下一章
- **听书 TTS**：原生 `AVSpeechSynthesizer` 后台锁屏朗读、锁屏媒体控制切章、语速/中文人声切换、**15/30/60 分钟定时关闭**。
- **替换净化规则**：正则/文本替换、作用域过滤、标题/正文生效开关、实时测试、网络 URL / 剪贴板 / 本地 JSON 导入导出。
- **本地书籍导入**：原生支持 **TXT**（自动识别编码 + **支持切换 Legado 预设/自定义分章正则与编码重解析**）、**EPUB**、**PDF**。
- **WebDAV 同步与本地备份恢复**：兼容安卓阅读 3.0 备份 ZIP（`bookshelf.json` / `bookSource.json` / `replaceRule.json` / `bookmark.json` / `bookGroup.json`），支持 WebDAV 云端同步与**本地 ZIP 导出/恢复**。

## 开源协议与版权声明

本模块遵循仓库根目录 `LICENSE`（**GNU General Public License v3.0 / GPL-3.0**），完整保留原项目版权声明，详细来源、修改记录与第三方依赖协议（不转授权声明）请参阅 [ios/NOTICE.md](NOTICE.md) 及 App 内「我的 → 开源协议与致谢」。
