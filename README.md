# AmazonCompat — iOS 14 compatibility tweak for Amazon (Amazon India, `com.amazon.AmazonIN`)

A MobileSubstrate tweak that makes Amazon 21.18.0 run on iOS 14.3 (arm64, rootful
`iphoneos-arm`, tested with Taurine) and adds a version/iOS spoof plus a narrow
jailbreak-detection bypass.

## Sileo / Zebra source

`https://mastershivnath007.github.io/tweaks-repo/` — the single source for all tweaks (SwiggyJBBypass + AmazonCompat). Add it in Sileo/Zebra or install directly from it.

## What it does

- **NULL weak-import slot repair (the iOS 14 fix):** Amazon 21.18.0's main image has
  a weak-bound `__got` slot at offset `0x311e810` that is expected to hold
  `AVAudioSessionCategoryPlayback`. On iOS 14 dyld leaves it NULL, which crashes the
  app. A constructor writes the real symbol address (resolved via
  `AVFoundation` / `dlsym`, with a retained `CFString` fallback) into the slot using
  `vm_protect(VM_PROT_READ|VM_PROT_WRITE|VM_PROT_COPY)`, with a bounds check against
  the main image's mapped span and one late re-check after 0.25 s. It only touches
  the listed slot; it does not hook Amazon code. Logs go to `/var/tmp/amazoncompat.log`.
- **Version / iOS spoof** (swizzles on Foundation/UIKit):
  - `-[NSBundle infoDictionary]` and `-[NSBundle objectForInfoDictionaryKey:]` report
    `CFBundleShortVersionString = 27.13.2` and `CFBundleVersion = 9999` for the main bundle.
  - `-[UIDevice systemVersion]` returns `15.0`.
  - `-[NSProcessInfo operatingSystemVersionString]` returns `Version 15.0 (Build 19A346)`.
- **Narrow jailbreak bypass:**
  - `-[NSFileManager fileExistsAtPath:]` returns `NO` for common jailbreak paths
    (Cydia/Sileo/Zebra/unc0ver/Taurine binaries, `/etc/apt`, `/var/jb`, `/var/lib/dpkg`, etc.).
  - `-[UIApplication canOpenURL:]` returns `NO` for `cydia://`, `sileo://`, `zbra://`, `filza://`.

## Tested configuration

- **Tweaked app:** Amazon India `com.amazon.AmazonIN`, IPA version **21.18.0 (build 574585.0)**, original Apple-signed App Store IPA (untouched binary, FairPlay cryptid 1)
- **Device:** iPhone 12 mini (iPhone13,1), **iOS 14.3 (18C66)**, jailbreak **Taurine** (rootful, no `/var/jb`)
- **Tweak version:** AmazonCompat **0.0.2**
- **Display:** native resolution confirmed 375x812 pt @3x (nativeBounds 1080x2340, nativeScale 2.88)
- **Spoofs active:** `CFBundleShortVersionString` 27.13.2, `CFBundleVersion` 9999, `UIDevice.systemVersion` 15.0, `operatingSystemVersionString` "Version 15.0 (Build 19A346)"; JB probe paths + `cydia://`/`sileo://`/`zbra://`/`filza://` URLs return false/NO
- **Requires the app's original IPA** (not any minOS-patched or re-signed repack).
- May work on other iOS 14.x; untested. Not tested on other iOS versions or other Amazon bundle ids.

Not for rootless jailbreaks (no `/var/jb` layout support in the package).

## Install

Download the `.deb` from the Releases page and install:

```sh
dpkg -i com.nightwind.amazoncompat_0.0.2-1_iphoneos-arm.deb
```

Or add the unified Sileo source:

`https://mastershivnath007.github.io/tweaks-repo/`

then install **AmazonCompat**. Respring after installing and launch Amazon.
(The old per-tweak source has been retired; the unified source above is the only one to add.)

## Build from source

Requires [Theos](https://theos.dev) with an iOS 14+ SDK installed.

```sh
make THEOS=$HOME/theos FINALPACKAGE=1
make package THEOS=$HOME/theos
```

Or use the GitHub Actions workflow (`.github/workflows/build.yml`): manual
`workflow_dispatch` or push a `v*` tag; the `.deb` is uploaded as a build artifact.
