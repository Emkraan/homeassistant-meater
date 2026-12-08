# Changelog

All notable changes to this integration are documented here.

## [Unreleased]

### Fixed
- README ambient formula now matches the code (raw-scale decode, one conversion to Celsius), and notes that sub-zero readings on the original MEATER+ are unverified ([#48](https://github.com/Emkraan/homeassistant-meater/issues/48)).

### Added
- `.fork.json` marks this repo as a derivative of R00S/meater-in-local-haos so Eir's fork_upstream_watch lane files a review issue when upstream decode or protocol files change.
- `NOTICE` carrying the BSD-3-Clause notice of R00S/meater-in-local-haos, whose decode constants this integration reuses.

## [2026.8.10] - 2026-08-10

Repo standard compliance updates. No functional changes since 2026.8.1.

### Changed
- Migrated from Dependabot to Renovate for dependency updates.
- CI now uses the shared `ha-shared-workflows` reusable workflow.
- Exempted `renovate[bot]` from the readme-freshness gate.

## [2026.8.1] - 2026-08-02

### Added

- **MEATER Block / Smart Charger detection and labeling** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). The MEATER Block and Smart Charger act as BLE relays for a docked probe and expose the same GATT temperature/battery interface as the probe directly. The integration now detects this device pattern (MEATER manufacturer ID, Device Information Service only, no probe or dock service UUID) and labels it "MEATER Block {address}" in the setup flow instead of the generic "MEATER {address}", making it easier to distinguish from a probe when adding it.

### Changed

- **"No connectable path" warning now mentions the Block as an alternative** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). When a MEATER 2 Plus / Pro repeatedly has no connectable path (the signature of the probe going quiet after a drop), the warning now suggests connecting to the MEATER Block or Smart Charger as an alternative - it keeps advertising after a BLE drop where the probe does not.
- **Troubleshooting table updated** to document the MEATER 2 Plus / Pro post-drop no-reconnect scenario and the Block connection as a solution.

## [2026.6.12] - 2026-07-20

### Added

- **A diagnostic signal-strength sensor** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). Reports the RSSI of the probe's most recently seen advertisement. Disabled by default (enable it from the device's entities if you want it). The probe does not advertise while a GATT connection is held, so this freezes at whatever it was just before connecting, or since the last drop; it is not a live connection signal, but it is useful for judging whether a weak signal is contributing to drops.

### Changed

- **Reverted the direct connect-by-address reconnect attempt from the 2026.6.12 betas** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). Field testing, plus tracing the actual Home Assistant Bluetooth stack, showed it cannot recover a drop in the situation it targets: Home Assistant only opens a Bluetooth connection to an address a connectable scanner has recently heard, regardless of whether a cached device object is supplied, so the attempt only added failed connection attempts on every retry without recovering anything. Reconnection is back to the 2026.6.11 advertisement-driven path (keepalive read + advertisement callback + escalating backoff), which is what the hardware testing actually showed working.
- Reworded the "no connectable path" warning and reconnection notes to reflect what field testing has shown, without asserting more than that.

### Note

- **What field testing has shown about the MEATER 2 Plus / Pro not reconnecting on its own after a drop** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). Across two independent reports, a 2 Plus that drops its connection can stop sending connectable advertisements, or start refusing/stalling connections, until it is power-cycled on its charger, even with a strong signal beforehand and even while a phone can still see it in a scan. Bluetooth gives no central device (a phone, an ESP32 proxy, or this integration) a way to open a connection to, or wake, a peripheral that is not advertising connectably, so this is outside what Home Assistant or the proxy can influence; the original MEATER does not show this behavior on the same hardware. The keepalive read remains the effective mitigation, since it avoids the drop for hours at a time with a solid signal rather than needing to recover from one.

## [2026.6.12b2] - 2026-07-19

Beta. Enable beta versions in HACS to install it. Superseded by 2026.6.12 above (the direct connect-by-address approach introduced in 2026.6.12b1 and gated further here did not hold up under hardware testing and was reverted).

### Changed

- **Reconnect no longer forces repeated system-wide active scans** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). The 2026.6.12b1 reconnect path asked Home Assistant to run an on-demand active scan while a probe was disconnected. That request is system-wide (every proxy scans), and with more than one probe disconnected it repeated continuously, which on a single-radio ESP32 competes with the probes that are still connected and can shorten how long they hold. The active-scan request is removed; the direct connect-by-address introduced in 2026.6.12b1 already starts the proxy's own scan for the probe, so re-seeing it does not depend on it.
- **A probe with no free connection slot stops retrying hard** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). An ESP32/ESPHome proxy has a fixed number of connection slots (three by default). When more probes than slots are set up on one proxy, the extra probe cannot connect; it now recognizes the out-of-slots condition, backs off to the maximum interval, and stops issuing connect attempts until it is seen advertising again, instead of churning connect attempts that compete with the connected probes. To run more probes on one proxy, raise `connection_slots` in its ESPHome config (default 3, up to 9, 5 or fewer recommended).

## [2026.6.12b1] - 2026-07-17

Beta. Superseded by 2026.6.12 above - hardware testing showed this approach cannot recover a drop (Home Assistant will not open a connection to an address no scanner currently hears, regardless of the cached device used here), so it was reverted.

### Added

- **Direct reconnect-by-address when the proxy stops reporting the probe** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). After a drop, an ESP32/ESPHome proxy can stop surfacing the probe's advertisements for minutes even though the probe is still advertising (a phone or the MEATER charger reconnect to it immediately). Home Assistant previously waited for a fresh advertisement that never arrived, so the entity stayed unavailable until the probe was power-cycled. The integration now remembers the last connectable device and, when no fresh advertisement is available, requests an on-demand active scan and attempts a direct connect-by-address through the proxy, the same approach the built-in Yale Access BLE integration uses. That makes the proxy start a fresh direct-connect attempt (its own address-filtered scan) that is not blocked by the stalled advertisement scanner, so it can recover on its own the way a phone does.

### Note

- This targets the post-drop reconnect, not the ~24-30 minute supervision-timeout drop itself (that remains a link-layer event the keepalive read only makes less frequent). It also cannot help when the proxy's radio is genuinely wedged (a leaked connection slot, or a scanner that does not restart after a connection); those need a proxy restart on a current ESPHome build, since no Home Assistant call can free a remote proxy's slot. This is a beta so the reconnect path can be confirmed on real hardware before it ships to stable.

## [2026.6.11] - 2026-07-17

### Added

- **MEATER 2 Plus / Pro battery percentage** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). The 5-byte battery payload decodes to the charge percentage from its first byte, confirmed across captures at full (`0x64` = 100), charged-from-empty (`0x0b` = 11), and near-empty (`0x07` = 7) levels. The battery sensor now reports a value for the Pro / 2 Plus instead of unknown.
- **Configurable keepalive interval for the MEATER 2 Plus / Pro** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). The active read that keeps the 2 Plus link engaged defaults to every 8 seconds; a new option (the integration's **Configure** button) sets it anywhere from 3 to 60 seconds. The 8-second keepalive already raised hold time from about 12 seconds to 12-31 minutes in testing, and this exposes the knob so a setup where the probe still drops can try a shorter interval, at the cost of more Bluetooth traffic. Changing it reloads the entry. No effect on the original MEATER / MEATER+.

## [2026.6.10] - 2026-07-16

### Changed

- **Battery reads are isolated from the temperature connection** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). Battery is subscribed and read on its own path, separate from temperature, so a battery-characteristic error (some probes report `status=133`) cannot disturb the temperature connection or trigger a reconnect. Battery is still read for every probe; the 2 Plus / Pro 5-byte battery format is not decoded yet, and its raw bytes continue to be logged at DEBUG so the decode can be worked out (see below).
- **The MEATER 2 Plus / Pro is now polled more often to hold its connection** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). On the same Bluetooth proxy where an original MEATER holds a rock-solid connection for many minutes, a 2 Plus drops its link within seconds of going idle. The original is read-populated, so regular active reads keep its link engaged; the 2 Plus delivers temperature by notification, which on its own does not keep an idle link engaged as reliably. The active temperature read now doubles as a keepalive, and the 2 Plus is read on a shorter cadence (about every 8 seconds versus 20 for the original) so a read lands before the link times out. This benefits from testing on real hardware; the original MEATER / MEATER+ cadence is unchanged.

### Note

- **The disconnects are being worked from the probe-difference angle** ([#5](https://github.com/Emkraan/homeassistant-meater/issues/5)). The drops are HCI `reason 0x08` supervision timeouts at the Bluetooth link layer, and both an original MEATER and a 2 Plus drop on the same proxy, but the original recovers and holds while the 2 Plus drops within seconds of idle and does not. Since the original is rock-solid on the identical hardware, the 2 Plus is now kept engaged the same way the original is, by regular active reads, only more often (see above). This is the change to test first. If more is needed on a given setup, other levers are a current ESPHome build and a reboot, giving the 2 Plus its own proxy, and closing the MEATER app / Base so they do not hold the probe's single connection.
- **The "no connectable path" warning is more accurate.** It now explains that if a phone or the MEATER Base can still connect to the probe while Home Assistant cannot, the probe itself is fine and the limiting factor is the ESP32/ESPHome proxy or the connection handling, and points to proxy-side steps (a current ESPHome build, a reboot, not overloading one proxy) plus closing the app/Base, rather than suggesting the signal is too weak or the probe has gone dormant.

## [2026.6.9] - 2026-07-08

### Fixed

- **Auto-discovery now fires from any Bluetooth proxy, not only connectable ones** ([#3](https://github.com/Emkraan/homeassistant-meater/issues/3)). The discovery matchers left `connectable` unset, which defaults to `true` in Home Assistant, so a probe was only offered for setup when a *connectable* proxy happened to hear its advertisement. A MEATER is often heard by a passive (advertisement-only) scanner while a connectable proxy hears it weakly or intermittently, so auto-discovery was hit-or-miss. The matchers are now `connectable: false` (the same pattern Home Assistant's built-in Inkbird and Govee probe integrations use), so discovery fires on an advertisement from any scanner. The probe is still connected over a connectable proxy once discovered; manual add remains as a fallback.

## [2026.6.8] - 2026-07-07

### Changed

- **Gentler active read poll on weak links** ([#3](https://github.com/Emkraan/homeassistant-meater/issues/3)). The liveness read added in 2026.6.7 ran every 5 seconds. Each read is an over-the-air round trip through the Bluetooth proxy, and on a weak link (a probe buried in a metal grill/smoker) frequent GATT reads can add enough congestion to provoke a connection drop of their own, against BLE best practice of preferring notifications and polling sparingly in a noisy 2.4 GHz environment. The read is now a slow 20 second heartbeat (battery every ~60 s), which still serves read-populated probes and still catches a half-open link, while adding far less load. The stall watchdog window is widened to 45 seconds to match.

## [2026.6.7] - 2026-07-07

### Fixed

- **Probe connects, streams for a while, then goes "unavailable" and never comes back on its own** ([#3](https://github.com/Emkraan/homeassistant-meater/issues/3), reported by @finity69x2). Fresh diagnostics showed the real failure is a *half-open* link, not discovery: temperature updates stop while the Bluetooth connection lingers, and in that state the probe stops advertising, so the advertisement-driven reconnect added in 2026.6.5/2026.6.6 has nothing to wake it. Two changes address this:
  - **The integration now actively reads the probe on a timer** instead of relying only on GATT notifications. This is a reliable data path for probes that are read-populated rather than push-driven, and it doubles as a heartbeat: a read that fails or hangs is a definite sign the link is dead.
  - **A liveness watchdog now forces a reconnect on a stalled link.** If neither a notification nor a successful read produces data within 30 seconds while nominally connected, the connection is torn down (with a bounded timeout, since a half-open link can make disconnect hang) and re-established. Previously a stall with no Bluetooth disconnect callback left the entities frozen on a stale reading indefinitely, with no recovery short of restarting Home Assistant.
- **A late Bluetooth disconnect callback can no longer clobber a freshly reconnected session.** Disconnect callbacks are now ignored unless they belong to the current client, closing a race where a torn-down attempt's delayed callback tore down a healthy newer connection.
- **Reconnect backoff now escalates correctly during app/Block contention.** A MEATER advertises continuously, and every advertisement was resetting the backoff to its 5 s floor, so a probe held by a phone app was retried every few seconds forever. The backoff now resets only on a successful connection or when the probe reappears after a period of silence (e.g. taken out of its charger), so genuine contention backs off gently while a returning probe still reconnects promptly.
- **The availability grace window is now measured from the first drop.** A probe that repeatedly dropped and failed to reconnect could re-arm the full 90 s window on every blip and serve a stale reading well past 90 s; it is now capped from the first drop.

### Added

- **Actionable warning when no connectable path exists.** After repeated reconnect attempts with no connectable route to the probe, the log now explains the likely cause (a wedged Bluetooth-proxy connection slot or a signal too weak to hold a link) and the fix (update ESPHome on the proxy, move a connectable proxy closer, or reboot it).

### Note

- When a probe stops advertising entirely because a Bluetooth proxy is holding a **leaked/half-open connection slot** to it, no Home-Assistant-side call can force a remote proxy to release that slot (Bleak's stale-connection helpers only act on the host's own local adapters, not on ESP32/ESPHome proxies). The reliable fixes there are proxy-side: run current ESPHome firmware (a proxy slot-leak was fixed in ESPHome 2026.5.1), place a **connectable** proxy close enough to hold a strong link (a probe buried in a metal grill/smoker heavily attenuates BLE), and reboot the proxy if a slot has already wedged.

## [2026.6.6] - 2026-07-06

### Fixed

- **Probe connects, streams for a minute or two, then goes "unavailable" for good** ([#3](https://github.com/Emkraan/homeassistant-meater/issues/3), reported by @finity69x2). Diagnostics showed the probe is heard continuously only by a passive (non-connectable) Bluetooth scanner, while the one connectable proxy hears it weakly and intermittently. Reconnection was tied to that weak connectable path in two ways, so once the first connection dropped it never came back until Home Assistant restarted:
  - **The reconnect trigger ignored the advertisements it was actually getting.** The advertisement callback was registered for connectable advertisements only, so the frequent advertisements from the passive scanner were silently discarded and the reconnect logic was almost never woken. It now listens for advertisements from *any* scanner: a probe seen by any adapter is powered on and nearby, which is the cue to try reconnecting.
  - **A failed reconnect gave up instead of retrying.** If no connectable adapter had a fresh view of the probe at that instant, the attempt returned and scheduled nothing further, waiting on a connectable advertisement that might never arrive. Reconnection is now a self-rescheduling loop with backoff (5 s up to 30 s, reset whenever the probe is seen), so it keeps trying on its own until a connectable path is available again.
- **Entities no longer flap to "unavailable" on a brief blip.** A weak proxy link drops and re-establishes routinely. Entities now keep their last reading for a short grace window (90 s) while a reconnect is in flight, and only show unavailable if recovery does not happen within it.

### Note

- No application-level keepalive is needed to hold the connection: the MEATER 2 Plus / Pro push temperature automatically after subscribing, confirmed against four independent community implementations. The short-lived connection in this report was a Bluetooth link timeout on a weak proxy link, not a missing keepalive. For a reliable connection, place a connectable ESP32/ESPHome Bluetooth proxy nearer the probe (a passive scanner such as a Shelly can relay advertisements but cannot hold the GATT connection a MEATER requires).

## [2026.6.5] - 2026-07-02

### Fixed

- **Probe stuck "unavailable" after it reconnects (e.g. put back in the charger and taken out again).** The old connection loop used a raw `BleakClient` and re-polled a possibly-stale address on a fixed 10 s timer, with no way to recover a wedged or dropped connection, so a probe that worked once often never came back, even after reloading the integration. Connections now go through `bleak_retry_connector.establish_connection` (the same helper Home Assistant's built-in BLE integrations use), which handles ESP32/ESPHome proxies, stale device handles, and transient errors with retry and backoff.
- **Reconnection is now event-driven.** The integration registers a Bluetooth advertisement callback and reconnects the instant the probe is seen in range again, instead of waiting on a timer. Taking the probe out of its charger now brings it back on its own.
- **Entities now go "unavailable" the moment the connection drops** instead of showing a stale last reading, and clear again on reconnect.

## [2026.6.4] - 2026-07-02

### Fixed

- **MEATER Pro / MEATER 2 Plus still not discovered, and manual setup found nothing** ([#3](https://github.com/Emkraan/homeassistant-meater/issues/3), reported by @finity69x2). Two problems:
  - **Auto-discovery matched only on data carried in the scan response.** The service UUID and local name a MEATER probe broadcasts ride in the BLE *scan response*, which arrives intermittently and which an ESP32/ESPHome Bluetooth proxy does not always forward - so the matchers added in 2026.6.2/2026.6.3 never fired reliably. (The `local_name: "MEATER*"` matcher also can't match the lowercase `meater2` name newer probes advertise, because Home Assistant's local-name matching is case-sensitive.) Auto-discovery now matches on the **Apption Labs manufacturer ID (`0x037B` / 891)**, which is broadcast in the *primary* advertising packet on every advertisement, plus case-insensitive local-name variants. Manufacturer ID `0x037B` confirmed against the Bluetooth SIG assigned-numbers database and community advertisement captures.
  - **Manual setup was a dead end.** "Add Integration → MEATER BLE" unconditionally reported "no probes found" - there was no manual path at all. It now runs an active Bluetooth scan and lists every advertisement Home Assistant has seen, so you can always pick your probe by name or, failing that, by its MAC address.
- **Charger/dock no longer offered as a device.** The MEATER Pro/2 Plus charger advertises separately but can't be read (connecting returns ATT `0x0e`). It is now recognized and skipped during discovery and hidden from the manual picker, with a clear message if encountered.

### Note

- The claim in 2026.6.3 that service UUID `c9e2746c-…` is "GATT-only, never advertised" was incorrect - it *is* advertised (the community M5Stack display discovers the probe purely by matching it under an active scan). The real issue was that it, like the local name, rides in the intermittently delivered scan response.

## [2026.6.3] - 2026-07-01

### Fixed

- **MEATER Pro / MEATER 2 Plus never discovered** ([#3](https://github.com/Emkraan/homeassistant-meater/issues/3), reported by @finity69x2). The service UUID added for Pro support in 2026.6.2 (`c9e2746c-…`) was captured by connecting to the probe and enumerating its GATT services - it is not actually present in the probe's BLE advertisement, so HA's `service_uuid` bluetooth matcher never fired and the config-flow discovery notification never appeared, even with the probe clearly visible to an ESPHome Bluetooth proxy. Auto-discovery now also matches on advertised local name (`MEATER*`), which the Pro/2 Plus does broadcast, so discovery works regardless of which service UUIDs a given firmware revision advertises.

## [2026.6.2] - 2026-06-28

### Added

- **MEATER Pro / MEATER 2 Plus support** ([#2](https://github.com/Emkraan/homeassistant-meater/issues/2), reported by @itsaw). The Pro probe advertises under a new BLE service UUID (`c9e2746c-…`) and delivers a 12-byte temperature payload (6 × signed int16 LE, one per sensor) instead of 6 bytes. Tip is decoded from sensor T0 (bytes 0-1) and ambient from sensor T5 (bytes 10-11), using the confirmed formula `raw / 32.0`. Temperature formula and sensor layout validated by community testing ([yyrliu/meater-pro-display](https://github.com/yyrliu/meater-pro-display)).
- Auto-discovery now matches both the original MEATER/MEATER+ service UUID and the MEATER Pro service UUID.

### Known limitation

- **Battery is not decoded for MEATER Pro**: the 5-byte battery payload format is not yet confirmed. The battery sensor will show unavailable on MEATER Pro until a future release adds the decode. Raw bytes are logged at DEBUG level to help gather data.

## [2026.6.1] - 2026-06-09

### Changed

- Clarified that the integration supports both the original **MEATER** and the **MEATER+** (they share the same BLE protocol) - branding and config-flow text updated from "MEATER+" to "MEATER". The original MEATER reported in [#1](https://github.com/Emkraan/homeassistant-meater/issues/1) was already supported.

### Documentation

- README now states explicitly that **MEATER Pro / MEATER 2 Plus are not supported** - they use a different BLE protocol (12-byte temperature payload, different service UUID). Tracked in [#2](https://github.com/Emkraan/homeassistant-meater/issues/2).

## [2026.6.0] - 2026-06-09

### Fixed

- **Ambient temperature reading 1000 °C+** ([#1](https://github.com/Emkraan/homeassistant-meater/issues/1), reported by @dugite-code). The ambient decode was adding a raw-ADC-scale correction term to an already-Celsius tip value and never converting the result back down, so a ~180 °C oven decoded into the thousands. Ambient is now computed entirely on the raw scale from the raw tip value and converted to Celsius once, matching the ESPHome community decode.

### Added

- Out-of-range guard: ambient readings outside −20 °C to 600 °C are treated as corrupt BLE packets and discarded, so the sensor holds its last good value instead of spiking the graph.

## [2026.4.10] - 2026-04-29

### Fixed

- Remove `content_in_root` from `hacs.json` - caused HACS to look for `manifest.json` in the repo root instead of `custom_components/meater_ble/`, breaking installation.

## [2026.4.9] - 2026-04-29

### Added

- HACS one-click install badge in README.
- PR submitted to home-assistant/brands for official icon registration (will enable HACS store icon once merged).

## [2026.4.8] - 2026-04-29

### Fixed

- README header image uses absolute raw.githubusercontent.com URL - fixes broken image in HACS.

## [2026.4.7] - 2026-04-29

### Fixed

- Icon updated to the red MEATER logo mark (wordmark removed) - proper PNG, renders correctly in both HACS and HA.

## [2026.4.6] - 2026-04-29

### Fixed

- README header icon now renders correctly in HACS - switched to `.github/homeassistant-meater.png` relative path, matching the franklinwh pattern.

## [2026.4.5] - 2026-04-29

### Fixed

- Complete rewrite of BLE connectivity. The MEATER+ probe requires an active persistent GATT connection - passive advertisement scanning does not carry any data. The coordinator now maintains a persistent connection with GATT notify callbacks for real-time updates, matching the ESPHome `ble_client` approach. Entities now populate as soon as a connection is established.
- **Important:** The MEATER app and Block must be closed/disconnected before HA can connect - the probe supports only one BLE connection at a time.
- README troubleshooting updated to document the single-connection limitation.

## [2026.4.4] - 2026-04-29

### Fixed

- HACS icon now displays correctly - added `icon` URL field to `hacs.json`.

## [2026.4.3] - 2026-04-29

### Fixed

- Removed startup GATT read. The integration now sets up cleanly regardless of whether the probe is powered on or in range at boot. Entities start as unavailable and populate on the first BLE broadcast - no "Failed setup, will retry" message.

## [2026.4.2] - 2026-04-29

### Added

- GitHub issue templates - structured bug report (probe model, BLE adapter type, distance, logs) and feature request (with BLE vs cloud data distinction), plus `config.yml` disabling blank issues and linking to Discussions and MEATER support.

## [2026.4.1] - 2026-04-29

### Changed

- README rewritten with full entity reference, automation examples, troubleshooting table, and protocol documentation.
- Brand icon added (`custom_components/meater_ble/brand/icon.png`).
- LICENSE file added (MIT).

## [2026.4.0] - 2026-04-28

### Added

- Initial release.
- **Local Bluetooth** - reads MEATER+ tip temperature, ambient temperature, and battery level directly over BLE using Home Assistant's built-in Bluetooth stack. No cloud, no ESP32, no ESPHome required.
- **Passive BLE discovery** - HA automatically detects the MEATER+ probe via its BLE service UUID and presents a config-flow notification.
- **Cook status sensor** - derives `idle`, `cooking`, `approaching_target`, and `resting` states from live temperature data without any cloud connection.
- **HACS-ready** - installable via HACS as a custom integration.

[2026.4.0]: https://github.com/Emkraan/homeassistant-meater/releases/tag/2026.4.0
