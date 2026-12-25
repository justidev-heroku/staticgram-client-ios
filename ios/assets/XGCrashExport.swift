import Foundation
import CrashReporting

func xgCrashExportFiles(_ report: CrashReport, in directory: URL) throws -> [String] {
    let json = directory.appendingPathComponent("crash.json")
    let info = directory.appendingPathComponent("build.json")
    try report.diagnosticJSON.write(to: json)
    try JSONEncoder().encode(report.metadata).write(to: info)
    return [json.path, info.path]
}
