# WarpScout-X

<img src="assets/AppIcon.png" alt="WarpScout-X app icon" width="96" height="96">

WarpScout-X is an iPhone utility for testing IPv4 endpoints on Cloudflare WARP. It can import
WARP account data from JSON or register an account with Cloudflare. For each endpoint it checks,
the app opens a temporary AmneziaWG tunnel for its own diagnostic traffic. A successful check
requires a handshake and a valid HTTPS response from Cloudflare through the tunnel. The app can
also measure tunnel round-trip time, packet loss, and download throughput.

The app exports individual `.conf` profiles for endpoints that pass the checks. A compatible
external VPN client can use the profile to route IPv4 device traffic through Cloudflare WARP.
WarpScout-X itself carries only its diagnostic traffic and uses Cloudflare's infrastructure.
Each profile contains the WARP private key. Keep exported profiles and account JSON private.

The build targets ARM64 iPhones running iOS 17 or later. This version checks AmneziaWG over
IPv4. Check results describe the current network and can change between runs. Account registration
and diagnostics depend on Cloudflare endpoints, which may change independently of this app.

The UDP port defaults to Auto. The app samples ports on up to two addresses, then tries
the preferred ports first for each address. Each port attempt in the main scan uses the
configured timeout. Select a specific port to run a single-port scan. Results and exported
profiles use the port that passed tunnel validation.

Open **AmneziaWG settings** to adjust `Jc`, `Jmin`, `Jmax` and the optional first packet
`I1`. The presets restore the original settings or use those settings with `I1` off.
Applying edits affects the next scan. Existing results keep the values used to validate
their endpoints, including in the exported profiles.

## Installation

[![Add to AltStore Classic](assets/install-altstore.svg)](https://warpscout-x.github.io/?client=altstore)
[![Add to SideStore](assets/install-sidestore.svg)](https://warpscout-x.github.io/?client=sidestore)
[![Add to LiveContainer](assets/install-livecontainer.svg)](https://warpscout-x.github.io/?client=livecontainer)
[![Download IPA](assets/install-download.svg)](https://github.com/warpscout-x/warpscout-x/releases/latest)

To add the source manually, paste `https://warpscout-x.github.io/apps.json` into your
client's Sources tab. LiveContainer launch and JIT-less compatibility still need device testing.

## Screenshots

| Scan settings | AmneziaWG settings |
| --- | --- |
| <img src="assets/scan-settings.jpg" alt="Scan settings with automatic UDP port selection and the About button" width="250"> | <img src="assets/awg-settings.jpg" alt="AmneziaWG packet count, size and first-packet settings" width="250"> |
| **Scan results** | **About WarpScout-X** |
| <img src="assets/scan-results.jpg" alt="Completed scan with endpoint filters, tunnel metrics, and the profile share button" width="250"> | <img src="assets/about.jpg" alt="About screen with app description, version, build, and website link" width="250"> |

## Build on Linux

The SwiftUI app links a Go static library through a small C interface. The build was tested on
WSL2 with Go 1.26.4, Swift 6.4.3 for Linux, xtool 2.0.0-beta.2, and the iPhoneOS SDK from
Xcode 27.1. It also requires Python 3 to package the Go library as an XCFramework. Run the
following from the repository root. Set `SWIFT_BIN` to the toolchain's `usr/bin` directory
containing `swift`, `clang` and `llvm-ar`. Set `XTOOL` to the xtool executable or to
`squashfs-root/AppRun` if you extracted the AppImage.

```sh
SWIFT_BIN="/absolute/path/to/swift-toolchain/usr/bin"
XTOOL="/absolute/path/to/xtool"
export PATH="$SWIFT_BIN:$PATH"
"$SWIFT_BIN/swift" --version
"$XTOOL" --version

SDK_BUNDLE="$HOME/.config/xtool/darwin.xtoolsdk"
SDKROOT="$SDK_BUNDLE/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
# If the SDK is missing, install it from an official Xcode 27.1 archive:
# "$XTOOL" sdk install /path/to/Xcode_27.1.xip --slim
mkdir -p .local
archive="$PWD/.local/libwarpscout.a"
./scripts/build-ios-go.sh "$SDKROOT" "$SWIFT_BIN" "$SDK_BUNDLE/toolset/bin/ld64.lld" "$archive"
python3 scripts/package-ios-go.py "$archive"
cd ios/WarpScout
"$XTOOL" dev build --configuration release --ipa
```

The generated IPA is at `ios/WarpScout/xtool/WarpScout.ipa`.
To run the local Go tests from the repository root, use `go -C core/warp test -race ./...`.
Network fixtures use loopback.

## Versioning

Edit [ios/WarpScout/Info.plist](ios/WarpScout/Info.plist).
Set `CFBundleShortVersionString` to the release version, such as `1.0.1`, and increment the integer
`CFBundleVersion` for each distributed build.

## Credits

Thanks to Nikita S. (@vernette), the author of [WARPSCOUT](https://github.com/vernette/warpscout).
WarpScout-X is a separate SwiftUI and Go app that adapts endpoint pools, AmneziaWG defaults,
and parts of the registration and probe logic from the [WARPSCOUT v0.18.0 reference revision](https://github.com/vernette/warpscout/tree/484fdf9a8e022a0a06fc451b8906057788cfa256).
WarpScout-X is licensed under the [MIT License](LICENSE).
