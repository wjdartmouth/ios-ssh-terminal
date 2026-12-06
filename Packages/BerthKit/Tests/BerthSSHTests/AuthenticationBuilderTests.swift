import BerthCore
import XCTest
@testable import BerthSSH

final class AuthenticationBuilderTests: XCTestCase {
    func testPasswordMethod() throws {
        let method = try SSHAuthenticationBuilder.makeMethod(
            username: "ada",
            profile: profile(.password),
            credential: SavedCredential(password: "pw")
        )
        XCTAssertNotNil(method)
    }

    func testUnencryptedEd25519Key() throws {
        let pem = try generateKey(type: "ed25519", passphrase: nil)
        let method = try SSHAuthenticationBuilder.makeMethod(
            username: "ada",
            profile: profile(.privateKey),
            credential: SavedCredential(privateKeyPEM: pem)
        )
        XCTAssertNotNil(method)
    }

    func testEncryptedEd25519Key() throws {
        let pem = try generateKey(type: "ed25519", passphrase: "correct-horse")
        XCTAssertThrowsError(
            try SSHAuthenticationBuilder.makeMethod(
                username: "ada",
                profile: profile(.privateKey),
                credential: SavedCredential(privateKeyPEM: pem)
            )
        ) { error in
            XCTAssertEqual(error as? SSHTransportError, .passphraseRequired)
        }
        XCTAssertThrowsError(
            try SSHAuthenticationBuilder.makeMethod(
                username: "ada",
                profile: profile(.privateKey),
                credential: SavedCredential(privateKeyPEM: pem, passphrase: "nope")
            )
        ) { error in
            XCTAssertEqual(error as? SSHTransportError, .passphraseIncorrect)
        }
        let method = try SSHAuthenticationBuilder.makeMethod(
            username: "ada",
            profile: profile(.privateKey),
            credential: SavedCredential(privateKeyPEM: pem, passphrase: "correct-horse")
        )
        XCTAssertNotNil(method)
    }

    func testUnencryptedRSAKey() throws {
        let pem = try generateKey(type: "rsa", passphrase: nil)
        let method = try SSHAuthenticationBuilder.makeMethod(
            username: "ada",
            profile: profile(.privateKey),
            credential: SavedCredential(privateKeyPEM: pem)
        )
        XCTAssertNotNil(method)
    }

    private func profile(_ authentication: AuthenticationKind) -> HostProfile {
        HostProfile(
            id: UUID(),
            displayName: "",
            hostname: "example.com",
            port: 22,
            username: "ada",
            authentication: authentication,
            allowLegacyAlgorithms: false,
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            lastConnectedAt: nil
        )
    }

    private func generateKey(type: String, passphrase: String?) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("berth-key-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("id_key")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        var arguments = ["-t", type, "-f", path.path, "-N", passphrase ?? "", "-q"]
        if type == "rsa" {
            arguments.insert(contentsOf: ["-b", "2048"], at: 2)
        }
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return try String(contentsOf: path, encoding: .utf8)
    }
}
