# DOOM VPN client changelog

## 0.6.7 — Connection dashboard, latency sampling and bundled cores

- New connection dashboard and adaptive navigation.
- HTTPS latency is sampled through each outbound, including the active route
  for external cores. The ranking takes failed requests and jitter into account.
- The Windows release packager includes a pinned, checksum-verified Xray build.
- Android runs Xray and Tor from the APK. Psiphon is integrated for builds
  that carry the authorized connection configuration and a supported ABI.
- Windows retains local-proxy integration for Tor and Psiphon.

## 0.6.6 — Tor, Psiphon and custom local proxies

- Added three more cores alongside sing-box and Xray: Tor, Psiphon and a custom
  local SOCKS proxy. sing-box keeps the TUN/DNS/routing layer and hands traffic to
  the proxy that is already running on the device.
- Tor defaults to `127.0.0.1:9050` (Orbot on Android, Tor daemon on desktop).
  Psiphon probes its common local ports and the address can be overridden. A
  custom SOCKS host/port can be entered in Settings.
- A core is only offered when its proxy actually answers; the app never pretends
  to bundle a Tor or Psiphon binary. The user keeps their own client and its
  server choice, and the home screen names the active core instead of a node.
- Per-node latency and speed measurements are disabled in these modes: only one
  local proxy exists, so asking the engine about catalog nodes would be a lie.

## 0.6.5 — real delay without a tunnel, and traffic that never lies

Real delay instead of TCP
- The TCP handshake probe is gone. While connected, every node is measured with a
  real request through that node via the engine controller.
- While disconnected on Windows the app starts a short measurement instance of
  the engine with the TUN inbound removed: the controller can still request
  through every node, but system routing is untouched. Results are cached and
  refreshed on demand.
- Android cannot start the engine without VpnService consent, so nothing is
  invented there: latency stays "—" until a connection exists, then the real
  measurement runs.

Traffic counters
- The controller port is now discovered by probing instead of trusting a single
  guess, and re-resolved when polls fail; a wrong port used to make every poll
  fail silently and leave the screen at 0 B/s.
- When counters cannot be read, the UI shows "unknown" instead of a confident
  zero, so the display is never wrong about what it does not know.
- Totals still come from the engine's `/connections` (works on Windows, where the
  plugin's status stream does not exist) and feed the session bytes, graph and
  daily statistics.

## 0.6.4 — Xray core and correct traffic counters

Traffic display (root cause)
- The Flutter plugin never implements `connectedStatusStream` on Windows, so the
  app received no traffic data there at all and the home screen showed 0 B/s.
  Counters now come from the engine's own `/connections` endpoint once per
  second, which works on both platforms; the plugin stream is only an extra
  smoothing source when it exists.
- Totals are cumulative and reset-aware, so a service reload no longer freezes
  the numbers, and rates are derived from deltas over the real elapsed time.

Xray core
- Optional second core in Settings: sing-box keeps the TUN/route layer (Android
  VpnService, Windows service), and traffic is handed to Xray over loopback.
- The sing-box side profile keeps DNS, the local controller and a 1400 MTU, so
  totals, throughput probes and routing keep working.
- Nodes are translated to Xray outbounds for vless/vmess/trojan/shadowsocks/socks
  with ws/grpc/http transports and TLS/REALITY. A switch restarts the Xray
  process; sing-box needs no reload.
- Verified against the real Xray 26.11 binary: process start in ~0.5 s, a real
  204 through the tunnel and a measured download.
- Nodes Xray cannot run are refused instead of offered: WireGuard endpoints,
  QUIC transport, and TLS nodes that need `allowInsecure` (removed in Xray 25.9+).
  The setting is hidden without a binary; Android needs a native library and is
  not offered in this build.

## 0.6.3 — measured calibration and ABI-sized downloads

Measured behaviour of the live feed
- Of 156 published entries (110 unique nodes), a real delay test answered for
  3–6 nodes from a normal home connection; the rest answered nothing. Several of
  the "answering" nodes moved 5–13 Mbit/s while reporting 0.4–3.4 s delays.
  Conclusion: ping is a weak signal on this feed, and "no ping" must not mean
  "estimated fast".

Selection
- Automatic mode now calibrates with a real download: it orders candidates
  (measured latency first, then never-measured nodes), selects each, measures
  throughput, and keeps the first node above 2 Mbit/s. A node that answers pings
  but moves no data is penalised, not recommended.
- Once any node has a throughput sample, unproven nodes rank behind proven ones.
- The latency sweep is bounded: 24 nodes per round on a rotating cursor, at most
  8 answers, 2.5 s timeout, quarantined nodes skipped. A feed where most nodes
  are dead no longer causes minutes of radio time every few minutes.
- The location sheet lists nodes best-first instead of by tag number.
- Settings gains an explicit "Measure every server" action for when you want the
  full picture: each node is selected and measured one by one, with progress, and
  the best measured node is selected afterwards. It pauses the tunnel briefly per
  node and uses a small amount of data, so it is never run automatically.

Downloads
- Android builds are split per ABI and the updater picks the artifact for the
  device: ~100 MB per phone instead of a ~300 MB universal APK. The feed keeps
  the universal entry as a fallback when it exists.

## 0.6.2 — real server measurement, throughput health and battery

Server management
- The published feed contains the same node under many tags (one cluster had 24
  identical entries). The app now collapses entries that share the full
  connection definition, so the list shows nodes instead of copies and country
  counts reflect reality. Different transports or credentials stay separate.
- Duplicate tags remain selectable and every alias still maps to its node.

Measurement
- Ping is now measured through the engine's own controller
  (`/proxies/<tag>/delay`): a real request through that node. The old probe
  opened a TCP socket to the endpoint, which measured the shared CDN edge in
  front of several nodes and produced identical "pings".
- Automatic mode measures every node, then selects the best one explicitly
  instead of trusting a stale `fast` group ordering.
- Stale URL-test results are detected per item via the engine timestamp instead
  of a single global flag.

Throughput
- Added a real throughput probe through the tunnel's local proxy inbound. A node
  that answers 204 pings and then delivers 200 kbit/s is now ranked last
  instead of "excellent", and two bad samples in a row trigger a switch.
- Health scoring combines latency, jitter, failures and measured throughput.
- Probes pause in the background, on mobile data use a smaller sample, and
  reset when the network changes.

Stability (core)
- The engine now receives a tuned copy of the profile: TUN MTU capped at 1400
  (9000 stalled large packets on mobile paths), DNS cache enabled, and URL-test
  tolerance narrowed to stop flapping. The stored profile stays verbatim.
- The engine's background URL test runs every 30 minutes instead of 5, since the
  app measures nodes itself.

Battery
- Health checks back off from 20 s to 45 s to 90 s while healthy, and to three
  minutes while backgrounded.
- The 1 Hz UI ticker no longer rebuilds the whole shell: only the session clock
  and the graph update.
- Health writes are coalesced instead of one disk write per sample.

Traffic display
- Session totals come from a meter that survives engine counter resets instead
  of freezing at the old peak after a service reload.
- Live rates are derived from cumulative deltas with smoothing when the engine
  only publishes totals (common on Android).
- The graph samples at a fixed 1 Hz; "loss" is now the probe failure ratio
  instead of an unused connect-attempt counter.

## 0.6.1 — stability and updater hardening

Connection
- First-launch auto-connect now waits for the subscription refresh already in
  flight instead of failing with a false “no profile” error.
- Concurrent subscription refreshes share one request; a background refresh can
  no longer replace the visible error state.
- A blank or malformed subscription reply is rejected without wiping the last
  working server list.
- Connecting can be cancelled from the power button or status chip; a late
  engine start cannot leave the tunnel up after cancellation.
- A failed connection attempt retries automatically with the existing backoff
  (except configuration and permission errors), capped by the reconnect policy.

Updater
- A failed automatic version check no longer consumes the six-hour throttle
  window; the next launch or app resume retries.
- Cached update archives are re-verified against the feed’s SHA-256 before they
  are installed, not just their size.
- Returning from the Android “install unknown apps” screen retries the pending
  install automatically.
- A feed that announces a newer version but has no artifact for this platform
  is reported instead of silently showing “up to date”.
- App resume also retries checks and grants the update banner a fresh chance.

## 0.6.0 — in-app updates

- Settings now shows the installed version and checks a signed-over-HTTPS
  version feed; automatic checks run at most once every six hours.
- Available releases show localized notes, size, publish date and a download
  progress bar with cancellation.
- Downloads must match the exact byte size and SHA-256 published in the feed;
  files that fail verification are deleted.
- Android hands the verified APK to the system package installer (the OS still
  asks for confirmation and the unknown-apps permission when needed).
- Windows extracts the verified ZIP, closes the app, replaces its own files and
  relaunches automatically. Read-only install folders are reported instead of
  half-updating.
- The home tab shows a dismissible banner when a new version is detected.

## 0.5.0 — smart health, stable state and diagnostics

Smart connection health
- Per-server rolling latency (EWMA), jitter, success/failure counters, recent
  failure window and latency history.
- Quarantine with escalation (2 → 10 → 30 → 60 minutes) after two consecutive
  failures; reset on a successful probe; persisted across launches and pruned
  when servers disappear from the subscription.
- Recommendations now use a health-adjusted score (latency + jitter + failure
  penalties) instead of raw latency alone, and exclude quarantined servers.
- Stability labels (Excellent/Good/Fair/Poor) appear on the dashboard, country
  list and server sheet; unstable servers are marked in place.
- Location sorting defaults to “Best quality”, with latency/name/count still
  available.

Connection stability
- Active-path health checks every 30 s via the engine’s own URL test, so probes
  use protected sockets and cannot loop through the tunnel.
- Automatic fallback: after repeated failed measurements in automatic mode, the
  client switches to the best healthy server with a 45 s cooldown and a limit of
  three switches per ten minutes to prevent flapping. Manual selections are
  never overridden.
- Connect watchdog aborts a stuck handshake after 40 s, reports it and schedules
  a normal backoff retry.
- Network transitions are debounced for 1.2 s (Wi-Fi → mobile bursts, captive
  portals) before the tunnel reacts.
- A single derived phase (idle/connecting/connected/reconnecting/disconnecting/
  error) drives the status pill, removing contradictory labels.

Diagnostics and settings
- Session event log (connect, disconnect, switch, failure, health drop, auto
  switch, watchdog timeout), copyable as an ISO-8601 report with no addresses,
  URLs or payloads; can be cleared.
- “Reset server health” clears failures/quarantine while keeping measured
  latency.
- Windows tunnel mode selector (TUN or system proxy), applied on the next
  connection.
- Smart-switching toggle persisted across launches.

Tests: 23 pass, including health smoothing/quarantine/JSON, reconnect backoff and
shell rendering at 360×780 in Persian RTL and English LTR.

## 0.4.0 — dashboard and connection reliability

New four-tab shell (Home, Locations, Stats, Settings) replacing the drawer
layout, with both Persian RTL and English LTR verified by widget tests at a
360×780 viewport.

Home
- Single live dashboard: protection status, network chip, one-tap power button,
  active location and latency, live download/upload rates, session time and data.
- Smart connect card with Automatic/Manual choice and the recommended latency.
- Best locations ranked by measured latency, with favorites.
- Today/month/connection summary cards.

Locations
- Country-first browser with search, All/Favorites filter and sorting by latency,
  name or server count.
- Per-country favorite stars, selected-state badge, and a server sheet with
  latency stars and one-tap connect.

Stats
- Period totals, received/sent split, session duration, success/failure counters
  and the usage/latency/loss graph with metric selector.

Settings
- Auto-connect and auto-reconnect with exponential backoff (2/4/8/16/30 s,
  5 attempts) and visible retry state.
- Network type reporting (Wi-Fi, mobile, Ethernet, none) via connectivity events.
- Reachability check against a no-content endpoint, with latency and last-check
  time; explicitly labelled as reachability, not a leak-proof test.
- Language switch, server refresh, statistics reset and privacy/about sections.

Under the hood
- Live rate fields from the engine status stream; favorites and preferences are
  persisted; manual disconnect suppresses auto-reconnect.
- Removed the old drawer, single header card and standalone server page.
- Added `reconnect` policy tests plus shell render tests for RTL/LTR overflow.

## 0.3.0 — DOOM VPN branding

- Renamed the client to DOOM VPN on Android and Windows.
- Added the wordmark and launcher icons, latency probing and a light redesign.
