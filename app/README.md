# DOOM VPN

The Flutter client supports Android and Windows. The Node generator at the
repository root prepares the subscription consumed by the client. The Rust
DoomVpn workspace is a separate implementation.

## Connection cores

| Core | Setup |
| --- | --- |
| sing-box | Bundled on Android and Windows |
| Xray | The Windows package includes Xray. Development builds may use `DOOM_XRAY_BIN` or a trusted `xray.exe` next to the app. Xray accepts the node types its config adapter supports. |
| Tor | Start Orbot in proxy mode on Android or a Tor daemon on Windows. The app checks loopback ports 9050 and 9150 by default. |
| Psiphon | Start Psiphon and enable its local proxy. The app checks HTTP CONNECT and SOCKS5 on common loopback ports. |
| Custom | Enter the address and port of a SOCKS5 proxy that supports unauthenticated connections. |

Set an explicit proxy address in Settings when the external client uses a
different endpoint. Android allows one active VPN service, so an external
client must expose a local proxy independently of its VPN mode. The app
routes DNS through the chosen proxy and excludes the standard Orbot and
Psiphon Android packages from its VPN routes.

## Measurement

Per-node delay in sing-box uses HTTPS requests through each node. A sweep
reports their median and records request failures and latency variation for
ranking. Throughput checks provide a separate signal for automatic selection.
The home dashboard measures the active route when using Xray, Tor, Psiphon or a
custom proxy. The Locations list applies to subscription nodes. Tor and
Psiphon choose their own exit.

On Windows the app can start a temporary measurement instance while
disconnected. On Android these checks need an active tunnel. An em dash
indicates that no successful measurement is available.

## Development

Use a Flutter SDK with Dart 3.13.7 or newer within Dart 3, then run from
`app/`:

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
```

Test live tunnel startup, proxy routing and lifecycle behavior on Android and
Windows. The Flutter tests can exercise UI layout and use local protocol
fixtures without an external VPN.

## Packaging an update

Build from the commit containing the release version in `pubspec.yaml`.
On Windows, run `flutter build windows --release` from `app/`. From the
repository root, package that output with the verified Xray distribution:

```sh
python scripts/prepare_app_release.py package-windows --build app/build/windows/x64/runner/Release --assets app/release
```

For Android, use the same signing key as the installed production APK. Set
`storeFile`, `storePassword`, `keyAlias` and `keyPassword` in the ignored
`app/android/key.properties`. Keep the keystore and its contents outside Git.
Run `flutter build apk --release --split-per-abi` and place the three outputs
in `app/release/` as `DoomVpn-<version>-<abi>.apk`. Get the expected signer
fingerprint by running `apksigner verify --print-certs` on a previously
distributed APK.

```sh
python scripts/prepare_app_release.py prepare-feed --assets app/release --android-cert-sha256 <fingerprint>
```

The command checks each APK's signer, package, version and ABI, and checks
the Windows package. It writes the candidate feed to `app/release/`. Publish
all four packages to the GitHub release tagged `app-v<version>` on the build
commit. Run `python scripts/prepare_app_release.py verify-published --feed app/release/app-update.json`
before committing the verified feed to `dist/app-update.json` on `main`.
Installed clients read that file when checking for updates.
