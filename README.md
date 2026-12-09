# Oat

A local-first, macOS-native AI meeting-notes app, in the spirit of
[Granola](https://granola.ai), that your agents can read.

It sits in the menu bar and notices when a call starts. It records your mic
and the call's audio (no bot joins), transcribes on your Mac and turns your
rough notes into clean ones. Every meeting is then available to Claude Code,
Claude Desktop, Cursor and other agents through an MCP server. See
[PLAN.md](./PLAN.md) for the architecture and [docs/NEXT.md](./docs/NEXT.md)
for the build plan and Granola parity.

## What it does

- **Invisible capture.** The menu bar app detects calls in Zoom, Meet, Teams,
  Slack, FaceTime, Webex and more by watching which apps use the mic. It
  offers "Take notes" (or starts on its own), and stops when the call ends.
  It launches at login and keeps running with no window open. An interrupted
  recording resumes processing on the next launch.
- **Transcripts.** A live trailing transcript is shown during the call. After
  the call, WhisperKit transcribes your mic as "me" and system audio as
  "them" (model: base, small or large-v3-turbo), and keeps the audio as
  Apple Lossless or deletes it, your choice.
- **Notes.** Rough notes plus AI-enhanced notes from templates you can edit.
  You choose Claude (cloud) or Apple Foundation Models (on-device, macOS 26).
- **Ask AI.** Chat about one meeting or all of them, with saved recipes
  (prompts you reuse).
- **Find things.** Folders, keyword and semantic search, People & Companies.
- **Insights.** Sentiment, talk time, questions, and action items with owners.
- **Calendar.** Titles and attendees come from the matching event, and an
  upcoming event can start a meeting.
- **Outputs.** Push a meeting to a Markdown folder (e.g. Obsidian), Slack,
  Notion or any webhook. You can do this automatically after each meeting.
- **Cloud (optional, self-hosted).** Sync meetings to your own server for
  share links and a remote MCP endpoint. Audio never leaves the Mac.

## Install

1. Download the latest **Oat.dmg** from
   [Releases](https://github.com/edisonmoy/oat/releases), open it and drag
   Oat to Applications. You need an Apple silicon Mac with macOS 14+.
2. Open Oat. Builds aren't signed with an Apple Developer ID yet, so macOS
   says it can't verify the app: click **Done**, then go to **System
   Settings → Privacy & Security** and click **Open Anyway**.
3. Oat appears in the menu bar. Allow the microphone, calendar and
   screen & system audio recording when asked, and add your Anthropic API key
   in **Settings → Notes & AI** (or choose Apple on-device on macOS 26).

**Updates install themselves** (with [Sparkle](https://sparkle-project.org)).
Oat checks once a day, downloads a new version in the background and swaps
it in when Oat quits; the menu bar also offers **Install** as soon as one is
out. Every update is signed, and Oat only installs ones signed with the
project's key. Turn it off in **Settings → General**. Versions before
Sparkle (0.2.0) need one manual install of a newer DMG.

**Publishing a release:** push a tag, e.g. `git tag v0.3.0 && git push origin v0.3.0`.
The Release workflow builds and tests the DMG, checks that an installed
copy updates itself to it, and publishes the DMG, the update (`Oat-0.3.0.zip`)
and the feed installed copies read (`appcast.xml`).

It needs the signing keys once, as Actions secrets. On your Mac, in the repo:

```bash
scripts/setup-release-keys.sh
```

That makes `OAT_SPARKLE_KEY` (signs updates) and a self-signed code-signing
certificate (`OAT_SIGNING_P12`, `OAT_SIGNING_PASSWORD`). With the certificate,
every build carries the same signature, so macOS keeps Oat's microphone and
screen-recording permissions across updates. If the GitHub CLI is signed in
the script sets the secrets; otherwise it says where to paste them. Keep a
copy in a password manager: without the update key, installed copies can't
take updates.

## Give your agents your meetings (MCP)

`oat-mcp` ships inside the app. **Settings → Agents** shows the exact
command, which looks like this:

```bash
claude mcp add oat -- /Applications/Oat.app/Contents/MacOS/oat-mcp
```

It reads the same database as the app, read-only. Its tools are
`list_meetings`, `search_meetings` (keyword plus semantic), `get_meeting`,
`get_transcript`, `get_recording` (file paths to the audio),
`list_folders`, `list_people`, `list_companies`, `list_action_items` and
`get_insights`. It also exposes resources (`oat://meetings/{id}`, …) and
prompts (`summarize_meeting`, `prep_for_meeting`, …).

`oatctl` sits alongside it for scripts: `stats`, `list`, `show`, `export`,
`import`, `analyze`, `push`, `sync` and `seed-demo`.

## Cloud server

`Cloud/` is a small Hummingbird service. It accepts meeting uploads, serves
read-only share links that can be turned off, and offers the same MCP tools
over streamable HTTP, all behind a bearer token.

```bash
docker build -f Cloud/Dockerfile -t oat-cloud .
docker run -p 8787:8787 -v oat-data:/data \
  -e OAT_CLOUD_TOKEN="$(openssl rand -hex 24)" \
  -e OAT_PUBLIC_URL=https://oat.example.com oat-cloud
```

Then enter the URL and token in **Settings → Integrations → Cloud**. For a
remote agent:

```bash
claude mcp add --transport http oat https://oat.example.com/mcp \
  --header "Authorization: Bearer $OAT_CLOUD_TOKEN"
```

## Build from source

You need macOS 14+, Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate && open Oat.xcodeproj
```

From the command line:

```bash
xcodegen generate
xcodebuild build -scheme Oat -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
xcodebuild test  -scheme Oat -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

The app build also compiles `oat-mcp` and `oatctl` with SwiftPM and places
them in `Oat.app/Contents/MacOS`.

Everything except the app UI and audio is in `Packages/OatCore` and builds
on Linux too:

```bash
cd Packages/OatCore && swift test && swift build
python3 -m venv .venv && .venv/bin/pip install "mcp==2.3.0"
.venv/bin/python ../../scripts/e2e_mcp.py --bin .build/debug       # real MCP client over stdio
.venv/bin/python ../../scripts/e2e_outputs.py --bin .build/debug   # Slack/Notion/webhook/Markdown
(cd ../../Cloud && swift test && swift build)
../../scripts/e2e_cloud.sh .build/debug/oatctl .venv/bin/python    # sync + MCP over HTTP + share links
```

## Data

Data lives in `~/Library/Application Support/Oat/` (`oat.sqlite` and
`Recordings/`). Set `OAT_HOME` to move it. The app isn't sandboxed, so
`oat-mcp`, which agents launch, can read the same folder. On first launch
the app moves data over from the earlier sandboxed location. API keys stay
in the Keychain.

## Layout

```
Packages/OatCore/          Swift package; also builds on Linux
  Sources/OatCore/         database, pipeline, transcript merge, detection rules,
                           insights, search, templates, outputs, sync, Claude client
  Sources/OatMCP/          MCP tools, resources and prompts
  Sources/oat-mcp/         stdio MCP server
  Sources/oatctl/          command-line tool
Sources/Oat/               macOS app: menu bar, recording, WhisperKit, UI
Cloud/                     self-hosted sync, share and remote MCP server
scripts/                   end-to-end tests
```

## Status and what's verified

CI runs lint and the OatCore tests on macOS and Linux. It also runs the MCP
and output end-to-end tests, the cloud tests, the end-to-end test against
the Docker image, and the app build and tests with a coverage gate.

Only a real call can test the parts that touch hardware or permissions:
system-audio capture, the mic-in-use detection, the macOS permission prompts
and WhisperKit on real audio. Dogfood a call before relying on it.
