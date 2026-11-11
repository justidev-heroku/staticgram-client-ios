import Foundation
import Security

// StaticGram: sideloading (AltStore / SideStore / a free Apple ID) can rename or drop the App Group, and a
// keychain item in an access group the app is not entitled to fails with errSecMissingEntitlement. Since 13.x
// PasscodeCore keeps the app passcode record and the wallet's secret envelopes keyed in "group.<bundle id>",
// and AccountManager opens the accounts database through it, so a lost App Group would stop the app at launch
// and break the wallet. When the group is not entitled, the items live in the app's own default keychain group
// instead (only the main app reads them: share / notification extensions are not shipped in StaticGram).
// The probe adds and removes one tiny item once per group and process.

private let sgKeychainGroupLock = NSLock()
private var sgKeychainGroupUsable: [String: Bool] = [:]

func sgKeychainAccessGroupUsable(_ group: String) -> Bool {
    sgKeychainGroupLock.lock()
    defer {
        sgKeychainGroupLock.unlock()
    }
    if let cached = sgKeychainGroupUsable[group] {
        return cached
    }
    let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.staticgram.keychain-group-probe",
        kSecAttrAccount as String: "probe",
        kSecAttrAccessGroup as String: group,
        kSecAttrSynchronizable as String: false
    ]
    var add = base
    add[kSecValueData as String] = Data([1])
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let status = SecItemAdd(add as CFDictionary, nil)
    if status == errSecSuccess {
        _ = SecItemDelete(base as CFDictionary)
    }
    // Only a missing entitlement says the group is unusable; other failures (device locked before the first
    // unlock) say nothing about it, so the group is kept and the answer is not cached.
    let usable = status != errSecMissingEntitlement
    if status == errSecSuccess || status == errSecDuplicateItem || status == errSecMissingEntitlement {
        sgKeychainGroupUsable[group] = usable
    }
    return usable
}
