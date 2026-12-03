import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext

func sgDomainsController(context: AccountContext) -> UIViewController {
    return UINavigationController(rootViewController: SGDomainsController(context: context))
}

private final class SGDomainsController: UITableViewController {
    private enum Row {
        case search
        case domain(SGDomainRecord)
        case listing(SGDomainSaleListing)
        case more
        case empty
    }

    private let context: AccountContext
    private let domains: SGDomains
    private let ru: Bool
    private let request = MetaDisposable()
    private var rows: [Row] = []
    private var owned: [SGDomainRecord] = []
    private var listings: [SGDomainSaleListing] = []
    private var ownListings: [SGDomainSaleListing] = []
    private var market: SGDomainSaleMarket?
    private var pendingBuyKeys: [String: String] = [:]
    private var busy = false
    private var showsMarket = false

    init(context: AccountContext) {
        self.context = context
        self.domains = SGDomains(account: context.account)
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { return nil }

    deinit { self.request.dispose() }

    private func tr(_ russian: String, _ english: String) -> String { return self.ru ? russian : english }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.title = self.tr("Домены .ton", ".ton Domains")
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(self.close))
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(self.reload))
        let tabs = UISegmentedControl(items: [self.tr("Мои домены", "My Domains"), self.tr("Маркет", "Market")])
        tabs.selectedSegmentIndex = 0
        tabs.addTarget(self, action: #selector(self.tabChanged(_:)), for: .valueChanged)
        self.navigationItem.titleView = tabs
        self.rebuild()
        self.reload()
    }

    @objc private func close() { self.dismiss(animated: true) }

    @objc private func tabChanged(_ tabs: UISegmentedControl) {
        if self.busy {
            tabs.selectedSegmentIndex = self.showsMarket ? 1 : 0
            return
        }
        self.showsMarket = tabs.selectedSegmentIndex == 1
        self.rebuild()
        self.reload()
    }

    @objc private func reload() {
        if self.showsMarket {
            self.loadMarket(more: false)
        } else {
            self.run(combineLatest(self.domains.owned(), self.domains.market(offset: 0, ownOnly: true))) { [weak self] domains, market in
                self?.owned = domains
                self?.ownListings = market.listings
                self?.market = market
                self?.rebuild()
            }
        }
    }

    private func loadMarket(more: Bool) {
        let offset = more ? Int32(clamping: self.listings.count) : 0
        self.run(self.domains.market(offset: offset, ownOnly: false)) { [weak self] market in
            guard let self else { return }
            self.market = market
            if more {
                let seen = Set(self.listings.map { $0.name })
                self.listings.append(contentsOf: market.listings.filter { !seen.contains($0.name) })
            } else {
                self.listings = market.listings
            }
            self.rebuild()
        }
    }

    private func rebuild() {
        if self.showsMarket {
            self.rows = [.search] + self.listings.map(Row.listing)
            if let market, self.listings.count < Int(market.count) {
                self.rows.append(.more)
            }
        } else {
            self.rows = [.search] + self.owned.map(Row.domain)
        }
        if self.rows.count == 1 {
            self.rows.append(.empty)
        }
        self.tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return self.rows.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        switch self.rows[indexPath.row] {
        case .search:
            cell.textLabel?.text = self.tr("Найти домен", "Find a Domain")
            cell.imageView?.image = UIImage(systemName: "magnifyingglass")
        case let .domain(domain):
            cell.textLabel?.text = domain.name
            cell.detailTextLabel?.text = domain.primary
                ? self.tr("Основной домен", "Primary Domain")
                : (domain.minted ? domain.wallet : self.tr("Выпуск в процессе", "Minting"))
        case let .listing(listing):
            cell.textLabel?.text = listing.name
            cell.detailTextLabel?.text = "\(sgFormatGram(listing.price)) GRAM"
        case .more:
            cell.textLabel?.text = self.tr("Загрузить ещё", "Load More")
        case .empty:
            cell.textLabel?.text = self.tr("Доменов пока нет", "No Domains Yet")
            cell.selectionStyle = .none
        }
        if cell.selectionStyle != .none { cell.accessoryType = .disclosureIndicator }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !self.busy else { return }
        switch self.rows[indexPath.row] {
        case .search: self.openSearch()
        case let .domain(domain): self.openDomain(domain)
        case let .listing(listing): self.openListing(listing)
        case .more: self.loadMarket(more: true)
        case .empty: break
        }
    }

    private func openSearch() {
        self.prompt(title: self.tr("Найти домен", "Find a Domain"), placeholder: "name.ton") { [weak self] text in
            guard let self else { return }
            guard let name = sgNormalizeDomainName(text) else {
                self.notice(self.tr("Введите от 1 до 32 символов латиницей, цифрами или подчёркиванием.", "Enter 1 to 32 ASCII letters, digits, or underscores."))
                return
            }
            self.run(self.domains.search(name)) { [weak self] result in
                guard let self else { return }
                if let listing = result.listing {
                    self.openListing(listing)
                } else if result.available, result.price > 0 {
                    self.confirmBuy(result.name, price: result.price, listed: false)
                } else {
                    self.run(self.domains.resolve(name)) { [weak self] address in
                        guard let self else { return }
                        let alert = UIAlertController(title: result.name, message: address, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: self.tr("Скопировать адрес", "Copy Address"), style: .default) { _ in
                            UIPasteboard.general.string = address
                        })
                        alert.addAction(UIAlertAction(title: self.tr("Готово", "Done"), style: .cancel))
                        self.present(alert, animated: true)
                    }
                }
            }
        }
    }

    private func openListing(_ listing: SGDomainSaleListing) {
        let ownId = self.context.account.peerId.id._internalGetInt64Value()
        if listing.sellerId == ownId {
            self.cancelSale(listing.name)
        } else {
            self.confirmBuy(listing.name, price: listing.price, listed: true)
        }
    }

    private func confirmBuy(_ name: String, price: Int64, listed: Bool) {
        let alert = UIAlertController(title: name, message: "\(sgFormatGram(price)) GRAM", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: self.tr("Купить", "Buy"), style: .default) { [weak self] _ in
            guard let self else { return }
            let identifier = "\(name)|\(price)|\(listed)"
            let key = self.pendingBuyKeys[identifier] ?? UUID().uuidString.lowercased()
            self.pendingBuyKeys[identifier] = key
            self.run(self.domains.buy(name, price: price, listed: listed, requestKey: key)) { [weak self] domain in
                guard let self else { return }
                self.pendingBuyKeys.removeValue(forKey: identifier)
                self.reload()
                self.notice(self.tr("Покупка \(domain.name) принята.", "Purchase of \(domain.name) accepted."))
            }
        })
        alert.addAction(UIAlertAction(title: self.tr("Отмена", "Cancel"), style: .cancel))
        self.present(alert, animated: true)
    }

    private func openDomain(_ domain: SGDomainRecord) {
        let alert = UIAlertController(title: domain.name, message: domain.wallet, preferredStyle: .alert)
        if domain.minted {
            if !domain.primary {
                alert.addAction(UIAlertAction(title: self.tr("Сделать основным", "Make Primary"), style: .default) { [weak self] _ in
                    guard let self else { return }
                    self.run(self.domains.makePrimary(domain.name)) { [weak self] success in self?.finish(success) }
                })
            }
            alert.addAction(UIAlertAction(title: self.tr("Изменить адрес", "Change Wallet Address"), style: .default) { [weak self] _ in
                guard let self else { return }
                self.prompt(title: self.tr("Адрес кошелька", "Wallet Address"), placeholder: domain.owner, initial: domain.wallet == domain.owner ? nil : domain.wallet) { [weak self] text in
                    guard let self else { return }
                    let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.run(self.domains.setWallet(domain.name, address: address.isEmpty ? nil : address)) { [weak self] _ in self?.reload() }
                }
            })
            if self.ownListings.contains(where: { $0.name == domain.name }) {
                alert.addAction(UIAlertAction(title: self.tr("Снять с продажи", "Cancel Sale"), style: .destructive) { [weak self] _ in self?.cancelSale(domain.name) })
            } else {
                alert.addAction(UIAlertAction(title: self.tr("Выставить на продажу", "List for Sale"), style: .default) { [weak self] _ in self?.list(domain.name) })
            }
        }
        if !domain.item.isEmpty {
            alert.addAction(UIAlertAction(title: self.tr("Скопировать адрес NFT", "Copy NFT Address"), style: .default) { _ in UIPasteboard.general.string = domain.item })
        }
        alert.addAction(UIAlertAction(title: self.tr("Закрыть", "Close"), style: .cancel))
        self.present(alert, animated: true)
    }

    private func list(_ name: String) {
        let suffix = self.market.map { " · \($0.feePercent)%" } ?? ""
        self.prompt(title: self.tr("Цена в GRAM", "Price in GRAM") + suffix, placeholder: "10", keyboard: .decimalPad) { [weak self] text in
            guard let self else { return }
            guard let price = sgParseGram(text), price > 0 else {
                self.notice(self.tr("Введите корректную цену.", "Enter a valid price."))
                return
            }
            if let market = self.market, !(market.minPrice ... max(market.minPrice, market.maxPrice)).contains(price) {
                self.notice("\(sgFormatGram(market.minPrice)) – \(sgFormatGram(market.maxPrice)) GRAM")
                return
            }
            self.run(self.domains.list(name, price: price)) { [weak self] _ in self?.reload() }
        }
    }

    private func cancelSale(_ name: String) {
        let alert = UIAlertController(title: name, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: self.tr("Снять с продажи", "Cancel Sale"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.run(self.domains.cancel(name)) { [weak self] success in self?.finish(success) }
        })
        alert.addAction(UIAlertAction(title: self.tr("Назад", "Back"), style: .cancel))
        self.present(alert, animated: true)
    }

    private func finish(_ success: Bool) {
        if success { self.reload() }
        else { self.notice(self.tr("Изменение не сохранено.", "The change was not saved.")) }
    }

    private func prompt(title: String, placeholder: String, initial: String? = nil, keyboard: UIKeyboardType = .asciiCapable, apply: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = initial
            field.placeholder = placeholder
            field.keyboardType = keyboard
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: self.tr("Отмена", "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: self.tr("Продолжить", "Continue"), style: .default) { [weak alert] _ in
            apply(alert?.textFields?.first?.text ?? "")
        })
        self.present(alert, animated: true)
    }

    private func run<T>(_ signal: Signal<T, SGMoneyError>, next: @escaping (T) -> Void) {
        guard !self.busy else { return }
        self.busy = true
        self.navigationItem.rightBarButtonItem?.isEnabled = false
        self.request.set((signal |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.navigationItem.rightBarButtonItem?.isEnabled = true
            next(result)
        }, error: { [weak self] error in
            guard let self else { return }
            self.busy = false
            self.navigationItem.rightBarButtonItem?.isEnabled = true
            self.notice(error.code)
        }))
    }

    private func notice(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        self.present(alert, animated: true)
    }
}
