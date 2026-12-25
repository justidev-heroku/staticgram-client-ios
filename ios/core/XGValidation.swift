import Foundation

// UI allowlist only. The server verifies the MAC, expiry and single-use state.
public func xgLoginPair(_ payloads: [Data]) -> Bool {
    guard payloads.count == 2, payloads.allSatisfy({ $0.count == 29 }),
          payloads[0].starts(with: "sgl1a".utf8), payloads[1].starts(with: "sgl1d".utf8) else { return false }
    let id = payloads[0].dropFirst(5).prefix(8)
    return id.contains(where: { $0 != 0 }) && id.elementsEqual(payloads[1].dropFirst(5).prefix(8))
}

public func xgFlightID(sender: Int64, key: String, stars: Bool) -> String {
    return stars ? "sgcard:\(sender):\(key)" : "d:" + key
}

func xgWaitMinutes(_ code: String) -> Int64? {
    guard code.hasPrefix("SESSION_TOO_FRESH_") else { return nil }
    let suffix = code.dropFirst("SESSION_TOO_FRESH_".count)
    guard (1...10).contains(suffix.utf8.count), suffix.utf8.allSatisfy({ (48...57).contains($0) }),
          let seconds = Int32(suffix), seconds > 0 else { return nil }
    return (Int64(seconds) + 59) / 60
}
