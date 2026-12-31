# Changelog

## 1.0.1 — 2026-12-30

### Added

- Smooth 60 Hz brightness ramping for DisplayServices displays, with faster ramps for user changes (0.22s) and gentler ramps for settled auto-brightness drift (0.75s). DDC external monitors still write once without ramping.
- Adaptive polling: 30 Hz during active brightness adjustments with two or more displays, 10 Hz when idle with two or more displays, and 300 ms on a single laptop display.
- Picture-in-Picture Dock handling on the laptop screen: nudges PiP windows above the Dock when it overlaps without resizing them, and restores their saved position once the Dock moves back to an external display.
- Unit tests for smooth brightness ramping, mid-ramp retargeting, auto-brightness drift ramping, direct DDC writes, and DDC luminance reply parsing.

### Changed

- Cached the shared DisplayServices reference gamma briefly so 60 Hz brightness ramps avoid repeated CoreBrightness queries.
- Added an earlier 0.5s pass when refilling laptop windows after a display topology change.

### Fixed

- Skipped writing MonitorControl preferences if waiting for MonitorControl to quit times out, preventing unintended writes while it is still running.

## 1.0.0 — 2026-12-19

First tagged public release. The app was previously called Brightness Sync; settings migrate automatically.

### Added

- Bidirectional brightness sync between the MacBook and external displays, including DisplayServices and DDC/CI monitors.
- Instant reapply of your last brightness on connect, wake, and lid open, with a setup wizard and menu bar popover.
- Companion setup for MonitorControl and a one-way Studio Display True Tone warm-up.
- Optional laptop window filling on monitor connect and disconnect, scoped to apps you choose on macOS 27.3 and later.
- Adaptive EDR brightness normalization so PROLED XDR displays stay steady when macOS changes headroom.

### Fixed

- Kept MacBook brightness steady when macOS dims during unplug or post-wake holds.
- Kept brightness steady when macOS exits adaptive EDR mode after plugging in a monitor.
- Rolled back dims recorded just before unplug or sleep instead of saving them.
- Refilled squeezed laptop windows on disconnect and after Accessibility access is granted, skipping tiny Picture in Picture windows.
