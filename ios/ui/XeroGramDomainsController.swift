import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext

func sgDomainsController(context: AccountContext) -> UIViewController {
    return UINavigationController(rootViewController: SGDomainsController(context: context))
}

private final class SGDomainsController: UITableViewController {
    private enum Row {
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
    private var sortIndex = 0
    private let sortKeys = ["date", "price_asc", "price_desc", "name"]
    private let search = UISearchTextField()
    private let hero = UILabel()
    private let sorting = UISegmentedControl()
    private let marketRequest = MetaDisposable()
    private var loadingMarket = false
    private var marketError = false

    init(context: AccountContext) {
        self.context = context
        self.domains = SGDomains(account: context.account)
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { return nil }

    deinit { self.request.dispose(); marketRequest.dispose() }

    private func tr(_ russian: String, _ english: String) -> String { return self.ru ? russian : english }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.title = self.tr("Домены .ton", ".ton Domains")
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(self.close))
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(self.reload))
        let banner = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 306))
        let tile = UIView()
        tile.backgroundColor = UIColor(red: 0.94, green: 0.28, blue: 0.13, alpha: 1)
        tile.layer.cornerRadius = 21
        let logo = UIImageView(image: UIImage(bundleImageName: "Wallet/XGDomain")?.withRenderingMode(.alwaysOriginal))
        logo.contentMode = .scaleAspectFit
        logo.tintColor = .white
        logo.frame = CGRect(x: 45, y: 18, width: 48, height: 48)
        tile.addSubview(logo)
        hero.font = .systemFont(ofSize: 16, weight: .semibold)
        hero.textColor = tile.backgroundColor
        hero.backgroundColor = .white
        hero.layer.cornerRadius = 14
        hero.clipsToBounds = true
        hero.textAlignment = .center
        hero.adjustsFontSizeToFitWidth = true
        hero.minimumScaleFactor = 0.5
        hero.frame = CGRect(x: 10, y: 74, width: 118, height: 28)
        tile.addSubview(hero)
        let brand = UILabel(frame: CGRect(x: 0,y: 106,width: 138,height: 18))
        brand.textAlignment = .center
        brand.textColor = UIColor.white.withAlphaComponent(0.8)
        brand.font = .systemFont(ofSize: 10)
        brand.text = ".ton · XeroGram"
        tile.addSubview(brand)
        let detail = UILabel()
        detail.text = tr("Короткое имя вместо адреса кошелька. Оплата один раз в GRAM.", "A short name for your wallet address. Pay once in GRAM.")
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        detail.textAlignment = .center
        search.placeholder = tr("имя.ton","name.ton")
        search.autocapitalizationType = .none
        search.autocorrectionType = .no
        search.returnKeyType = .search
        search.addTarget(self,action: #selector(searchChanged),for: .editingChanged)
        search.addTarget(self,action: #selector(openSearch),for: .editingDidEndOnExit)
        searchChanged()
        let hint = UILabel()
        hint.text = tr("Латинские буквы, цифры и _ · до 32 символов","Latin letters, digits and _ · up to 32 characters")
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = .secondaryLabel
        hint.adjustsFontSizeToFitWidth = true
        hint.textAlignment = .center
        for v in [tile,detail,search,hint] {
            banner.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
            v.centerXAnchor.constraint(equalTo: banner.centerXAnchor).isActive = true
            if v !== tile { v.widthAnchor.constraint(equalTo: banner.widthAnchor,constant: -44).isActive = true }
        }
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 138),tile.heightAnchor.constraint(equalToConstant: 138),
            tile.topAnchor.constraint(equalTo: banner.topAnchor,constant: 10),
            detail.topAnchor.constraint(equalTo: tile.bottomAnchor,constant: 10),
            detail.heightAnchor.constraint(equalToConstant: 66),
            search.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 8),
            search.heightAnchor.constraint(equalToConstant: 44),
            hint.topAnchor.constraint(equalTo: search.bottomAnchor,constant: 10)
        ])
        tableView.tableHeaderView = banner
        tableView.keyboardDismissMode = .onDrag
        for (i,title) in [tr("Новые","New"),tr("Дешевле","Lowest"),tr("Дороже","Highest"),tr("Имя","Name")].enumerated() {
            sorting.insertSegment(withTitle: title,at: i,animated: false)
        }
        sorting.selectedSegmentIndex = 0
        sorting.addTarget(self,action: #selector(sortChanged),for: .valueChanged)
        reload()
    }
    @objc private func close() { self.dismiss(animated: true) }
    @objc private func searchChanged() {
        hero.text = (sgNormalizeDomainName(search.text ?? "") ?? tr("имя","name")) + ".ton"
    }
    @objc private func sortChanged() {
        sortIndex = sorting.selectedSegmentIndex
        loadMarket(more: false)
    }
    @objc private func reload() {
        guard !busy else { return }
        self.run(combineLatest(self.domains.owned(), self.domains.market(offset: 0, ownOnly: true))) { [weak self] domains, market in
            self?.owned = domains
            self?.ownListings = market.listings
            self?.tableView.reloadData()
        }
        loadMarket(more: false)
    }
    private func loadMarket(more: Bool) {
        if more && loadingMarket { return }
        if !more { listings.removeAll(); market = nil }
        let offset = Int32(clamping: listings.count)
        let sort = sortIndex
        loadingMarket = true
        marketError = false
        rebuild()
        marketRequest.set((domains.market(offset: offset, ownOnly: false, sort: sortKeys[sort]) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.sortIndex == sort else { return }
            self.loadingMarket = false
            self.market = result
            var seen = Set(self.listings.map { $0.name })
            self.listings.append(contentsOf: result.listings.filter { seen.insert($0.name).inserted })
            if self.listings.count == Int(offset) { self.market = nil }
            self.rebuild()
        }, error: { [weak self] _ in
            self?.loadingMarket = false
            self?.marketError = true
            self?.rebuild()
        }))
    }
    private func rebuild() {
        rows = listings.map(Row.listing)
        if let market, listings.count < Int(market.count) { rows.append(.more) }
        if rows.isEmpty { rows = [.empty] }
        tableView.reloadData()
    }
    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? max(1,owned.count) : rows.count
    }
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { section == 0 ? 44 : 84 }
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let v = UIView()
        let label = UILabel(frame: CGRect(x: 20,y: 6,width: 260,height: 30))
        label.textColor = .secondaryLabel
        label.text = section == 0 ? tr("Мои домены","My Domains") : tr("Продаются","For Sale")
        v.addSubview(label)
        if section == 1 {
            sorting.removeFromSuperview()
            sorting.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(sorting)
            NSLayoutConstraint.activate([
                sorting.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                sorting.trailingAnchor.constraint(equalTo: v.trailingAnchor),
                sorting.topAnchor.constraint(equalTo: v.topAnchor, constant: 42),
                sorting.heightAnchor.constraint(equalToConstant: 34)
            ])
        }
        return v
    }
    private func row(_ index: IndexPath) -> Row {
        if index.section == 0 { return owned.isEmpty ? .empty : .domain(owned[index.row]) }
        return rows[index.row]
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        switch row(indexPath) {
        case let .domain(domain):
            cell.textLabel?.text = (sgNormalizeDomainName(domain.name) ?? domain.name) + ".ton"
            cell.detailTextLabel?.text = domain.primary
                ? self.tr("Основной домен", "Primary Domain")
                : (domain.minted ? domain.wallet : self.tr("Выпуск в процессе", "Minting"))
        case let .listing(listing):
            cell.textLabel?.text = (sgNormalizeDomainName(listing.name) ?? listing.name) + ".ton"
            cell.detailTextLabel?.text = "\(sgFormatGram(listing.price)) GRAM"
        case .more:
            cell.textLabel?.text = self.tr("Загрузить ещё", "Load More")
        case .empty:
            cell.textLabel?.text = indexPath.section == 0 ? tr("Доменов пока нет", "No Domains Yet") :
                (marketError ? tr("Не удалось загрузить","Could not load") : loadingMarket ? "…" : tr("Пока ничего не продаётся","No domains for sale"))
            cell.selectionStyle = .none
        }
        if cell.selectionStyle != .none { cell.accessoryType = .disclosureIndicator }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !self.busy else { return }
        switch row(indexPath) {
        case let .domain(domain): self.openDomain(domain)
        case let .listing(listing): self.openListing(listing)
        case .more: self.loadMarket(more: true)
        case .empty: break
        }
    }

    @objc private func openSearch() {
            search.resignFirstResponder()
            let text = search.text ?? ""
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
                    guard address.isEmpty || XGPayment.address(address) else { self.notice(self.tr("Проверьте адрес","Invalid address")); return }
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
