import ComponentsKit
import FloatingPanel
import SnapshotTesting
import UIKit
import XCTest

final class TransferPanelTests: XCTestCase {
    @MainActor
    func testLight() throws {
        try checkPanel(style: .light, name: "transfer-light")
    }

    @MainActor
    func testDark() throws {
        try checkPanel(style: .dark, name: "transfer-dark")
    }

    @MainActor
    private func checkPanel(style: UIUserInterfaceStyle, name: String) throws {
        let host = UIViewController()
        host.overrideUserInterfaceStyle = style
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        host.view.backgroundColor = .systemGroupedBackground

        let content = UIViewController()
        content.view.backgroundColor = .systemBackground
        var model = ButtonVM()
        model.title = "Перевести 1 250 Stars"
        let button = UKButton(model: model)
        button.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: content.view.topAnchor, constant: 40),
            button.leadingAnchor.constraint(equalTo: content.view.leadingAnchor, constant: 20),
            button.trailingAnchor.constraint(equalTo: content.view.trailingAnchor, constant: -20),
            button.heightAnchor.constraint(equalToConstant: 52),
        ])

        let panel = FloatingPanelController()
        panel.set(contentViewController: content)
        panel.addPanel(toParent: host, animated: false)
        panel.move(to: .half, animated: false)
        host.view.layoutIfNeeded()

        let strategy = Snapshotting<UIViewController, UIImage>.image(
            size: host.view.bounds.size, traits: UITraitCollection(userInterfaceStyle: style)
        )
        let rendered = XCTestExpectation(description: name)
        var result: UIImage?
        strategy.snapshot(host).run { image in
            result = image
            rendered.fulfill()
        }
        wait(for: [rendered], timeout: 5)
        let image = try XCTUnwrap(result)
        let attachment = XCTAttachment(data: try XCTUnwrap(image.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = name + ".png"
        attachment.lifetime = .keepAlways
        add(attachment)

        // The Bazel test bundle is read-only. Export candidates through XCTest for manual review.
        guard let url = Bundle(for: TransferPanelTests.self).url(forResource: name, withExtension: "png") else {
            throw XCTSkip("Review the attached PNG and add it to ios/ci/Snapshots/References/ before comparing.")
        }
        let baseline = try XCTUnwrap(UIImage(data: Data(contentsOf: url), scale: image.scale))
        if let (message, _) = strategy.diffing.diffV2(baseline, image) {
            XCTFail(message)
        }
    }
}
