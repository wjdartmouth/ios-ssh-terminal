# Berth

Berth is a native SSH terminal for iPhone and iPad. Save a host, connect with a password or a private key, and use a real terminal: remote output, common control sequences, scrollback, text selection, and both the software keyboard and a hardware keyboard.

Passwords and private keys are stored in the iOS Keychain. Host profiles and trusted server keys are stored as JSON in Application Support and do not contain secrets.

## Open the project

1. Clone this repository on a Mac with Xcode 16 or newer (Xcode 26 matches the SwiftTerm 1.99 release used here).
2. Open `Berth.xcodeproj`.
3. Wait for Swift Package Manager to resolve **SwiftTerm**, **Citadel**, and the local **BerthKit** package. The first resolve downloads SwiftNIO and swift-crypto as well.
4. Select the **Berth** scheme.

The app target is `dev.berth.terminal`, deployment target iOS 17, and it builds for both iPhone and iPad (`TARGETED_DEVICE_FAMILY` 1 and 2). Signing is automatic. Pick your team in the Berth target’s Signing & Capabilities tab before you run on a device. The simulator does not need a team.

## Run on a simulator

iPhone:

1. In the scheme destination menu, choose an iPhone simulator running iOS 17 or later.
2. Press Run (⌘R).
3. Tap **Add Host**, enter a host name, port, user name, and a password or private key, then save.
4. Tap the host. Berth connects, asks you to trust the server key the first time, and opens the terminal.
5. Type, scroll the scrollback, long-press to select text, and use the key row above the software keyboard (Esc, Tab, Ctrl, arrows).

iPad:

1. Choose an iPad simulator.
2. Press Run.
3. The sidebar lists hosts and the detail column is the terminal. Drag the simulator into Split View or Stage Manager; the split view keeps both columns when the window is wide and collapses to a stack when it is narrow.
4. With a hardware keyboard, hold ⌘ to see shortcuts: ⌘N new host, ⌘R reconnect, ⌘D disconnect, ⇧⌘K clear scrollback, ⌘, settings. Ctrl and the arrow keys are delivered to the remote shell. ⌘C and ⌘V stay with the terminal’s copy and paste commands.

On a physical device, use the same scheme, select your iPhone or iPad, and trust the developer certificate if iOS asks. Connecting to a machine on your LAN shows the local-network permission prompt.

## What was verified here

This repository was built on a Linux machine, so Xcode and the iOS Simulator were not available. `xcodebuild` was not run, and no simulator launch is claimed.

The domain and SSH-key code lives in `Packages/BerthKit` and was tested with Swift 6.2:

```bash
cd Packages/BerthKit
swift test
```

That suite covers profile validation, Keychain-shaped secret storage (an in-memory stand-in; the real store is Security.framework and is iOS-only), host-key trust decisions, the session state machine, keep-alives, terminal key bytes, and OpenSSH Ed25519 and RSA private keys generated with `ssh-keygen`, including a wrong passphrase.

On a Mac, run the same `swift test` from `Packages/BerthKit`, then run the Berth scheme on an iPhone simulator and an iPad simulator and walk through add host, connect, type, disconnect, edit, and delete.

## Architecture

```text
Berth.app (SwiftUI, iOS / iPadOS)
  Host list, editor, terminal screen, trust prompt, settings
  KeychainSecretStore  ->  iOS Keychain
  TerminalHostView     ->  SwiftTerm TerminalView
        |
        v
SessionModel  ->  SessionDirector (BerthCore actor)
                    trust prompt, reconnect, keep-alive, byte pump
        |
        v
CitadelTransport (BerthSSH)
  password or private key auth, PTY, window-change keep-alives
        |
        v
Citadel + SwiftNIO SSH
```

**BerthCore** has no UI and no SSH library. It owns profiles, the secret-store protocol, known hosts, terminal themes, the session reducer, and `SessionDirector`. Those pieces are what `swift test` runs on Linux and on a Mac.

**BerthSSH** turns a profile and a credential into a Citadel `SSHClient`, opens an `xterm-256color` PTY, and forwards bytes and window-size changes. The first time a server presents a key, the director pauses the handshake until you trust or reject the SHA-256 fingerprint. A changed key for the same host, port, and algorithm is shown as a mismatch and is not replaced unless you accept it.

**The app** is SwiftUI. `NavigationSplitView` is the iPhone stack and the iPad sidebar. One session is live per window; opening another host disconnects the previous one. Stage Manager and Split View work because the window is resizable and the layout follows the size class. SwiftTerm draws the terminal, including scrollback, selection, the software-keyboard accessory, and hardware-keyboard input.

Keep-alives send an SSH window-change for the current size on the interval you pick in Settings (default 30 seconds). Two failures in a row end the session with a reconnect action. iOS may still suspend the app in the background; when you return, Berth probes the socket and offers reconnect if it has died.

Legacy algorithms (extra ciphers and older key exchange, including SHA-1) are off unless you enable them on that host.

## Private keys

Supported:

- OpenSSH Ed25519 and RSA, with or without a passphrase
- Unencrypted PKCS#8 or SEC 1 keys for P-256, P-384, and P-521

Not supported, with an explanation in the editor: OpenSSH ECDSA, PKCS#1 RSA, and encrypted PKCS#8. Convert those with `ssh-keygen -p -m openssh -f yourkey` when you want the OpenSSH envelope.

## Security notes

- Secrets are `kSecClassGenericPassword` items, accessible only while the device is unlocked, and they are not synced.
- Profile JSON stores the host, port, user, auth kind, and display name. Tests assert that a password and a key passphrase do not appear in that file.
- Server public keys and their `SHA256:` fingerprints are stored after you trust them. They are not secrets.
- Remote clipboard writes (OSC 52) are allowed from Settings and can be turned off. Remote clipboard reads stay denied.
- `ITSAppUsesNonExemptEncryption` is false because Berth uses standard SSH for secure communication. Confirm that against the current export rules before you ship.

## Libraries

| Piece | Why |
| --- | --- |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.99 | VT100 / xterm emulator with an iOS view, selection, and keyboard handling |
| [Citadel](https://github.com/orlandos-nl/Citadel) 0.12 | Swift SSH client API on top of NIOSSH, including OpenSSH private keys |
| SwiftNIO SSH (Citadel’s pinned fork) | The SSH transport |
| Swift Crypto | Key parsing for Ed25519, RSA, and NIST curves |
