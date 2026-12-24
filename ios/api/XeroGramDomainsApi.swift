import Foundation

public struct SGDomain: Equatable {
    public let name: String
    public let item: String
    public let owner: String
    public let wallet: String
    public let price: Int64
    public let primary: Bool
    public let minted: Bool
}

public struct SGDomainListing: Equatable {
    public let name: String
    public let sellerId: Int64
    public let price: Int64
    public let item: String
}

public struct SGDomainMarket {
    public let count: Int32
    public let listings: [SGDomainListing]
    public let minPrice: Int64
    public let maxPrice: Int64
    public let feePercent: Int32
}

public struct SGDomainCheck {
    public let name: String
    public let available: Bool
    public let price: Int64
    public let listing: SGDomainListing?
}

private func sgDnsRequest<T>(_ name: String, _ signature: UInt32, encode: (Buffer) -> Void = { _ in }, decode: @escaping (BufferReader) -> T?) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<T>) {
    let buffer = Buffer()
    buffer.appendInt32(Int32(bitPattern: signature))
    encode(buffer)
    return (FunctionDescription(name: "tondns." + name, parameters: []), buffer, DeserializeFunctionResponse { decode(BufferReader($0)) })
}

private func sgDnsDomain(_ reader: BufferReader) -> SGDomain? {
    guard reader.readInt32() == Int32(bitPattern: 0xdfce26f1), let flags = reader.readInt32(),
          let name = parseString(reader), let item = parseString(reader), let owner = parseString(reader),
          let wallet = parseString(reader), let price = reader.readInt64(), reader.readInt32() != nil else { return nil }
    return SGDomain(name: name, item: item, owner: owner, wallet: wallet, price: price, primary: flags & 1 != 0, minted: flags & 2 != 0)
}

private func sgDnsListing(_ reader: BufferReader) -> SGDomainListing? {
    guard reader.readInt32() == 0x286f28d8, let name = parseString(reader), let seller = reader.readInt64(),
          let price = reader.readInt64(), let item = parseString(reader), reader.readInt32() != nil else { return nil }
    return SGDomainListing(name: name, sellerId: seller, price: price, item: item)
}

private func sgDnsVector<T>(_ reader: BufferReader, maximum: Int32, read: (BufferReader) -> T?) -> [T]? {
    guard reader.readInt32() == 0x1cb5c415, let count = reader.readInt32(), (0 ... maximum).contains(count) else { return nil }
    var result: [T] = []
    for _ in 0 ..< count {
        guard let item = read(reader) else { return nil }
        result.append(item)
    }
    return result
}

private func sgDnsUser(_ reader: BufferReader) -> Api.User? {
    guard let signature = reader.readInt32() else { return nil }
    return Api.parse(reader, signature: signature) as? Api.User
}

private func sgDnsBool(_ reader: BufferReader) -> Bool? {
    guard let value = reader.readInt32() else { return nil }
    switch UInt32(bitPattern: value) {
    case 0x997275b5: return true
    case 0xbc799737: return false
    default: return nil
    }
}

public func sgApiCheckDomain(_ name: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGDomainCheck>) {
    return sgDnsRequest("checkDomainEx", 0x38c639e7, encode: { serializeString(name, buffer: $0, boxed: false) }, decode: { reader in
        guard reader.readInt32() == Int32(bitPattern: 0xdddc5e96), let flags = reader.readInt32(),
              let name = parseString(reader), let price = reader.readInt64() else { return nil }
        var listing: SGDomainListing?
        if flags & 2 != 0 {
            guard let value = sgDnsListing(reader) else { return nil }
            listing = value
        }
        guard sgDnsVector(reader, maximum: 8, read: sgDnsUser) != nil else { return nil }
        return SGDomainCheck(name: name, available: flags & 1 != 0, price: price, listing: listing)
    })
}

public func sgApiMyDomains() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<[SGDomain]>) {
    return sgDnsRequest("getMyDomains", 0xb1ba10e8, decode: { reader in
        guard reader.readInt32() == Int32(bitPattern: 0xa6625118) else { return nil }
        return sgDnsVector(reader, maximum: 10000, read: sgDnsDomain)
    })
}

public func sgApiDomainMarket(offset: Int32, ownOnly: Bool, sort: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGDomainMarket>) {
    return sgDnsRequest(ownOnly ? "getMyListings" : "getListings", ownOnly ? 0xecf0d678 : 0xb4961c29, encode: { buffer in
        if !ownOnly {
            buffer.appendInt32(offset)
            buffer.appendInt32(50)
            serializeString(sort, buffer: buffer, boxed: false)
        }
    }, decode: { reader in
        guard reader.readInt32() == 0x29ecf728, let count = reader.readInt32(),
              let listings = sgDnsVector(reader, maximum: ownOnly ? 10000 : 100, read: sgDnsListing),
              sgDnsVector(reader, maximum: ownOnly ? 10000 : 100, read: sgDnsUser) != nil,
              let minimum = reader.readInt64(), let maximum = reader.readInt64(), let fee = reader.readInt32() else { return nil }
        return SGDomainMarket(count: count, listings: listings, minPrice: minimum, maxPrice: maximum, feePercent: fee)
    })
}

public func sgApiBuyDomain(_ name: String, price: Int64, listed: Bool, requestKey: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGDomain>) {
    return sgDnsRequest(listed ? "buyListed" : "buyDomain", listed ? 0xc2f511da : 0xdfde8b00, encode: { buffer in
        serializeString(name, buffer: buffer, boxed: false)
        buffer.appendInt64(price)
        serializeString(requestKey, buffer: buffer, boxed: false)
    }, decode: { reader in
        guard reader.readInt32() == 0x40c947be, let domain = sgDnsDomain(reader), reader.readInt64() != nil, sgDnsBool(reader) != nil else { return nil }
        return domain
    })
}

public func sgApiListDomain(_ name: String, price: Int64) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGDomainListing>) {
    return sgDnsRequest("listForSale", 0xe7f1f9ae, encode: { buffer in
        serializeString(name, buffer: buffer, boxed: false)
        buffer.appendInt64(price)
    }, decode: sgDnsListing)
}

public func sgApiCancelDomainSale(_ name: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Bool>) {
    return sgDnsRequest("cancelSale", 0xa4cdd903, encode: { serializeString(name, buffer: $0, boxed: false) }, decode: sgDnsBool)
}

public func sgApiSetPrimaryDomain(_ name: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Bool>) {
    return sgDnsRequest("setPrimaryDomain", 0xd0551531, encode: { serializeString(name, buffer: $0, boxed: false) }, decode: sgDnsBool)
}

public func sgApiSetDomainWallet(_ name: String, address: String?) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGDomain>) {
    return sgDnsRequest("setWalletRecord", 0xb5cb23b7, encode: { buffer in
        buffer.appendInt32(address == nil ? 0 : 1)
        serializeString(name, buffer: buffer, boxed: false)
        if let address { serializeString(address, buffer: buffer, boxed: false) }
    }, decode: sgDnsDomain)
}

public func sgApiResolveDomain(_ name: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<String>) {
    return sgDnsRequest("resolve", 0x3465f9a6, encode: { serializeString(name, buffer: $0, boxed: false) }, decode: { reader in
        guard reader.readInt32() == 0x2a6e17ca, parseString(reader) != nil else { return nil }
        return parseString(reader)
    })
}

public func sgApiPrimaryDomain(address: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<String>) {
    return sgDnsRequest("getDomainsForAddresses", 0x6c81e48d, encode: { buffer in
        buffer.appendInt32(0x1cb5c415)
        buffer.appendInt32(1)
        serializeString(address, buffer: buffer, boxed: false)
    }, decode: { reader in
        guard reader.readInt32() == Int32(bitPattern: 0xad91fd30),
              reader.readInt32() == 0x1cb5c415, let count = reader.readInt32() else { return nil }
        if count == 0 { return "" }
        guard count == 1, reader.readInt32() == Int32(bitPattern: 0xf8cd4a59),
              parseString(reader) == address else { return nil }
        return parseString(reader)
    })
}
