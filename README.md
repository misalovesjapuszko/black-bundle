<p align="center">
  <img src="Misasigner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="132" alt="Black Bundle icon" />
</p>

<h1 align="center">Black Bundle</h1>

<p align="center">
  <strong>Fast on-device iOS IPA signing, refresh reminders, and a built-in installer.</strong><br>
  No Objective-C in the app. No external VPN apps. No Wi-Fi required for signing or installing.
</p>

<p align="center">
  <a href="https://github.com/misalovesjapuszko/black-bundle/actions/workflows/build.yml">
    <img src="https://github.com/misalovesjapuszko/black-bundle/actions/workflows/build.yml/badge.svg" alt="Build status">
  </a>
  <img src="https://img.shields.io/badge/iOS-17%2B-black" alt="iOS 17+">
  <img src="https://img.shields.io/badge/Swift-5.0-F05138" alt="Swift 5">
  <img src="https://img.shields.io/badge/signing-zsign--compatible-5B3BD6" alt="zsign compatible">
  <img src="https://img.shields.io/badge/repository-private-lightgrey" alt="Private repository">
</p>

---

## What is Black Bundle?

Black Bundle is a private iOS sideloader that signs `.ipa` files directly on the device. It
uses the Swift, zsign-compatible [RorkSign](https://github.com/rorkai/rork-sign) engine, stores
credentials locally, and ships with its own loopback Network Extension for installation.

The signing and export path is completely standalone. The embedded tunnel is only used by the
optional **Install** button, and it is local loopback — not a remote VPN, and not dependent on
Wi-Fi or a home network.

## Highlights

| Capability | Detail |
| --- | --- |
| **Signer** | On-device re-signing with bundle ID, name, version, and minimum iOS rewrites |
| **Speed** | Persistent Mach-O signature cache + uncompressed fast mode |
| **Credentials** | `.p12` + `.mobileprovision`, password stored in the iOS Keychain |
| **Preflight** | Team match, expiry, device coverage, and bundle-ID authorization checks |
| **Refresh** | Profile-expiry reminders and auto-refresh when Black Bundle opens |
| **Install** | Built-in loopback tunnel; no StosVPN/LocalDevVPN, no Wi-Fi |
| **Export** | Share/save the signed IPA at any time |

## Features

- Import IPAs with app metadata and icon extraction.
- Manage certificates and provisioning profiles in one place.
- Rewrite bundle identifier, display name, version, and minimum OS.
- Remove extensions, Watch apps, or `UISupportedDevices`; enable Files app access.
- Sign app bundles inside-out, including nested frameworks and extensions when covered.
- SHA-256-only CodeDirectories.
- Persistent cache and fast stored-ZIP output.
- Per-app refresh status, profile-expiry dates, and one-tap refresh.
- Local notifications before the signing profile expires.
- Auto-refresh due apps on launch using the newest matching imported profile.
- Built-in packet tunnel (Network Extension) for installation.
- Advanced direct `MobileInstallation` path for specially entitled builds.
- Share/export the signed IPA when installation is not available.

## How it works

```mermaid
flowchart LR
    A[IPA] --> B[Unpack Payload]
    C[.p12 identity] --> D[Code sign]
    E[.mobileprovision] --> D
    B --> D
    D --> F[Signed IPA]
    F --> G[Share / Files]
    F --> H[Built-in local tunnel]
    H --> I[Install on device]
    J[Profile expiry] --> K[Reminders]
    K --> L[Auto-refresh / Refresh now]
    L --> D
```

## Requirements

- **iOS 17.0+** on the target device.
- **Xcode 16.3+** (Swift 6.1 toolchain for the resolved package graph).
- A paid **Apple Developer** account with the **Network Extension**
  (`packet-tunnel-provider`) capability for the embedded tunnel.
- Your own `.p12` signing certificate and matching `.mobileprovision`.
- A one-time pairing file generated on a computer for on-device installation.

The committed target includes the Network Extension entitlement, so building and installing it
as-is requires a paid team; a free personal team cannot provision `packet-tunnel-provider`.
Signing and export do not use the tunnel at runtime. If you only need the signer, remove the
`TunnelProvider` target from **Embed App Extensions** and the
`com.apple.developer.networking.*` keys from `Misasigner/BlackBundle.entitlements` before
building.

## Build

```bash
git clone git@github.com:misalovesjapuszko/black-bundle.git
cd black-bundle
open Misasigner.xcodeproj
```

1. In **Build Settings**, set `APP_BUNDLE_IDENTIFIER` to your unique identifier.
   Both `BlackBundle` and `TunnelProvider` derive their bundle IDs from it.
2. In **Signing & Capabilities**, choose your paid team for both targets.
3. Enable **Network Extensions** on both App IDs in the developer portal if Xcode does not do it.
4. Select your iPhone and run.

The first build downloads Swift packages, including the roughly 190 MB IDeviceKit
`IDevice.xcframework`.

## GitHub Actions

The [`Build`](.github/workflows/build.yml) workflow runs on every push to `main` and on pull
requests. It:

- selects the latest stable Xcode on a macOS runner,
- validates every plist and entitlement file,
- resolves the Swift packages,
- builds `BlackBundle` for a generic iOS device with code signing disabled,
- packages and uploads an unsigned `BlackBundle-unsigned.ipa` artifact.

CI is compile-only. Signing and on-device installation require your own credentials and
entitlements, so they are intentionally not part of CI. The uploaded IPA must be signed before
it can be installed.

> macOS runners consume Actions minutes at 10×. On a private repository, make sure the
> account's payment method and spending limit allow macOS runners before relying on the badge.

## Installation

Black Bundle embeds its own loopback packet tunnel. Installation is fully offline after setup:

1. Generate a pairing file once on a computer with
   [PlumeImpactor](https://github.com/claration/Impactor#pairing-file).
2. In Black Bundle, open **Settings → Device install** and import the pairing file.
3. Tap **Start local tunnel** once and allow the VPN configuration prompt.
4. Sign an app, then tap **Install**.

`10.7.0.1` is routed back to the phone itself. No external VPN app, Wi-Fi, cellular, or remote
server is used. The pairing file is stored in the app's Documents folder, excluded from
backups, and never uploaded.

> The embedded tunnel requires the paid Network Extension entitlement. On a free account, use
> **Share signed IPA** with AltStore/SideStore or another companion installer.

## Refresh & auto-refresh

Black Bundle stores the signing profile expiration for every signed app.

- **Refresh reminders** — local notifications 1, 2, or 3 days before expiry.
- **Auto-refresh** — when enabled, opening Black Bundle re-signs due apps with the newest
  matching profile and reinstalls them through the built-in tunnel.
- **Refresh now** — available per app and from the library banner.

Auto-refresh **cannot issue a new Apple provisioning profile**. Import a fresh
`.mobileprovision` before expiry; Black Bundle will use it. iOS does not allow reliable
background signing, so auto-refresh runs when the app opens. Keep Black Bundle open until it
finishes.

## Project layout

| Path | Responsibility |
| --- | --- |
| `Misasigner/MisasignerApp.swift` | App entry point, tabs, scene lifecycle |
| `Misasigner/AppModel.swift` | State, signing orchestration, refresh coordinator |
| `Misasigner/Models.swift` | Library, credentials, signing and refresh models |
| `Misasigner/Stores.swift` | App paths, Keychain, profile inspection |
| `Misasigner/Services.swift` | Metadata extraction, signing, direct install |
| `Misasigner/PairingInstaller.swift` | Pairing import and installation over the tunnel |
| `Misasigner/RefreshService.swift` | Local notification scheduling |
| `Misasigner/LoopbackTunnel.swift` | Network Extension configuration/start/stop |
| `Misasigner/Components.swift` | Icons, badges, cards, progress UI |
| `Misasigner/LibraryView.swift` | Library, import, search, refresh banner |
| `Misasigner/AppDetailView.swift` | App details, signing, refresh, install, export |
| `Misasigner/SignFlowView.swift` | Signing options, preflight, progress, result |
| `Misasigner/CredentialsView.swift` | Certificate and profile management |
| `Misasigner/SettingsView.swift` | Speed, refresh, storage, device install, about |
| `TunnelProvider/PacketTunnelProvider.swift` | Local loopback Network Extension |
| `.github/workflows/build.yml` | GitHub Actions unsigned IPA build |

## Security

- Signing happens entirely on-device. No analytics, telemetry, or cloud signing.
- Certificate passwords are stored in the Keychain with
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
- Imported IPAs and credential files live in the app container; imported/signed IPAs are
  visible in the Files app because file sharing is enabled.
- The embedded tunnel only connects to `10.7.0.1` locally. It does not contact a remote server.
- Pairing files are sensitive device credentials. Keep them private.

## Limitations

- Signing is only as valid as the certificate/profile pair and device authorization.
- One profile is used as the root fallback for extensions and Watch apps. Apps needing distinct
  per-extension profiles may need extension removal or a covering profile.
- Pairing installation loads the signed IPA into memory before upload. Very large IPAs are
  better exported to a desktop companion.
- Auto-refresh cannot renew Apple certificates or provisioning profiles.
- The direct `MobileInstallation` installer is off by default and only works with special
  entitlements (TrollStore/jailbroken or equivalent).
- The app is not App Store-distributable as-is; it uses private installation APIs.

## Third-party

| Project | License | Use |
| --- | --- | --- |
| [RorkSign](https://github.com/rorkai/rork-sign) | Apache-2.0 | Swift code-signing engine |
| [IDeviceKit](https://github.com/khcrysalis/IDeviceKit) | MIT | On-device installation transport |
| [IDevice](https://github.com/jkcoxson/idevice) | MIT | libimobiledevice bindings |
| [StosVPN](https://github.com/SideStore/StosVPN) | MIT | `PacketTunnelProvider` basis |
| [zsign](https://github.com/zhlynn/zsign) | MIT | Behavioral reference only; not compiled |

Black Bundle is an independent private project and is not affiliated with Apple.

---

<p align="center">
  <sub>Sign your own apps. Keep your pairing file private. No external installers.</sub>
</p>
