<p align="center">
  <img src="docs/images/hero.png" alt="DreamCompute for iOS — OpenStack management, VNC console, and Paste as Typed" width="100%">
</p>

<h1 align="center">DreamCompute for iOS</h1>

<p align="center">
  <img alt="Version 1.0.12 (build 13)" src="https://img.shields.io/badge/version-1.0.12%20(build%2013)-4f6df5">
  <img alt="Platform iOS 17+" src="https://img.shields.io/badge/platform-iOS%2017%2B-1f2a5a">
  <img alt="iPhone Duo optimized" src="https://img.shields.io/badge/iPhone%20Duo-native%20full--bleed-7c3aed">
  <img alt="Tests 65/65 passing" src="https://img.shields.io/badge/unit%20tests-65%2F65%20passing-14b8a6">
</p>

**DreamCompute** is a native SwiftUI client for [DreamHost DreamCompute](https://www.dreamhost.com/cloud/computing/) (OpenStack). Manage your Ubuntu cloud instances from iPhone, open an interactive noVNC hypervisor console, connect over SSH or the Nova serial console, and type clipboard text into the guest with the **Paste as Typed** review box — all behind an optional Face ID / Touch ID app lock.

- **Bundle ID:** `co.taney.dreamcompute`
- **Current version:** `1.0.12` (build `13`)
- **Default Keystone endpoint:** `https://iad2.dreamcompute.com:5000/v3`

---

## ⬇️ Latest build — v1.0.12 (build 13)

| | |
|---|---|
| **Release** | [DreamCompute v1.0.12 (build 13)](https://github.com/taney/dreamcompute-ios/releases/tag/v1.0.12-b13) |
| **Direct download** | [DreamCompute-v1.0.12-b13-unsigned.ipa](https://github.com/taney/dreamcompute-ios/releases/download/v1.0.12-b13/DreamCompute-v1.0.12-b13-unsigned.ipa) (unsigned, 5,889,229 bytes) |
| **Highlights** | SSH now prefers the public IPv4, supports RSA SHA-2 / keyboard-interactive / PEM keys, prints full terminal diagnostics, and uses one keyboard accessory bar · Settings → About shows **Version 1.0.12 (13)** |

### What's new in 1.0.12

- **SSH connection fixes:** default to the reachable public IPv4 when an instance also has private or IPv6 addresses; retry the other addresses if the first TCP connect fails; authenticate with password and keyboard-interactive/PAM; accept OpenSSH and PEM Ed25519/RSA/ECDSA keys; sign RSA with `rsa-sha2-256` so Ubuntu 22.04/24.04 OpenSSH accepts the key.
- **Readable SSH errors:** connection progress and the complete error type, message, and hint are printed in the terminal. The header status wraps instead of clipping, and **Copy Error** copies the full diagnostic.
- **One terminal accessory bar:** SwiftTerm's built-in gray accessory is disabled. The remaining bar has Esc, Tab, Ctrl, Ctrl-C, Ctrl-D, `~`, `|`, `/`, `-`, arrows, and Paste. **Copy Screen** and **Copy All** stay in the top bar.
- **Version display:** Settings → About shows **Version 1.0.12 (13)**.

### What's new in 1.0.11

- **SSH terminal:** connect to the instance public IP with a password or OpenSSH private key. SwiftTerm keeps a full scrollback buffer, supports selecting text directly on the terminal, and offers **Copy Screen** and **Copy All** with exact characters.
- **Serial console:** requests Nova `remote-consoles` (`protocol: serial`, `type: serial`) and falls back to `os-getSerialConsole`. DreamCompute documents noVNC; serial works only when the cloud enables `nova-serialproxy`.
- **VNC copy:** **Copy Screen** and **Copy All**, a scrollback cache of OCR snapshots while you page the guest console, English-only Vision recognition, and cleanup of Cyrillic/accented monospace mistakes. VNC remains a framebuffer, so it cannot recover characters that were never captured.
- **Version display:** Settings → About shows **Version 1.0.11 (12)**.

### What's new in 1.0.10

- **New app icon:** the cupped DreamHost crescent artwork (1024×1024).
- **Paste as Typed review box:** open it from the console **More (•••)** menu, the clipboard panel, or the keyboard bar. It pre-loads your clipboard and lets you review and format the text — **Trim**, **Single Line**, **Clear**, **Paste Clipboard**, a live character/line count, and a **Press Enter at end** toggle (off by default) — before you tap **Type into Console**. Nothing is typed into the guest until you confirm.
- **Version display:** Settings → About shows **Version 1.0.10 (11)**.

---

## ✨ Features

- **OpenStack / DreamCompute instance management** — Keystone v3 username/password sign-in, project discovery, openrc.sh import, and a Nova instances dashboard with status, flavor, image, and IP details, power actions (start, stop, soft/hard reboot), and the console log.
- **Interactive VNC console** — bundled noVNC client over a native binary WebSocket bridge, Fit / Fill / 1:1 scaling, pinch-zoom and pan, two-finger wheel scrolling, Touch and Trackpad pointer modes, a native iOS keyboard, an accessory key bar (Esc, Tab, Ctrl, Alt, Scroll, Shift+PgUp/PgDn), Caps Lock reset from QEMU LED state, QEMU extended key events, **Copy Screen** / **Copy All** with cached OCR and Live Text selection, and a Web Fallback to Nova's raw console URL.
- **SSH and serial terminals** — WebSSH-style sessions with scrollback, direct text selection, **Copy Screen**, and **Copy All**. SSH picks the instance's public IPv4 by default (then public IPv6, then private addresses), lets you edit the host and port or tap an address chip, and falls back to the other addresses if a connection fails. It signs in with a password (including keyboard-interactive/PAM servers) or an OpenSSH Ed25519/ECDSA or Horizon PEM key, and signs RSA keys with `rsa-sha2-256` so Ubuntu 22.04/24.04 accepts them. Connection progress and full, untruncated errors are printed in the terminal with a **Copy Error** button, and the terminal has a single keyboard accessory bar (Esc, Tab, Ctrl, Ctrl-C, Ctrl-D, `~`, `|`, `/`, `-`, arrows, Paste). Serial uses Nova's websocket proxy when the deployment exposes it.
- **Paste as Typed** — a formatting and review box before any keystrokes are sent, with **Trim**, **Single Line**, **Clear**, **Paste Clipboard**, character/line count, and a **Press Enter at end** toggle.
- **Face ID / Touch ID app lock** — saved credentials and cloud instances stay hidden until you unlock with biometrics or the device passcode, and instance data is hidden in the app switcher while the lock is enabled.
- **Native iPhone Duo layout** — edge-to-edge, full-bleed layout that adapts between compact iPhone widths and the unfolded iPhone Duo display, with no letterboxing.
- **New DreamHost crescent app icon.**
- **Demo mode** — explore the UI with built-in sample instances (`ubuntu-web-01`, Ubuntu 24.04) without live credentials.

## 📸 Screenshots

All screenshots use sanitized demo data.

<p align="center">
  <img src="docs/images/paste-as-typed.png" alt="Paste as Typed review sheet" width="24%">
  &nbsp;
  <img src="docs/images/vnc-console.png" alt="VNC console for ubuntu-web-01" width="24%">
  &nbsp;
  <img src="docs/images/settings-about.png" alt="Settings About showing Version 1.0.10 (11)" width="24%">
  &nbsp;
  <img src="docs/images/home-screen-icon.png" alt="DreamCompute app icon on the Home Screen" width="24%">
</p>
<p align="center"><sub>Paste as Typed review · VNC console · Settings → About · Home Screen icon</sub></p>

---

## 📲 Install (sideloading the unsigned IPA)

The release IPA is **unsigned**, so it must be signed with your own Apple ID or a signing service before it will install on a device.

1. Download `DreamCompute-v1.0.12-b13-unsigned.ipa` from the latest release.
2. Sign and install it with one of:
   - **A sideloading tool** such as SideStore, AltStore, or Sideloadly, which re-signs the IPA with your Apple ID.
   - **A signing service** that provides a signing certificate.
   - **Xcode:** install to a connected device from a locally built, signed copy (see [Build from source](#-build-from-source)).
3. On the device, trust the developer profile if prompted (**Settings → General → VPN & Device Management**), then open DreamCompute.
4. Sign in with your DreamCompute Keystone credentials, or choose **Demo** mode to explore without an account.

> Free Apple ID signatures expire after 7 days; refresh the app with your sideloading tool before then.

## 🔐 Getting started

1. Open **Settings** and confirm the **Region** (default `iad2`) and **Keystone** URL, or import an OpenStack `openrc.sh` file.
2. Sign in with your DreamCompute username and password. Credentials are stored in the iOS Keychain.
3. Optionally enable the **Face ID / Touch ID lock** in Settings.
4. Tap an instance → **Open Console** to launch the VNC console.
5. To paste text as keystrokes, open **Paste as Typed**, review or format the text, then tap **Type into Console**.

---

## 🛠 Build from source

Requirements: macOS with Xcode 27+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen generate
open DreamCompute.xcodeproj
```

Run the unit tests:

```bash
xcodebuild -scheme DreamCompute -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

Build an unsigned device archive:

```bash
xcodebuild -scheme DreamCompute -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
```

### ✅ Tests

**65/65 unit tests passing** on Xcode 27.2 for v1.0.12 (build 13).

---

## 📝 Changelog

### v1.0.12 (build 13)
- Fixed SSH against Ubuntu 22.04/24.04: public IPv4 selection, keyboard-interactive/PAM, RSA SHA-2, PEM/ECDSA keys, and address fallback.
- SSH failures now print the full error in the terminal instead of a truncated generic status.
- Removed the duplicate SwiftTerm keyboard accessory bar.

### v1.0.11 (build 12)
- Added SSH and serial terminals with scrollback, direct selection, Copy Screen, and Copy All.
- Improved VNC copy with Copy Screen / Copy All, OCR scrollback caching, and English-only monospace cleanup.

### v1.0.10 (build 11)
- New cupped DreamHost crescent app icon.
- Added the **Paste as Typed** review sheet (Trim, Single Line, Clear, Paste Clipboard, character/line count, Press Enter at end toggle).
- Settings → About shows Version 1.0.10 (11).

### v1.0.9
- Biometric app lock: require Face ID, Touch ID, or the device passcode before restoring saved credentials; hide instance data in the app switcher while locked.

### v1.0.8
- Held Caps Lock pulse (50 ms, separate WebSocket frames), release sticky Shift first, and retry the connect reset with the alternate key encoding.

### v1.0.7
- QEMU extended key events (XT scancodes) and Caps button driven only by QEMU LED state.

### v1.0.6
- Caps Lock reset from QEMU LED state, stuck modifier release, and two-way console copy/paste with Live Text, OCR, and RFB clipboard.

### v1.0.5
- Pinch-zoom, pan, and console scrolling.

### v1.0.4
- Compact console and shifted VNC keys.

### v1.0.3
- Fixed console hang and Keyboard button; native URLSession WebSocket bridge and native keyboard input.

### v1.0.2
- Fixed the noVNC handshake; added Web Fallback.

### v1.0.1
- Keystone sign-in fallback when project listing is forbidden; openrc.sh import.

### v1.0.0
- Initial release: Keystone v3 sign-in, Nova instance dashboard, and bundled noVNC console.

---

## 📄 License & third-party

The bundled [noVNC](https://github.com/novnc/noVNC) client is licensed under MPL 2.0 — see [`DreamCompute/Resources/Console/novnc/LICENSE.txt`](DreamCompute/Resources/Console/novnc/LICENSE.txt).

SSH uses [Citadel](https://github.com/orlandos-nl/Citadel) and the terminal view uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).

DreamCompute and DreamHost are trademarks of DreamHost, LLC. This project is an independent client and is not affiliated with or endorsed by DreamHost.
