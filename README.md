# OpenWispr Hinglish

> [!NOTE]
> An unofficial, free version of [OpenWispr](https://github.com/SirCharan/openwispr) by Charandeep Kapoor (MIT), changed to type mixed Hindi and English well. It is not made or supported by the original author. No license key and no payment are needed. For the official app, go to his repository.

## What this version adds

- Two Hinglish speech models that run on the Mac: [Trelis/whisper-hinglish-preview](https://huggingface.co/Trelis/whisper-hinglish-preview) for accuracy and [Oriserve/Whisper-Hindi2Hinglish-Apex](https://huggingface.co/Oriserve/Whisper-Hindi2Hinglish-Apex) for speed and punctuation. Both are Apache 2.0.
- A "Hindi + English" language choice.
- Roman spelling the way people type it.
- An installer with the models inside, so nothing has to be built.

Details are under "Unreleased" in the [changelog](CHANGELOG.md). Everything else comes from the original app.

Local-first dictation and meeting transcription for macOS. Speech never leaves your Mac.

100% on-device via [WhisperKit](https://github.com/argmaxinc/WhisperKit) (Whisper on the Apple Neural Engine). No cloud, no account, no audio upload — unlike Wispr Flow, which transcribes in the cloud (per its subprocessor list, Aug 2026). Closest open-source sibling: [Muesli](https://github.com/Muesli-HQ/muesli).

## Requirements

- macOS 14.0 or later, Apple Silicon
- About 10 GB of free disk space to download, join and install
- Memory: the accurate Hinglish model uses about 5 GB while it works, the fast one about 2 GB (measured on a 32 GB Mac)

## Features

### Dictation

- **Hybrid trigger.** Tap the hotkey to open a session that stays open until you tap again; hold it past 0.5s for classic push-to-talk (release to transcribe). Default trigger is `fn`; pick Right ⌘, Left ⌃, another modifier, or record a custom shortcut.
- **On-device ASR.** Switch models live — the two Hinglish models (the accurate one is the default in the installer), turbo, full large-v3 (better on Hindi/Hinglish and other Indic languages), a compressed large, medium, small, base, tiny.
- **Auto-paste at the cursor**, or clipboard-only if you turn auto-paste off or haven't granted Accessibility.
- **Live preview pill** shows a rolling transcript tail while you talk; an **idle mic pill** sits on screen when you're not recording. Both follow the screen your cursor is on.
- **Mute-on-dictate.** Silences whatever's playing through your speakers while you dictate, then restores it — verified by reading the device state back, and recovered automatically if OpenWispr crashes mid-dictation.
- **Languages.** Auto-detect or pick one; output as the original script, Roman transliteration (Hinglish-style), or English translation.
- **File transcription.** Drop or pick an mp3/m4a/wav/mp4/flac file to transcribe on-device.

### Meetings

- Records your mic and the system's output (via ScreenCaptureKit) at once — no bot joins the call.
- Cuts audio at real speech boundaries (Silero VAD) on one shared clock for mic and system audio, so the two sides stay aligned.
- Auto-detects Zoom, Meet and Teams and offers a Start prompt; Zoom speaker names come from the Accessibility roster.
- Per-meeting stats: talk share, words per minute, longest monologue, questions, fillers and interruptions, in the meeting view and Insights.
- When the remote side leaks into your mic, the duplicate mic line is dropped.
- A tunable speech floor drops near-silent chunks before they reach Whisper, so it can't hallucinate filler ("Thank you.", "Gracias.") out of room tone.
- Transcription runs through one ordered queue, so a slow chunk can't scramble the line order or get dropped from a busy meeting.
- At Stop, the full remote-audio recording is split into speakers (on-device diarization via FluidAudio) — rename them afterward.
- Live per-stream health indicators, and the system-audio stream auto-restarts if it dies mid-meeting.
- Transcript checkpoints to disk after every line, so a crash loses at most one chunk.
- Raw audio is kept (mic + system, separately) for 7 days by default, so a bad transcript can be re-run offline.
- Optional AI summary (Decisions / Action items) once the meeting ends, and optional on-device auto-cleanup through Ollama (off by default, per app, raw text kept with revert).

### Google Meet speaker names

Meet names come from a small Chrome extension bundled in the app. Chrome only loads it by hand:

1. In Meetings, click **Set up** on the "Google Meet names" row. Chrome opens `chrome://extensions` and Finder shows the `meet-names` folder.
2. Turn on **Developer mode** (top right of the extensions page).
3. Click **Load unpacked** and pick the `meet-names` folder.

The row turns green once Meet sends its first roster. Without the extension, Meet speakers stay Speaker A/B/C.

### Personalization

- **Snippets** — a spoken trigger phrase expands to canned text (email, LinkedIn, signature). Several trigger phrases per snippet, since Whisper writes the same phrase more than one way.
- **Personal dictionary** — preferred spellings and exact-phrase replacements, fuzzy-matched (Jaro-Winkler + phonetic key) against what Whisper heard.
- **Learns from your corrections** — after a paste, OpenWispr watches for you editing the text and offers to learn the fix.
- **Insights** — words-per-minute, streaks, time saved, and a per-app breakdown of where you dictate.
- **Per-app disable** — turn dictation off in specific apps.

### Privacy

- Transcription runs entirely on-device via WhisperKit. No audio or transcript is sent anywhere unless you turn on an AI feature.
- The AI layer (rewrite styles, meeting summaries) is bring-your-own-key and fully opt-in: a local Ollama model, or an OpenAI-compatible key (OpenAI, OpenRouter). Off by default.

## Install

1. Download every `OpenWispr.dmg.part-*` file from [Releases](../../releases) into one folder. GitHub does not take files over 2 GB, so the installer is in pieces.
2. Open Terminal in that folder and join them: `cat OpenWispr.dmg.part-* > OpenWispr.dmg`
3. Open `OpenWispr.dmg` and drag the app to Applications.
4. The app is not notarized by Apple, so macOS warns on the first start. Click **Done**, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
5. The first start prepares the models for your Mac. That took 15 minutes on ours; keep the app open. After that, text follows a few seconds after you stop speaking.

OpenWispr lives in the menu bar (mic icon), not the Dock. It does not update itself; new versions appear under Releases.

## Permissions

| Permission | Needed for |
|---|---|
| Microphone | Dictation and the mic side of meetings |
| Accessibility | Auto-paste at the cursor. Without it, transcripts land on the clipboard only. |
| Screen Recording | Capturing system audio (the remote side of a meeting), via ScreenCaptureKit |

## Tunables

Settings not exposed in the UI, set via `defaults write org.openwispr.app <key> <type> <value>` — for example `defaults write org.openwispr.app meetingSpeechFloor -float 0.008`:

| Key | Type | Default | What it does |
|---|---|---|---|
| `meetingSpeechFloor` | `-float` | `0.015` | Loudest-half-second RMS a meeting chunk must clear before it's sent to Whisper. Lower it if quiet real speech is getting dropped; raise it if silence is producing hallucinated filler lines. |
| `meetingAudioRetentionDays` | `-int` | `7` | Days to keep raw meeting audio (`~/Documents/OpenWispr/audio`, ~115 MB/hour/stream). `0` turns retention off. |

## Building from source

```bash
git clone https://github.com/kaushal-bhatt/openwispr-hinglish.git
cd openwispr-hinglish
./build_app.sh          # compiles + assembles build/OpenWispr.app (ad-hoc signed)
open build/OpenWispr.app
./build_dmg.sh           # optional: build/OpenWispr.dmg
```

Headless test gates (`build/OpenWispr.app/Contents/MacOS/OpenWispr <flag>`):

```
--selftest                  pure-logic self-tests (text pipeline, dictionary, snippets, stats, …)
--record-test SECS PATH     mic capture pipeline → WAV
--transcribe-file PATH      full ASR path on a file
--sysaudio-test SECS        ScreenCaptureKit system-audio tap
--concurrency-test PATH     two overlapping transcriptions through one Transcriber
--diarize-test PATH         speaker diarization on a WAV
--mute-test                 mute-on-dictate CoreAudio path, with restore
```

Models cache under `~/Documents/huggingface/models/argmaxinc/whisperkit-coreml`. First model load takes ~1–2 min (CoreML compiles for the Neural Engine once, then caches). Builds are signed with a local self-signed identity so mic/Accessibility/Screen Recording grants survive rebuilds instead of re-prompting.

## Command line and URL scheme

The app bundle ships a CLI: `/Applications/OpenWispr.app/Contents/Helpers/openwispr <command>`. Output is JSON (`{ok, command, data, meta, error}`); `transcribe` prints plain text unless you pass `--format json`. Run `openwispr spec` for the full list.

```
openwispr transcribe clip.wav [--model M] [--lang hi]
openwispr history list --limit 5 | get <id> | search <text>
openwispr meetings list | get <stamp>
openwispr dictionary add Kubernetes --replace k8s
openwispr dictation start|stop      openwispr meeting start|stop
```

State changes go through the running app via URLs, which also work from Shortcuts ("Open URL") and scripts: `openwispr://dictation/start|stop`, `openwispr://meeting/start|stop`, `openwispr://open/Meetings`, `openwispr://dictionary/add?term=X&replace=Y`. A start or dictionary link from Shortcuts, a script or a web page asks you first; the `openwispr` command does not, because it signs its links with a secret only local processes can read.

## Windows port

In progress, under `windows/` — a Tauri + Rust app (`windows/src-tauri`) sharing the core dictation/text logic with a Rust crate at `core/`, held to the same fixtures (`core/fixtures/`) the Swift self-tests use. `whisper.cpp` is behind an `asr` feature flag so a contributor without CMake can still work on the rest. See `windows/TESTING.md` for the current manual test checklist — a global hotkey and paste-at-cursor can't be exercised on a headless CI runner, so that part is still checked by hand.

## License

MIT, copyright Charandeep Kapoor for the original app; see [LICENSE](LICENSE). The speech models are Apache 2.0. All credits are in [THIRD-PARTY.md](THIRD-PARTY.md).
