import BerthCore
import Foundation
import NIOCore
import NIOSSH

enum HostKeyMaterial {
    static func record(hostname: String, port: Int, key: NIOSSHPublicKey, trustedAt: Date = Date()) -> HostKeyRecord {
        var buffer = ByteBuffer()
        key.write(to: &buffer)
        let blob = Data(buffer.readableBytesView)
        let line = String(openSSHPublicKey: key)
        let keyType = line.split(separator: " ", maxSplits: 1).first.map(String.init) ?? "ssh-unknown"
        return HostKeyRecord(
            hostname: hostname,
            port: port,
            keyType: keyType,
            publicKeyBlobBase64: blob.base64EncodedString(),
            fingerprintSHA256: SSHFingerprint.sha256(ofWireBlob: blob),
            trustedAt: trustedAt
        )
    }
}
