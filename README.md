# Temu Gray

An AI PNGTuber that lives on an iPad. It blinks, hears its wake phrase, thinks with
DeepSeek, talks back through ElevenLabs, moves its mouth to its own voice, and
remembers you across launches.

Built as a native SwiftUI app, compiled in GitHub Actions (there is no Mac here), and
installed on a jailbroken iPad with an ad-hoc signed IPA.

## Install

1. Grab `TemuGray.ipa` from the latest [release](../../releases) or from a CI run's
   `TemuGray-ipa` artifact.
2. Install it on the iPad the way you install any IPA on a jailbroken device
   (Filza → tap the IPA → install, or your package manager of choice). The bundle id
   is fixed at `com.nightwatchmaker.temugray`, so reinstalling keeps your memory and art.
3. Launch it, tap the gear, paste your **DeepSeek** and **ElevenLabs** keys, then
   "Test voice".
4. Say **"hey temu gray"** (or just "temu gray").

The display stays awake while the app is in front. It does not listen in the
background — that is by design, not a bug.

## Talking to it

- Wake phrase is configurable in settings; the default also answers to the phrase
  without its greeting.
- "hey temu gray" alone gets a chime and then it waits for the question.
- Tap the avatar while it is talking to shut it up.
- Triple-tap the avatar for the debug overlay: state, live wake score, last
  transcript, art paths, key storage backend, recent events.

## Art

Drop four PNGs into the app's `Documents/Avatar/` directory (SFTP, Filza, whatever you
have) and relaunch. They win over anything bundled.

```
eyes_open_mouth_closed.png     idle
eyes_closed_mouth_closed.png   blink
eyes_open_mouth_open.png       talking
eyes_closed_mouth_open.png     talking + blink
```

All four: 1536x2048, transparent, portrait, character in the same position in every
file — they are swapped whole, never composited, so nothing can drift. Optional fifth:
`eyes_half_mouth_closed.png` for the thinking pose (otherwise the open-eyes frame gets
squashed).

Until art exists, the app renders procedural spheres: blue and small when idle, green
and large while talking, squashed for a blink, amber while thinking. Settings switches
between spheres and PNG frames.

## How it works

```
mic (16kHz) → energy VAD → one WAV per utterance → ElevenLabs STT
   → wake matcher (exact, word-fuzzy, consonant-skeleton e.g. "team a gray")
   → memory recall (word overlap + importance + recency)
   → DeepSeek SSE → sentence chunks → ElevenLabs flash TTS per sentence
   → playback + mouth from the clip's own envelope
```

Memory is local: `turns.jsonl`, `facts.json`, `summaries.json` under Application
Support. Facts are extracted after each reply by a second cheap DeepSeek call,
deduplicated by token overlap, capped at 2000, and credential-shaped text is refused.
Long conversations get compressed Hermes-style: a rolling ≤300-word recap plus the last
12 turns verbatim, inside an ~8k-token budget. Settings has the fact list, delete-one,
forget-everything, and a JSON export.

Keys live in the Keychain; if the ad-hoc signature denies it, they fall back to a
protected file and settings says which is in use.

## Build

CI (`.github/workflows/ios.yml`) runs on every push:

1. `swift test` in `AvatarCore/` — 53 tests covering VAD, wake matching, sentence
   chunking, envelope, frame selection, memory, prompt assembly, request builders.
2. XcodeGen → `xcodebuild` → `codesign -s - --entitlements` → `TemuGray.ipa`.
3. Tag `v*` publishes the IPA as a release asset.

Everything worth testing lives in `AvatarCore`, which imports only Foundation, so the
suite runs on the Linux dev box as well as the macOS runner:

```bash
cd AvatarCore && swift test
```

## Design and plan

- `docs/superpowers/specs/2026-12-05-temu-gray-design.md`
- `docs/superpowers/plans/2026-12-05-temu-gray.md`
