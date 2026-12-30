# NOTICE & Open-Source License Attribution

## 1. Project License & Copyright Preservation

This iOS native application (`ios/`) is developed within `ximing522/reader` and is distributed under the **GNU General Public License v3.0 (GPL-3.0)**, matching and preserving the root repository `LICENSE` file without alteration.

### Upstream Sources & Copyright Notices

1. **Legado (阅读 3.0)**
   - Repository: https://github.com/gedoor/legado
   - License: GNU General Public License v3.0 (GPL-3.0)
   - Role: Book source JSON schema, rule analyzer semantics (`AnalyzeRule`, `AnalyzeUrl`, `RuleAnalyzer`), default TXT chapter splitting concepts, replace-rule schema, and WebDAV backup ZIP structure compatibility.

2. **Reader (阅读3服务器版)**
   - Repository: https://github.com/hectorqin/reader
   - Copyright: `Reader Copyright (C) 2022 hectorqin`
   - License: GNU General Public License v3.0 (GPL-3.0)
   - Role: Upstream parent repository of `ximing522/reader`.

### Summary of Modifications (2026)

- Added a standalone native iOS 17+ Swift rewrite under `ios/` (Swift 5.9, SwiftUI, SwiftData, TextKit, JavaScriptCore, PDFKit, AVFoundation).
- Implemented native Swift Legado rule engine (CSS/JSoup shorthand, XPath, JSONPath, Regex, JavaScriptCore bridge, URL templates, GBK/GB18030 charset decoding).
- Implemented native local TXT/EPUB/PDF parsers, RSS/Atom reader, WebDAV & local ZIP backup/restore, TTS background speech with sleep timer, and Apple HIG Liquid Glass (iOS 26/27) interface.
- Added `.github/workflows/build-ios.yml` for automated unsigned `.ipa` packaging on GitHub Actions.

---

## 2. Third-Party Open-Source Libraries (Not Re-Licensed)

The following third-party Swift packages are linked via Swift Package Manager and remain subject to their respective original licenses and copyrights:

- **SwiftSoup** (https://github.com/scinfu/SwiftSoup) — MIT License, Copyright (c) Nabil Chatbi.
- **ZIPFoundation** (https://github.com/weichsel/ZIPFoundation) — MIT License, Copyright (c) Thomas Zoechling.

---

## 3. Third-Party Content & Book Sources Disclaimer

This application is a neutral reading and network-parsing tool. It does **not** bundle, host, or re-license any copyrighted novels, book sources, RSS feeds, or third-party web content. All third-party book sources, feeds, and local documents imported by users remain the property and copyright of their respective authors and providers.
