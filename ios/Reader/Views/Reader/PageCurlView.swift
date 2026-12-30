import SwiftUI
import UIKit

/// 页脚附加信息、点击区域与轻震动辅助（对齐 Legado TipConfig + 点击区域自定义）
enum ReaderChromeFormatter {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    @MainActor
    static func triggerPageTurnHaptic(enabled: Bool) {
        guard enabled else { return }
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred(intensity: 0.55)
    }

    @MainActor
    static func leftFooterText(progressText: String, chrome: ReaderPageChromeConfig) -> String {
        var parts: [String] = []
        if chrome.showFooterTime {
            parts.append(timeFormatter.string(from: Date()))
        }
        if chrome.showFooterBattery {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let level = UIDevice.current.batteryLevel
            if level >= 0 {
                parts.append("\(Int(round(level * 100)))%")
            }
        }
        parts.append(progressText)
        return parts.joined(separator: " · ")
    }

    enum TapAction {
        case previous
        case centerMenu
        case next
    }

    /// 菜单 HUD 展开时彻底禁用底层翻页点击与滑动手势，确保控件层点击优先级始终高于阅读页翻页区
    static func shouldAllowPageTurn(hudVisible: Bool) -> Bool {
        !hudVisible
    }

    /// 0: 经典左右翻页 | 1: 单手全屏点击下一页（中上区域呼出菜单） | 2: 左手习惯（左下一页/右上一页）
    static func resolveTap(location: CGPoint, in size: CGSize, mode: Int) -> TapAction {
        let w = max(size.width, 1)
        let h = max(size.height, 1)
        switch mode {
        case 1:
            if location.x > w * 0.25 && location.x < w * 0.75 && location.y > h * 0.25 && location.y < h * 0.65 {
                return .centerMenu
            }
            return .next
        case 2:
            if location.x < w * 0.34 {
                return .next
            } else if location.x > w * 0.66 {
                return .previous
            } else {
                return .centerMenu
            }
        default:
            if location.x < w * 0.30 {
                return .previous
            } else if location.x > w * 0.70 {
                return .next
            } else {
                return .centerMenu
            }
        }
    }

    /// 听读同步高亮：将当前朗读段落在当前页 NSAttributedString 中叠加上柔和 iOS 蓝底色
    static func applyTTSHighlight(to attr: NSAttributedString, activeParagraph: String?) -> NSAttributedString {
        guard let active = activeParagraph?.trimmingCharacters(in: .whitespacesAndNewlines),
              active.count >= 2 else {
            return attr
        }
        let fullStr = attr.string as NSString
        let needle = String(active.prefix(24))
        let range = fullStr.range(of: needle)
        guard range.location != NSNotFound else { return attr }

        let lineRange = fullStr.paragraphRange(for: range)
        let mutable = NSMutableAttributedString(attributedString: attr)
        mutable.addAttribute(
            .backgroundColor,
            value: UIColor.systemBlue.withAlphaComponent(0.16),
            range: lineRange
        )
        return mutable
    }
}

/// 支持长按选字、系统复制/查词、以及自定义「划线并存笔记」菜单项的阅读正文 UITextView
final class SelectableReaderTextView: UITextView {
    var onHighlightSelection: ((String) -> Void)?

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        backgroundColor = .clear
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        tintColor = .systemBlue
        delegate = self
    }
}

extension SelectableReaderTextView: UITextViewDelegate {
    func textView(
        _ textView: UITextView,
        editMenuForTextIn range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard range.length > 0,
              let full = textView.text as NSString?,
              range.location + range.length <= full.length else {
            return UIMenu(children: suggestedActions)
        }
        let selected = full.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else {
            return UIMenu(children: suggestedActions)
        }
        let highlightAction = UIAction(
            title: "划线存笔记",
            image: UIImage(systemName: "highlighter")
        ) { [weak self] _ in
            self?.onHighlightSelection?(selected)
            self?.selectedTextRange = nil
        }
        return UIMenu(children: [highlightAction] + suggestedActions)
    }
}

/// 原生 UIPageViewController 翻页桥接（仿真 `.pageCurl` 与左右平滑 `.scroll`）
/// 仅在边界完成有效拖拽或点击翻页区时切章，杜绝 UIKit 预取串章，支持长按选字查词划线与听读同步高亮。
struct ReaderPageViewController: UIViewControllerRepresentable {
    let chapterIndex: Int
    let pages: [ReaderPage]
    @Binding var currentPageIndex: Int
    let transitionStyle: UIPageViewController.TransitionStyle
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let layoutSignature: String
    let bookName: String
    let chapterProgressText: String
    let activeTTSParagraph: String?
    let isInteractionEnabled: Bool

    let onTapCenter: () -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void
    let onHighlightSelection: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pvc = UIPageViewController(
            transitionStyle: transitionStyle,
            navigationOrientation: .horizontal,
            options: nil
        )
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.view.backgroundColor = theme.uiBackgroundColor

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        pvc.view.addGestureRecognizer(tap)

        let edgePan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleEdgePan(_:)))
        edgePan.cancelsTouchesInView = false
        edgePan.delegate = context.coordinator
        pvc.view.addGestureRecognizer(edgePan)

        context.coordinator.pageViewController = pvc
        context.coordinator.tapGesture = tap
        context.coordinator.edgePanGesture = edgePan
        applyInteractionState(to: pvc, coordinator: context.coordinator, enabled: isInteractionEnabled)

        if let initialVC = context.coordinator.viewController(at: currentPageIndex) {
            pvc.setViewControllers([initialVC], direction: .forward, animated: false)
        }
        return pvc
    }

    private func applyInteractionState(to pvc: UIPageViewController, coordinator: Coordinator, enabled: Bool) {
        pvc.view.isUserInteractionEnabled = enabled
        coordinator.tapGesture?.isEnabled = enabled
        coordinator.edgePanGesture?.isEnabled = enabled
        for gr in pvc.gestureRecognizers {
            gr.isEnabled = enabled
        }
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pageViewController = pvc
        pvc.view.backgroundColor = theme.uiBackgroundColor
        applyInteractionState(to: pvc, coordinator: context.coordinator, enabled: isInteractionEnabled)

        let safeIndex = min(max(currentPageIndex, 0), max(pages.count - 1, 0))
        guard pages.indices.contains(safeIndex) else { return }
        let targetPage = pages[safeIndex]

        if let currentVC = pvc.viewControllers?.first as? SinglePageContentViewController {
            let pageContentChanged = currentVC.pageRenderToken != targetPage.renderToken
                || currentVC.appliedTheme != theme
                || currentVC.appliedChrome != chrome
            let positionChanged = currentVC.chapterIndex != chapterIndex
                || currentVC.pageIndex != safeIndex
                || currentVC.totalPages != pages.count

            if pageContentChanged || positionChanged,
               let newVC = context.coordinator.viewController(at: safeIndex) {
                let chapterDelta = newVC.chapterIndex - currentVC.chapterIndex
                let isInPlaceTypographyUpdate = (chapterDelta == 0) && pageContentChanged
                let isAdjacentPageInSameChapter = (chapterDelta == 0) && !pageContentChanged && abs(safeIndex - currentVC.pageIndex) == 1
                let isAdjacentChapterSwitch = abs(chapterDelta) == 1
                let isLongChapterJump = abs(chapterDelta) > 1

                if isInPlaceTypographyUpdate {
                    // 排版/主题/边距即时更新：直接替换控制器，零延迟零动画拖影，确保拖动滑块所见即所得
                    pvc.setViewControllers([newVC], direction: .forward, animated: false)
                } else if isAdjacentChapterSwitch || isAdjacentPageInSameChapter {
                    let direction: UIPageViewController.NavigationDirection
                    if isAdjacentChapterSwitch {
                        direction = chapterDelta > 0 ? .forward : .reverse
                    } else {
                        direction = safeIndex >= currentVC.pageIndex ? .forward : .reverse
                    }
                    let shouldAnimate = !context.coordinator.isAnimatingTransition
                    if shouldAnimate {
                        context.coordinator.isAnimatingTransition = true
                        pvc.setViewControllers([newVC], direction: direction, animated: true) { _ in
                            context.coordinator.isAnimatingTransition = false
                        }
                        // 兜底重置，防止极快连点或中断手势时 UIKit 未回调 completion 导致锁死动画标记
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            context.coordinator.isAnimatingTransition = false
                        }
                    } else {
                        pvc.setViewControllers([newVC], direction: direction, animated: false)
                    }
                } else if isLongChapterJump {
                    // 目录/进度条跨多章跳转：轻柔交叉淡入过渡，杜绝硬切闪烁
                    UIView.transition(
                        with: pvc.view,
                        duration: 0.16,
                        options: [.transitionCrossDissolve, .allowUserInteraction]
                    ) {
                        pvc.setViewControllers([newVC], direction: .forward, animated: false)
                    }
                } else {
                    pvc.setViewControllers([newVC], direction: .forward, animated: false)
                }
            } else {
                // 听读同步高亮局部原地刷新，不重建控制器
                currentVC.updateTTSHighlight(activeTTSParagraph)
            }
        } else if let newVC = context.coordinator.viewController(at: safeIndex) {
            pvc.setViewControllers([newVC], direction: .forward, animated: false)
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        var parent: ReaderPageViewController
        weak var pageViewController: UIPageViewController?
        weak var tapGesture: UITapGestureRecognizer?
        weak var edgePanGesture: UIPanGestureRecognizer?
        var isAnimatingTransition: Bool = false
        private var lastEdgeChapterSwitchAt: Date = .distantPast

        init(_ parent: ReaderPageViewController) {
            self.parent = parent
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            parent.isInteractionEnabled
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            parent.isInteractionEnabled
        }

        func viewController(at index: Int) -> SinglePageContentViewController? {
            guard parent.pages.indices.contains(index) else { return nil }
            let page = parent.pages[index]
            return SinglePageContentViewController(
                chapterIndex: parent.chapterIndex,
                page: page,
                theme: parent.theme,
                chrome: parent.chrome,
                layoutSignature: parent.layoutSignature,
                bookName: parent.bookName,
                chapterProgressText: parent.chapterProgressText,
                activeTTSParagraph: parent.activeTTSParagraph,
                onHighlightSelection: parent.onHighlightSelection
            )
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController,
                  vc.chapterIndex == parent.chapterIndex,
                  vc.pageIndex > 0 else {
                return nil
            }
            return self.viewController(at: vc.pageIndex - 1)
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController,
                  vc.chapterIndex == parent.chapterIndex,
                  vc.pageIndex + 1 < parent.pages.count else {
                return nil
            }
            return self.viewController(at: vc.pageIndex + 1)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed,
                  let vc = pageViewController.viewControllers?.first as? SinglePageContentViewController,
                  vc.chapterIndex == parent.chapterIndex else {
                isAnimatingTransition = false
                return
            }
            isAnimatingTransition = false
            DispatchQueue.main.async {
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: self.parent.chrome.hapticEnabled)
                self.parent.currentPageIndex = vc.pageIndex
            }
        }

        @objc func handleEdgePan(_ gesture: UIPanGestureRecognizer) {
            guard parent.isInteractionEnabled, gesture.state == .ended, let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            let velocity = gesture.velocity(in: view)
            guard abs(translation.x) > abs(translation.y) * 1.25 else { return }
            guard Date().timeIntervalSince(lastEdgeChapterSwitchAt) > 0.45 else { return }

            let isAtLastPage = parent.pages.isEmpty || parent.currentPageIndex + 1 >= parent.pages.count
            let isAtFirstPage = parent.currentPageIndex <= 0

            if isAtLastPage && (translation.x < -55 || (translation.x < -22 && velocity.x < -480)) {
                lastEdgeChapterSwitchAt = Date()
                DispatchQueue.main.async {
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: self.parent.chrome.hapticEnabled)
                    self.parent.onReachNextChapter()
                }
            } else if isAtFirstPage && (translation.x > 55 || (translation.x > 22 && velocity.x > 480)) {
                lastEdgeChapterSwitchAt = Date()
                DispatchQueue.main.async {
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: self.parent.chrome.hapticEnabled)
                    self.parent.onReachPreviousChapter()
                }
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isInteractionEnabled, let view = gesture.view else { return }
            // 若用户当前正在长按选字，点击仅取消选区不误翻页
            if let currentVC = pageViewController?.viewControllers?.first as? SinglePageContentViewController,
               currentVC.hasActiveTextSelection {
                currentVC.clearTextSelection()
                return
            }

            let loc = gesture.location(in: view)
            let action = ReaderChromeFormatter.resolveTap(location: loc, in: view.bounds.size, mode: parent.chrome.tapZoneMode)
            switch action {
            case .previous:
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
                if parent.currentPageIndex > 0 {
                    parent.currentPageIndex -= 1
                } else {
                    parent.onReachPreviousChapter()
                }
            case .next:
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
                if parent.currentPageIndex + 1 < parent.pages.count {
                    parent.currentPageIndex += 1
                } else {
                    parent.onReachNextChapter()
                }
            case .centerMenu:
                parent.onTapCenter()
            }
        }
    }
}

/// 高帧率跟手覆盖翻页视图（支持 1:1 跟手拖拽、甩动速度预测、跨章平滑滑入过渡、长按选字查词划线与听读同步高亮）
struct CoverPageTurnView: View {
    let chapterIndex: Int
    let pages: [ReaderPage]
    @Binding var currentPageIndex: Int
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let bookName: String
    let chapterProgressText: String
    let activeTTSParagraph: String?
    let isInteractionEnabled: Bool

    let onTapCenter: () -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void
    let onHighlightSelection: (String) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isAnimatingTurn: Bool = false
    @State private var chapterEnterOffset: CGFloat = 0
    @State private var lastObservedChapterIndex: Int = -1

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let progress = min(abs(dragOffset) / width, 1.0)

            ZStack {
                if dragOffset < 0, pages.indices.contains(currentPageIndex + 1) {
                    ReaderStaticPageBody(page: pages[currentPageIndex + 1], theme: theme, chrome: chrome, bookName: bookName, chapterProgressText: chapterProgressText, activeTTSParagraph: activeTTSParagraph, onHighlightSelection: onHighlightSelection)
                }

                if pages.indices.contains(currentPageIndex) {
                    ReaderStaticPageBody(page: pages[currentPageIndex], theme: theme, chrome: chrome, bookName: bookName, chapterProgressText: chapterProgressText, activeTTSParagraph: activeTTSParagraph, onHighlightSelection: onHighlightSelection)
                        .offset(x: (dragOffset < 0 ? dragOffset : 0) + chapterEnterOffset)
                        .shadow(color: .black.opacity(dragOffset < 0 ? 0.26 * (1 - progress * 0.5) : 0), radius: 14, x: 5, y: 0)
                }

                if dragOffset > 0, pages.indices.contains(currentPageIndex - 1) {
                    ReaderStaticPageBody(page: pages[currentPageIndex - 1], theme: theme, chrome: chrome, bookName: bookName, chapterProgressText: chapterProgressText, activeTTSParagraph: activeTTSParagraph, onHighlightSelection: onHighlightSelection)
                        .offset(x: -width + dragOffset)
                        .shadow(color: .black.opacity(0.26 * (1 - progress * 0.4)), radius: 14, x: 5, y: 0)
                }
            }
            .onAppear {
                lastObservedChapterIndex = chapterIndex
            }
            .onChange(of: chapterIndex) { oldChap, newChap in
                guard oldChap != newChap, lastObservedChapterIndex != -1 else {
                    lastObservedChapterIndex = newChap
                    return
                }
                lastObservedChapterIndex = newChap
                let delta = newChap - oldChap
                if abs(delta) == 1 {
                    chapterEnterOffset = delta > 0 ? width * 0.24 : -width * 0.24
                    withAnimation(.easeOut(duration: 0.20)) {
                        chapterEnterOffset = 0
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .local)
                    .onChanged { value in
                        guard isInteractionEnabled, !isAnimatingTurn else { return }
                        let tx = value.translation.width
                        if tx < 0 && currentPageIndex + 1 >= pages.count {
                            dragOffset = tx * 0.35
                        } else if tx > 0 && currentPageIndex == 0 {
                            dragOffset = tx * 0.35
                        } else {
                            dragOffset = tx
                        }
                    }
                    .onEnded { value in
                        guard isInteractionEnabled, !isAnimatingTurn else { return }
                        let tx = value.translation.width
                        let predicted = value.predictedEndTranslation.width
                        let threshold = width * 0.20

                        if tx < -threshold || predicted < -width * 0.45 {
                            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                            if currentPageIndex + 1 < pages.count {
                                animatePageAdvance(to: -width, delta: 1)
                            } else {
                                dragOffset = 0
                                onReachNextChapter()
                            }
                        } else if tx > threshold || predicted > width * 0.45 {
                            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                            if currentPageIndex > 0 {
                                animatePageAdvance(to: width, delta: -1)
                            } else {
                                dragOffset = 0
                                onReachPreviousChapter()
                            }
                        } else {
                            resetDrag()
                        }
                    }
            )
            .onTapGesture { location in
                guard isInteractionEnabled, !isAnimatingTurn else { return }
                let action = ReaderChromeFormatter.resolveTap(location: location, in: geo.size, mode: chrome.tapZoneMode)
                switch action {
                case .previous:
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                    if currentPageIndex > 0 {
                        dragOffset = 1
                        animatePageAdvance(to: width, delta: -1)
                    } else {
                        onReachPreviousChapter()
                    }
                case .next:
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                    if currentPageIndex + 1 < pages.count {
                        dragOffset = -1
                        animatePageAdvance(to: -width, delta: 1)
                    } else {
                        onReachNextChapter()
                    }
                case .centerMenu:
                    onTapCenter()
                }
            }
        }
    }

    private func animatePageAdvance(to targetOffset: CGFloat, delta: Int) {
        isAnimatingTurn = true
        withAnimation(.easeOut(duration: 0.20)) {
            dragOffset = targetOffset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            currentPageIndex += delta
            dragOffset = 0
            isAnimatingTurn = false
        }
    }

    private func resetDrag() {
        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.86)) {
            dragOffset = 0
        }
    }
}

/// 无动画瞬切翻页视图（对齐 Legado pageAnim = none，零延迟即时切页）
struct InstantPageTurnView: View {
    let pages: [ReaderPage]
    @Binding var currentPageIndex: Int
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let bookName: String
    let chapterProgressText: String
    let activeTTSParagraph: String?
    let isInteractionEnabled: Bool

    let onTapCenter: () -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void
    let onHighlightSelection: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            Group {
                if pages.indices.contains(currentPageIndex) {
                    ReaderStaticPageBody(
                        page: pages[currentPageIndex],
                        theme: theme,
                        chrome: chrome,
                        bookName: bookName,
                        chapterProgressText: chapterProgressText,
                        activeTTSParagraph: activeTTSParagraph,
                        onHighlightSelection: onHighlightSelection
                    )
                } else {
                    theme.backgroundColor
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .local)
                    .onEnded { value in
                        guard isInteractionEnabled else { return }
                        let tx = value.translation.width
                        if tx < -36 {
                            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                            if currentPageIndex + 1 < pages.count {
                                currentPageIndex += 1
                            } else {
                                onReachNextChapter()
                            }
                        } else if tx > 36 {
                            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                            if currentPageIndex > 0 {
                                currentPageIndex -= 1
                            } else {
                                onReachPreviousChapter()
                            }
                        }
                    }
            )
            .onTapGesture { location in
                guard isInteractionEnabled else { return }
                let action = ReaderChromeFormatter.resolveTap(location: location, in: geo.size, mode: chrome.tapZoneMode)
                switch action {
                case .previous:
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                    if currentPageIndex > 0 {
                        currentPageIndex -= 1
                    } else {
                        onReachPreviousChapter()
                    }
                case .next:
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                    if currentPageIndex + 1 < pages.count {
                        currentPageIndex += 1
                    } else {
                        onReachNextChapter()
                    }
                case .centerMenu:
                    onTapCenter()
                }
            }
        }
    }
}

/// 统一单页 SwiftUI 渲染体（紧凑 Apple Books 边距占比，零底部多余留白，支持长按选字查词划线与听读高亮）
private struct ReaderStaticPageBody: View {
    let page: ReaderPage
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let bookName: String
    let chapterProgressText: String
    let activeTTSParagraph: String?
    let onHighlightSelection: (String) -> Void

    var body: some View {
        let renderedAttr = ReaderChromeFormatter.applyTTSHighlight(to: page.attributedText, activeParagraph: activeTTSParagraph)
        let metrics = ReaderPageMetrics(viewportSize: .zero, chrome: chrome)

        VStack(alignment: .leading, spacing: 0) {
            if chrome.showHeader {
                VStack(alignment: .leading, spacing: metrics.dividerSpacing) {
                    Text(page.pageIndex == 0 ? bookName : page.chapterTitle)
                        .font(.system(size: chrome.headerFooterFontSize))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                        .lineLimit(1)
                        .frame(height: metrics.chromeLineHeight, alignment: .leading)
                    if chrome.showHeaderFooterDivider {
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.18))
                            .frame(height: metrics.dividerThickness)
                    }
                }
                .padding(.top, metrics.headerTopPad)
                .padding(.bottom, metrics.headerBottomGap)
            } else {
                Spacer().frame(height: metrics.noHeaderTopPad)
            }

            AttributedTextLabel(
                attributedString: renderedAttr,
                renderKey: "\(page.renderToken.uuidString)|\(page.pageIndex)|\(activeTTSParagraph ?? "")",
                onHighlightSelection: onHighlightSelection
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if chrome.showFooter {
                VStack(spacing: metrics.dividerSpacing) {
                    if chrome.showHeaderFooterDivider {
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.18))
                            .frame(height: metrics.dividerThickness)
                    }
                    HStack {
                        Text(ReaderChromeFormatter.leftFooterText(progressText: chapterProgressText, chrome: chrome))
                        Spacer()
                        Text("\(page.pageIndex + 1) / \(page.totalPages)")
                    }
                    .font(.system(size: chrome.headerFooterFontSize).monospacedDigit())
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                    .frame(height: metrics.chromeLineHeight)
                }
                .padding(.top, metrics.footerTopGap)
                .padding(.bottom, metrics.footerBottomPad)
            } else {
                Spacer().frame(height: metrics.noFooterBottomPad)
            }
        }
        .padding(.leading, chrome.marginLeft)
        .padding(.trailing, chrome.marginRight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundColor)
    }
}

private struct AttributedTextLabel: UIViewRepresentable {
    let attributedString: NSAttributedString
    let renderKey: String
    let onHighlightSelection: (String) -> Void

    final class Coordinator {
        var lastRenderKey: String = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SelectableReaderTextView {
        let tv = SelectableReaderTextView()
        tv.onHighlightSelection = onHighlightSelection
        tv.attributedText = attributedString
        context.coordinator.lastRenderKey = renderKey
        return tv
    }

    func updateUIView(_ uiView: SelectableReaderTextView, context: Context) {
        uiView.onHighlightSelection = onHighlightSelection
        if context.coordinator.lastRenderKey != renderKey {
            context.coordinator.lastRenderKey = renderKey
            uiView.attributedText = attributedString
            uiView.setNeedsDisplay()
        }
    }
}

/// 单页渲染控制器（仿真翻页与左右平滑翻页使用，紧凑 Apple Books 上下间距 + 长按选字查词划线 + 听读同步高亮）
final class SinglePageContentViewController: UIViewController {
    let chapterIndex: Int
    let pageIndex: Int
    let totalPages: Int
    let layoutSignature: String
    let pageRenderToken: UUID
    let appliedTheme: ReaderTheme
    let appliedChrome: ReaderPageChromeConfig
    let chapterTitle: String
    let textLength: Int

    private let page: ReaderPage
    private let theme: ReaderTheme
    private let chrome: ReaderPageChromeConfig
    private let bookName: String
    private let chapterProgressText: String
    private var activeTTSParagraph: String?
    private let onHighlightSelection: (String) -> Void

    private let textView = SelectableReaderTextView()

    var hasActiveTextSelection: Bool {
        textView.selectedRange.length > 0
    }

    func clearTextSelection() {
        textView.selectedTextRange = nil
    }

    init(
        chapterIndex: Int,
        page: ReaderPage,
        theme: ReaderTheme,
        chrome: ReaderPageChromeConfig,
        layoutSignature: String,
        bookName: String,
        chapterProgressText: String,
        activeTTSParagraph: String?,
        onHighlightSelection: @escaping (String) -> Void
    ) {
        self.chapterIndex = chapterIndex
        self.page = page
        self.pageIndex = page.pageIndex
        self.totalPages = page.totalPages
        self.layoutSignature = layoutSignature
        self.pageRenderToken = page.renderToken
        self.appliedTheme = theme
        self.appliedChrome = chrome
        self.chapterTitle = page.chapterTitle
        self.textLength = page.attributedText.length
        self.theme = theme
        self.chrome = chrome
        self.bookName = bookName
        self.chapterProgressText = chapterProgressText
        self.activeTTSParagraph = activeTTSParagraph
        self.onHighlightSelection = onHighlightSelection
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateTTSHighlight(_ newParagraph: String?) {
        guard newParagraph != activeTTSParagraph else { return }
        activeTTSParagraph = newParagraph
        textView.attributedText = ReaderChromeFormatter.applyTTSHighlight(to: page.attributedText, activeParagraph: newParagraph)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.uiBackgroundColor

        let secondaryColor = UIColor(hex: theme.secondaryTextHex).withAlphaComponent(0.74)
        let dividerColor = UIColor(hex: theme.secondaryTextHex).withAlphaComponent(0.18)

        textView.attributedText = ReaderChromeFormatter.applyTTSHighlight(to: page.attributedText, activeParagraph: activeTTSParagraph)
        textView.onHighlightSelection = onHighlightSelection
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)

        let metrics = ReaderPageMetrics(viewportSize: .zero, chrome: chrome)

        // 注意：本视图位于 ReaderView 的安全区内部 GeometryReader 中，与 ReaderPaginator 共享同一 ReaderPageMetrics，杜绝双重安全区留白或底部裁切
        var constraints: [NSLayoutConstraint] = [
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: chrome.marginLeft),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -chrome.marginRight)
        ]

        if chrome.showHeader {
            let headerLabel = UILabel()
            headerLabel.text = page.pageIndex == 0 ? bookName : page.chapterTitle
            headerLabel.font = .systemFont(ofSize: chrome.headerFooterFontSize, weight: .regular)
            headerLabel.textColor = secondaryColor
            headerLabel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(headerLabel)

            constraints.append(contentsOf: [
                headerLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: metrics.headerTopPad),
                headerLabel.heightAnchor.constraint(equalToConstant: metrics.chromeLineHeight),
                headerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: chrome.marginLeft),
                headerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -chrome.marginRight)
            ])

            if chrome.showHeaderFooterDivider {
                let topDivider = UIView()
                topDivider.backgroundColor = dividerColor
                topDivider.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(topDivider)
                constraints.append(contentsOf: [
                    topDivider.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: metrics.dividerSpacing),
                    topDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: chrome.marginLeft),
                    topDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -chrome.marginRight),
                    topDivider.heightAnchor.constraint(equalToConstant: metrics.dividerThickness),
                    textView.topAnchor.constraint(equalTo: topDivider.bottomAnchor, constant: metrics.headerBottomGap)
                ])
            } else {
                constraints.append(textView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: metrics.headerBottomGap))
            }
        } else {
            constraints.append(textView.topAnchor.constraint(equalTo: view.topAnchor, constant: metrics.noHeaderTopPad))
        }

        if chrome.showFooter {
            let footerLeft = UILabel()
            footerLeft.text = ReaderChromeFormatter.leftFooterText(progressText: chapterProgressText, chrome: chrome)
            footerLeft.font = .monospacedDigitSystemFont(ofSize: chrome.headerFooterFontSize, weight: .regular)
            footerLeft.textColor = secondaryColor
            footerLeft.translatesAutoresizingMaskIntoConstraints = false

            let footerRight = UILabel()
            footerRight.text = "\(page.pageIndex + 1) / \(page.totalPages)"
            footerRight.font = .monospacedDigitSystemFont(ofSize: chrome.headerFooterFontSize, weight: .regular)
            footerRight.textColor = secondaryColor
            footerRight.translatesAutoresizingMaskIntoConstraints = false

            view.addSubview(footerLeft)
            view.addSubview(footerRight)

            constraints.append(contentsOf: [
                footerLeft.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: chrome.marginLeft),
                footerLeft.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -metrics.footerBottomPad),
                footerLeft.heightAnchor.constraint(equalToConstant: metrics.chromeLineHeight),
                footerRight.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -chrome.marginRight),
                footerRight.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -metrics.footerBottomPad),
                footerRight.heightAnchor.constraint(equalToConstant: metrics.chromeLineHeight)
            ])

            if chrome.showHeaderFooterDivider {
                let bottomDivider = UIView()
                bottomDivider.backgroundColor = dividerColor
                bottomDivider.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(bottomDivider)
                constraints.append(contentsOf: [
                    bottomDivider.bottomAnchor.constraint(equalTo: footerLeft.topAnchor, constant: -metrics.dividerSpacing),
                    bottomDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: chrome.marginLeft),
                    bottomDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -chrome.marginRight),
                    bottomDivider.heightAnchor.constraint(equalToConstant: metrics.dividerThickness),
                    textView.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor, constant: -metrics.footerTopGap)
                ])
            } else {
                constraints.append(textView.bottomAnchor.constraint(equalTo: footerLeft.topAnchor, constant: -metrics.footerTopGap))
            }
        } else {
            constraints.append(textView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -metrics.noFooterBottomPad))
        }

        NSLayoutConstraint.activate(constraints)
    }
}
