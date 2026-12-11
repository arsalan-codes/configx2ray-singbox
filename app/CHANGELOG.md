# DOOM VPN client changelog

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
