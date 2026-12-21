# PNL Widget

An iPhone app and Home Screen widget that show your [Arbitrack](https://arbitrack.com) profit and loss: net profit, money made, money lost, units sold, ROI and margin. It shows today by default; switch to This Month in the app and the widget follows.

Not affiliated with Arbitrack. It reads your data through Arbitrack's MCP server using your own sign-in, and is read-only (it only calls `get_pnl_summary`).

## Install

1. Download `PNLWidget.ipa` from the latest [release](../../releases/latest).
2. Install it with [Sideloadly](https://sideloadly.io) (Windows or Mac) or AltStore, signing with your Apple ID.
3. On the iPhone, trust the app: Settings → General → VPN & Device Management.
4. Open the app, tap **Sign in with Arbitrack** and log in on Arbitrack's page. The app never sees your password.
5. Add the widget: long-press the Home Screen → **+** → **PNL**. Small, medium and Lock Screen sizes are available.

With a free Apple ID, sideloaded apps expire after 7 days; reinstall to renew.

## Troubleshooting

Settings (gear icon) → Troubleshooting → **Copy debug report**. Tokens and login codes are blanked out of the report, but it does contain your P&L numbers, so share it only with people you trust with them.

If the widget only ever says "Open the app to sign in", check the report's `app group` line: if it says NOT AVAILABLE, the sideloading tool dropped the shared storage the widget needs.

## Building

Pushing to GitHub builds the IPA on a GitHub Actions macOS runner (see `.github/workflows/build-ipa.yml`): XcodeGen turns `project.yml` into an Xcode project, `xcodebuild` builds it unsigned, and the IPA is uploaded as a build artifact. The IPA is ad-hoc signed only; your sideloading tool signs it for your device.

The repo also has an `xtool.yml` / `Package.swift` for building with [xtool](https://github.com/xtool-org/xtool) on Linux/WSL.

Code layout:

- `Sources/Shared`: MCP client, Arbitrack OAuth (PKCE, dynamic client registration), stats parsing, theme, debug log
- `Sources/PNLWidgetApp`: the app (dashboard, settings)
- `Sources/PNLStatsWidget`: the WidgetKit widget
