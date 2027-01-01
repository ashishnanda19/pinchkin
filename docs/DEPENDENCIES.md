# Dependencies

| Name | Pinned commit | License | Why |
|---|---|---|---|
| [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) | `9e9dcbe4f05e322a35e818c256b3e960c3a74f28` (2026-11-27) | BSD 3-Clause | Now-playing data and controls. Uses the private MediaRemote framework through `/usr/bin/perl`. The license text ships in the app's `Resources`. Built copy in `Vendor/`. |

Considered, not used: [ejbills/mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) at `7d5b6cc99b933ae2a2378d11ee9798acf6b69009`, BSD 3-Clause.

## Services
| Name | Use | Note |
|---|---|---|
| [LRCLIB](https://lrclib.net) | Synced lyrics | Lyrics belong to their authors. LRCLIB gives no licence to display them, which matters above all in a paid app. |
| Yahoo Finance (`query1.finance.yahoo.com`) | Prices, only if switched on | No official interface, personal use only. Can stop at any time. |
| [Open-Meteo](https://open-meteo.com) | Weather and search for places, only after a place is chosen | Free for non-commercial use, data under CC BY 4.0, named in the app. A paid app would need a paid plan. |

## Build tools (not shipped)
CMake 4.4.3, to build the adapter framework.
