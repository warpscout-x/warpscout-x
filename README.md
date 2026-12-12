# WarpScout-X

<img src="assets/AppIcon.png" alt="WarpScout-X app icon" width="96" height="96">

WarpScout-X is a cross-platform utility for testing IPv4 endpoints on Cloudflare WARP. It can
import WARP account data from JSON or register an account with Cloudflare. For each endpoint it
checks, the app opens a temporary AmneziaWG tunnel for its own diagnostic traffic. A successful
check requires a handshake and a valid HTTPS response from Cloudflare through the tunnel. The app
can also measure tunnel round-trip time, packet loss, and download throughput.

The app exports individual `.conf` profiles for endpoints that pass the checks. A compatible
external VPN client can use the profile to route IPv4 device traffic through Cloudflare WARP.
WarpScout-X itself carries only its diagnostic traffic and uses Cloudflare's infrastructure.
Each profile contains the WARP private key. Keep exported profiles and account JSON private.

The app checks AmneziaWG over IPv4. Check results describe the current network and can change
between runs. Account registration and diagnostics depend on Cloudflare endpoints, which may change
independently of this app.

The UDP port defaults to Auto. The app samples ports on up to two addresses, then tries
the preferred ports first for each address. Each port attempt in the main scan uses the
configured timeout. Select a specific port to run a single-port scan. Results and exported
profiles use the port that passed tunnel validation.

**Check specific addresses** accepts up to 24 distinct WARP IPv4:port pairs, one
per line, from the supported pools on ports 2408, 500, 1701 or 4500. The whole
list is validated before a new scan replaces the previous results. Each pair
uses its specified port, including when Auto is selected.

Expand a result and choose **Recheck**, or select several visible results to
recheck in sequence. Use each endpoint's previous AmneziaWG, timeout and RTT
settings or the current settings. A recheck keeps the IP and port fixed and
does not run a speed test. It replaces the completed row, including its profile
and speed measurement. If the check fails, the old profile is no longer offered.
Canceling leaves unfinished rows unchanged.

A standard scan samples distinct IPv4 addresses across the supported subnets. The IP:port attempt
count includes retries on different ports during endpoint checks. Port discovery and
speed tests have separate counters. Canceling a scan keeps completed results and leaves
interrupted addresses out of the completed count.

The results filter hides DME (Moscow) by default because some sites may be unreachable
through this node even when the tunnel check passes. Turn off **Hide DME (Moscow)** in
**Results** to reveal those rows without rescanning. Speed tests still skip DME, including when the node changes to
DME before the download starts.

The node and reported exit region describe the last check and can change on reconnect.
Older settings retain the sort order and DME visibility. Other location filters no longer
apply, so enabling speed tests may result in more downloads.

Results show how many passing endpoints are visible. The hidden count includes all
hidden rows, including failures. Expand a row to see when the probe finished and
how long it took. Quality sorting compares loss, then tunnel RTT rounded to 0.1 ms,
then numeric IP address and port. A dash indicates a missing measurement.

Open **AmneziaWG settings** to adjust `Jc`, `Jmin`, `Jmax` and the optional first packet
`I1`. The presets restore the original settings or use those settings with `I1` off.
Applying edits affects the next scan. Existing results keep the values used to validate
their endpoints, including in the exported profiles.

Scan settings, DME visibility, and sort order are saved on this device. Open **Scan settings →
Manage settings** to import or export them as a JSON file or restore the defaults. The export
contains only settings. Resetting them leaves the WARP account intact.

Use the language menu in the toolbar to select **System language**, **Русский**, or
**English**. The app remembers your choice. When following the system, it uses English
if the system language is unsupported.

## Installation

Download the package for your platform from
[GitHub Releases](https://github.com/warpscout-x/warpscout-x/releases/latest).

| Platform | Package | Installation |
| --- | --- | --- |
| iOS 17+, ARM64 | IPA | Sign and install with a sideloading client. |
| Android 7+, ARM64 | APK | Open the signed APK on your device. |
| Linux x64 | TAR.GZ | Extract the whole directory and run `warpscout_x`. Requires GTK 3. |
| Windows x64 | ZIP | Extract the whole directory and run `warpscout_x.exe`. Requires the x64 Visual C++ runtime. |

[![Add to AltStore Classic](assets/install-altstore.svg)](https://warpscout-x.github.io/?client=altstore)
[![Add to SideStore](assets/install-sidestore.svg)](https://warpscout-x.github.io/?client=sidestore)
[![Add to LiveContainer](assets/install-livecontainer.svg)](https://warpscout-x.github.io/?client=livecontainer)

To add the iOS source manually, paste `https://warpscout-x.github.io/apps.json` into your client's
Sources tab.

## Screenshots

The iOS screenshots show the scanner and language selection, progress, results, and settings in Flutter.

| Scanner | Scan progress |
| --- | --- |
| [<img src="assets/screenshots/ios-language-2.3.jpg" width="220" alt="Russian scanner screen with the language menu open">](assets/screenshots/ios-language-2.3.jpg) | [<img src="assets/screenshots/ios-scanning.jpg" width="220" alt="Live scan counts, cancellation and access to partial results">](assets/screenshots/ios-scanning.jpg) |

| Results | Scan settings |
| --- | --- |
| [<img src="assets/screenshots/ios-results-2.1.jpg" width="220" alt="Completed scan with endpoint metrics, filters and profile export">](assets/screenshots/ios-results-2.1.jpg) | [<img src="assets/screenshots/ios-settings-2.2.jpg" width="220" alt="Scan settings with import, export, and reset controls">](assets/screenshots/ios-settings-2.2.jpg) |

[View the full screenshot gallery](https://warpscout-x.github.io/#screenshots).

## Build from source

Use Flutter 3.47.6, Python 3 and the Go version required by `core/warp/go.mod`.
Run `flutter pub get --enforce-lockfile` from the repository root on the host
that packages the app. Build the matching Go library before running Flutter.
The native asset hook copies that library from `native/` into the package.
Flutter generates English and Russian strings from the ARB files in `lib/l10n/`.
Run `flutter gen-l10n` to regenerate the Dart classes after editing a translation.

| Target | Build the Go library first | Build environment |
| --- | --- | --- |
| Linux x64 | `sh scripts/build-go-shared.sh linux-x64` | Linux, C compiler, CMake, Ninja, GTK 3 development headers |
| Windows x64 | `sh scripts/build-go-shared.sh windows-x64` | MinGW-w64 on Linux or WSL2 for the Go library. Flutter, MSVC with Desktop development with C++, CMake and the Windows SDK on Windows for packaging. |
| Android ARM64 | `sh scripts/build-go-shared.sh android-arm64 "$ANDROID_CC"` | JDK 17, Android SDK Platform 36 and NDK 28.2.13676358. |
| iOS ARM64 | `sh scripts/build-ios-native.sh "$SDKROOT" "$SWIFT_BIN" "$DARWIN_LINKER"` | Linux/WSL2, xcross 2.1.3, Swift 6.4.3, iPhoneOS SDK 27.1 and Darwin linker |

For Android on Linux, set `ANDROID_CC` to
`$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android24-clang`.
For Windows, copy `native/windows-x64/warpscout.dll` with the source if building
the app in a separate Windows checkout. Extract and keep the whole ZIP when testing it.

For iOS, point `SDKROOT` at the iPhoneOS SDK used for compiling the Go library, `SWIFT_BIN` at the Linux Swift
toolchain's `usr/bin`, and `DARWIN_LINKER` at `ld64.lld`. Configure xcross per
[its documentation](https://github.com/arxdeus/xcross/tree/v2.1.3) and resolve
Flutter packages into a dedicated `PUB_CACHE`. With the pinned `objective_c`
version, run `python3 scripts/prepare-xcross.py "$PUB_CACHE" "$XCROSS_IOS_SDK"`
before building the IPA. `XCROSS_IOS_SDK` points at the iPhoneOS SDK configured
in xcross. The helper validates and adjusts the package's SDK lookup in that cache.
Set up the SDK with the same Swift toolchain used for subsequent builds. Run
`xcross flutter precache --mode release` to download the matching Flutter engine
and iOS AOT compiler before an offline build.

After building the relevant native library, package the app from the repository root.

```sh
python3 scripts/build-release.py ios --out .local/release
python3 scripts/build-release.py android --out .local/release
python3 scripts/build-release.py linux --out .local/release
python3 scripts/build-release.py windows --out .local/release
```

Android release builds use the `warpscout-x` alias in a PKCS#12 keystore.
Provide its path in `WARPSCOUT_ANDROID_KEYSTORE` and its password in
`WARPSCOUT_ANDROID_STORE_PASSWORD` through the local shell or a secret store.
Use the same signing key for updates.
Sign the iOS IPA with your sideloading client when installing it.

## Versioning

Set the release version and increment the build number in [pubspec.yaml](pubspec.yaml).
The release script uses both values for the platform packages and the About dialog.

## Credits

Thanks to Nikita S. (@vernette), the author of [WARPSCOUT](https://github.com/vernette/warpscout).
WarpScout-X is a separate Flutter and Go app that adapts endpoint pools, AmneziaWG defaults,
and parts of the registration and probe logic from the
[WARPSCOUT v0.18.0 reference revision](https://github.com/vernette/warpscout/tree/484fdf9a8e022a0a06fc451b8906057788cfa256).

WarpScout-X is licensed under the [MIT License](LICENSE).
