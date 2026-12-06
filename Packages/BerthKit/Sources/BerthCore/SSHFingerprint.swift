import Foundation

/// OpenSSH `SHA256:` fingerprints of a public key wire blob.
public enum SSHFingerprint {
    /// Fingerprint of the SSH public key blob, matching `ssh-keygen -lf`.
    public static func sha256(ofWireBlob blob: Data) -> String {
        let encoded = SHA256Digest.hash(blob).base64EncodedString()
        let stripped = encoded.replacingOccurrences(of: "=", with: "")
        return "SHA256:\(stripped)"
    }
}
