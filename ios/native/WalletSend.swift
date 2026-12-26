        // Keep the native field in nanounits for both currencies. Only the API
        // boundary and the visible labels use whole stars.
        private struct XGDraft: Hashable {
            let target: String
            let stars: Bool
            let units: Int64
            let comment: String
        }
        private let xgSelector = UISegmentedControl(items: ["GRAM", "Stars"])
        private let xgBalanceRequest = MetaDisposable()
        private let xgTransferRequest = MetaDisposable()
        private var xgStars: Bool?
        private var xgDrafts: [Bool: (Int64, String?)] = [:]
        private var xgKeys: [XGDraft: String] = [:]
        private var xgConfirming = false

        @objc private func xgSwitchCurrency() {
            guard let old = self.xgStars, let component = self.component else { return }
            let stars = self.xgSelector.selectedSegmentIndex == 1
            guard stars != old, !self.isSubmittingTransfer, !self.xgConfirming, !self.isClosingAfterRegistration else {
                self.xgSelector.selectedSegmentIndex = old ? 1 : 0
                return
            }
            self.xgDrafts[old] = (self.amount, self.comment)
            self.xgStars = stars
            self.inputMode = .gram
            self.amountSource = .manual
            self.amount = self.xgDrafts[stars]?.0 ?? 0
            self.comment = self.xgDrafts[stars]?.1
            self.amountField.xgStars = stars
            self.amountField.setAmount(self.amount)
            self.lastRateText = ""
            self.xgLoadBalance(component, stars: stars)
            self.requestUpdate(transition: .spring(duration: 0.35))
        }

        private func xgLoadBalance(_ component: WalletSendScreenComponent, stars: Bool) {
            self.walletIsLoading = true
            self.walletBalance = nil
            let fiat = component.walletContext.stateValue.fiat
            self.currentFiatCurrency = fiat.selectedCurrency
            self.currentRate = nil
            if !stars, let rate = fiat.selectedRate?.unitsPerGram, rate.isFinite && rate > 0 {
                self.currentRate = rate
            }
            let account = component.context.account
            let request: Signal<Int64?, SGMoneyError>
            if stars {
                request = sgGetWalletCards(account: account, peerId: account.peerId) |> map { data -> Int64? in
                    guard let balance = data.availableStars ?? data.cards.first(where: { $0.kind == .stars })?.balance, balance >= 0 else { return nil }
                    let (value, overflow) = balance.multipliedReportingOverflow(by: sgNanotonPerGram)
                    return overflow ? Int64.max : value
                }
            } else {
                request = sgMoneyGramBalance(account: account) |> map { Optional($0.total) }
            }
            let finish: (Int64?) -> Void = { [weak self] value in
                guard let self, self.xgStars == stars else { return }
                self.walletBalance = value
                self.walletIsLoading = false
                self.requestUpdate(transition: .easeInOut(duration: 0.2))
            }
            self.xgBalanceRequest.set((request |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
                |> deliverOnMainQueue).start(next: finish, error: { _ in finish(nil) }))
        }

        private var xgDraft: XGDraft? {
            guard let stars = self.xgStars, let component = self.component,
                  let balance = self.walletBalance, self.amount > 0, self.amount <= balance,
                  (self.comment ?? "").utf16.count <= sgMaxMoneyComment else { return nil }
            let units = stars ? self.amount / sgNanotonPerGram : self.amount
            if stars {
                guard self.amount % sgNanotonPerGram == 0, (1...sgMaxStarsTransfer).contains(units) else { return nil }
            } else if units < sgMinGramTransfer { return nil }
            let target: String
            if let peer = component.peer {
                guard case let .user(user) = peer, user.botInfo == nil, peer.id != component.context.account.peerId else { return nil }
                target = String(peer.id.id._internalGetInt64Value())
            } else {
                guard !stars, !component.initialAddress.isEmpty else { return nil }
                target = component.initialAddress
            }
            return XGDraft(target: target, stars: stars, units: units, comment: self.comment ?? "")
        }

        private func xgConfirm() {
            guard let component = self.component, let controller = self.environment?.controller() as? WalletSendScreen,
                  self.isVisible, self.commentSessionAvailable, !self.xgConfirming, !self.isSubmittingTransfer,
                  !self.isClosingAfterRegistration, let draft = self.xgDraft else { return }
            let value = draft.stars ? "\(draft.units) Stars" : NSDecimalNumber(decimal: Decimal(draft.units) / Decimal(sgNanotonPerGram)).stringValue + " GRAM"
            let target = component.peer?.debugDisplayTitle ?? draft.target
            let alert = UIAlertController(title: "Отправить " + value + "?", message: [target, draft.comment].filter { !$0.isEmpty }.joined(separator: "\n"), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { [weak self] _ in self?.xgConfirming = false })
            alert.addAction(UIAlertAction(title: "Отправить", style: .default) { [weak self] _ in
                self?.xgConfirming = false
                self?.xgSubmit(draft)
            })
            self.xgConfirming = true
            controller.present(alert, animated: true)
        }

        private func xgSubmit(_ draft: XGDraft) {
            guard let component = self.component, let controller = self.environment?.controller() as? WalletSendScreen,
                  self.isVisible, self.commentSessionAvailable, !self.isSubmittingTransfer,
                  !self.isClosingAfterRegistration, self.xgDraft == draft else { return }
            let key = self.xgKeys[draft] ?? UUID().uuidString
            self.xgKeys[draft] = key
            let account = component.context.account
            let request: Signal<SGMoneySendResult, SGMoneyError>
            if let peer = component.peer {
                if draft.stars {
                    request = sgMoneySendStars(account: account, peerId: peer.id, amount: draft.units, comment: draft.comment, requestKey: key)
                } else {
                    request = sgMoneySendGram(account: account, peerId: peer.id, amount: draft.units, comment: draft.comment, requestKey: key)
                }
            } else {
                request = sgMoneySendGramToAddress(account: account, address: draft.target, amount: draft.units, comment: draft.comment, requestKey: key)
            }
            self.isSubmittingTransfer = true
            self.requestUpdate(transition: .immediate)
            self.xgTransferRequest.set((request |> timeout(30, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
                |> deliverOnMainQueue).start(next: { [weak self, weak controller] result in
                guard let self, let controller else { return }
                component.context.starsContext?.load(force: true)
                component.context.tonContext?.load(force: true)
                let operation = xgFlightID(sender: account.peerId.id._internalGetInt64Value(), key: key, stars: draft.stars)
                self.closeAfterTransferRegistration(result.replayed ? nil : operation, component: component, controller: controller)
            }, error: { [weak self, weak controller] error in
                guard let self else { return }
                self.isSubmittingTransfer = false
                self.requestUpdate(transition: .immediate)
                guard let controller, self.isVisible else { return }
                if error.code.hasPrefix("SESSION_TOO_FRESH"), !xgShowFreshWarning(account: account.peerId, popup: false) { return }
                let message = error == .parse ? "Статус неизвестен. Проверьте историю. Повтор в этой форме использует тот же номер операции." : sgMoneyErrorText(error, russian: true)
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .cancel))
                controller.present(alert, animated: true)
            }))
        }
