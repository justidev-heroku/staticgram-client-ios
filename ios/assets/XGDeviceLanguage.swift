import Foundation

enum XGDeviceLanguage {
    // Match complete device locale tags. A prefix such as "ru" is not enough.
    private static func normalized(_ raw: String) -> String? {
        guard raw.utf8.count <= 12, raw.utf8.allSatisfy({ $0 < 128 }) else {
            return nil
        }
        let tag = raw.lowercased().replacingOccurrences(of: "_", with: "-")
        let pattern = #"\A[a-z]{2,3}(?:-(?:hans|hant|latn|cyrl|arab|deva|guru|hebr))?(?:-(?:[a-z]{2}|[0-9]{3}))?\z"#
        return tag.range(of: pattern, options: .regularExpression) == nil ? nil : tag
    }

    static func select(preferred: [String], available: [String]) -> String {
        var supported: [String: String] = [:]
        for code in available {
            guard let tag = normalized(code) else { continue }
            // Return the spelling used by the server, even for mixed-case tags.
            if let existing = supported[tag], existing == tag || (code != tag && existing < code) {
                continue
            }
            supported[tag] = code
        }

        for preference in preferred {
            guard let tag = normalized(preference) else { continue }
            if let exact = supported[tag] { return exact }

            let parts = tag.components(separatedBy: "-")
            let language = parts[0]
            if language == "zh" {
                // An explicit script wins over the device region.
                let traditional = parts.contains("hant") || (!parts.contains("hans")
                    && ["tw", "hk", "mo"].contains(parts.last ?? ""))
                let variants = traditional ? ["zh-hant", "zh-tw", "zh-hk"] : ["zh-hans", "zh-cn", "zh-sg"]
                for variant in variants {
                    if let match = supported[variant] { return match }
                }
            } else if parts.count == 3, let script = supported[language + "-" + parts[1]] {
                return script
            }
            if let base = supported[language] { return base }
            if language == "pt", let brazilian = supported["pt-br"] { return brazilian }
        }
        return "en"
    }
}
