import UIKit
import PToolsTheme
import ptools
import PToolsConstraintLayout

@MainActor
class NOBaseViewController: PTBaseViewController {
    let contentStack = UIStackView()
    private let scroll = UIScrollView()
    
    open override func preferredNavigationBarStyle() -> PTNavigationBarStyle {
        return .solid(.clear)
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
        scroll.ptLayout.makeConstraints { make in
            make.edges.equalTo(view.safeAreaLayoutGuide)
        }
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
    override func viewDidLoad() {
        super.viewDidLoad()
        adaptiveBarPresentationPolicy = .legacyClassic
        view.tintColor = NOTheme.color(.accent)
        PTBaseNavControl.globalNavControl(nav: self, textColor: NOTheme.color(.textPrimary), navColor: NOTheme.color(.backgroundPrimary))
    }
}
