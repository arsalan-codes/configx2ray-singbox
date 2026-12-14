# DOOM VPN

The Flutter client supports Android and Windows. The Node generator at the
repository root prepares the subscription consumed by the client. The Rust
DoomVpn workspace is a separate implementation.

## Connection cores

| Core | Setup |
| --- | --- |
| Automatic (sing-box + Xray) | One option, two engines. sing-box starts with your default or selected route; if that route cannot move real traffic the same node is retried through Xray. Both are bundled. |
| Xray | Used automatically inside the option above. Android arm64/x86_64 and the Windows package carry it; development builds on Windows may use `DOOM_XRAY_BIN`. |
| Tor | Android starts Tor in a separate process and waits for its first circuit and SOCKS listener. Windows release packages include a checksum-pinned Tor expert bundle. Both show bootstrap progress. |
| Psiphon | Bundled on Windows x64 and Android ARM64/ARMv7 devices with 4 KiB pages. Public settings and verified server entries are included. Importing custom settings is optional. |
| Aether | Bundled on Windows x64 and on Android arm64-v8a, armeabi-v7a and x86_64. Runs the pinned Aether (WARP) executable as a local SOCKS5 sidecar; sing-box keeps TUN, DNS and routing. |
| Custom | Enter the address and port of a SOCKS5 proxy that supports unauthenticated connections. |

### Connection checks

The switch remains cancellable during startup. The VPN service must report
that it started. For Aether, Tor and Psiphon the app then requires HTTPS
204 through the local mixed inbound and the configured DNS resolver. A captive
portal returning 200 fails that check. The automatic sing-box profile can
also use the controller's delay check on the root selector. These checks cover
the proxy route but cannot prove that a particular Android app uses the TUN
or that a particular destination is reachable. VPN lockdown can prevent
excluded helpers from reaching the upstream network.

Concurrent stops share cleanup. A bounded stop and a late-start check handle
Android services that ignore stop requests during initialization. Psiphon
runs in a child process on both platforms. This makes its blocking native
startup cancellable without racing a second call into the same Go library.

### Automatic routing and dead nodes

The engine profile keeps its url-test groups. They test their members at start
and move off a node that stopped working; the app's automatic mode can then
select any node or group through the controller. When a route cannot carry
traffic, connecting tries the profile's groups first (letting sing-box pick a
reachable member) and then a few individual nodes, all with the running VPN —
never by stopping and restarting it. A manual choice is never overridden.

### IPv6 and UDP on the bundled cores

Aether, Tor and Psiphon are reached over TCP/IPv4. Their profile therefore does
not advertise an IPv6 address on the TUN, answers DNS with `ipv4_only`, and
rejects IPv6 destinations and UDP immediately. Without that, apps that prefer
IPv6 (Telegram is one) waited on an address the tunnel could not carry, while
apps that use IPv4 first kept working — the "Instagram loads, Telegram does not"
report.

### Aether

Aether owns its Cloudflare registration and route discovery, so it chooses the
exit instead of the subscription. The core runs beside sing-box exactly like
Tor and Psiphon: the sidecar listens on a free loopback port and sing-box sends
TUN traffic to it. Per-node latency is disabled in this mode.

**Settings → Proxy core → Aether → Aether settings** offers four transports
(MASQUE over HTTP/3, WireGuard, gool and MASQUE-in-MASQUE), five scan depths,
an HTTP/2 fallback for networks that block UDP, and a strict profile that
fragments the ClientHello and applies GFW obfuscation. The defaults
(MASQUE, balanced scan) suit most networks.

The client waits up to 180 seconds and only reports a tunnel once a SOCKS5
CONNECT succeeds through it; a listening port alone is not treated as ready.
The executable is `aether/aether.exe` in the Windows release package and
`libdoom_aether.so` inside the APK, which the installer extracts into the
native library directory with the exec bit set. Set `DOOM_AETHER_BIN` to use a
development build. Aether is AGPL-3.0-or-later; `scripts/prepare_android_cores.py`
and `scripts/prepare_app_release.py` stage its licence, third-party notices and
a source pointer next to the binary.

The Android app's own UID is excluded from the VPN while an internal core is
active so the core can reach its upstream. Other apps use the VPN. The client's
HTTPS diagnostics explicitly use the active outbound. Android VPN lockdown or
an existing per-app allowlist can prevent these modes from starting.

### Proxy chains

While disconnected, select **Settings → Proxy core → Proxy chain**.
Choose **Servers only** and add at least two different subscription servers,
or pick a local gateway — **Tor**, **Psiphon**, **Aether**, or
**Aether then Psiphon** — and add one or more servers. The list runs from entry
to exit. Use the up arrow to change the order. The same editor appears in
Locations. The destination sees the last server's exit IP.

**Aether then Psiphon** is a real two-hop gateway. Aether starts first and
exposes a loopback SOCKS5 listener; Psiphon is then started with
`UpstreamProxyURL` pointing at it, so Psiphon's broker connections leave
through the WARP tunnel. The servers on top are reached through Psiphon's own
SOCKS listener, and sing-box only sees that last gateway. This is the route to
use when Psiphon's brokers are blocked but Cloudflare's WARP edge is not:
Aether carries Psiphon, Psiphon carries the exit server.

The stored plan keeps only identities and the gateway name (`aether>psiphon`),
never credentials. Every hop is TCP-only, so QUIC and UDP are rejected instead
of leaking around the chain, and the client verifies the finished route with a
real HTTPS request before it reports "connected".

### Tor

The Android build binds the bundled Tor service; the Windows package runs the
pinned `tor.exe` with its own `DataDirectory`. Both report bootstrap progress and
hand over a SOCKS port only after Tor reports a built circuit, and the client
then tests SOCKS CONNECT with a second destination available on failure.
Without that handshake a listening, unconnected Tor would look like a
working tunnel.

Bridges are configured under **Settings → Proxy core → Tor**. Direct, vanilla,
obfs2/3/4, Snowflake, WebTunnel, meek_lite and ScrambleSuit are supported.
Choose **Mixed** to paste up to 32 lines with different transports. The public
list includes obfs4, Snowflake and meek_lite. For other types paste a bridge
from a trusted source. The non-vanilla modes run the bundled `lyrebird.exe` on Windows and
`libdoom_pt.so` on Android. Public bridge addresses expire, so a line that
connected last month can legitimately fail.

Tor uses the bundled service. Development builds without the Windows Tor bundle
can use a local Tor listener on port 9050 or 9150. Psiphon uses the default
configuration unless you provide an override. Only one of these services
can serve as the first hop. Only TCP-capable leaf proxies are offered.
Non-DNS UDP traffic is rejected. DNS requests use HTTPS via the final hop,
with the system resolver available for bootstrap. There is no direct
fallback in the chain profile.

A refresh keeps the current session intact. The saved order uses configuration
fingerprints so renamed nodes remain selected. Replace removed or changed
nodes before reconnecting.

### Preparing the Android cores

Run from the repository root before building the APK:

```sh
python3 scripts/prepare_android_cores.py
```

This stages verified Xray, Tor, Aether and Psiphon libraries in the ignored
`app/android/generated-cores` directory. Pass `--without-psiphon` to omit Psiphon.
Aether is downloaded per ABI as the official Android tarball, checked against a
pinned SHA-256 and stored as `jni/<abi>/libdoom_aether.so`; the executable bit
survives because the module keeps `useLegacyPackaging = true`.

The public defaults in `app/assets/psiphon/defaults.json` use the generic
channel and sponsor IDs and the public RSA verification key from
[Hiddify's Psiphon outbound](https://github.com/hiddify/hiddify-sing-box/blob/0089fa47a0f9ef4607a2070db851876cb6703999/protocol/psiphon/outbound.go).
The numeric client version encodes 0.9.0 as 900. Release builds run
`python scripts/verify_psiphon.py --stage` before Flutter packaging. The
script checks the public key digest and the RSA/SHA-256 list signature
before staging the entries. The core can refresh the signed list. Custom
configurations do not share the public entry store.

To override the defaults while disconnected, select **Settings → Proxy core → Psiphon → Configure
Psiphon**. Paste JSON from the authorized distributor and save. Required
fields are `PropagationChannelId`, `SponsorId`, `RemoteServerListURLs` (an
array of objects with a base64-encoded HTTPS `URL` and optional
`OnlyAfterAttempts`), and `RemoteServerListSignaturePublicKey`. Windows
requires an operator-supplied numeric string `ClientVersion` above 44.
The importer discards unrelated settings, including local paths and listener
overrides. Saving checks the format. A successful tunnel still requires a
valid distribution and a reachable signed list. Clear the import to revert
to the bundled settings.

To preconfigure Android, use a fresh staging directory and supply the
operator-authorized configuration plus embedded entries if the
configuration does not have a signed remote list.

```sh
python3 scripts/prepare_android_cores.py --psiphon-config /secure/config.json --psiphon-entries /secure/server-entries.txt
```

Treat provisioned data as extractable from the APK. Confirm permission to
distribute the configuration and the obligations of the bundled libraries
before publishing. Psiphon Tunnel Core is licensed under GPL-3.0. The packager
does not invent credentials or server entries.

## Measurement

The app replaces sing-box URL-test timers with selectors, preserving group
membership and feed order. Opening Locations on Wi-Fi or Ethernet checks
at most four stale nodes once per 20 minutes. There is no periodic catalog
scan. A manual check rotates through at most 12 nodes. Two 204 probes
are sufficient when they agree. A split or noisy result gets a third
sample. Probes pause in the background. A stable active route is checked
every five minutes on Wi-Fi or Ethernet and ten minutes on other connections.
A failed automatic route may trigger a bounded recovery check.

Per-node delay in sing-box uses HTTPS requests through each node. A sweep
reports their median and records request failures and latency variation for
ranking. Only user-requested throughput checks download test payloads. These checks provide a separate signal for automatic selection.
The dashboard uses the same 390 × 844 logical pixel frame on phone and desktop and shrinks on smaller screens. The home dashboard measures the active route when using Xray, Tor, Psiphon or a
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
repository root, package that output with the verified Xray and Aether
distributions:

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
the bundled native files and the Windows package. It writes the candidate feed to `app/release/`. Publish
all four packages to the GitHub release tagged `app-v<version>` on the build
commit. Run `python scripts/prepare_app_release.py verify-published --feed app/release/app-update.json`
before committing the verified feed to `dist/app-update.json` on `main`.
That file is a fallback for new clients.

### Offline signing from 0.9.0

The Android signing certificate changed in 0.9.0 because the previous
private key was unavailable. Save settings, links and bridge lines securely
before removing the older app. Uninstalling deletes local data. Install the
matching ABI and keep using the same private signer for future releases.
The app checks the package, version, certificate,
size and SHA-256. New clients fetch the latest stable release's app-update.json
and fall back to the verified feed on main.

Keep release.p12 and password.txt in secure storage outside the checkout.
The public certificate in scripts/android-release.pem pins the signing identity.
With Python 3, cryptography and authenticated GitHub CLI, run these steps from
the repository root on the reviewed release commit on main.

1. Create a draft app-vX.Y.Z targeting the exact commit hash.
2. Run `gh workflow run build-app-release.yml --ref main` with defaults. The
   artifacts are staging packages only. Never distribute those APKs.
3. After the build succeeds, run
   `python3 scripts/publish_offline.py RUN_ID /private/signing-folder`.
   Only the three public signatures are sent to the publish workflow.
   It matches the source commit, verifies all packages with Android tools,
   attaches the manifest and checks GitHub asset digests before publication.

### Subscriptions and transports

While disconnected, choose Automatic or Chain and open **Subscriptions**
on Home or the add button in Locations. Paste up to 32 HTTPS URLs, one per
line. You can label a URL with `Office | https://example.org/sub`. Duplicate
URLs share a cache within a core. The first valid feed becomes active. You
can interrupt the download without removing already saved feeds. Removing
the active feed selects the default source.

For local import, paste a list of share links, a Base64 subscription, sing-box
outbounds or endpoints, or a wg-quick profile. Supported links include VLESS
with TLS or REALITY, VMess, Trojan and WireGuard. WireGuard peers are stored
as userspace endpoints. The importer discards foreign listeners, routes
and wg-quick shell hooks. Unknown parameters and unsupported transport
variants may not work. Only import trusted sources. Subscription URLs and
bridge lines are in private preferences. Local profiles can contain private
keys and are saved in the application's storage.

Select Psiphon to open its settings. Auto uses the upstream defaults. Normal
excludes fronted and in-proxy modes. Conduit requests in-proxy WebRTC and
needs broker support. CDN fronting selects fronted TLS, HTTP or QUIC. The
advanced list allows specific protocols. The native API does not expose a
general fronting certificate bypass. LAN sharing opens both proxies to the
network without authentication. Keep it off on untrusted networks.

Tor and Psiphon use their own settings, including when acting as chain entries.
Android packaging also runs `python3 scripts/build_transports.py app/android/generated-cores`
after preparing the cores. Public bridge addresses may expire.
Psiphon protocol options follow [the v2.0.44 protocol registry](https://github.com/Psiphon-Labs/psiphon-tunnel-core/blob/v2.0.44/psiphon/common/protocol/protocol.go).
An empty selection uses core defaults. Server support, broker availability,
tactics and the packaged library determine which modes can actually connect.
