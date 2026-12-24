import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext

func sgCollectiblesController(context: AccountContext) -> UIViewController {
    return UINavigationController(rootViewController: SGCollectiblesController(context: context))
}

final class SGCollectiblesController: UITableViewController {
    private let context: AccountContext
    private let ru: Bool
    private let request = MetaDisposable()
    private var items: [WalletNftItem] = []
    private var nextOffset: String?
    private var transferKeys: [String: String] = [:]
    private var loading = false

    init(context: AccountContext) {
        self.context = context
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { return nil }

    deinit { self.request.dispose() }

    private func tr(_ russian: String, _ english: String) -> String { return self.ru ? russian : english }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.title = self.tr("Коллекционные NFT", "Collectibles")
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(self.close))
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(self.reload))
        self.reload()
    }

    @objc private func close() { self.dismiss(animated: true) }
    @objc private func reload() { self.load(offset: "") }

    private func load(offset: String) {
        guard !self.loading else { return }
        self.loading = true
        self.request.set((self.context.engine.wallet.getNfts(offset: offset)
        |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.generic))
        |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self else { return }
            if offset.isEmpty { self.items.removeAll() }
            let seen = Set(self.items.map { $0.address })
            self.items.append(contentsOf: page.items.filter { !seen.contains($0.address) })
            self.nextOffset = page.nextOffset.flatMap { $0.isEmpty || $0 == offset ? nil : $0 }
            self.loading = false
            self.tableView.reloadData()
        }, error: { [weak self] _ in
            guard let self else { return }
            self.loading = false
            self.notice(self.tr("Не удалось загрузить NFT.", "Could not load collectibles."))
        }))
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.items.count + (self.nextOffset == nil ? 0 : 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        if indexPath.row < self.items.count {
            let item = self.items[indexPath.row]
            cell.textLabel?.text = item.name ?? item.address
            cell.detailTextLabel?.text = item.description ?? item.address
            if let gift = item.gift {
                cell.imageView?.image = UIGraphicsImageRenderer(size: CGSize(width: 48,height: 48)).image { _ in }
                cell.imageView?.addSubview(XGGiftIcon(context: context,gift: .unique(gift),side: 48))
            } else { cell.imageView?.image = UIImage(systemName: "diamond") }
        } else {
            cell.textLabel?.text = self.tr("Загрузить ещё", "Load More")
        }
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !self.loading else { return }
        if indexPath.row == self.items.count, let nextOffset = self.nextOffset {
            self.load(offset: nextOffset)
        } else if indexPath.row < self.items.count {
            self.open(self.items[indexPath.row])
        }
    }

    private func open(_ item: WalletNftItem) {
        let alert = UIAlertController(title: item.name, message: item.address, preferredStyle: .alert)
        if let gift = item.gift {
            alert.addAction(UIAlertAction(title: self.tr("Открыть подарок", "Open Gift"), style: .default) { [weak self] _ in
                guard let self else { return }
                let controller = self.context.sharedContext.makeGiftViewScreen(context: self.context, gift: gift, shareStory: nil, openChatTheme: nil, dismissed: nil)
                self.present(controller, animated: true)
            })
        }
        alert.addAction(UIAlertAction(title: self.tr("Скопировать адрес NFT", "Copy NFT Address"), style: .default) { _ in
            UIPasteboard.general.string = item.address
        })
        alert.addAction(UIAlertAction(title: self.tr("Передать пользователю", "Send to User"), style: .default) { [weak self] _ in self?.pickUser(item) })
        alert.addAction(UIAlertAction(title: self.tr("Отправить на адрес", "Send to Address"), style: .default) { [weak self] _ in self?.pickAddress(item) })
        alert.addAction(UIAlertAction(title: self.tr("Закрыть", "Close"), style: .cancel))
        self.present(alert, animated: true)
    }

    private func pickUser(_ item: WalletNftItem) {
        let picker = self.context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(context: self.context, title: { strings in
            return strings.baseLanguageCode.hasPrefix("ru") ? "Кому" : "Recipient"
        }))
        self.present(picker, animated: true)
        let _ = (picker.result |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, let (choices, _, _, _, _, _) = result, let first = choices.first,
                  case let .peer(peer, _, _) = first, case let .user(user) = peer, user.botInfo == nil,
                  peer.id != self.context.account.peerId else { return }
            Queue.mainQueue().after(0.35) { [weak self] in
                self?.confirm(item, receiver: peer.debugDisplayTitle, target: .user(peer.id), keyPart: "\(peer.id.id._internalGetInt64Value())")
            }
        })
    }

    private func pickAddress(_ item: WalletNftItem) {
        let alert = UIAlertController(title: self.tr("Адрес TON-кошелька", "TON Wallet Address"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "UQ…"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: self.tr("Далее", "Next"), style: .default) { [weak self, weak alert] _ in
            guard let self, let address = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !address.isEmpty, address.utf8.count <= 128 else { return }
            self.confirm(item, receiver: address, target: .address(address), keyPart: address)
        })
        alert.addAction(UIAlertAction(title: self.tr("Отмена", "Cancel"), style: .cancel))
        self.present(alert, animated: true)
    }

    private func confirm(_ item: WalletNftItem, receiver: String, target: SGNftRecipient, keyPart: String) {
        let alert = UIAlertController(title: self.tr("Передать NFT?", "Transfer NFT?"), message: "\(item.name ?? item.address)\n\(receiver)", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: self.tr("Передать", "Transfer"), style: .default) { [weak self] _ in
            guard let self, !self.loading else { return }
            let identifier = item.address + "|" + keyPart
            let key = self.transferKeys[identifier] ?? UUID().uuidString.lowercased()
            self.transferKeys[identifier] = key
            self.loading = true
            self.request.set((sgTransferNft(account: self.context.account, address: item.address, recipient: target, requestKey: key)
            |> deliverOnMainQueue).start(next: { [weak self] captured in
                guard let self else { return }
                self.loading = false
                if captured {
                    self.transferKeys.removeValue(forKey: identifier)
                    self.reload()
                    self.notice(self.tr("Передача принята.", "Transfer accepted."))
                } else {
                    self.notice(self.tr("Передача не принята.", "Transfer was not accepted."))
                }
            }, error: { [weak self] error in
                self?.loading = false
                self?.notice(error.code)
            }))
        })
        alert.addAction(UIAlertAction(title: self.tr("Отмена", "Cancel"), style: .cancel))
        self.present(alert, animated: true)
    }

    private func notice(_ text: String) {
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        self.present(alert, animated: true)
    }
}
