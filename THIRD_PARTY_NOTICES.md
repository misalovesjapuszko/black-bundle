# Third-party notices

Black Bundle includes or links the following open-source projects. Their licenses apply to
their respective code and assets.

## RorkSign

- Project: https://github.com/rorkai/rork-sign
- License: Apache License 2.0
- Use: Swift code-signing engine (`RorkSign` SwiftPM product).

The Apache License 2.0 text is distributed with the RorkSign package at
`LICENSE` in the package checkout.

## IDeviceKit

- Project: https://github.com/khcrysalis/IDeviceKit
- License: MIT
- Use: installation transport and device heartbeat (`IDeviceSwift` SwiftPM product).

## IDevice / libimobiledevice

- Project: https://github.com/jkcoxson/idevice
- License: MIT
- Use: prebuilt `IDevice.xcframework` linked by IDeviceKit.

## StosVPN

- Project: https://github.com/SideStore/StosVPN
- License: MIT
- Use: basis for the embedded `TunnelProvider/PacketTunnelProvider.swift` loopback packet
  tunnel. Black Bundle's implementation is adapted from StosVPN by the SideStore Team.

### MIT License (StosVPN)

```
StosVPN License

Copyright (c) 2025 SideStore Team

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

**Attribution is clearly given** to the original project and author(s) in a
prominent place (e.g., README, About page, or documentation).

Any derived project **must clearly state** that it is **based on** or **uses
code from** the original project.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```


## AltSign (SideStore Swift package)

- Project: https://github.com/SideStore/AltSign
- Upstream: https://github.com/rileytestut/AltSign
- License: MIT heritage (the original AltSign is MIT)
- Use: Apple Account authentication, team/device/certificate/App ID/provisioning profile
  operations. Vendored as a local Swift package under `Vendor/AltSign`.

Black Bundle's Apple Account flow is built on SideStore's Swift AltSign port, which in turn is
derived from Riley Testut's AltSign.

## OpenSSL

- Project: https://github.com/krzyzanowskim/OpenSSL
- License: Apache License 2.0
- Use: PKCS#12 import/export and certificate request handling through AltSign.

## AltSign native dependencies

- ldid: https://github.com/SideStore/ldid (MIT)
- libplist: https://github.com/libimobiledevice/libplist (LGPL-2.1)
- corecrypto: Apple open-source corecrypto (Apache-2.0)
- minizip-ng: https://github.com/zlib-ng/minizip-ng (zlib license)

These are compiled as part of the vendored AltSign package. Their licenses remain in effect.

## zsign

- Project: https://github.com/zhlynn/zsign
- License: MIT
- Use: behavioral reference for code-signing behavior. No zsign source is compiled into the
  app.
