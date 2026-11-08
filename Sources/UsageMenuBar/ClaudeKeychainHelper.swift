import Foundation
import Security

enum ClaudeKeychainHelper {
    static func read(
        eligibleKeychain: () -> String? = eligibleKeychainPath,
        run: ([String]) -> Data? = runSecurity
    ) -> Data? {
        guard let path = eligibleKeychain() else { return nil }
        return run(["find-generic-password", "-s", "Claude Code-credentials",
                    "-a", NSUserName(), "-w", path])
    }

    // Do not launch a potentially interactive helper for locked keychains,
    // restricted application ACLs, password requirements or unknown partitions.
    private static func eligibleKeychainPath() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Code-credentials",
            kSecAttrAccount as String: NSUserName(),
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnRef as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let result else { return nil }
        let item = result as! SecKeychainItem
        var keychain: SecKeychain?
        guard SecKeychainItemCopyKeychain(item, &keychain) == errSecSuccess,
              let keychain else { return nil }
        var state = SecKeychainStatus()
        guard SecKeychainGetStatus(keychain, &state) == errSecSuccess,
              state & UInt32(kSecUnlockStateStatus) != 0 else { return nil }
        var access: SecAccess?
        var acls: CFArray?
        guard SecKeychainItemCopyAccess(item, &access) == errSecSuccess,
              let access, SecAccessCopyACLList(access, &acls) == errSecSuccess,
              let entries = acls as? [SecACL] else { return nil }
        var allowsDecrypt = false
        var allowsAppleTool = false
        for entry in entries {
            let authorizations = SecACLCopyAuthorizations(entry) as? [String] ?? []
            var applications: CFArray?
            var description: CFString?
            var flags = SecKeychainPromptSelector()
            guard SecACLCopyContents(entry, &applications, &description, &flags) == errSecSuccess else {
                return nil
            }
            if authorizations.contains(kSecACLAuthorizationDecrypt as String) {
                guard applications == nil, flags.isEmpty else { return nil }
                allowsDecrypt = true
            }
            if authorizations.contains(kSecACLAuthorizationPartitionID as String) {
                guard let description,
                      partitionIdentifiers(description as String)?.contains("apple-tool:") == true else { return nil }
                allowsAppleTool = true
            }
        }
        guard allowsDecrypt, allowsAppleTool else { return nil }
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        var length = UInt32(bytes.count)
        guard SecKeychainGetPath(keychain, &length, &bytes) == errSecSuccess else { return nil }
        return String(cString: bytes)
    }

    static func partitionIdentifiers(_ hex: String) -> [String]? {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var bytes = [UInt8]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        guard let plist = try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil) as? [String: Any] else {
            return nil
        }
        return plist["Partitions"] as? [String]
    }

    private static func runSecurity(_ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        return credentialOutput(from: process)
    }

    // Keep secrets in an anonymous pipe, never in files, arguments or logs.
    // Match the existing bounded Process pattern used by session probes.
    static func credentialOutput(from process: Process, timeout: TimeInterval = 2) -> Data? {
        let output = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        guard finished.wait(timeout: .now() + timeout) != .timedOut else {
            process.terminate()
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0,
              let credentials = try? JSONDecoder().decode(ClaudeCredentials.self, from: data),
              !credentials.claudeAiOauth.accessToken.isEmpty else { return nil }
        return data
    }
}
