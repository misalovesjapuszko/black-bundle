<p align="center">
  <img src="Misasigner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="132" alt="Black Bundle icon" />
</p>

<h1 align="center">Black Bundle</h1>

<p align="center">
  <strong>Apple Account provisioning, a SideStore-style store, and fast on-device IPA signing.</strong><br>
  Sign in with your Apple ID. No .p12 or .mobileprovision export from a computer.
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

Black Bundle is a private iOS sideloader. It signs `.ipa` files on the device with the Swift,
zsign-compatible [RorkSign](https://github.com/rorkai/rork-sign) engine, or lets you browse a
store and install apps in one flow.

Sign in with an Apple Account and Black Bundle asks Apple for a development certificate and a
wildcard provisioning profile — no Keychain export and no developer portal trip. The store reads
AltStore/SideStore-compatible sources, downloads IPAs, signs them with your Apple identity, and
installs them through Black Bundle's own loopback tunnel.

The embedded tunnel is local. It is not a remote VPN, and installation does not need Wi-Fi,
cellular, or a home network after the one-time pairing file is imported.

## Highlights

| Capability | Detail |
| --- | --- |
| **Apple Account** | Apple ID + 2FA sign-in, on-device certificate and profile creation |
| **Store** | AltStore/SideStore sources, search, download, sign, install |
| **Signer** | On-device re-signing with bundle ID, name, version, and minimum iOS rewrites |
| **Speed** | Persistent Mach-O signature cache + uncompressed fast mode |
| **Refresh** | Fresh Apple profiles, reminders, and auto-refresh when the app opens |
| **Install** | Built-in loopback tunnel; no StosVPN/LocalDevVPN, no Wi-Fi |
| **Fallback** | Manual `.p12` + `.mobileprovision` import for advanced use |

## Features

- Sign in with an Apple Account, including trusted-device or SMS two-factor codes.
- Create and reuse a development certificate locally.
- Create a wildcard development profile that covers the app and its nested extensions.
- Browse SideStore and community sources, search apps, and open app details.
- Download an IPA, import it, sign it, and install it from one button.
- Add, remove, and refresh custom AltStore/SideStore-compatible sources.
- Import IPAs from Files with app metadata and icon extraction.
- Manage manual certificates and provisioning profiles when you do not want Apple Account provisioning.
- Rewrite bundle identifier, display name, version, and minimum OS.
- Remove extensions, Watch apps, or `UISupportedDevices`; enable Files app access.
- Sign app bundles inside-out, including nested frameworks and extensions when covered.
- SHA-256-only CodeDirectories.
- Persistent cache and fast stored-ZIP output.
- Per-app refresh status, profile-expiry dates, and one-tap refresh.
- Local notifications before the signing profile expires.
- Auto-refresh due apps on launch; with an Apple Account it requests a fresh profile from Apple.
- Built-in packet tunnel (Network Extension) for installation.
- Advanced direct `MobileInstallation` path for specially entitled builds.
- Share/export the signed IPA when installation is not available.

## How it works

```mermaid
flowchart LR
    A[Apple Account] --> B[Certificate + wildcard profile]
    S[Store source] --> C[Download IPA]
    C --> D[Unpack Payload]
    B --> E[Code sign]
    D --> E
    E --> F[Signed IPA]
    F --> G[Share / Files]
    F --> H[Built-in local tunnel]
    H --> I[Install on device]
    J[Profile expiry] --> K[Reminders]
    K --> L[Auto-refresh / Refresh now]
    L --> B
```

## Requirements

- **iOS 17.0+** on the target device.
- **Xcode 16.3+** (Swift 6.1 toolchain for the resolved package graph).
- An **Apple Account** for automatic provisioning. A free account works for signing and
  refresh; paid accounts have longer profiles and more App IDs.
- A paid **Apple Developer** team with the **Network Extension**
  (`packet-tunnel-provider`) capability to build the embedded installer target.
- A one-time pairing file generated on a computer for on-device installation.
- Optional: your own `.p12` and `.mobileprovision` for manual signing.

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
`IDevice.xcframework` and the OpenSSL framework used by AltSign.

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

## Set up Apple Account signing

1. Import a pairing file once in **Settings → Device install**. It contains the device UDID
   Apple needs for a development profile.
2. Open **Store** and tap **Sign In** on the Apple Account card.
3. Enter your Apple ID and password. Complete the two-factor prompt.
4. Choose a development team if the account has more than one.
5. Tap **Prepare signing certificate & profile**, or just install an app — Black Bundle creates
   the certificate and wildcard profile on demand.

The password is sent to Apple and is not stored. The Apple session token and anisette device
state are stored in the Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.

### Anisette

Apple's sign-in handshake needs anisette device data. Black Bundle uses an AltStore/SideStore
compatible anisette server. The server brokers device-identity headers only; it never receives
your Apple password, certificates, profiles, or app contents. You can choose another server, or run your own anisette-v3 server and enter its URL in
**Apple Account**. A secondary Apple Account is recommended.

## Store

The Store tab ships with **SideStore Official** and **SideStore Community** sources. Add any
AltStore/SideStore-compatible JSON source from **Sources**.

Tap an app to see its description and version, then **Install**. Black Bundle downloads the IPA
from the source, imports it, requests a profile, signs it, and installs it through the built-in
tunnel. If an app is already in your library, the detail screen offers **Open in Apps**.

## Manual signing

Manual signing remains available in **Settings → Manual signing files**:

1. Import a `.p12` certificate and matching `.mobileprovision`.
2. Open an app from the library, choose **Sign IPA**, and select the certificate and profile.
3. Share/export the signed IPA, or install it.

Manual files are useful when the Apple Account flow cannot cover a special entitlement, app
extension, or team.

## Installation

Black Bundle embeds its own loopback packet tunnel. Installation is fully offline after setup:

1. Generate a pairing file once on a computer with
   [PlumeImpactor](https://github.com/claration/Impactor#pairing-file).
2. In Black Bundle, open **Settings → Device install** and import the pairing file.
3. Tap **Start local tunnel** once and allow the VPN configuration prompt.
4. Sign an app from Store or the library, then tap **Install**.

`10.7.0.1` is routed back to the phone itself. No external VPN app, Wi-Fi, cellular, or remote
server is used. The pairing file is stored in the app's Documents folder, excluded from
backups, and never uploaded.

> The embedded tunnel requires the paid Network Extension entitlement. On a free account, use
> **Share signed IPA** with AltStore/SideStore or another companion installer.

## Refresh & auto-refresh

Black Bundle stores the signing profile expiration for every signed app.

- **Refresh reminders** — local notifications 1, 2, or 3 days before expiry.
- **Auto-refresh** — when enabled, opening Black Bundle re-signs due apps and reinstalls them
  through the built-in tunnel.
- **Refresh now** — available per app and from the library banner.

With an Apple Account signed in, auto-refresh asks Apple for a fresh certificate/profile before
re-signing. Without an Apple Account it uses the newest imported profile. iOS does not allow
reliable background signing, so auto-refresh runs when the app opens. Keep Black Bundle open
until it finishes.

## Project layout

| Path | Responsibility |
| --- | --- |
| `Misasigner/MisasignerApp.swift` | App entry point, tabs, scene lifecycle |
| `Misasigner/AppModel.swift` | State, signing orchestration, Apple Account and refresh coordination |
| `Misasigner/Models.swift` | Library, credentials, Apple Account, store, and signing models |
| `Misasigner/Stores.swift` | App paths, Keychain, profile inspection |
| `Misasigner/Services.swift` | Metadata extraction, signing, direct install |
| `Misasigner/AppleAccountService.swift` | Anisette client and AltSign async bridge |
| `Misasigner/AppleAccountView.swift` | Apple ID sign-in, 2FA, team, certificate controls |
| `Misasigner/StoreService.swift` | AltStore/SideStore source parsing and downloads |
| `Misasigner/StoreView.swift` | Store browse, featured apps, app details, install flow |
| `Misasigner/StoreSourcesView.swift` | Source management |
| `Misasigner/PairingInstaller.swift` | Pairing import, UDID, installation over the tunnel |
| `Misasigner/RefreshService.swift` | Local notification scheduling |
| `Misasigner/LoopbackTunnel.swift` | Network Extension configuration/start/stop |
| `Misasigner/Components.swift` | Icons, badges, cards, progress UI |
| `Misasigner/LibraryView.swift` | Library, import, search, refresh banner |
| `Misasigner/AppDetailView.swift` | App details, signing, refresh, install, export |
| `Misasigner/SignFlowView.swift` | Signing options, Apple Account provisioning, preflight, progress |
| `Misasigner/CredentialsView.swift` | Manual certificate and profile management |
| `Misasigner/SettingsView.swift` | Apple Account, speed, refresh, storage, device install, about |
| `TunnelProvider/PacketTunnelProvider.swift` | Local loopback Network Extension |
| `Vendor/AltSign` | SideStore Swift AltSign package (Apple API + provisioning) |
| `.github/workflows/build.yml` | GitHub Actions unsigned IPA build |

## Security

- Signing happens entirely on-device. No analytics, telemetry, or cloud signing.
- The Apple password is sent only to Apple and is never stored.
- Apple session tokens and anisette device state are stored in the Keychain with
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
- Certificate passwords are stored in the Keychain with
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
- The anisette server receives a device pseudonym and Apple provisioning relay data, never your
  password, certificate, or app contents.
- Imported IPAs and credential files live in the app container; imported/signed IPAs are
  visible in the Files app because file sharing is enabled.
- The embedded tunnel only connects to `10.7.0.1` locally. It does not contact a remote server.
- Pairing files are sensitive device credentials. Keep them private.

## Limitations

- Apple Account provisioning uses Apple's unofficial developer services API. Apple can change it
  or rate-limit accounts. Use a secondary account.
- Free Apple Accounts have seven-day profiles and App ID/active-app limits.
- The wildcard profile covers normal app bundles. Apps that require special entitlements, App
  Groups, or per-extension profiles may need manual signing.
- If a team already has a development certificate without its private key, Black Bundle will not
  revoke it automatically. Use **Reset signing certificate** only if you accept that apps signed
  with the old certificate may stop working.
- Building the embedded installer still requires a paid team with the Network Extension
  entitlement.
- A one-time pairing file from a computer is still required for on-device installation.
- Pairing installation loads the signed IPA into memory before upload. Very large IPAs are
  better exported to a desktop companion.
- The direct `MobileInstallation` installer is off by default and only works with special
  entitlements (TrollStore/jailbroken or equivalent).
- The app is not App Store-distributable as-is; it uses private installation APIs.

## Third-party

| Project | License | Use |
| --- | --- | --- |
| [AltSign (SideStore)](https://github.com/SideStore/AltSign) | MIT (upstream) | Swift Apple API and provisioning implementation |
| [OpenSSL](https://github.com/krzyzanowskim/OpenSSL) | Apache-2.0 | PKCS#12 and CSR support for AltSign |
| [RorkSign](https://github.com/rorkai/rork-sign) | Apache-2.0 | Swift code-signing engine |
| [IDeviceKit](https://github.com/khcrysalis/IDeviceKit) | MIT | On-device installation transport |
| [IDevice](https://github.com/jkcoxson/idevice) | MIT | libimobiledevice bindings |
| [StosVPN](https://github.com/SideStore/StosVPN) | MIT | `PacketTunnelProvider` basis |
| [zsign](https://github.com/zhlynn/zsign) | MIT | Behavioral reference only; not compiled |

Black Bundle is an independent private project and is not affiliated with Apple.

---

<p align="center">
  <sub>Sign in once. Browse the store. Keep your pairing file private.</sub>
</p>
