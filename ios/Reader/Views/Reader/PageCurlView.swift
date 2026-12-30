import SwiftUI
import UIKit

/// 原生 UIPageViewController 翻页桥接（仿真 `.pageCurl` 与左右平滑 `.scroll`，完整响应上下左右页边距与排版配置签名）
struct ReaderPageViewController: UIViewControllerRepresentable {
    let pages: [ReaderPage]
    @Binding var currentPageIndex: Int
    let transitionStyle: UIPageViewController.TransitionStyle
    let theme: ReaderTheme
    let horizontalMargin: CGFloat
    let verticalMargin: CGFloat
    let layoutSignature: String
    let bookName: String
    let chapterProgressText: String

    let onTapCenter: () -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void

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
        pvc.view.addGestureRecognizer(tap)

        if let initialVC = context.coordinator.viewController(at: currentPageIndex) {
            pvc.setViewControllers([initialVC], direction: .forward, animated: false)
        }
        return pvc
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        pvc.view.backgroundColor = theme.uiBackgroundColor

        let safeIndex = min(max(currentPageIndex, 0), max(pages.count - 1, 0))
        if let currentVC = pvc.viewControllers?.first as? SinglePageContentViewController {
            let needsReload = currentVC.pageIndex != safeIndex
                || currentVC.totalPages != pages.count
                || currentVC.layoutSignature != layoutSignature
                || currentVC.chapterTitle != (pages.indices.contains(safeIndex) ? pages[safeIndex].chapterTitle : "")
                || currentVC.textLength != (pages.indices.contains(safeIndex) ? pages[safeIndex].attributedText.length : 0)

            if needsReload, let newVC = context.coordinator.viewController(at: safeIndex) {
                let direction: UIPageViewController.NavigationDirection = safeIndex >= currentVC.pageIndex ? .forward : .reverse
                pvc.setViewControllers([newVC], direction: direction, animated: false)
            }
        } else if let newVC = context.coordinator.viewController(at: safeIndex) {
            pvc.setViewControllers([newVC], direction: .forward, animated: false)
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: ReaderPageViewController

        init(_ parent: ReaderPageViewController) {
            self.parent = parent
        }

        func viewController(at index: Int) -> SinglePageContentViewController? {
            guard parent.pages.indices.contains(index) else { return nil }
            let page = parent.pages[index]
            return SinglePageContentViewController(
                page: page,
                theme: parent.theme,
                horizontalMargin: parent.horizontalMargin,
                verticalMargin: parent.verticalMargin,
                layoutSignature: parent.layoutSignature,
                bookName: parent.bookName,
                chapterProgressText: parent.chapterProgressText
            )
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController else { return nil }
            if vc.pageIndex > 0 {
                return self.viewController(at: vc.pageIndex - 1)
            }
            DispatchQueue.main.async { self.parent.onReachPreviousChapter() }
            return nil
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController else { return nil }
            if vc.pageIndex + 1 < parent.pages.count {
                return self.viewController(at: vc.pageIndex + 1)
            }
            DispatchQueue.main.async { self.parent.onReachNextChapter() }
            return nil
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed, let vc = pageViewController.viewControllers?.first as? SinglePageContentViewController else { return }
            DispatchQueue.main.async { self.parent.currentPageIndex = vc.pageIndex }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let loc = gesture.location(in: view)
            let width = view.bounds.width
            if loc.x < width * 0.30 {
                if parent.currentPageIndex > 0 { parent.currentPageIndex -= 1 }
                else { parent.onReachPreviousChapter() }
            } else if loc.x > width * 0.70 {
                if parent.currentPageIndex + 1 < parent.pages.count { parent.currentPageIndex += 1 }
                else { parent.onReachNextChapter() }
            } else {
                parent.onTapCenter()
            }
        }
    }
}

/// 覆盖翻页原生视图（对齐安卓开源阅读「覆盖」翻页：平滑跟手拖拽 + 书页投影）
struct CoverPageTurnView: View {
    let pages: [ReaderPage]
    @Binding var currentPageIndex: Int
    let theme: ReaderTheme
    let horizontalMargin: CGFloat
    let verticalMargin: CGFloat
    let bookName: String
    let chapterProgressText: String

    let onTapCenter: () -> Void
    let onReachPreviousChapter: () -> Void
    let onReachNextChapter: () -> Void

    @State private var dragOffset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ZStack {
                if dragOffset < 0, pages.indices.contains(currentPageIndex + 1) {
                    pageBody(pages[currentPageIndex + 1])
                }

                if pages.indices.contains(currentPageIndex) {
                    pageBody(pages[currentPageIndex])
                        .offset(x: dragOffset < 0 ? dragOffset : 0)
                        .shadow(color: .black.opacity(dragOffset < 0 ? 0.24 : 0), radius: 12, x: 4, y: 0)
                }

                if dragOffset > 0, pages.indices.contains(currentPageIndex - 1) {
                    pageBody(pages[currentPageIndex - 1])
                        .offset(x: -width + dragOffset)
                        .shadow(color: .black.opacity(0.24), radius: 12, x: 4, y: 0)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in dragOffset = value.translation.width }
                    .onEnded { value in
                        let threshold = width * 0.22
                        if value.translation.width < -threshold {
                            withAnimation(.easeOut(duration: 0.22)) { dragOffset = -width }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                                dragOffset = 0
                                if currentPageIndex + 1 < pages.count { currentPageIndex += 1 }
                                else { onReachNextChapter() }
                            }
                        } else if value.translation.width > threshold {
                            withAnimation(.easeOut(duration: 0.22)) { dragOffset = width }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                                dragOffset = 0
                                if currentPageIndex > 0 { currentPageIndex -= 1 }
                                else { onReachPreviousChapter() }
                            }
                        } else {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { dragOffset = 0 }
                        }
                    }
            )
            .onTapGesture { location in
                if location.x < width * 0.30 {
                    if currentPageIndex > 0 { currentPageIndex -= 1 }
                    else { onReachPreviousChapter() }
                } else if location.x > width * 0.70 {
                    if currentPageIndex + 1 < pages.count { currentPageIndex += 1 }
                    else { onReachNextChapter() }
                } else {
                    onTapCenter()
                }
            }
        }
    }

    private func pageBody(_ page: ReaderPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(page.pageIndex == 0 ? bookName : page.chapterTitle)
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                .lineLimit(1)
                .padding(.top, max(6, verticalMargin * 0.5))
                .padding(.bottom, max(10, verticalMargin * 0.75))

            AttributedTextLabel(attributedString: page.attributedText)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                Text(chapterProgressText)
                Spacer()
                Text("\(page.pageIndex + 1) / \(page.totalPages)")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
            .padding(.top, max(8, verticalMargin * 0.6))
            .padding(.bottom, max(6, verticalMargin * 0.5))
        }
        .padding(.horizontal, horizontalMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundColor)
    }
}

private struct AttributedTextLabel: UIViewRepresentable {
    let attributedString: NSAttributedString

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.backgroundColor = .clear
        tv.isEditable = false
        tv.isSelectable = false
        tv.isScrollEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        uiView.attributedText = attributedString
    }
}

/// 单页渲染控制器（Apple Books 精致纸感眉题、上下左右页边距、底部页码与进度）
final class SinglePageContentViewController: UIViewController {
    let pageIndex: Int
    let totalPages: Int
    let layoutSignature: String
    let chapterTitle: String
    let textLength: Int

    private let page: ReaderPage
    private let theme: ReaderTheme
    private let horizontalMargin: CGFloat
    private let verticalMargin: CGFloat
    private let bookName: String
    private let chapterProgressText: String

    init(
        page: ReaderPage,
        theme: ReaderTheme,
        horizontalMargin: CGFloat,
        verticalMargin: CGFloat,
        layoutSignature: String,
        bookName: String,
        chapterProgressText: String
    ) {
        self.page = page
        self.pageIndex = page.pageIndex
        self.totalPages = page.totalPages
        self.layoutSignature = layoutSignature
        self.chapterTitle = page.chapterTitle
        self.textLength = page.attributedText.length
        self.theme = theme
        self.horizontalMargin = horizontalMargin
        self.verticalMargin = verticalMargin
        self.bookName = bookName
        self.chapterProgressText = chapterProgressText
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.uiBackgroundColor

        let secondaryColor = UIColor(hex: theme.secondaryTextHex).withAlphaComponent(0.72)

        let headerLabel = UILabel()
        headerLabel.text = page.pageIndex == 0 ? bookName : page.chapterTitle
        headerLabel.font = .preferredFont(forTextStyle: .caption1)
        headerLabel.textColor = secondaryColor
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        let textView = UITextView()
        textView.attributedText = page.attributedText
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = false
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.translatesAutoresizingMaskIntoConstraints = false

        let footerLeft = UILabel()
        footerLeft.text = chapterProgressText
        footerLeft.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        footerLeft.textColor = secondaryColor
        footerLeft.translatesAutoresizingMaskIntoConstraints = false

        let footerRight = UILabel()
        footerRight.text = "\(page.pageIndex + 1) / \(page.totalPages)"
        footerRight.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        footerRight.textColor = secondaryColor
        footerRight.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(headerLabel)
        view.addSubview(textView)
        view.addSubview(footerLeft)
        view.addSubview(footerRight)

        let safe = view.safeAreaLayoutGuide
        let topPad = max(6, verticalMargin * 0.5)
        let bodyTopPad = max(10, verticalMargin * 0.75)
        let bottomPad = max(6, verticalMargin * 0.5)

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: topPad),
            headerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalMargin),
            headerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalMargin),

            textView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: bodyTopPad),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalMargin),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalMargin),
            textView.bottomAnchor.constraint(equalTo: footerLeft.topAnchor, constant: -bodyTopPad),

            footerLeft.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalMargin),
            footerLeft.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -bottomPad),

            footerRight.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalMargin),
            footerRight.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -bottomPad)
        ])
    }
}
