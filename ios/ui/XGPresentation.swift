import UIKit

func xgButton(_ title: String, _ target: AnyObject, _ selector: Selector, symbol: String? = nil) -> UIButton {
    let b = UIButton(type: .system)
    b.setTitle(title, for: .normal)
    b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
    b.titleLabel?.adjustsFontSizeToFitWidth = true
    if let symbol { b.setImage(UIImage(systemName: symbol), for: .normal) }
    b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    b.layer.cornerRadius = 22
    b.addTarget(target, action: selector, for: .touchUpInside)
    return b
}

extension UIViewController {
    func xgMessage(_ title: String, _ message: String? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }
    func xgChoose(_ title: String, source: UIView, _ actions: [(String, () -> Void)]) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for (text, run) in actions { alert.addAction(UIAlertAction(title: text, style: .default) { _ in run() }) }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        alert.popoverPresentationController?.sourceView = source
        alert.popoverPresentationController?.sourceRect = source.bounds
        present(alert, animated: true)
    }
}
