# PNL Widget

An iPhone app and Home Screen widget that show your [Arbitrack](https://arbitrack.com) profit and loss: net profit, money made, money lost, units sold, ROI and margin. It shows today by default; switch to This Month or Last Month in the app and the widget follows. The app also has a Past months screen covering the last 12 months.

Not affiliated with Arbitrack. It reads your data through Arbitrack's MCP server using your own sign-in, and is read-only (it only calls `get_pnl_summary`).

The app does not log or send your Arbitrack account info to any server. All processing happens on device. 

## Install

**New to this? Follow the [easy setup guide](SETUP.md).**

1. Download `PNLWidget.ipa` from the latest [release](../../releases/latest).
2. Sign and install it. **Recommended: KSign with a certificate from [muacert.com](https://muacert.com)** (tested, widget works).
   - Keep any "remove plugins/extensions" option off: the widget is an extension.
   - These certificates don't include an App Group, so the app and widget share your sign-in through the certificate's Keychain group instead. The debug report's `shared storage` line should say `shared Keychain (…) -> widget can see app data`.
   - Other options: [SideStore](https://sidestore.io) or [AltStore](https://altstore.io) with a free Apple ID (they register the App Group via `ALTAppGroups`). **Sideloadly with a free Apple ID does not work for the widget:** the app runs, but the widget shows "Widget can't see the app's data".
3. Turn on **Developer Mode**: Settings → Privacy & Security → Developer Mode → on, then restart the iPhone and tap **Turn On** when asked. (If you don't see the option, open the app once first and it will appear.)
4. If iOS asks, trust the app: Settings → General → VPN & Device Management.
5. Open the app, tap **Sign in with Arbitrack** and log in on Arbitrack's page. The app never sees your password.
6. Add the widget: long-press the Home Screen → **+** → **PNL**. Small, medium and Lock Screen sizes are available.

With a free Apple ID (SideStore/AltStore), apps expire after 7 days; reinstall to renew. A muacert certificate lasts as long as the certificate does.

## Troubleshooting

Settings (gear icon) → Troubleshooting → **Copy debug report**. Tokens and login codes are blanked out of the report, but it does contain your P&L numbers, so share it only with people you trust with them.

If the widget says "Widget can't see the app's data", check the report's `shared storage` and `provisioning` lines: the sideloading tool didn't grant the App Group (or a shared Keychain group) that the app and widget need to share the sign-in.

## Building

Pushing to GitHub builds the IPA on a GitHub Actions macOS runner (see `.github/workflows/build-ipa.yml`): XcodeGen turns `project.yml` into an Xcode project, `xcodebuild` builds it unsigned, and the IPA is uploaded as a build artifact. The IPA is ad-hoc signed only; your sideloading tool signs it for your device.

The repo also has an `xtool.yml` / `Package.swift` for building with [xtool](https://github.com/xtool-org/xtool) on Linux/WSL.

## Credits

Built with help from [Claude](https://claude.ai), Anthropic's AI assistant.

Code layout:

- `Sources/Shared`: MCP client, Arbitrack OAuth (PKCE, dynamic client registration), stats parsing, theme, debug log
- `Sources/PNLWidgetApp`: the app (dashboard, settings)
- `Sources/PNLStatsWidget`: the WidgetKit widget
