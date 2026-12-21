# DreamCompute

Native SwiftUI iOS 17+ client for DreamHost DreamCompute (OpenStack) Ubuntu cloud servers, with a built-in noVNC hypervisor console.

- Bundle ID: `co.taney.dreamcompute`
- Version: `1.0.5` (build `6`)
- Default Keystone: `https://iad2.dreamcompute.com:5000/v3`

## Features

- Keystone v3 username/password auth, project discovery, and Nova catalog lookup
- Instances dashboard with power actions, console log, and one-tap Open Console
- In-app noVNC console with a native binary WebSocket bridge, Fit / Fill / 1:1 scaling, pinch-zoom and pan, two-finger wheel scrolling, clipboard, Touch and Trackpad modes, a native iOS keyboard, an accessory keyboard bar with Scroll and Shift+PgUp/PgDn, and a Web Fallback to Nova's raw console URL
- Demo mode for UI exploration without live credentials
- Adaptive layout for compact iPhone and unfolded iPhone Duo widths

## Build

```bash
xcodegen generate
xcodebuild -scheme DreamCompute -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

Unsigned device archive:

```bash
xcodebuild -scheme DreamCompute -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
```

The bundled noVNC client is MPL 2.0. See `DreamCompute/Resources/Console/novnc/LICENSE.txt`.
