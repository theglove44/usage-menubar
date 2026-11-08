import Foundation
import Testing
@testable import UsageMenuBar

struct ClaudeKeychainHelperTests {
    @Test func unavailableAccessNeverLaunchesHelper() {
        var calls = 0
        let data = ClaudeKeychainHelper.read(eligibleKeychain: { nil }, run: { _ in
            calls += 1
            return Data()
        })
        #expect(data == nil)
        #expect(calls == 0)
    }

    @Test func helperTargetsOnlyCheckedKeychainAndCurrentAccount() {
        var arguments = [String]()
        _ = ClaudeKeychainHelper.read(eligibleKeychain: { "/fixture/login.keychain-db" }, run: {
            arguments = $0
            return nil
        })
        #expect(arguments == ["find-generic-password", "-s", "Claude Code-credentials",
                              "-a", NSUserName(), "-w", "/fixture/login.keychain-db"])
    }

    @Test func partitionMetadataDecodesAndRejectsUnknownFormats() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Partitions": ["apple-tool:"]],
                                                       format: .xml, options: 0)
        let hex = plist.map { String(format: "%02x", $0) }.joined()
        #expect(ClaudeKeychainHelper.partitionIdentifiers(hex) == ["apple-tool:"])
        #expect(ClaudeKeychainHelper.partitionIdentifiers("f") == nil)
        #expect(ClaudeKeychainHelper.partitionIdentifiers("zz") == nil)
        #expect(ClaudeKeychainHelper.partitionIdentifiers("00") == nil)
    }

    @Test func helperAcceptsCredentialJSONWithTrailingNewline() {
        let process = fixture("printf '%s\\n' '{\"claudeAiOauth\":{\"accessToken\":\"fixture\",\"expiresAt\":2000000000000}}'")
        let result = ClaudeKeychainHelper.credentialOutput(from: process)
        #expect(result != nil)
    }

    @Test func helperRejectsFailureMalformedAndEmptyTokens() {
        for script in ["printf '{}'; exit 1", "printf 'not json'",
                       "printf '%s' '{\"claudeAiOauth\":{\"accessToken\":\"\"}}'"] {
            #expect(ClaudeKeychainHelper.credentialOutput(from: fixture(script)) == nil)
        }
    }

    @Test func helperTimesOutInsteadOfBlockingRefresh() {
        let start = Date()
        #expect(ClaudeKeychainHelper.credentialOutput(from: fixture("exec /bin/sleep 10"), timeout: 0.05) == nil)
        #expect(Date().timeIntervalSince(start) < 2)
    }

    private func fixture(_ script: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        return process
    }
}
