import Foundation

enum XGLink: Equatable {
    case account(Int64)
    case card(Int64, Int32)
    case invalid
    static func parse(_ raw: String) -> XGLink? {
        guard raw.utf8.count <= 4096, let url = URLComponents(string: raw), let scheme = url.scheme?.lowercased() else { return nil }
        let route: String
        if scheme == "xg" {
            route = (url.host ?? url.path).lowercased()
            if !["card","user"].contains(route), !route.isEmpty, route.utf8.allSatisfy({ (48...57).contains($0) }) {
                guard let id = Int64(route), id > 0, id <= 0x7fffffffffff, url.user == nil, url.port == nil, url.path.isEmpty, url.query == nil else { return .invalid }
                return .account(id)
            }
        } else if scheme == "https", ["xerogram.me","www.xerogram.me"].contains(url.host?.lowercased() ?? "") {
            route = String(url.path.dropFirst()).lowercased()
        } else { return nil }
        guard route == "card" || route == "user" else { return nil }
        guard url.fragment == nil, url.user == nil, url.password == nil, url.port == nil,
              scheme != "xg" || url.host == nil || url.path.isEmpty else { return .invalid }
        let fields = url.queryItems ?? []
        guard fields.filter({ $0.name == "id" }).count == 1,
              let text = fields.first(where: { $0.name == "id" })?.value,
              text.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int64(text), id > 0, id <= 0x7fffffffffff else { return .invalid }
        if route == "user" { return .account(id) }
        guard fields.count == 2, let kind = fields.first(where: { $0.name == "kind" })?.value, kind == "0" || kind == "1" else { return .invalid }
        return .card(id, kind == "1" ? 1 : 0)
    }
}

struct XGPayment: Hashable {
    let target: String
    let stars: Bool
    let amount: Int64
    let comment: String

    static func parse(_ text: String, stars: Bool, rubleRate: Double?) -> Int64? {
        guard (1...32).contains(text.utf8.count) else { return nil }
        let split = text.replacingOccurrences(of: ",", with: ".").split(separator: ".", omittingEmptySubsequences: false)
        let digits = rubleRate != nil ? 2 : (stars ? 0 : 9)
        guard split.count <= 2, split.count == 1 || (digits > 0 && split[1].count <= digits),
              split.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              var value = Decimal(string: split.joined(separator: "."), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        if let rate = rubleRate {
            guard rate.isFinite && rate >= 0.000000001 && rate < 1e15 else { return nil }
            value /= Decimal(rate)
        }
        if !stars { value *= 1_000_000_000 }
        var result = Decimal()
        NSDecimalRound(&result, &value, 0, .down)
        guard result >= Decimal(stars ? 1 : 10_000_000), result <= Decimal(stars ? Int64(1_000_000) : Int64.max) else { return nil }
        return NSDecimalNumber(decimal: result).int64Value
    }

    static func address(_ raw: String) -> Bool {
        guard raw.utf8.count == 48, raw.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }),
              let data = Data(base64Encoded: raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")),
              data.count == 36, data[0] == 0x51 || data[0] == 0x11 else { return false }
        var checksum = UInt16(0)
        for byte in data.prefix(34) {
            checksum ^= UInt16(byte) << 8
            for _ in 0..<8 { checksum = (checksum << 1) ^ (checksum & 0x8000 == 0 ? 0 : 0x1021) }
        }
        return checksum == (UInt16(data[34]) << 8 | UInt16(data[35]))
    }
}
