//
//  ViewController.swift
//  NeonOcean_iOS
//

import UIKit
import ptools

@MainActor
final class ViewController: PTBaseViewController {
    private let statusLabel = UILabel()
    private let testButton = PTBaseButton(type: .custom)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let titleLabel = UILabel()
        titleLabel.text = "NeonOcean"
        titleLabel.font = .preferredFont(forTextStyle: .largeTitle)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center

        statusLabel.text = "PTools SwiftPM · Ready"
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0

        var configuration = UIButton.Configuration.filled()
        configuration.title = "Test PTools loading"
        testButton.configuration = configuration
        testButton.addTarget(self, action: #selector(runSmokeTest), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, statusLabel, testButton])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            testButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
    }

    @objc private func runSmokeTest() {
        statusLabel.text = "Testing PTools loading…"
        testButton.performAsync({
            try await Task.sleep(for: .milliseconds(800))
        }, completion: { [weak self] success in
            self?.statusLabel.text = success ? "PTools loading test completed" : "PTools loading test cancelled or failed"
        })
    }
}
