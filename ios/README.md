# 阅读 (Reader) — iOS 原生版

基于 **Swift 5.9 + SwiftUI + SwiftData + TextKit + JavaScriptCore** 从零完全重写的 iOS 原生阅读应用，功能对齐安卓开源阅读 ([Legado](https://github.com/gedoor/legado))，视觉采用 **iOS 26/27 Liquid Glass（液态玻璃）** 设计语言。

## 核心特性

- **原生 Legado 书源引擎**：纯 Swift 实现，支持 CSS/JSoup 简写语法（`class.`/`id.`/`tag.`/`text.`/索引切片）、XPath、JSONPath、正则表达式、JavaScriptCore（`java.ajax`/`base64`/`md5`/`getString` 等）、`{{key}}`/`{{page}}` URL 模板、POST 请求与 GBK/GB18030 自动编码识别。
- **书架管理**：自定义分组悬浮胶囊栏、网格/列表视图切换、下拉并发检查更新与未读角标、置顶、排序、网址添书、导入本地书籍。
- **本地阅读**：原生支持 **TXT**（UTF-8/UTF-16/GB18030/Big5 自动识别 + Legado 默认分章正则）、**EPUB**（封面/目录/按章解析）、**PDF**（原生 PDFKit 大纲与文本提取）。
- **发现与多源并发搜书**：实时并发聚合多书源搜索结果，支持书源发现频道 (`exploreUrl`) 浏览与翻页。
- **书源管理与调试**：支持 URL 订阅导入、剪贴板 JSON 导入、本地 `.json` 文件导入、批量有效性校验（自动禁用失效源）、可视化编辑、JSON 源码编辑与实时全流程书源调试器。
- **沉浸式原生阅读器**：
  - 支持 **仿真翻页**、**左右平滑**、**上下滚动** 三种翻页模式
  - 基于 TextKit 精准分页，支持字体族、字号、行距、段距、边距、段首缩进、简繁转换、多套护眼/夜间主题及自定义配色
  - 一键并发换源并自动对齐章节进度
  - 后台离线缓存章节 & 自动预读下一章
  - 替换净化规则（支持正则、作用域、标题/正文生效）
  - 书签与批注管理
  - 原生后台锁屏听书（`AVSpeechSynthesizer` + 锁屏播放控制 + 自动续读下一章）
- **WebDAV 云端同步**：兼容安卓开源阅读 3.0 备份 ZIP 格式（`bookshelf.json` / `bookSource.json` / `replaceRule.json` / `bookmark.json`）。

## 获取与安装 `.ipa`

1. 进入本仓库 GitHub **Actions** 页面，选择 **Build iOS IPA** 工作流。
2. 下载最新成功构建产物 **`Reader-iOS-unsigned-ipa`** 并解压得到 `Reader-iOS-unsigned.ipa`。
3. 使用以下任一工具安装到 iPhone / iPad（要求 iOS 17.0+）：
   - **TrollStore（巨魔商店）**：直接永久免签安装
   - **SideStore / AltStore / Sideloadly / 爱思助手 / 轻松签**：使用个人 Apple ID 或自签证书签名安装
