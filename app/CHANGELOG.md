# DOOM VPN client changelog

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
