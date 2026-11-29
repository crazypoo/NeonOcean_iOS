import UIKit
import PToolsTheme
import ptools
import PToolsConstraintLayout
import PToolsContentState
import PooToolsHud

@MainActor
enum NOComponents {
    static func label(_ text: String, style: UIFont.TextStyle = .body, secondary: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = NOTheme.font(style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = NOTheme.color(secondary ? .textSecondary : .textPrimary)
        label.numberOfLines = 0
        return label
    }

    static func icon(_ name: String, color: UIColor? = nil) -> UIImage {
        (UIImage(systemName: name) ?? UIImage(systemName: "circle") ?? UIImage())
            .withTintColor(color ?? NOTheme.color(.accent), renderingMode: .alwaysOriginal)
    }

    static func button(_ title: String, symbol: String? = nil, action: @escaping @MainActor () -> Void) -> PTBaseButton {
        let button = PTBaseButton(type: .custom)
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = NOTheme.color(.accent)
        config.baseForegroundColor = NOTheme.color(.backgroundPrimary)
        config.cornerStyle = .medium
        config.contentInsets = .init(top: 12, leading: 16, bottom: 12, trailing: 16)
        if let symbol { config.image = UIImage(systemName: symbol); config.imagePadding = 8 }
        button.configuration = config
        button.accessibilityLabel = title
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    static func card(_ views: [UIView]) -> UIView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = 12
        let card = UIView()
        card.backgroundColor = NOTheme.color(.surface)
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.addSubview(stack)
        stack.ptLayout.makeConstraints { make in make.edges.equalToSuperview().inset(16) }
        return card
    }

    static func row(title: String, detail: String, symbol: String, image: UIImage? = nil, action: @escaping @MainActor () -> Void) -> UIView {
        let button = UIButton(type: .system)
        var config = UIButton.Configuration.plain()
        config.title = title
        config.subtitle = detail
        config.image = image ?? UIImage(systemName: symbol)
        config.imagePadding = 12
        config.titleAlignment = .leading
        config.baseForegroundColor = NOTheme.color(.textPrimary)
        config.contentInsets = .init(top: 14, leading: 14, bottom: 14, trailing: 14)
        button.configuration = config
        button.accessibilityLabel = title
        button.accessibilityHint = detail
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    static func status(_ state: PTContentStateDisplay, retry: (@MainActor () -> Void)? = nil) -> UIView {
        let title: String
        let message: String?
        let symbol: String
        switch state {
        case .idle:
            title = NOL10n.text("state.disconnected"); message = NOL10n.text("state.connectFirst"); symbol = "antenna.radiowaves.left.and.right.slash"
        case .loading:
            title = NOL10n.text("state.loading"); message = nil; symbol = "hourglass"
        case .content:
            title = NOL10n.text("state.ready"); message = nil; symbol = "checkmark.circle"
        case .empty(let empty):
            title = empty.title; message = empty.message; symbol = "tray"
        case .error(let error):
            title = NOL10n.text("state.error"); message = error.message; symbol = "exclamationmark.triangle"
        case .offline:
            title = NOL10n.text("state.disconnected"); message = NOL10n.text("state.connectFirst"); symbol = "antenna.radiowaves.left.and.right.slash"
        }
        let image = UIImageView(image: icon(symbol))
        image.contentMode = .scaleAspectFit
        image.heightAnchor.constraint(equalToConstant: 36).isActive = true
        image.isAccessibilityElement = false
        var views: [UIView] = [image, label(title, style: .headline)]
        if let message { views.append(label(message, secondary: true)) }
        if case .loading = state {
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.color = NOTheme.color(.accent)
            indicator.startAnimating()
            views.append(indicator)
        }
        if let retry {
            views.append(button(NOL10n.text("state.retry"), action: retry))
        }
        return card(views)
    }

    /// Host-scoped HUD; no global active-window lookup.
    static func showLoading(in host: UIView, title: String) -> PTProgressHUD {
        let hud = PTProgressHUD.show(addedTo: host, animated: !UIAccessibility.isReduceMotionEnabled)
        hud.title = title
        hud.indicatorColor = NOTheme.color(.accent)
        return hud
    }

    static func alert(from controller: UIViewController, title: String, message: String) {
        guard controller.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NOL10n.text("common.ok"), style: .default))
        controller.present(alert, animated: true)
    }

    static func sheet(from controller: UIViewController, content: UIViewController) {
        guard controller.presentedViewController == nil else { return }
        content.modalPresentationStyle = .pageSheet
        if let sheet = content.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        controller.present(content, animated: true)
    }
}
