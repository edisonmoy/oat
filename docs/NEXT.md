# Oat — next build plan: invisible capture, Granola parity, MCP

Status as of 2026-12-08. Companion to [PLAN.md](../PLAN.md); this doc decides
*what to do next* and how agents get access to meetings.

---

## 1. Fork meeting-scribe, or keep building Oat?

**Keep Oat as the codebase. Port meeting-scribe's ideas, not its code.**

| | Oat (this repo) | coreyloftus/meeting-scribe |
|---|---|---|
| Shape | One native SwiftUI app, GRDB/SQLite, FTS5, embeddings, Ask-AI, export | Python daemon (FastAPI) + Swift menu-bar app + Swift `syscap` helper + CLI |
| Transcription | WhisperKit, **after** stop | Parakeet (MLX) per channel, live trailing preview |
| Outputs | In-app notes | Notion, Google Docs/Drive, markdown vault |
| Maturity | Never run on a real Mac; **CI is red on `main`** | Used daily; many real-world bug fixes |
| License | yours | **no LICENSE file**, so all rights reserved by default |

Forking would mean taking on a two-language, two-process app with no license,
then rebuilding the Oat features it lacks: folders, templates, semantic search,
chat and the data model. The useful part of meeting-scribe is what it learned
about real meetings. Those lessons are easy to rebuild in Swift:

1. **`excludesCurrentProcessAudio = true` records silence on macOS 15/26.**
   Oat sets it to `true` in `LiveAudioCaptureService.swift`. Set it to `false`, or
   better, move to a Core Audio process tap (`CATap`, macOS 14.4+) that leaves out
   Oat's own PID.
2. **The two channels' clocks drift by minutes on long calls.** Line them up again
   using matching text in both channels ("anchors") before merging Me and Them.
3. **Echo dedup.** On speakerphone, the mic hears the other side. If a mic segment
   overlaps a system segment in time and has ≥60% of the same words, drop it.
4. **No context carry-over between Whisper windows.** One silent window can
   otherwise lock the decoder into repeating text. Also run VAD before decoding.
5. **Bluetooth mic = telephone quality.** Let the user pin the recording mic to
   the built-in mic while the call keeps using AirPods.
6. **Keep raw audio until processing succeeds.** Compress to lossless (FLAC/ALAC)
   afterwards.
7. **Live trailing transcript.** Every ~10 s, cut new audio at a quiet moment and
   transcribe it.

If you want to copy any of Corey's code word for word, ask him to add a license
first (MIT or Apache-2.0). Reimplementing the ideas needs nothing.

**Transcription engine:** consider **FluidAudio** (Swift, CoreML/ANE): Parakeet
TDT v3 runs faster than Whisper at similar or better English accuracy, and it
ships VAD and speaker diarization. Put it behind the existing `Transcriber`
protocol and A/B it against WhisperKit. Diarization would split "Them" into
real speakers.

---

## 2. Step 0: get `main` green

Nothing below matters until Oat builds and runs on a Mac. Last 3 CI runs:
lint ✅, Build & Test ❌ (the logs have expired; re-run CI to see the error). Then
dogfood one real call end to end.

---

## 3. "Invisible": how Granola actually feels

Granola feels invisible because you never think about it. Missing pieces in Oat:

| Feature | How |
|---|---|
| **Menu-bar only**, no Dock icon by default | `LSUIElement = YES`, `MenuBarExtra`; main window opens on demand |
| **Launch at login** | `SMAppService.mainApp.register()` |
| **Meeting detection** | Watch `kAudioDevicePropertyDeviceIsRunningSomewhere` on the input device. Find which app holds the mic (Zoom, Teams, Meet in a browser, Slack, FaceTime) using the Core Audio process list (`kAudioHardwarePropertyProcessObjectList`, `kAudioProcessPropertyIsRunningInput`). Match it with the EventKit event happening now. |
| **Auto-start / prompt** | A small floating panel ("Recording *Weekly sync* — Stop"), or auto-start for calendar events that have a video link. A setting picks prompt or auto. |
| **Auto-stop** | Mic released for 60 s, or the calendar event ends and there's 2 min of silence |
| **Background pipeline** | On stop: transcribe, enhance, embed, index, push to integrations. No clicks. |
| **Live transcript + notes pane** | Trailing transcript (lesson 7) next to the jotting editor |
| **Permissions onboarding** | Screen/System Audio Recording, Mic, Calendar, all asked once on first run |

Capture stays local: no bot and nothing visible to others. That matches
Granola. **Recording laws differ by place** (some US states and many countries
need consent from everyone on the call). Add an optional "let attendees know"
note for the calendar invite or chat, and keep the choice with the user.

---

## 4. Granola parity checklist (Dec 2026)

✅ built and tested · 🧪 built, needs a real call to verify · ⬜ not yet

"Tested" means unit tests plus an end-to-end run with a real MCP client,
a real HTTP server or real API shapes, on Linux and on macOS CI.
Some things can only be tested with real calls: capture, detection,
permissions and Whisper on real audio.

| Granola feature | Oat |
|---|---|
| Bot-free mic + system capture | 🧪 per-recording folders, resumable processing |
| Live transcript during the call | 🧪 trailing transcript; chunking and merge logic ✅ |
| Rough notes + AI-enhanced notes | ✅ Claude or Apple on-device |
| Templates | ✅ built-in + custom editor |
| Ask-AI on a meeting / all meetings | ✅ |
| Recipes | ✅ saved prompts, chips in chat |
| Folders | ✅ |
| Keyword + semantic search | ✅ (also in MCP) |
| Calendar auto-title + attendees | ✅ EventKit; ⬜ Google/Outlook OAuth |
| People & Companies | ✅ |
| Meeting detection, auto-start, menu bar, login item | 🧪 detection rules ✅ |
| Share via link | ✅ self-hosted cloud |
| Slack / Notion / webhooks / Markdown folder | ✅ (HubSpot, Attio via webhook/Zapier) |
| **MCP server** (local stdio + remote HTTP) | ✅ |
| Insights: sentiment, talk time, action items | ✅ |
| Sync across devices | 🟡 one-way upload to your server; ⬜ multi-device merge |
| Team spaces | ⬜ |
| iOS app | ⏭️ later |

---|---|
| Bot-free mic + system capture | 🟡 code exists, untested; fix lesson 1 |
| Live transcript during the call | ⬜ (transcribes after stop) |
| Rough notes + AI-enhanced notes | ✅ |
| Templates | ✅ built-in; ⬜ custom editor |
| Ask-AI on a meeting / folder / all meetings | ✅ |
| **Recipes** (saved prompts / slash commands in chat) | ⬜ store them as templates with `kind = recipe` |
| Folders | ✅ |
| Keyword + semantic search | ✅ |
| Calendar auto-title + attendees | ✅ EventKit; ⬜ Google/Outlook OAuth |
| **People & Companies** view (meetings grouped by attendee/domain) | ⬜ build from the `attendee` table |
| Meeting detection, auto-start, menu bar | ⬜ (§3) |
| Share via link | ⬜ needs a cloud piece (§6) |
| Slack / Notion / HubSpot / Attio / Zapier / webhooks | ⬜ use meeting-scribe's output design: one `OutputTarget` protocol and an `output` table that logs each push |
| **MCP server** | ⬜ (§5) |
| Sync across devices, team spaces | ⬜ (§6) |
| iOS app | ⏭️ later |

---

## 5. MCP server: give every agent your meetings

### 5.1 Architecture

```
Oat.app (records, writes)  ──►  oat.sqlite (WAL)  ◄──  oat-mcp (read-only, stdio)
                                      ▲                      ▲
                                      │                      └─ Claude Code / Desktop, Cursor, local agents
                                      └─ later: oat-sync ──► cloud copy ──► remote MCP (HTTP + OAuth)
                                                                               ▲
                                                                               └─ cloud agents, claude.ai
```

- **`oat-mcp`**: a small Swift command-line target, bundled at
  `Oat.app/Contents/MacOS/oat-mcp`. It uses the official
  `modelcontextprotocol/swift-sdk` over stdio and opens the database
  **read-only** with GRDB (`DatabasePool`, WAL mode, so it never blocks the app).
  It shares the `Data/` models and repositories with the app through an
  `OatCore` framework target, so there's one schema.
- **It works even when the app isn't running.** That's the big reason to use a
  separate binary rather than an MCP server inside the app.
- **Sandbox:** the app is sandboxed today, so the database sits in the app's
  container, and macOS 14+ warns when another process reads it. Pick one:
  - (a) **Recommended:** move the database to an **App Group** container
    (`group.com.oat`) and give both targets the entitlement.
  - (b) Turn off the sandbox, as meeting-scribe does. That only works for
    personal, unsigned builds.
- **Setup:** Settings has a "Connect to Claude" button that writes the client
  config, or you run `claude mcp add oat -- /Applications/Oat.app/Contents/MacOS/oat-mcp`.

### 5.2 Tools (v1, read-only)

Close to Granola's own MCP, so agents and prompts carry over.

| Tool | Args | Returns |
|---|---|---|
| `list_meetings` | `from?`, `to?`, `folder?`, `attendee?`, `limit=20`, `cursor?` | id, title, start/end, duration, attendees, folder, has_transcript, has_recording |
| `get_meeting` | `id` | metadata, attendees, raw notes, enhanced notes (markdown), action items |
| `get_transcript` | `id`, `speaker?`, `from_sec?`, `to_sec?`, `format=text\|segments` | `Me: …` / `Them: …` lines with timestamps; long transcripts come in pages |
| `search_meetings` | `query`, `mode=hybrid\|keyword\|semantic`, `from?`, `to?`, `limit=10` | meeting + matching snippet + timestamp (FTS5 + NLEmbedding, already built) |
| `get_recording` | `id` | `file://` paths for mic and system audio, duration, codec. Audio never goes into the agent's context. |
| `list_folders` / `list_people` | – | folders; attendees with meeting counts |

**Resources:** `oat://meetings/{id}/transcript`, `oat://meetings/{id}/notes`, so
clients can attach a meeting directly.
**Prompts:** `summarize_meeting`, `prep_for_meeting(person)`: pull past meetings
with someone before your next call.

Leave out an `ask_meetings` tool that calls an LLM. The calling agent is already
an LLM, so `search_meetings` + `get_transcript` is cheaper and easier to follow.

### 5.3 Later
- **Write tools** behind a setting: `add_note`, `set_folder`, `apply_template`.
- **Analysis** (sentiment, talk-time ratio, topics, open action items): compute
  it in the background pipeline after each meeting into a `meeting_insight`
  table. MCP exposes it as `get_insights(id)` and as filters on `list_meetings`
  (`sentiment<0`, `has_open_action_items`). Talk-time per speaker is easy, since
  Me and Them are already separate channels.
- **Remote MCP:** cloud agents (like this Claude Code cloud session) can't reach a
  stdio binary on your Mac. That needs the cloud piece below.

---

## 6. Cloud piece (later, but it unlocks sharing and remote agents)

One small service does three jobs:
1. **Sync**: the app uploads transcripts and notes (not audio, unless you opt
   in) to Postgres/Turso.
2. **Share links**: a read-only web view of a note.
3. **Remote MCP**: the same tools as §5.2 over Streamable HTTP with OAuth, so
   claude.ai and cloud agents can read your meetings.

Keep the tool definitions in one place so the local and remote servers can't
drift apart.

---

## 7. Order of work

Steps 1 and 3–9 are built; step 2's FluidAudio spike and dogfooding a real
call remain.

1. **Get CI green**, then dogfood one real call. Fix lesson 1 (silent system audio).
2. **Port capture/transcript lessons 2–6.** Run a FluidAudio Parakeet spike
   against WhisperKit.
3. **`OatCore` framework + App Group DB + `oat-mcp` (read-only tools).** Small
   and high leverage: your agents get your meetings this week.
4. **Invisible UX:** menu bar, launch at login, meeting detection, auto-start/stop,
   background pipeline.
5. **Live trailing transcript** in the notes pane.
6. **Outputs:** Notion and Slack first, behind `OutputTarget`.
7. **Recipes, People & Companies, custom templates.**
8. **Insights** (sentiment, talk-time, action items) + MCP filters.
9. **Cloud:** sync, share links, remote MCP.
