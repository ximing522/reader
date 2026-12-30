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

/// 轻量翻页交互状态追踪器（非 @Observable，读写不触发 SwiftUI 重绘，用于让后台预加载避开翻页动画与手势帧）
@MainActor
final class ReaderTransitionTracker {
    var isActive: Bool = false
}

/// 原生 UIPageViewController 翻页桥接（仿真 `.pageCurl` 与左右平滑 `.scroll`）
/// 将相邻章首末页纳入同一连续页流：已预加载边界由 UIKit 一次手势无缝翻过，绝不回弹叠加二次动画；
/// 配合预热控制器池提前在空闲期完成布局、严格手势互斥与禁用 UIKit 隐形点击冲突，彻底消除跨章卡顿、重影闪烁与页码跳动。
struct ReaderPageViewController: UIViewControllerRepresentable {
    let chapterIndex: Int
    let pageStream: ReaderContinuousPageStream
    @Binding var currentPageIndex: Int
    let canGoPreviousChapter: Bool
    let canGoNextChapter: Bool
    let transitionStyle: UIPageViewController.TransitionStyle
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let layoutSignature: String
    let bookName: String
    let activeTTSParagraph: String?
    let isInteractionEnabled: Bool
    let transitionTracker: ReaderTransitionTracker

    let onTapCenter: () -> Void
    let onCommitAdjacentChapter: (_ chapterIndex: Int, _ pageIndex: Int) -> Void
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

        // 兜底边界滑动手势：仅在相邻章尚未预加载完成且 pageStream 对应方向无页时才允许开始，绝不与正常页流冲突
        let edgePan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleEdgePan(_:)))
        edgePan.cancelsTouchesInView = false
        edgePan.delegate = context.coordinator
        pvc.view.addGestureRecognizer(edgePan)

        // 严格手势互斥：
        // 1) 禁用 .pageCurl 内置 UITapGestureRecognizer，杜绝与自定义热区点击同时触发两次翻页
        // 2) 点击必须等待所有滑动手势失败；原生翻页拖拽在未预加载边界让位于 edgePan，杜绝原生橡皮筋回弹+二次切章动画叠加
        tap.require(toFail: edgePan)
        for gr in pvc.gestureRecognizers {
            if gr is UITapGestureRecognizer {
                gr.isEnabled = false
            } else if let pan = gr as? UIPanGestureRecognizer {
                tap.require(toFail: pan)
                pan.require(toFail: edgePan)
            }
        }
        context.coordinator.pageViewController = pvc
        context.coordinator.tapGesture = tap
        context.coordinator.edgePanGesture = edgePan
        context.coordinator.ensureScrollPanDependency(in: pvc)
        applyInteractionState(to: pvc, coordinator: context.coordinator, enabled: isInteractionEnabled)

        let initialLocation = ReaderPageLocation(chapterIndex: chapterIndex, pageIndex: max(currentPageIndex, 0))
        if let initialVC = context.coordinator.viewController(at: initialLocation) {
            pvc.setViewControllers([initialVC], direction: .forward, animated: false)
            context.coordinator.ensureScrollPanDependency(in: pvc)
            context.coordinator.schedulePrewarmNeighbors(around: initialLocation)
        }
        return pvc
    }

    static func dismantleUIViewController(_ uiViewController: UIPageViewController, coordinator: Coordinator) {
        coordinator.resetTransientTransitionState()
        coordinator.invalidateWarmPool()
    }

    private func applyInteractionState(to pvc: UIPageViewController, coordinator: Coordinator, enabled: Bool) {
        pvc.view.isUserInteractionEnabled = enabled
        coordinator.tapGesture?.isEnabled = enabled
        coordinator.edgePanGesture?.isEnabled = enabled
        for gr in pvc.gestureRecognizers {
            if gr is UITapGestureRecognizer {
                // 永远禁用 UIKit .pageCurl 自带的隐形点击翻页，统一由自定义热区点击接管
                gr.isEnabled = false
            } else {
                gr.isEnabled = enabled
            }
        }
        if let internalScroll = pvc.view.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView {
            internalScroll.isScrollEnabled = enabled
        }
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pageViewController = pvc
        context.coordinator.ensureScrollPanDependency(in: pvc)
        pvc.view.backgroundColor = theme.uiBackgroundColor
        applyInteractionState(to: pvc, coordinator: context.coordinator, enabled: isInteractionEnabled)

        let currentPagesCount = pageStream.slice(for: chapterIndex)?.pages.count ?? 0
        let safeIndex = min(max(currentPageIndex, 0), max(currentPagesCount - 1, 0))
        let targetLocation = ReaderPageLocation(chapterIndex: chapterIndex, pageIndex: safeIndex)
        guard let (targetSlice, targetPage) = pageStream.page(at: targetLocation) else { return }

        if let currentVC = pvc.viewControllers?.first as? SinglePageContentViewController {
            let samePosition = currentVC.chapterIndex == targetLocation.chapterIndex
                && currentVC.pageIndex == targetLocation.pageIndex
            let styleChanged = currentVC.appliedTheme != theme
                || currentVC.appliedChrome != chrome
                || currentVC.layoutSignature != layoutSignature
            let tokenChangedForSamePosition = samePosition
                && (currentVC.pageRenderToken != targetPage.renderToken || currentVC.totalPages != targetSlice.pages.count)
            let isInPlaceStyleUpdate = styleChanged || tokenChangedForSamePosition

            if isInPlaceStyleUpdate {
                // 排版/主题/边距/字号即时更新：清空旧风格预热池并零动画原地替换，确保拖动排版滑块所见即所得
                context.coordinator.invalidateWarmPool()
                context.coordinator.resetTransientTransitionState()
                if let newVC = context.coordinator.viewController(at: targetLocation) {
                    pvc.setViewControllers([newVC], direction: .forward, animated: false)
                    context.coordinator.schedulePrewarmNeighbors(around: targetLocation)
                }
                return
            }

            if samePosition {
                // 屏幕已精准显示目标章与目标页（例如原生跨章卷页刚落定并完成状态提交）：绝不重复 setViewControllers！
                currentVC.updateTTSHighlight(activeTTSParagraph)
                // 若相邻章刚由后台预加载挂入 pageStream，趁空闲立刻预渲染下一章第一页/上一章末页
                context.coordinator.schedulePrewarmNeighbors(around: targetLocation)
                return
            }

            // 严禁打断正在进行中的手指交互拖拽或本协调器发起的点击翻页动画，彻底杜绝两页叠加闪烁
            if context.coordinator.isInteractiveTransitionInFlight {
                return
            }
            if context.coordinator.isAnimatingTransition,
               context.coordinator.pendingProgrammaticLocation == currentVC.location {
                return
            }

            let chapterDelta = targetLocation.chapterIndex - currentVC.chapterIndex
            if abs(chapterDelta) <= 1 {
                let direction: UIPageViewController.NavigationDirection = ReaderContinuousPageStream.isForward(
                    from: currentVC.location,
                    to: targetLocation
                ) ? .forward : .reverse
                context.coordinator.performAnimatedTurn(
                    in: pvc,
                    to: targetLocation,
                    direction: direction,
                    commitToParent: false
                )
            } else if let newVC = context.coordinator.viewController(at: targetLocation) {
                // 目录/进度条跨多章跳转：轻柔交叉淡入过渡，杜绝硬切闪烁
                context.coordinator.resetTransientTransitionState()
                UIView.transition(
                    with: pvc.view,
                    duration: 0.16,
                    options: [.transitionCrossDissolve, .allowUserInteraction]
                ) {
                    pvc.setViewControllers([newVC], direction: .forward, animated: false)
                }
                context.coordinator.schedulePrewarmNeighbors(around: targetLocation)
            }
        } else if let newVC = context.coordinator.viewController(at: targetLocation) {
            pvc.setViewControllers([newVC], direction: .forward, animated: false)
            context.coordinator.schedulePrewarmNeighbors(around: targetLocation)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        private struct WarmPageKey: Hashable {
            let chapterIndex: Int
            let pageIndex: Int
            let renderToken: UUID
            let themeBackgroundHex: String
            let themeTextHex: String
            let chrome: ReaderPageChromeConfig
            let widthBucket: Int
            let heightBucket: Int
            let ttsParagraph: String
        }

        var parent: ReaderPageViewController
        weak var pageViewController: UIPageViewController?
        weak var tapGesture: UITapGestureRecognizer?
        weak var edgePanGesture: UIPanGestureRecognizer?

        var isAnimatingTransition: Bool = false
        var isInteractiveTransitionInFlight: Bool = false
        var pendingProgrammaticLocation: ReaderPageLocation?

        private var programmaticToken: Int = 0
        private var lastEdgeChapterSwitchAt: Date = .distantPast
        private var warmPool: [WarmPageKey: SinglePageContentViewController] = [:]
        private var prewarmTask: Task<Void, Never>?
        private var lastPrewarmSignature: String = ""
        private var didWireInternalScrollPan: Bool = false

        init(_ parent: ReaderPageViewController) {
            self.parent = parent
        }

        func ensureScrollPanDependency(in pvc: UIPageViewController) {
            guard !didWireInternalScrollPan,
                  let tap = tapGesture,
                  let edgePan = edgePanGesture,
                  let internalScroll = pvc.view.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView else {
                return
            }
            didWireInternalScrollPan = true
            tap.require(toFail: internalScroll.panGestureRecognizer)
            internalScroll.panGestureRecognizer.require(toFail: edgePan)
        }

        private func setTransitionActive(_ active: Bool) {
            parent.transitionTracker.isActive = active
        }

        func resetTransientTransitionState() {
            programmaticToken &+= 1
            isAnimatingTransition = false
            isInteractiveTransitionInFlight = false
            pendingProgrammaticLocation = nil
            setTransitionActive(false)
        }

        func invalidateWarmPool() {
            prewarmTask?.cancel()
            prewarmTask = nil
            warmPool.removeAll(keepingCapacity: false)
            lastPrewarmSignature = ""
        }

        private func resolvedPageSize() -> CGSize {
            if let size = pageViewController?.view.bounds.size, size.width > 10, size.height > 10 {
                return size
            }
            return UIScreen.main.bounds.size
        }

        private func activeLocation(in pvc: UIPageViewController?) -> ReaderPageLocation {
            if let vc = pvc?.viewControllers?.first as? SinglePageContentViewController {
                return vc.location
            }
            return ReaderPageLocation(chapterIndex: parent.chapterIndex, pageIndex: max(parent.currentPageIndex, 0))
        }

        private func warmKey(for location: ReaderPageLocation, page: ReaderPage, size: CGSize) -> WarmPageKey {
            WarmPageKey(
                chapterIndex: location.chapterIndex,
                pageIndex: location.pageIndex,
                renderToken: page.renderToken,
                themeBackgroundHex: parent.theme.backgroundHex,
                themeTextHex: parent.theme.textHex,
                chrome: parent.chrome,
                widthBucket: Int(round(size.width)),
                heightBucket: Int(round(size.height)),
                ttsParagraph: parent.activeTTSParagraph ?? ""
            )
        }

        private func buildViewController(
            at location: ReaderPageLocation,
            slice: ReaderChapterSlice,
            page: ReaderPage,
            size: CGSize
        ) -> SinglePageContentViewController {
            let vc = SinglePageContentViewController(
                chapterIndex: location.chapterIndex,
                page: page,
                theme: parent.theme,
                chrome: parent.chrome,
                layoutSignature: parent.layoutSignature,
                bookName: parent.bookName,
                chapterProgressText: slice.progressText,
                activeTTSParagraph: parent.activeTTSParagraph,
                onHighlightSelection: parent.onHighlightSelection
            )
            vc.prewarmLayout(for: size)
            return vc
        }

        /// O(1) 获取目标页控制器：优先弹出已预热排版好的控制器，避免动画首帧在主线程临时布局掉帧
        func viewController(at location: ReaderPageLocation) -> SinglePageContentViewController? {
            guard let (slice, page) = parent.pageStream.page(at: location) else { return nil }
            let size = resolvedPageSize()
            let key = warmKey(for: location, page: page, size: size)
            if let cached = warmPool.removeValue(forKey: key), cached.parent == nil {
                cached.prewarmLayout(for: size)
                return cached
            }
            return buildViewController(at: location, slice: slice, page: page, size: size)
        }

        /// 在空闲帧提前预建并预布局相邻页（含下一章第 1 页与上一章末页），确保跨章首帧 120Hz 顺滑
        func schedulePrewarmNeighbors(around center: ReaderPageLocation) {
            let size = resolvedPageSize()
            guard size.width > 10, size.height > 10 else { return }

            let after1 = parent.pageStream.locationAfter(center)
            let after2 = after1.flatMap { parent.pageStream.locationAfter($0) }
            let before1 = parent.pageStream.locationBefore(center)
            let targets = [after1, before1, after2].compactMap { $0 }

            var keepKeys: Set<WarmPageKey> = []
            var pending: [(ReaderPageLocation, ReaderChapterSlice, ReaderPage, WarmPageKey)] = []
            var sigParts: [String] = ["\(center.chapterIndex):\(center.pageIndex):\(Int(round(size.width)))x\(Int(round(size.height)))"]

            for loc in targets {
                guard let (slice, page) = parent.pageStream.page(at: loc) else { continue }
                let key = warmKey(for: loc, page: page, size: size)
                keepKeys.insert(key)
                sigParts.append("\(loc.chapterIndex):\(loc.pageIndex):\(page.renderToken.uuidString)")
                if warmPool[key] == nil {
                    pending.append((loc, slice, page, key))
                }
            }

            // 清理超出当前相邻窗口的旧预热页，控制内存恒定
            warmPool = warmPool.filter { keepKeys.contains($0.key) && $0.value.parent == nil }

            let signature = sigParts.joined(separator: "|")
            if pending.isEmpty && signature == lastPrewarmSignature {
                return
            }
            lastPrewarmSignature = signature

            prewarmTask?.cancel()
            guard !pending.isEmpty else { return }

            prewarmTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard !Task.isCancelled,
                      let self,
                      !self.isAnimatingTransition,
                      !self.isInteractiveTransitionInFlight else { return }
                let liveSize = self.resolvedPageSize()
                // 分帧预热：首帧先预热最紧迫的下一页（如章末 -> 下一章第 1 页），其余让出一次 RunLoop 再预热
                if let first = pending.first, self.warmPool[first.3] == nil {
                    self.warmPool[first.3] = self.buildViewController(
                        at: first.0,
                        slice: first.1,
                        page: first.2,
                        size: liveSize
                    )
                }
                let rest = Array(pending.dropFirst())
                guard !rest.isEmpty else { return }
                await Task.yield()
                guard !Task.isCancelled,
                      !self.isAnimatingTransition,
                      !self.isInteractiveTransitionInFlight else { return }
                let stepSize = self.resolvedPageSize()
                for entry in rest where self.warmPool[entry.3] == nil {
                    self.warmPool[entry.3] = self.buildViewController(
                        at: entry.0,
                        slice: entry.1,
                        page: entry.2,
                        size: stepSize
                    )
                }
            }
        }

        func performAnimatedTurn(
            in pvc: UIPageViewController,
            to targetLocation: ReaderPageLocation,
            direction: UIPageViewController.NavigationDirection,
            commitToParent: Bool
        ) {
            guard let targetVC = viewController(at: targetLocation) else { return }
            if isAnimatingTransition || isInteractiveTransitionInFlight {
                resetTransientTransitionState()
                pvc.setViewControllers([targetVC], direction: direction, animated: false)
                if commitToParent {
                    commitLocationToParent(targetLocation)
                }
                schedulePrewarmNeighbors(around: targetLocation)
                return
            }

            programmaticToken &+= 1
            let token = programmaticToken
            isAnimatingTransition = true
            pendingProgrammaticLocation = targetLocation
            setTransitionActive(true)

            let finish: @MainActor () -> Void = { [weak self] in
                guard let self, self.programmaticToken == token else { return }
                self.programmaticToken &+= 1
                self.isAnimatingTransition = false
                self.pendingProgrammaticLocation = nil
                self.setTransitionActive(false)
                if commitToParent {
                    self.commitLocationToParent(targetLocation)
                }
                self.schedulePrewarmNeighbors(around: targetLocation)
            }

            pvc.setViewControllers([targetVC], direction: direction, animated: true) { _ in
                MainActor.assumeIsolated {
                    finish()
                }
            }
            // 兜底解锁，防止极端情况下 UIKit 未回调 completion 导致锁死
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                finish()
            }
        }

        private func commitLocationToParent(_ location: ReaderPageLocation) {
            if location.chapterIndex == parent.chapterIndex {
                if parent.currentPageIndex != location.pageIndex {
                    parent.currentPageIndex = location.pageIndex
                }
            } else {
                parent.onCommitAdjacentChapter(location.chapterIndex, location.pageIndex)
            }
        }

        // MARK: - UIGestureRecognizerDelegate（严格互斥，消除回弹叠加与误触）

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard parent.isInteractionEnabled else { return false }
            if gestureRecognizer === tapGesture || gestureRecognizer === edgePanGesture {
                return !isAnimatingTransition && !isInteractiveTransitionInFlight
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.isInteractionEnabled else { return false }
            if gestureRecognizer === edgePanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                guard !isAnimatingTransition, !isInteractiveTransitionInFlight else { return false }
                if let currentVC = pageViewController?.viewControllers?.first as? SinglePageContentViewController,
                   currentVC.hasActiveTextSelection {
                    return false
                }
                let velocity = pan.velocity(in: pan.view)
                guard abs(velocity.x) > abs(velocity.y) * 1.25 else { return false }
                let currentLoc = activeLocation(in: pageViewController)
                let goingForward = velocity.x < 0
                // 仅当目标方向不在连续页流中（即相邻章尚未预加载完成）时才允许兜底滑动接管
                return parent.pageStream.shouldAllowFallbackBoundarySwipe(
                    from: currentLoc,
                    goingForward: goingForward,
                    canGoPreviousChapter: parent.canGoPreviousChapter,
                    canGoNextChapter: parent.canGoNextChapter
                )
            }
            if gestureRecognizer === tapGesture {
                return !isAnimatingTransition && !isInteractiveTransitionInFlight
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // 严格互斥：绝不允许自定义点击/兜底滑动与 UIKit 原生卷页/滚动手势同时触发
            false
        }

        // MARK: - UIPageViewControllerDataSource（三章连续无缝页流）

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController,
                  let prevLoc = parent.pageStream.locationBefore(vc.location) else {
                return nil
            }
            return self.viewController(at: prevLoc)
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController,
                  let nextLoc = parent.pageStream.locationAfter(vc.location) else {
                return nil
            }
            return self.viewController(at: nextLoc)
        }

        // MARK: - UIPageViewControllerDelegate

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isInteractiveTransitionInFlight = true
            setTransitionActive(true)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isInteractiveTransitionInFlight = false
            isAnimatingTransition = false
            pendingProgrammaticLocation = nil
            setTransitionActive(false)

            guard let currentVC = pageViewController.viewControllers?.first as? SinglePageContentViewController else {
                return
            }
            let landedLoc = currentVC.location
            guard completed else {
                schedulePrewarmNeighbors(around: landedLoc)
                return
            }
            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
            commitLocationToParent(landedLoc)
            schedulePrewarmNeighbors(around: landedLoc)
        }

        // MARK: - 未预加载边界兜底滑动 & 热区点击

        @objc func handleEdgePan(_ gesture: UIPanGestureRecognizer) {
            guard parent.isInteractionEnabled,
                  !isAnimatingTransition,
                  !isInteractiveTransitionInFlight,
                  gesture.state == .ended,
                  let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            let velocity = gesture.velocity(in: view)
            guard abs(translation.x) > abs(translation.y) * 1.25 else { return }
            guard Date().timeIntervalSince(lastEdgeChapterSwitchAt) > 0.45 else { return }

            let currentLoc = activeLocation(in: pageViewController)
            if !parent.pageStream.hasPageAfter(currentLoc),
               parent.canGoNextChapter,
               (translation.x < -50 || (translation.x < -20 && velocity.x < -460)) {
                lastEdgeChapterSwitchAt = Date()
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
                parent.onReachNextChapter()
            } else if !parent.pageStream.hasPageBefore(currentLoc),
                      parent.canGoPreviousChapter,
                      (translation.x > 50 || (translation.x > 20 && velocity.x > 460)) {
                lastEdgeChapterSwitchAt = Date()
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
                parent.onReachPreviousChapter()
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isInteractionEnabled,
                  !isAnimatingTransition,
                  !isInteractiveTransitionInFlight,
                  let pvc = pageViewController,
                  let view = gesture.view else { return }

            // 若用户当前正在长按选字，点击仅取消选区不误翻页
            if let currentVC = pvc.viewControllers?.first as? SinglePageContentViewController,
               currentVC.hasActiveTextSelection {
                currentVC.clearTextSelection()
                return
            }

            let loc = gesture.location(in: view)
            let action = ReaderChromeFormatter.resolveTap(location: loc, in: view.bounds.size, mode: parent.chrome.tapZoneMode)
            let currentLoc = activeLocation(in: pvc)

            switch action {
            case .previous:
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
                if let prevLoc = parent.pageStream.locationBefore(currentLoc) {
                    performAnimatedTurn(in: pvc, to: prevLoc, direction: .reverse, commitToParent: true)
                } else {
                    parent.onReachPreviousChapter()
                }
            case .next:
                ReaderChromeFormatter.triggerPageTurnHaptic(enabled: parent.chrome.hapticEnabled)
                if let nextLoc = parent.pageStream.locationAfter(currentLoc) {
                    performAnimatedTurn(in: pvc, to: nextLoc, direction: .forward, commitToParent: true)
                } else {
                    parent.onReachNextChapter()
                }
            case .centerMenu:
                parent.onTapCenter()
            }
        }
    }
}

/// 高帧率跟手覆盖翻页视图（接入三章连续页流：章末拖动时底层直接呈现下一章第 1 页，一次跟手动画顺滑跨章、零回弹零二次跳动）
struct CoverPageTurnView: View {
    let chapterIndex: Int
    let pageStream: ReaderContinuousPageStream
    @Binding var currentPageIndex: Int
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let bookName: String
    let activeTTSParagraph: String?
    let isInteractionEnabled: Bool
    let transitionTracker: ReaderTransitionTracker

    let onTapCenter: () -> Void
    let onCommitAdjacentChapter: (_ chapterIndex: Int, _ pageIndex: Int) -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void
    let onHighlightSelection: (String) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isAnimatingTurn: Bool = false

    var body: some View {
        let currentLoc = ReaderPageLocation(chapterIndex: chapterIndex, pageIndex: currentPageIndex)
        let currentEntry = pageStream.page(at: currentLoc)
        let nextLoc = pageStream.locationAfter(currentLoc)
        let nextEntry = nextLoc.flatMap { pageStream.page(at: $0) }
        let prevLoc = pageStream.locationBefore(currentLoc)
        let prevEntry = prevLoc.flatMap { pageStream.page(at: $0) }

        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let progress = min(abs(dragOffset) / width, 1.0)

            ZStack {
                if dragOffset < 0, let nextEntry {
                    ReaderStaticPageBody(
                        page: nextEntry.page,
                        theme: theme,
                        chrome: chrome,
                        bookName: bookName,
                        chapterProgressText: nextEntry.slice.progressText,
                        activeTTSParagraph: activeTTSParagraph,
                        onHighlightSelection: onHighlightSelection
                    )
                }

                if let currentEntry {
                    ReaderStaticPageBody(
                        page: currentEntry.page,
                        theme: theme,
                        chrome: chrome,
                        bookName: bookName,
                        chapterProgressText: currentEntry.slice.progressText,
                        activeTTSParagraph: activeTTSParagraph,
                        onHighlightSelection: onHighlightSelection
                    )
                    .offset(x: dragOffset < 0 ? dragOffset : 0)
                    .shadow(color: .black.opacity(dragOffset < 0 ? 0.26 * (1 - progress * 0.5) : 0), radius: 14, x: 5, y: 0)
                }

                if dragOffset > 0, let prevEntry {
                    ReaderStaticPageBody(
                        page: prevEntry.page,
                        theme: theme,
                        chrome: chrome,
                        bookName: bookName,
                        chapterProgressText: prevEntry.slice.progressText,
                        activeTTSParagraph: activeTTSParagraph,
                        onHighlightSelection: onHighlightSelection
                    )
                    .offset(x: -width + dragOffset)
                    .shadow(color: .black.opacity(0.26 * (1 - progress * 0.4)), radius: 14, x: 5, y: 0)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .local)
                    .onChanged { value in
                        guard isInteractionEnabled, !isAnimatingTurn else { return }
                        transitionTracker.isActive = true
                        let tx = value.translation.width
                        if tx < 0 && nextEntry == nil {
                            dragOffset = tx * 0.35
                        } else if tx > 0 && prevEntry == nil {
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
                            if let nextLoc {
                                animatePageAdvance(to: -width, target: nextLoc)
                            } else {
                                dragOffset = 0
                                transitionTracker.isActive = false
                                onReachNextChapter()
                            }
                        } else if tx > threshold || predicted > width * 0.45 {
                            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                            if let prevLoc {
                                animatePageAdvance(to: width, target: prevLoc)
                            } else {
                                dragOffset = 0
                                transitionTracker.isActive = false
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
                    if let prevLoc {
                        dragOffset = 1
                        animatePageAdvance(to: width, target: prevLoc)
                    } else {
                        onReachPreviousChapter()
                    }
                case .next:
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                    if let nextLoc {
                        dragOffset = -1
                        animatePageAdvance(to: -width, target: nextLoc)
                    } else {
                        onReachNextChapter()
                    }
                case .centerMenu:
                    onTapCenter()
                }
            }
        }
    }

    private func animatePageAdvance(to targetOffset: CGFloat, target: ReaderPageLocation) {
        isAnimatingTurn = true
        transitionTracker.isActive = true
        withAnimation(.easeOut(duration: 0.20)) {
            dragOffset = targetOffset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            var noAnim = Transaction()
            noAnim.disablesAnimations = true
            withTransaction(noAnim) {
                if target.chapterIndex == chapterIndex {
                    currentPageIndex = target.pageIndex
                } else {
                    onCommitAdjacentChapter(target.chapterIndex, target.pageIndex)
                }
                dragOffset = 0
                isAnimatingTurn = false
            }
            transitionTracker.isActive = false
        }
    }

    private func resetDrag() {
        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.86)) {
            dragOffset = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            transitionTracker.isActive = false
        }
    }
}

/// 无动画瞬切翻页视图（接入三章连续页流，跨章零延迟瞬切）
struct InstantPageTurnView: View {
    let chapterIndex: Int
    let pageStream: ReaderContinuousPageStream
    @Binding var currentPageIndex: Int
    let theme: ReaderTheme
    let chrome: ReaderPageChromeConfig
    let bookName: String
    let activeTTSParagraph: String?
    let isInteractionEnabled: Bool

    let onTapCenter: () -> Void
    let onCommitAdjacentChapter: (_ chapterIndex: Int, _ pageIndex: Int) -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void
    let onHighlightSelection: (String) -> Void

    var body: some View {
        let currentLoc = ReaderPageLocation(chapterIndex: chapterIndex, pageIndex: currentPageIndex)
        let currentEntry = pageStream.page(at: currentLoc)

        GeometryReader { geo in
            Group {
                if let currentEntry {
                    ReaderStaticPageBody(
                        page: currentEntry.page,
                        theme: theme,
                        chrome: chrome,
                        bookName: bookName,
                        chapterProgressText: currentEntry.slice.progressText,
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
                            if let nextLoc = pageStream.locationAfter(currentLoc) {
                                commitLocation(nextLoc)
                            } else {
                                onReachNextChapter()
                            }
                        } else if tx > 36 {
                            ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                            if let prevLoc = pageStream.locationBefore(currentLoc) {
                                commitLocation(prevLoc)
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
                    if let prevLoc = pageStream.locationBefore(currentLoc) {
                        commitLocation(prevLoc)
                    } else {
                        onReachPreviousChapter()
                    }
                case .next:
                    ReaderChromeFormatter.triggerPageTurnHaptic(enabled: chrome.hapticEnabled)
                    if let nextLoc = pageStream.locationAfter(currentLoc) {
                        commitLocation(nextLoc)
                    } else {
                        onReachNextChapter()
                    }
                case .centerMenu:
                    onTapCenter()
                }
            }
        }
    }

    private func commitLocation(_ loc: ReaderPageLocation) {
        if loc.chapterIndex == chapterIndex {
            currentPageIndex = loc.pageIndex
        } else {
            onCommitAdjacentChapter(loc.chapterIndex, loc.pageIndex)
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
    private var hasPrewarmedLayout: Bool = false
    private var lastPrewarmedSize: CGSize = .zero

    var location: ReaderPageLocation {
        ReaderPageLocation(chapterIndex: chapterIndex, pageIndex: pageIndex)
    }

    var hasActiveTextSelection: Bool {
        textView.selectedRange.length > 0
    }

    func clearTextSelection() {
        textView.selectedTextRange = nil
    }

    /// 提前在空闲帧完成视图加载、AutoLayout 约束求解与 TextKit 2 排版预热，彻底消除跨章首帧主线程布局掉帧
    func prewarmLayout(for size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        if hasPrewarmedLayout
            && abs(lastPrewarmedSize.width - size.width) < 0.5
            && abs(lastPrewarmedSize.height - size.height) < 0.5 {
            return
        }
        loadViewIfNeeded()
        if abs(view.bounds.width - size.width) > 0.5 || abs(view.bounds.height - size.height) > 0.5 {
            view.frame = CGRect(origin: .zero, size: size)
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        if #available(iOS 16.0, *), let textLayoutManager = textView.textLayoutManager {
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
        } else {
            textView.layoutManager.ensureLayout(for: textView.textContainer)
        }
        hasPrewarmedLayout = true
        lastPrewarmedSize = size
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
