import Foundation

@main struct ReportTest {
    static func main() throws {
        let marker = "private-user-input"
        let report: [String: Any] = ["token": marker, "diagnosticMetaData": ["exceptionReason": marker,"signal": 11] as [String: Any],
            "callStackTree": ["callStacks": [["callStackRootFrames": [["binaryName": marker,"address": 1234] as [String:Any]]]]]]
        let output = String(decoding: xgDiagnostic(try JSONSerialization.data(withJSONObject: report)), as: UTF8.self)
        precondition(output.contains("1234") && output.contains("11") && !output.contains(marker))
        precondition(xgDiagnostic(Data()) == Data("{}".utf8))
        precondition(xgDiagnostic(Data(repeating: 65, count: 9_000_000)) == Data("{}".utf8))
    }
}
