<p align="center">
  <img src="docs/images/hero.png" alt="DreamCompute for iOS — OpenStack instances, native SSH terminal, and VNC console" width="100%">
</p>

<h1 align="center">DreamCompute for iOS</h1>

<p align="center">
  <img alt="Version 1.0.15 (build 16)" src="https://img.shields.io/badge/version-1.0.15%20(build%2016)-4f6df5">
  <img alt="Platform iOS 17+" src="https://img.shields.io/badge/platform-iOS%2017%2B-1f2a5a">
  <img alt="iPhone Duo optimized" src="https://img.shields.io/badge/iPhone%20Duo-native%20full--bleed-7c3aed">
  <img alt="Tests 78/78 passing" src="https://img.shields.io/badge/unit%20tests-78%2F78%20passing-14b8a6">
</p>

**DreamCompute** is a native SwiftUI client for [DreamHost DreamCompute](https://www.dreamhost.com/cloud/computing/) (OpenStack). Manage Ubuntu cloud instances from iPhone, open a native SSH terminal or the noVNC hypervisor console, and type clipboard text into the guest — all behind an optional Face ID / Touch ID app lock.

- **Bundle ID:** `co.taney.dreamcompute`
- **Current version:** `1.0.15` (build `16`)
- **Default Keystone endpoint:** `https://iad2.dreamcompute.com:5000/v3`

---

## Latest build — v1.0.15 (build 16)

| | |
|---|---|
| **Release** | [DreamCompute v1.0.15 (build 16)](https://github.com/taney/dreamcompute-ios/releases/tag/v1.0.15-b16) |
| **Direct download** | [DreamCompute-v1.0.15-b16-unsigned.ipa](https://github.com/taney/dreamcompute-ios/releases/download/v1.0.15-b16/DreamCompute-v1.0.15-b16-unsigned.ipa) (unsigned, 6,153,877 bytes) |
| **Highlights** | App lock no longer tears down an active SSH terminal · 5-minute unlock grace by default · Settings → About shows **Version 1.0.15 (16)** |

### What's new in 1.0.15

- **SSH stays on screen across app lock:** the biometric lock is an overlay on top of the current screen, including an open SSH terminal. Returning from a short app switch no longer pops back to the Instances list or drops scrollback.
- **Unlock grace period:** DreamCompute records when the app actually enters the background and locks on return only after the selected timeout. The default is **5 minutes**. Settings → Security → **Require Unlock After** offers Immediately, 1 minute, 5 minutes, 15 minutes, and Never. Transient inactive states such as Control Center do not lock.
- **Cancel stays quiet:** cancelling Face ID or Touch ID leaves the lock overlay and Unlock button in place, without a raw `"cancelled"` alert.
- **Version display:** Settings → About shows **Version 1.0.15 (16)**.

### What's new in 1.0.14

- **SSH edge insets:** terminal text, the Esc accessory key, and the back chevron no longer sit flush against the curved left edge. The terminal, header, and accessory bar use horizontal safe-area padding plus 12–16 pt inner padding, and the PTY column count is recalculated from the inset width so lines wrap inside the visible area.
- **Version display:** Settings → About shows **Version 1.0.14 (15)**.

### What's new in 1.0.13

- **Copy and Paste menus:** the SSH/serial top bar now has two buttons. **Copy** opens Copy Screen, Copy All, and Copy Error. **Paste** opens Paste (clipboard text, no Enter) and Paste & Run (clipboard text plus Enter). Empty clipboard and disconnected sessions show a short toast.
- **SSH keep-alive:** while an SSH session is connected, DreamCompute sends OpenSSH keepalives every 15 seconds. Switching away from the app starts a background grace window so a quick copy-paste trip does not drop the socket.
- **Auto-reconnect:** if iOS still closes the socket, returning to the app reconnects with the same host, credentials, and key. Scrollback stays in place, with `[Reconnecting...]` and `[Reconnected]` status lines. Settings → Console → **Reconnect SSH on Return** is on by default.
- **Version display:** Settings → About shows **Version 1.0.13 (14)**.

---

## Features

- **OpenStack / DreamCompute instance management** — Keystone v3 username/password sign-in, project discovery, openrc.sh import, and a Nova instances dashboard with status, flavor, image, public/floating IPs, private IPs, power actions (start, stop, soft/hard reboot), and the console log. Horizon remains one tap away for volumes, networks, and snapshots.
- **Native SSH terminal** — connect with a password (including keyboard-interactive/PAM) or an OpenSSH Ed25519/ECDSA or Horizon PEM key. SSH prefers the instance public IPv4, then public IPv6, then private addresses, and retries the other addresses if the first connect fails. RSA keys are signed with `rsa-sha2-256` so Ubuntu 22.04/24.04 OpenSSH accepts them. The terminal keeps full scrollback, supports direct text selection, and uses a single keyboard accessory bar (Esc, Tab, Ctrl, Ctrl-C, Ctrl-D, `~`, `|`, `/`, `-`, arrows, Paste). Top-bar **Copy** and **Paste** menus cover Copy Screen, Copy All, Copy Error, Paste, and Paste & Run. Background keepalives and auto-reconnect keep a session usable across short app switches.
- **Serial console** — requests Nova `remote-consoles` (`protocol: serial`, `type: serial`) and falls back to `os-getSerialConsole`. DreamCompute documents noVNC; serial works only when the cloud enables `nova-serialproxy`.
- **Interactive VNC console** — bundled noVNC client over a native binary WebSocket bridge, Fit / Fill / 1:1 scaling, pinch-zoom and pan, two-finger wheel scrolling, Touch and Trackpad pointer modes, a native iOS keyboard, an accessory key bar, Caps Lock reset from QEMU LED state, QEMU extended key events, **Copy Screen** / **Copy All** with cached OCR and Live Text selection, and a Web Fallback to Nova's raw console URL.
- **Paste as Typed** — a formatting and review box before VNC keystrokes are sent, with **Trim**, **Single Line**, **Clear**, **Paste Clipboard**, character/line count, and a **Press Enter at end** toggle.
- **Face ID / Touch ID app lock** — saved credentials and cloud instances stay hidden until you unlock with biometrics or the device passcode, and instance data is hidden in the app switcher while the lock is enabled. The lock is an overlay, so an open SSH terminal stays mounted. **Require Unlock After** defaults to 5 minutes, so a short copy/paste switch does not prompt.
- **Native iPhone Duo layout** — edge-to-edge, full-bleed layout that adapts between compact iPhone widths and the unfolded iPhone Duo display, with no letterboxing.
- **Demo mode** — explore the UI with sanitized sample instances (`demo-web-01`, `demo-db-02`, documentation addresses such as `203.0.113.10`) without live credentials.

## Screenshots

All screenshots use sanitized demo data.

<p align="center">
  <img src="docs/images/dashboard.png" alt="Demo instances dashboard with demo-web-01" width="24%">
  &nbsp;
  <img src="docs/images/ssh-terminal.png" alt="SSH terminal for demo-web-01 with Copy and Paste menus" width="24%">
  &nbsp;
  <img src="docs/images/vnc-console.png" alt="VNC console for demo-web-01" width="24%">
  &nbsp;
  <img src="docs/images/paste-as-typed.png" alt="Paste as Typed review sheet" width="24%">
</p>
<p align="center"><sub>Instances · SSH Copy / Paste · VNC console · Paste as Typed</sub></p>

<p align="center">
  <img src="docs/images/ssh-copy-menu.png" alt="SSH Copy menu with Copy Screen, Copy All, and Copy Error" width="24%">
  &nbsp;
  <img src="docs/images/ssh-paste-menu.png" alt="SSH Paste menu with Paste and Paste & Run" width="24%">
  &nbsp;
  <img src="docs/images/settings-about.png" alt="Settings About showing Version 1.0.15 (16)" width="24%">
  &nbsp;
  <img src="docs/images/home-screen-icon.png" alt="DreamCompute app icon on the Home Screen" width="24%">
</p>
<p align="center"><sub>Copy menu · Paste menu · Settings → About · Home Screen icon</sub></p>

---

## Install (sideloading the unsigned IPA)

The release IPA is **unsigned**, so it must be signed with your own Apple ID or a signing service before it will install on a device.

1. Download [`DreamCompute-v1.0.15-b16-unsigned.ipa`](https://github.com/taney/dreamcompute-ios/releases/download/v1.0.15-b16/DreamCompute-v1.0.15-b16-unsigned.ipa) from the [latest release](https://github.com/taney/dreamcompute-ios/releases/tag/v1.0.15-b16).
2. Sign and install it with one of:
   - **A sideloading tool** such as SideStore, AltStore, or Sideloadly, which re-signs the IPA with your Apple ID.
   - **A signing service** that provides a signing certificate.
   - **Xcode:** install to a connected device from a locally built, signed copy (see [Build from source](#build-from-source)).
3. On the device, trust the developer profile if prompted (**Settings → General → VPN & Device Management**), then open DreamCompute.
4. Sign in with your DreamCompute Keystone credentials, or choose **Demo** mode to explore without an account.

> Free Apple ID signatures expire after 7 days; refresh the app with your sideloading tool before then.

## Getting started

1. Open **Settings** and confirm the **Region** (default `iad2`) and **Keystone** URL, or import an OpenStack `openrc.sh` file.
2. Sign in with your DreamCompute username and password. Credentials are stored in the iOS Keychain.
3. Optionally enable the **Face ID / Touch ID lock** in Settings.
4. Tap an instance → **Open SSH** for the native terminal, or **Open Console** for VNC.
5. In SSH, use the top-bar **Copy** and **Paste** menus. In VNC, open **Paste as Typed**, review the text, then tap **Type into Console**.

---

## Build from source

Requirements: macOS with Xcode 27+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen generate
open DreamCompute.xcodeproj
```

Run the unit tests:

```bash
xcodebuild -scheme DreamCompute -destination 'platform=iOS Simulator,name=iPhone 27.2' test
```

Build an unsigned device archive:

```bash
xcodebuild -scheme DreamCompute -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
```

### Tests

**78/78 unit tests passing** on Xcode 27.2 for v1.0.15 (build 16).

---

## Changelog

### v1.0.15 (build 16)
- Kept the SSH terminal mounted under a non-destructive app-lock overlay so a short app switch no longer returns to the Instances list.
- Defaulted Require Unlock After to 5 minutes and added 15 minutes and Never. Inactive peeks do not lock.
- Cancelling biometrics no longer shows a raw cancelled alert.
- Settings → About shows Version 1.0.15 (16).

### v1.0.14 (build 15)
- Added horizontal safe-area insets and inner padding to the SSH terminal, accessory bar, and header so text and keys no longer clip on iPhone Duo.
- Recalculated PTY columns from the inset terminal width.
- Settings → About shows Version 1.0.14 (15).

### v1.0.13 (build 14)
- Replaced the SSH top-bar Copy Screen / Copy All / Copy Error pills with **Copy** and **Paste** menus, including Paste & Run.
- Added SSH keepalives, a background grace window, and auto-reconnect that preserves terminal scrollback.
- Settings → About shows Version 1.0.13 (14).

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

## License & third-party

The bundled [noVNC](https://github.com/novnc/noVNC) client is licensed under MPL 2.0 — see [`DreamCompute/Resources/Console/novnc/LICENSE.txt`](DreamCompute/Resources/Console/novnc/LICENSE.txt).

SSH uses [Citadel](https://github.com/orlandos-nl/Citadel) and the terminal view uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).

DreamCompute and DreamHost are trademarks of DreamHost, LLC. This project is an independent client and is not affiliated with or endorsed by DreamHost.
