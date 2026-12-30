# Third-party notices

## Fusée Launcher (GPLv2)

`Sources/SwitchKit/RCM.swift` is based on Fusée Launcher and contains its `intermezzo.bin`, byte for byte. This is why
MacRCM as a whole is distributed under the GNU General Public License, version 2 only; see [LICENSE](LICENSE).

    This file is part of Fusée Launcher
    Copyright (C) 2018 Mikaela Szekely <qyriad@gmail.com>
    Copyright (C) 2018 Kate Temkin <k@ktemkin.com>
    Fusée Launcher is licensed under the terms of the GNU GPLv2

The source of `intermezzo.bin` is in `third-party/intermezzo`, unchanged, with the Makefile that builds it. The original repository
is no longer online. The files were taken on 2026-12-30 from the copy at <https://github.com/matiargs/fusee-launcher>.

## CrystalRCM and switcheroo

The USB sequence in `RCM.swift` follows [CrystalRCM](https://github.com/prayerie/CrystalRCM) by prayerie, which describes itself as a Swift
translation of Fusée Launcher and is published under the GPLv3, and [switcheroo](https://github.com/budde25/switcheroo)
by budde25 (GPL-2.0-or-later).

## macmtp (MIT)

`Sources/MTPKit` and parts of `Sources/TerminalUI` come from macmtp by the same author.

```
MIT License

Copyright (c) 2026 xMikeyzZ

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

## Logo

The logo is based on the FIGlet font "Bloody", converted by patorjk (Patrick Gillespie) and distributed with
[figlet.js](https://github.com/patorjk/figlet.js) under this license:

```
The MIT License (MIT)

Copyright (C) 2014-present Patrick Gillespie and other contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```
