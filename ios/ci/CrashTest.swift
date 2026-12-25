import Foundation

@main struct ReportTest {
    static func main() throws {
        let yes = Data("sgl1a".utf8) + Data(repeating: 1, count: 24)
        let no = Data("sgl1d".utf8) + Data(repeating: 1, count: 24)
        precondition(xgLoginPair([yes, no]))
        for bad in [[], [yes], [no, yes], [yes, yes], [yes, no, no], [yes, Data()],
                    [yes, Data("sgl1d".utf8) + Data(repeating: 2, count: 24)], [yes, Data(repeating: 1, count: 65536)]] {
            precondition(!xgLoginPair(bad))
        }
        precondition(xgWaitMinutes("SESSION_TOO_FRESH_85454") == 1425)
        precondition(xgWaitMinutes("SESSION_TOO_FRESH_1") == 1)
        for suffix in ["", "-1", "0", "＋", "<b>1</b>", String(repeating: "1", count: 20000)] {
            precondition(xgWaitMinutes("SESSION_TOO_FRESH_" + suffix) == nil)
        }
        precondition(xgFlightID(sender: 4, key: "key", stars: true) == "sgcard:4:key")
        precondition(xgFlightID(sender: 4, key: "key", stars: false) == "d:key")
        precondition(XGLink.parse("xg://card?id=42&kind=1") == .card(42,1))
        precondition(XGLink.parse("xg://card?id=42&kind=0") == .card(42,0))
        precondition(XGLink.parse("xg://42") == .account(42))
        precondition(XGLink.parse("https://xerogram.me/card?kind=0&id=42") == .card(42,0))
        precondition(XGLink.parse("xg://user?id=42") == .account(42))
        for bad in ["?id=0&kind=0","?id=1&kind=2","?id=1&id=2&kind=0","?id=-7&kind=1","?id=42&kind=%22%3E","?id=42&kind=1#x","?id=42&kind=1&amount=2"] {
            precondition(XGLink.parse("xg://card"+bad) == .invalid)
        }
        precondition(XGLink.parse("https://xerogram.me.invalid/card?id=42&kind=1") == nil)
        precondition(XGLink.parse("xg://resolve?domain=example") == nil)
        precondition(XGPayment.parse("0,01",stars:false,rubleRate:nil) == 10000000)
        precondition(XGPayment.parse("9223372036.854775807",stars:false,rubleRate:nil) == Int64.max)
        precondition(XGPayment.parse("9223372036.854775808",stars:false,rubleRate:nil) == nil)
        precondition(XGPayment.parse("1000000",stars:true,rubleRate:nil) == 1000000)
        precondition(XGPayment.parse("1000001",stars:true,rubleRate:nil) == nil)
        precondition(XGPayment.parse("10.50",stars:true,rubleRate:2) == 5)
        precondition(XGPayment.parse("25",stars:false,rubleRate:100) == 250000000)
        precondition(XGPayment.parse("5",stars:true,rubleRate:.nan) == nil)
        for text in ["","-2","0","0.1","1.1","1e4","１２","1 2","<b>1</b>",String(repeating:"9",count:100000)] {
            precondition(XGPayment.parse(text,stars:true,rubleRate:nil) == nil)
        }
        let address = "UQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJKZ"
        precondition(XGPayment.address(address))
        precondition(!XGPayment.address(String(address.dropLast()) + "A"))
        precondition(!XGPayment.address(""))
        let marker = "private-user-input"
        let report: [String: Any] = ["token": marker, "diagnosticMetaData": ["exceptionReason": marker,"signal": 11] as [String: Any],
            "callStackTree": ["callStacks": [["callStackRootFrames": [["binaryName": marker,"address": 1234] as [String:Any]]]]]]
        let output = String(decoding: xgDiagnostic(try JSONSerialization.data(withJSONObject: report)), as: UTF8.self)
        precondition(output.contains("1234") && output.contains("11") && !output.contains(marker))
        precondition(xgDiagnostic(Data()) == Data("{}".utf8))
        precondition(xgDiagnostic(Data(repeating: 65, count: 9_000_000)) == Data("{}".utf8))
    }
}
