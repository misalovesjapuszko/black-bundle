# AltSign notices

This directory vendors the SideStore **AltSign** Swift package:

- https://github.com/SideStore/AltSign
- Derived from Riley Testut's AltSign: https://github.com/rileytestut/AltSign (MIT)

Black Bundle uses the Apple Account authentication and developer-services API portions of the
package. Local patches add the current GrandSlam client identity handling, expose the
callback operations needed by the app, and report refused two-factor requests.

The package also compiles its native dependencies:

- ldid: https://github.com/SideStore/ldid (MIT)
- libplist: https://github.com/libimobiledevice/libplist (LGPL-2.1)
- corecrypto: Apple open-source corecrypto (Apache-2.0)
- minizip-ng: https://github.com/zlib-ng/minizip-ng (zlib license)

The original AltSign MIT license follows.

```
MIT License

Copyright (c) 2019 Riley Testut

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
