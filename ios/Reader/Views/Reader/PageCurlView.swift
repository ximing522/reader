import SwiftUI
import UIKit

/// 原生 UIPageViewController 翻页桥接（同时支持仿真翻页 `.pageCurl` 与左右平滑 `.scroll`）
struct ReaderPageViewController: UIViewControllerRepresentable {
    let pages: [ReaderPage]
    @Binding var currentPageIndex: Int
    let transitionStyle: UIPageViewController.TransitionStyle
    let theme: ReaderTheme
    let horizontalMargin: CGFloat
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
                || currentVC.themeId != theme.id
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
                bookName: parent.bookName,
                chapterProgressText: parent.chapterProgressText
            )
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController else { return nil }
            if vc.pageIndex > 0 {
                return self.viewController(at: vc.pageIndex - 1)
            }
            DispatchQueue.main.async {
                self.parent.onReachPreviousChapter()
            }
            return nil
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let vc = viewController as? SinglePageContentViewController else { return nil }
            if vc.pageIndex + 1 < parent.pages.count {
                return self.viewController(at: vc.pageIndex + 1)
            }
            DispatchQueue.main.async {
                self.parent.onReachNextChapter()
            }
            return nil
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed, let vc = pageViewController.viewControllers?.first as? SinglePageContentViewController else { return }
            DispatchQueue.main.async {
                self.parent.currentPageIndex = vc.pageIndex
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let loc = gesture.location(in: view)
            let width = view.bounds.width
            if loc.x < width * 0.30 {
                if parent.currentPageIndex > 0 {
                    parent.currentPageIndex -= 1
                } else {
                    parent.onReachPreviousChapter()
                }
            } else if loc.x > width * 0.70 {
                if parent.currentPageIndex + 1 < parent.pages.count {
                    parent.currentPageIndex += 1
                } else {
                    parent.onReachNextChapter()
                }
            } else {
                parent.onTapCenter()
            }
        }
    }
}

/// 单页渲染控制器（顶部章节小标题 + 中部精准排版正文 + 底部页码与阅读进度）
final class SinglePageContentViewController: UIViewController {
    let pageIndex: Int
    let totalPages: Int
    let themeId: String
    let chapterTitle: String
    let textLength: Int

    private let page: ReaderPage
    private let theme: ReaderTheme
    private let horizontalMargin: CGFloat
    private let bookName: String
    private let chapterProgressText: String

    init(page: ReaderPage, theme: ReaderTheme, horizontalMargin: CGFloat, bookName: String, chapterProgressText: String) {
        self.page = page
        self.pageIndex = page.pageIndex
        self.totalPages = page.totalPages
        self.themeId = theme.id
        self.chapterTitle = page.chapterTitle
        self.textLength = page.attributedText.length
        self.theme = theme
        self.horizontalMargin = horizontalMargin
        self.bookName = bookName
        self.chapterProgressText = chapterProgressText
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.uiBackgroundColor

        let secondaryColor = UIColor(hex: theme.secondaryTextHex).withAlphaComponent(0.75)

        let headerLabel = UILabel()
        headerLabel.text = page.pageIndex == 0 ? bookName : page.chapterTitle
        headerLabel.font = .systemFont(ofSize: 12, weight: .regular)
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
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            headerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalMargin),
            headerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalMargin),

            textView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 12),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalMargin),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalMargin),
            textView.bottomAnchor.constraint(equalTo: footerLeft.topAnchor, constant: -10),

            footerLeft.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalMargin),
            footerLeft.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -6),

            footerRight.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalMargin),
            footerRight.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -6)
        ])
    }
}
