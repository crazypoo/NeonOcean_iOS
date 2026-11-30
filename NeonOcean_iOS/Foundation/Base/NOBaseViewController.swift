import UIKit
import PToolsTheme
import ptools

@MainActor
class NOBaseViewController: PTBaseViewController {
    let contentStack = UIStackView()
    private let scroll = UIScrollView()
    private var scrollBottom: NSLayoutConstraint?
    
    open override func preferredNavigationBarStyle() -> PTNavigationBarStyle {
        return .solid(.clear)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PTGCDManager.shared.delayOnMain(time: 0.2) {
            self.changeStatusBar(type: .Dark)
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = NOTheme.color(.backgroundPrimary)
        view.tintColor = NOTheme.color(.accent)
        contentStack.axis = .vertical
        contentStack.spacing = 16
        view.addSubview(scroll)
        scroll.addSubview(contentStack)
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
        ])
        // A hidden tab bar can leave UIKit's cached bottom safe area behind.
        // Own the bottom constraint independently; keep the top/side safe areas.
        let bottom = scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        bottom.isActive = true
        scrollBottom = bottom
        updateContentBottom()
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        let preferredWidth = contentStack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            contentStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            contentStack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            contentStack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(NOAppConfig.contentMaxWidth)),
            preferredWidth,
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateContentBottom()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateContentBottom()
    }

    private func updateContentBottom() {
        guard let scrollBottom else { return }
        var inset = view.safeAreaInsets.bottom
        if let nav = navigationController, let tabs = nav.tabBarController as? NOTabBarController,
           let window = view.window {
            // Measure the real window safe edge in this controller's coordinates.
            // No fixed home-indicator or tab-bar heights, including iPad/rotation.
            let safe = view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window)
            let physicalBottom = max(0, min(view.bounds.height, view.bounds.maxY - safe.maxY))
            if nav.viewControllers.first !== self {
                inset = physicalBottom
            } else {
                // The custom overlay does not necessarily participate in UIKit's
                // safe area. Reserve its actual visible footprint on tab roots.
                inset = max(inset, physicalBottom)
                let bar = tabs.ptCustomBar
                if !bar.isHidden, bar.alpha > 0.01, bar.window === window {
                    let rect = view.convert(bar.bounds, from: bar)
                    if rect.intersects(view.bounds) {
                        inset = max(inset, min(view.bounds.height, view.bounds.maxY - rect.minY))
                    }
                }
            }
        }
        let constant = -max(0, inset)
        if abs(scrollBottom.constant - constant) > 0.5 { scrollBottom.constant = constant }
    }

    func titleSet(_ text: String) {
        pt_Title = text
    }

    func add(_ view: UIView) { contentStack.addArrangedSubview(view) }
    func heading(_ title: String, detail: String? = nil) {
        let label = NOComponents.label(title, style: .largeTitle)
        label.accessibilityTraits.insert(.header)
        add(label)
        if let detail { add(NOComponents.label(detail, secondary: true)) }
    }
}

@MainActor
final class NONavigationController: PTBaseNavControl {
    // Set both UIKit and PTools visibility before willShow starts, rather than
    // waiting for prepareDefaultNavigationBarItem during the transition.
    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        let pushed = !viewControllers.isEmpty
        viewController.hidesBottomBarWhenPushed = pushed
        viewController.pt_prefersTabBarHidden = pushed
        super.pushViewController(viewController, animated: animated)
    }

    override func setViewControllers(_ viewControllers: [UIViewController], animated: Bool) {
        for (index, controller) in viewControllers.enumerated() {
            controller.hidesBottomBarWhenPushed = index > 0
            controller.pt_prefersTabBarHidden = index > 0
        }
        super.setViewControllers(viewControllers, animated: animated)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        adaptiveBarPresentationPolicy = .legacyClassic
        view.tintColor = NOTheme.color(.accent)
        PTBaseNavControl.globalNavControl(nav: self, textColor: NOTheme.color(.textPrimary), navColor: NOTheme.color(.backgroundPrimary))
    }
}
