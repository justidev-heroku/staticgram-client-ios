import Foundation
import SwiftSignalKit
internal import TelegramApi

public struct SGDomainRecord {
    public let name: String
    public let item: String
    public let owner: String
    public let wallet: String
    public let primary: Bool
    public let minted: Bool

    fileprivate init(_ value: SGDomain) {
        self.name = value.name
        self.item = value.item
        self.owner = value.owner
        self.wallet = value.wallet
        self.primary = value.primary
        self.minted = value.minted
    }
}

public struct SGDomainSaleListing {
    public let name: String
    public let sellerId: Int64
    public let price: Int64

    fileprivate init(_ value: SGDomainListing) {
        self.name = value.name
        self.sellerId = value.sellerId
        self.price = value.price
    }
}

public struct SGDomainSaleMarket {
    public let count: Int32
    public let listings: [SGDomainSaleListing]
    public let minPrice: Int64
    public let maxPrice: Int64
    public let feePercent: Int32

    fileprivate init(_ value: SGDomainMarket) {
        self.count = value.count
        self.listings = value.listings.map(SGDomainSaleListing.init)
        self.minPrice = value.minPrice
        self.maxPrice = value.maxPrice
        self.feePercent = value.feePercent
    }
}

public struct SGDomainSearchResult {
    public let name: String
    public let available: Bool
    public let price: Int64
    public let listing: SGDomainSaleListing?

    fileprivate init(_ value: SGDomainCheck) {
        self.name = value.name
        self.available = value.available
        self.price = value.price
        self.listing = value.listing.map(SGDomainSaleListing.init)
    }
}

public func sgNormalizeDomainName(_ value: String) -> String? {
    var name = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.hasPrefix("@") { name.removeFirst() }
    guard name.utf8.count <= 36, name.utf8.allSatisfy({ $0 < 128 }) else { return nil }
    name = name.lowercased()
    if name.hasSuffix(".ton") { name.removeLast(4) }
    guard (1 ... 32).contains(name.utf8.count), name.utf8.allSatisfy({ (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 95 }) else { return nil }
    return name
}

public final class SGDomains {
    private let account: Account

    public init(account: Account) {
        self.account = account
    }

    private func request<T>(_ request: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>)) -> Signal<T, SGMoneyError> {
        return self.account.network.request(request, automaticFloodWait: false)
        |> mapError { SGMoneyError.server($0.errorDescription ?? "TON_DNS_UNAVAILABLE") }
        |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
    }

    public func search(_ name: String) -> Signal<SGDomainSearchResult, SGMoneyError> { return self.request(sgApiCheckDomain(name)) |> map(SGDomainSearchResult.init) }
    public func owned() -> Signal<[SGDomainRecord], SGMoneyError> { return self.request(sgApiMyDomains()) |> map { $0.map(SGDomainRecord.init) } }
    public func market(offset: Int32, ownOnly: Bool, sort: String = "date") -> Signal<SGDomainSaleMarket, SGMoneyError> { return self.request(sgApiDomainMarket(offset: offset, ownOnly: ownOnly, sort: sort)) |> map(SGDomainSaleMarket.init) }
    public func buy(_ name: String, price: Int64, listed: Bool, requestKey: String) -> Signal<SGDomainRecord, SGMoneyError> { return self.request(sgApiBuyDomain(name, price: price, listed: listed, requestKey: requestKey)) |> map(SGDomainRecord.init) }
    public func list(_ name: String, price: Int64) -> Signal<SGDomainSaleListing, SGMoneyError> { return self.request(sgApiListDomain(name, price: price)) |> map(SGDomainSaleListing.init) }
    public func cancel(_ name: String) -> Signal<Bool, SGMoneyError> { return self.request(sgApiCancelDomainSale(name)) }
    public func makePrimary(_ name: String) -> Signal<Bool, SGMoneyError> { return self.request(sgApiSetPrimaryDomain(name)) }
    public func setWallet(_ name: String, address: String?) -> Signal<SGDomainRecord, SGMoneyError> { return self.request(sgApiSetDomainWallet(name, address: address)) |> map(SGDomainRecord.init) }
    public func primaryDomain(address: String) -> Signal<String, SGMoneyError> { return self.request(sgApiPrimaryDomain(address: address)) }
    public func resolve(_ name: String) -> Signal<String, SGMoneyError> { return self.request(sgApiResolveDomain(name)) }
}
