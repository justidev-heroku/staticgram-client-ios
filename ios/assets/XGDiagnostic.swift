import Foundation

// Only numeric exception fields, stack structure, image IDs and offsets leave MetricKit.
// Free-form termination reasons can contain user-controlled text.
public func xgDiagnostic(_ data: Data) -> Data {
    let empty = Data("{}".utf8)
    guard data.count <= 8 * 1024 * 1024, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return empty }
    func filter(_ input: [String: Any], depth: Int) -> [String: Any] {
        var result: [String: Any] = [:]
        guard depth < 96 else { return result }
        for (key, value) in input {
            switch key {
            case "diagnosticMetaData", "callStackTree":
                if let dict = value as? [String: Any] { result[key] = filter(dict, depth: depth + 1) }
            case "callStacks", "callStackRootFrames", "subFrames":
                if let frames = value as? [[String: Any]] {
                    result[key] = frames.prefix(512).map { filter($0, depth: depth + 1) }
                }
            case "exceptionCode", "exceptionType", "signal", "address", "offsetIntoBinaryTextSegment", "sampleCount", "threadAttributed", "callStackPerThread":
                if let n = value as? NSNumber { result[key] = n }
            case "binaryUUID":
                if let s = value as? String, let uuid = UUID(uuidString: s) { result[key] = uuid.uuidString }
            case "binaryName":
                if let s = value as? String, ["XeroGram", "Telegram", "UIKitCore", "CoreFoundation", "Foundation", "libswiftCore.dylib", "libsystem_kernel.dylib"].contains(s) { result[key] = s }
            default: break
            }
        }
        return result
    }
    return (try? JSONSerialization.data(withJSONObject: filter(object, depth: 0), options: [.sortedKeys])) ?? empty
}
