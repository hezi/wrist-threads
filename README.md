# WristThreads

Native Apple Watch and iPhone companion client for [T3 Code](https://t3.codes), connected directly to your production T3 Connect tunnel URLs.

Triage threads, read Markdown replies, watch live thinking and tool calls, approve commands, switch models, and dictate follow-ups from your wrist.

<p align="center">
  <img src="docs/watch-demo.gif" alt="WristThreads Apple Watch walkthrough" width="300" />
</p>

## What it does

- **Thread inbox on your wrist:** Grouped into **Needs you**, **Working** (with a live ticking timer), **Active**, **Snoozed**, and **Settled**, with colored project monogram/emoji badges and multi-machine filter chips.
- **One-tap approvals and questions:** Tap any **Needs you** row to open a vertical-paging deck for command approvals (`Allow` / `Decline`) and multi-choice or dictated questions.
- **Full thread view:** Renders Markdown (headings, bold, italic, lists, inline code, fenced code blocks), shows live thinking summaries and human-readable tool activity (e.g. `Waiting for a thread`, `Editing ThreadDetailView.swift`), and refreshes automatically while a run is active.
- **Reply, dictate, switch models, or stop:** Reply via dictation, scribble, or Watch keyboard; switch models using a picker with official provider logos (Claude, Codex/OpenAI, Antigravity, Gemini, Cursor, Grok, OpenCode, Kiro, OpenRouter); or stop a running agent with one tap.
- **Long-press & swipe actions:** Long press any thread row (or swipe trailing) to **Settle**, **Reopen**, **Snooze** (`15m`, `1h`, `9am`), **Wake**, or **Stop run**.
- **Direct T3 Connect pairing:** Exchanges a standard T3 Code pairing QR code or link directly with your tunnel URL for a DPoP-bound (RFC 9449 ES256) self-renewing 30-day session. No intermediary cloud server and no account credentials stored outside your Apple Keychain.

## Screenshots

### Apple Watch

| Inbox | Command Approval | Live Thread & Markdown |
| :---: | :---: | :---: |
| <img src="docs/screenshots/watch-inbox.png" alt="Watch Inbox" width="200" /> | <img src="docs/screenshots/watch-deck.png" alt="Pending Approval Card" width="200" /> | <img src="docs/screenshots/watch-thread.png" alt="Thread Markdown and Working Card" width="200" /> |

| Bottom Composer | Model Picker | Long-Press Actions |
| :---: | :---: | :---: |
| <img src="docs/screenshots/watch-composer.png" alt="Reply, Dictate, Stop and Model Chip" width="200" /> | <img src="docs/screenshots/watch-models.png" alt="Model Picker with Provider Logos" width="200" /> | <img src="docs/screenshots/watch-context.png" alt="Long-Press Settle and Snooze Menu" width="200" /> |

### iPhone Companion

Used only to pair T3 Connect environments and relay write commands in the background.

<p align="center">
  <img src="docs/screenshots/ios-companion.png" alt="WristThreads iPhone Companion" width="260" />
</p>

## Requirements

- **macOS** with **Xcode 16+** (with iOS and watchOS SDKs installed)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)
- **iPhone** paired with an **Apple Watch** (iOS 18+ / watchOS 11+)
- An **Apple Developer account** (a free Apple ID works for 7-day personal signing; a paid Developer account gives 1-year signing and iCloud Keychain sync across devices)
- **T3 Code** running on your machine with **T3 Connect** enabled

## Build & Install

### 1. Clone and configure signing

```bash
git clone https://github.com/hezi/wrist-threads.git
cd wrist-threads
cp Local.xcconfig.example Local.xcconfig
```

Edit `Local.xcconfig` (gitignored) with your Apple Developer Team ID and your own bundle identifier:

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
APP_BUNDLE_ID = com.yourname.wristthreads
```

All targets (`WristThreads`, `WristThreadsWatch`, `WristThreadsTests`), entitlements, and Keychain sharing read from `Local.xcconfig` automatically. If you use a free Apple ID without iCloud Keychain sharing, leave `DEVELOPMENT_TEAM` empty, select your Personal Team in Xcode's **Signing & Capabilities** tab, and WristThreads falls back cleanly to local Keychain + `WatchConnectivity` sync.

### 2. Generate the Xcode project

```bash
xcodegen generate
open WristThreads.xcodeproj
```

### 3. Build and install on iPhone and Apple Watch

1. Connect your iPhone to your Mac (with your paired Apple Watch unlocked and nearby).
2. In Xcode, select the **WristThreads** scheme and pick your physical **iPhone** as the run destination.
3. Press **Cmd + R** to install WristThreads on your iPhone. The embedded Watch app (`WristThreadsWatch`) installs automatically onto your Apple Watch.
   - If the Watch app does not appear immediately, open the **Watch** app on your iPhone, scroll to **Available Apps**, and tap **Install** next to **WristThreads** (or select the **WristThreadsWatch** scheme in Xcode and run directly to your Watch).
4. If signed with a free Apple ID, trust your developer certificate on iPhone under **Settings -> General -> VPN & Device Management**.

## Connecting to T3 Code via T3 Connect

### 1. Generate a pairing QR code or link in T3 Code

On the computer running T3 Code:

1. Open T3 Code and make sure **T3 Connect** is enabled so your environment has a tunnel URL (`https://<your-host>.t3.codes`).
2. Open **Settings -> Pair a device** (or **T3 Connect -> Pair mobile/client**) to generate a one-time pairing QR code or pairing link.

WristThreads accepts all standard T3 Code pairing formats:
- Hosted pairing links: `https://app.t3.codes/pair?host=...#token=...`
- App deep links: `t3code://pair?pairingUrl=...`
- Direct tunnel links: `https://<your-host>.t3.codes/#token=...`
- Manual entry: tunnel host URL + one-time pairing code

### 2. Pair in the WristThreads iPhone app

1. Open **WristThreads** on your iPhone and tap **`+`** in the top-right corner.
2. Scan the T3 Code pairing QR code with the camera, or switch to **Paste Link** / **Manual** and enter your link or host + code.
3. WristThreads fetches `/.well-known/t3/environment`, generates an on-device P-256 keypair, exchanges the one-time token at `POST /oauth/token` with a DPoP proof, and stores the resulting 30-day self-renewing session in Keychain.
4. Repeat for any additional machines (desktop, laptop, home server) you want to monitor from the same Watch.

### 3. Sync to Apple Watch

1. Open **WristThreads** on your Apple Watch while the iPhone app is open.
2. Paired environments sync automatically over `WatchConnectivity` (and iCloud Keychain if enabled).
3. If your Watch still shows the empty state, tap **Sync to Watch** on iPhone or **Sync from iPhone** on Watch.
4. Once synced, your threads appear on the Watch right away. The Watch fetches updates directly from your T3 Connect tunnel URLs.

## Demo Mode & Tests

You can preview the full UI in the Xcode Simulator without connecting to a live server by setting the environment variable `WRISTTHREADS_DEMO=1`:

- `WRISTTHREADS_DEMO=1` opens the Watch inbox or iPhone companion with sample environments and threads.
- Optional `WRISTTHREADS_SCREEN` values for Watch simulator testing: `deck`, `running`, `composer`, `models`, `context`, `detail`.

Run the unit test suite:

```bash
xcodebuild test \
  -project WristThreads.xcodeproj \
  -scheme WristThreads \
  -destination "platform=iOS Simulator,name=iPhone 16 Pro" \
  CODE_SIGNING_ALLOWED=NO
```

## Troubleshooting

- **Watch says "Pair in WristThreads on iPhone" after pairing on iPhone:** Keep both apps open for a few seconds and tap **Sync to Watch** on iPhone. If you just installed a new build, verify the Watch actually finished updating in the iPhone Watch app.
- **Replies or actions time out:** Make sure your iPhone is within Bluetooth range (or on the same network) so `WatchConnectivity` can wake the companion iOS app to relay the WebSocket command.
- **Session expired (`401 Unauthorized`):** If you revoked clients in T3 Code, swipe to delete the environment in the iPhone companion app and pair again with a fresh QR code.

## Project Structure

```text
Shared/
  DPoPSigner.swift            RFC 9449 ES256 DPoP JWT signing & JWK thumbprints
  PairingParser.swift         Parses QR codes, app.t3.codes links, t3code:// URLs, and manual entries
  T3Client.swift              Authenticated HTTPS client (pairing, token renewal, shell & bounded thread snapshots)
  T3WebSocketSession.swift    Effect RPC v4 JSON WebSocket client + iPhone background command relay
  ToolActivityFormatter.swift Human-readable tool & event names matching T3 Code
  WatchSyncBridge.swift       WatchConnectivity credential sync & command/model relay
  KeychainStore.swift         Shared iCloud Keychain + local fallback
  EnvironmentStore.swift      Precomputed thread buckets, coalesced updates, and foreground polling
  WatchMarkdownView.swift     Lightweight native SwiftUI Markdown renderer for watchOS
  T3Theme.swift / T3Icons.swift  T3 iOS palette, project monograms, and official provider logos
iOS/                          Minimal companion app (QR scanner, pairing sheet, Watch sync)
Watch/                        Apple Watch app (sidebar inbox, pending deck, thread screen, composer, snooze)
Tests/                        Unit tests (pairing, DPoP, fast ISO-8601 parsing, Markdown, tool formatting)
```

## License & Disclaimer

MIT License. WristThreads is an independent, community-built open-source client and is not affiliated with or endorsed by T3 Tools.
