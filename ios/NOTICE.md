# NOTICE & Open-Source License Attribution

## 1. Project License & Copyright Preservation

This standalone native iOS application (`ios/`) is distributed under the **GNU General Public License v3.0 (GPL-3.0)**, matching and preserving the root repository `LICENSE` file without alteration.

### Primary Reference & Upstream Copyright Notices

1. **Legado（安卓开源阅读 3.0 原项目）** — Primary functional & rule-engine reference
   - Repository: https://github.com/gedoor/legado
   - License: GNU General Public License v3.0 (GPL-3.0)
   - Scope of Reference: Complete feature alignment, Legado 3.0 book source JSON schema, rule analyzer semantics (`AnalyzeRule`, `AnalyzeUrl`, `RuleAnalyzer`), reader typography & personalization model (`ReadBookConfig`), default TXT chapter splitting rules, text replacement rules, RSS subscription concept, and WebDAV/local ZIP backup compatibility.

2. **Reader（仓库上游基线）**
   - Repository: https://github.com/hectorqin/reader
   - Copyright: `Reader Copyright (C) 2022 hectorqin`
   - License: GNU General Public License v3.0 (GPL-3.0)
   - Role: Upstream parent repository hosting the `ios-native` branch in `ximing522/reader`.

### Summary of Modifications (2026)

- Rewrote the entire client natively for iOS 17.0+ using **Swift, SwiftUI, SwiftData, TextKit, JavaScriptCore, PDFKit, and AVFoundation** (compiled via official Xcode toolchain; zero WebView wrapper or cross-platform runtime).
- Implemented background `@ModelActor` batch book-source importer & paginated query engine so importing and browsing thousands of Legado book sources never blocks the main thread.
- Implemented full Android Legado `ReadBookConfig` typography & personalization (font family, weight, size, line/letter/paragraph spacing, horizontal & vertical margins, paragraph indent, justification, chapter title alignment, custom colors, Apple Books paper themes, 4 page-turn modes, brightness, auto-paging, traditional/simplified conversion) with live preview and instant persistence.
- Styled the app following **Apple Books** editorial aesthetics and official **Apple HIG (Materials / Liquid Glass & Adopting Liquid Glass)**: Liquid Glass strictly on functional layer (`.glassEffect(_:in:)` on iOS 26+ SDK), opaque neutral surfaces on content layer, `Clear` variant only over media with ~35% dark scrim, plus full Dark Mode, Dynamic Type, Reduce Transparency, and Increase Contrast support.
- Added native local TXT/EPUB/PDF parsers, RSS 2.0/Atom reader, WebDAV + local ZIP backup/restore, and TTS background lock-screen speech with sleep timer.

---

## 2. Third-Party Open-Source Libraries (Not Re-Licensed)

The following third-party Swift packages are linked via Swift Package Manager and remain subject to their respective original licenses and copyrights:

- **SwiftSoup** (https://github.com/scinfu/SwiftSoup) — MIT License, Copyright (c) Nabil Chatbi.
- **ZIPFoundation** (https://github.com/weichsel/ZIPFoundation) — MIT License, Copyright (c) Thomas Zoechling.

---

## 3. Third-Party Content & Book Sources Disclaimer

This application is a neutral local reader and network-rule parsing tool. It does **not** bundle, host, or re-license any copyrighted books, book sources, RSS feeds, or third-party web content. All third-party book sources, feeds, and local documents imported by users remain the property and copyright of their respective authors and providers.
