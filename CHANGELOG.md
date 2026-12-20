# Changelog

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
