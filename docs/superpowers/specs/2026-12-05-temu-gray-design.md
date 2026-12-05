# Temu Gray — AI PNGTuber for iPad

Design doc. 2026-12-05. Status: awaiting owner approval.

## Intent

A fullscreen animated PNGTuber that lives on the iPad. It sits there blinking, hears
its wake phrase ("hey temu gray" / "temu gray"), thinks with DeepSeek, talks back
through ElevenLabs voice, and its mouth moves in time with its own speech.

The point is the *presence* — a character on a screen that answers when spoken to,
without a keyboard, a chat box, or a browser tab. Owner's own artwork, so it looks
like their character, not a generic avatar.

## Goals

1. Wake-phrase driven, hands free. No tapping to talk after setup.
2. Fullscreen avatar with 4-state animation (blink x mouth) and mouth movement
   driven by the actual TTS audio, not a fake timer.
3. Real conversation with persistent memory: DeepSeek replies, and the avatar
   remembers facts across launches, not just within one sitting.
4. Owner's own art, swappable on-device without rebuilding the app.
5. Installable as a normal home-screen app on a jailbroken iPad, built by CI.

## Non-goals

- Not a VTube Studio / Veadotube replacement. No face tracking, no OBS output,
  no camera at all.
- No streaming to a stream overlay.
- No on-device local LLM, no offline mode.
- No multi-character, no voice cloning UI, no lip-sync phoneme accuracy
  (open/closed mouth only, by amplitude).
- No App Store distribution.

## Anti-goals

- A build that only compiles on someone's Mac. CI must be the only compile path.
- Keys baked into the binary or the repo.
- An avatar that animates to a metronome while the audio plays separately, or a
  mouth that flaps during silence.
- A wake matcher so strict that normal STT drift ("temu grey", "team a gray")
  makes it deaf, or so loose that it answers the TV.

## Constraints

- **No macOS here.** Host is Linux (CachyOS). Xcode does not exist locally, so
  GitHub Actions macOS runners are the only compile/test loop. Every iteration
  is a push. This makes the CI config a first-class part of the design, and it
  pushes logic out of view code into a testable Swift package.
- **Device**: iPad 7 (A10), jailbroken. Jailed-install concerns (7-day expiry,
  3-app cap) do not apply. Ad-hoc signed IPA is enough; AppSync/ldid will take it.
- **Minimum iOS 16.0** so the app is not tied to one OS version.
- **API cost discipline**: idle must cost nothing (this is why wake detection is
  local VAD, not always-on streaming STT).
- ElevenLabs TTS/STT and DeepSeek chat are the only network dependencies.

## Locked in from the owner (2026-12-05)

- **Always foreground.** The iPad sits propped up, screen on. `isIdleTimerDisabled = true`,
  no `UIBackgroundModes`, no keep-alive session, no background capture. Not frontmost
  means not listening, and that is fine.
- **Canvas 1536x2048**, 4:3 portrait, orientation locked, drawn edge-to-edge.
- **ElevenLabs Starter.** Flash v2.5 TTS is on it. Anything the plan rejects (e.g.
  `keyterms`, or `scribe_v3` if it is not available) degrades automatically: on a
  400/422 naming an unsupported parameter, drop that parameter, retry once, and
  remember it for the rest of the run. Wake tolerance then rests on the fuzzy matcher,
  which is the primary path anyway.
- **No background listening, no barge-in in v1.** Tap the avatar to interrupt.

## Approaches considered

### A. Distribution

| Way | Trade |
|---|---|
| PWA in Safari, add-to-home-screen | Works today, zero build. But Safari throttles background audio, mic gets torn down on tab switch, no control over the audio session, and the "app" is visibly a web page. |
| **Native SwiftUI IPA, built in GitHub Actions, installed on the jailbroken device** | Real AVFoundation audio session, real animation timing, real app icon, background audio behave correctly. Cost: no local compile loop, so CI does the compiling. **Chosen.** |
| WKWebView shell around a web UI | Mixes both sets of problems: still a web app's audio behaviour, still needs the CI build. |

### B. Wake detection

| Way | Trade |
|---|---|
| On-device Apple Speech keyword spotting | Free and instant, but it is the flakiest thing to debug remotely, needs an on-device model download, and false-triggers in noise. |
| Always-on ElevenLabs Realtime streaming | Snappiest, allows barge-in, but bills every minute the app is open and adds a websocket lifecycle to babysit. |
| **Local VAD + one ElevenLabs STT call per utterance** | Idle costs $0, one round trip, fewest moving parts, and the wake phrase is matched against a real transcript so drift tolerance is a pure function we can unit test. **Chosen for v1.** |

The pipeline is split behind protocols (`Transcriber`, `Brain`, `Speaker`) so the
Realtime route can be added later as a second `Transcriber` without touching the
animation, chat or UI code.

## Architecture

```
                 mic (AVAudioEngine input tap, 16kHz mono Int16)
                        |
                   VoiceActivityDetector      (pure logic, testable)
                        |  utterance boundary
                   UtteranceRecorder          (writes 16k mono WAV)
                        |
                   ElevenLabsSTT  --->  Transcript
                        |
                   WakeMatcher               (pure logic, testable)
                        |  wake found -> strip phrase -> command text
                   ConversationStore  <-->  MemoryStore (SQLite: turns/facts/summaries)
                        |                  recall before, extract after
                        |
                   DeepSeekClient  (SSE stream) ---> sentences
                        |
                   ElevenLabsTTS  (one request per sentence, /stream)
                        |
                   SpeechQueue -> AudioEnvelope (pure logic) -> MouthDriver
                        |
                   AvatarView (4 pre-rendered full frames, swapped)
```

Everything boxed above as "pure logic" lives in the `AvatarCore` Swift package,
which has unit tests and runs on the macOS runner with `swift test`. That is the
part of the app we can actually verify without a device.

### State machine (single source of truth for the UI)

```
idle ──VAD speech──> listening ──silence──> thinking
  ^                                            |
  |                                            v
  └──playback done── speaking <──first audio── queueing
```
- `idle` — blinking, mouth closed, subtle status dot.
- `listening` — pulsing ring, eyes open. Entered the moment VAD fires, so it
  feels responsive even though the reply takes a second.
- `thinking` — eyes look "away"/half-lidded, dots animation.
- `queueing` / `speaking` — mouth driven by envelope.
- `error` — one soft line of text, back to `idle` on the next VAD burst.

### Voice activity detection

Energy + zero-crossing on 20ms frames from the input tap:
- speech starts when short-term RMS exceeds `noiseFloor * startFactor` for 3
  consecutive frames; noise floor is an adaptive EMA so a fan or an AC adapts out.
- speech ends after 700ms of frames below `noiseFloor * endFactor`.
- utterances shorter than 250ms are dropped (coughs, taps).
- max utterance 15s, then it force-ends and proceeds.
All thresholds live in one `VADConfig` struct so they can be tuned from the
settings screen without a rebuild (and asserted in tests).

### Wake matching

Normalize the transcript (lowercase, strip punctuation, collapse spaces), then:
1. exact contiguous phrase match, at any position, including the phrase minus its
   greeting word ("temu gray" for "hey temu gray");
2. else word-level fuzzy: sliding window, normalized Levenshtein over the compacted
   words, accept if ratio ≤ 0.34;
3. else consonant skeleton: vowels dropped from both sides, accept if ratio ≤ 0.28.
   This is what catches "team a gray" (skeleton `tmgry`), which no word-level
   distance would accept without also accepting unrelated sentences.
   Both fuzzy tiers require an anchor: some word in the window must itself look like
   the phrase's last word, so "the sky is gray today" cannot wake it on "gray".
4. `keyterms` on the STT request is seeded with the wake phrase, which the API
   supports specifically for this ("bias the transcription towards these words").
If the transcript *is only* the wake phrase, play the ack chime and go straight
back to `listening` for the actual question. Otherwise the remainder after the
phrase is the command. Empty remainder after stripping ("hey temu gray, um") is
treated as the ack-only case.

### Talking

- DeepSeek's SSE stream is buffered into sentences (split on `.`/`?`/`!`/newline,
  min 25 chars) so speech starts after the first phrase instead of the whole reply.
- Each sentence is one `POST /v1/text-to-speech/{voice_id}/stream` call with
  `model_id=eleven_flash_v2_5` (lowest latency tier), `output_format=mp3_44100_128`,
  `previous_text` = the sentence before it for continuity.
- Responses are fetched with overlap (next sentence requested while the current
  one plays) into a `SpeechQueue`.
- **Envelope**: each mp3 is decoded once (AVAudioFile), RMS computed per 40ms
  window, normalized against the clip's own 95th percentile, smoothed with a
  3-frame moving average. Playback is via `AVAudioEngine` player node (not
  `AVAudioPlayer`) so `playerNode.lastRenderTime`/`playerTime` gives an accurate
  "where are we in the buffer" index for mouth state, immune to jitter.
### Debug avatar: spheres (build v1, no assets needed)

Before any art exists, the avatar renders procedurally so the whole pipeline is
installable and testable on day one:

- **idle** — one sphere, diameter 0.55 x screen width, cool blue, sitting slightly
  low in frame.
- **talking** (mouth open) — the same sphere grows to 0.62 x width, green, animated
  with a 80ms ease-out on each open/close. This makes the TTS envelope visible
  instantly: if the sphere pumps in time with the voice, the mouth driver is right.
- **blink** — sphere squashes vertically to 0.55 scale for 110ms (a squash instead
  of a second sphere, so blink and mouth can be seen at once).
- **thinking** — sphere pulses 0.98–1.02 and turns amber.
- **error** — red tint, 300ms, then back to idle.
- A small row of dots under the sphere (listening / thinking) is drawn by the UI
  layer, not the avatar, so it survives the art swap.

The sphere is a `AvatarSource` implementation alongside `PNGArtSource`; settings
switch between "debug spheres" and "PNG frames", defaulting to spheres until art
exists. Nothing in the audio, chat or state code knows which one is drawing.

A `DEBUG`-only overlay (triple-tap, hidden in release) shows: current state, live
RMS, envelope index, last transcript, wake match score, and per-stage latency
(STT / DeepSeek first token / TTS first byte / playback). With no Mac available,
that overlay is the only real way to diagnose a bad install without guesswork.

### Frame selection (the whole animation)

There is no compositing. `AvatarView` holds one `Image` and picks which of the four
frames to show; every frame already contains the body, so a swap is atomic and
cannot misalign anything.

```
eyesOpen = !blinking
mouthOpen = envelope[playbackFrame] > 0.12   (only while speaking)
frame = (eyesOpen ? "eyes_open" : "eyes_closed") + "_mouth_" + (mouthOpen ? "open" : "closed")
```

- Mouth: 60ms hold-open after the last above-threshold window so it does not strobe,
  and hard swaps only (a crossfade would smear the pixel art). No mouth movement
  during silence or while waiting on the network.
- Blink beats mouth: if a blink lands mid-word, the eyes_closed_mouth_open frame is
  shown, so the mouth keeps moving and the avatar does not freeze to blink.
- Because both axes are independent and all four combinations exist, there is no
  "unhandled" visual state.

### Blinking

Random interval 2.5–6.5s, closed for 110ms, plus a 15% chance of a double blink.
Suspended while `thinking` (it uses the half-lid eyes instead). Never blinks
mid-word.

### Art contract (final)

Four **complete** frames, each with the body already in it — nothing is layered or
composited. All four are 1536x2048 (4:3 portrait), transparent PNG, character in the
exact same position in every file, so swapping between them never shifts a pixel:

```
eyes_open_mouth_closed.png     idle
eyes_closed_mouth_closed.png   blink
eyes_open_mouth_open.png       talking
eyes_closed_mouth_open.png     talking + blink
```

`eyes_half_mouth_closed.png` is OPTIONAL; if supplied it is used for the thinking
pose instead of the squashed eyes_open frame.

Loading order: `Documents/Avatar/` first, then the app bundle's `Avatar/` folder.
Documents wins so the owner can SFTP new frames onto the jailbroken device and
relaunch — no rebuild for art changes. A missing frame falls back to the nearest
available state (mouth_open → idle if a talking frame is absent; blink → idle if a
blink frame is absent), and settings lists exactly which files are missing and
where it looked. Nothing about missing art is fatal: the idle frame is the only
one truly required, and even that has a bundled placeholder.

### Configuration

Settings screen (long-press the avatar, or a gear that fades in on tap):
- DeepSeek API key, ElevenLabs API key — stored in the **Keychain** (file fallback if
  the ad-hoc signature denies it, see Signing), never in UserDefaults, never logged.
- DeepSeek model (default `deepseek-flash`, thinking mode explicitly disabled for
  voice latency), system prompt/persona (default in
  code), ElevenLabs voice ID (with a "list voices" picker from `/v1/voices`),
  wake phrase (default "hey temu gray"), VAD sensitivity, "test voice" button.
- "Remember things" toggle, a memory screen listing stored facts (delete one, forget
  all, export/import JSON), and how many turns are stored.
- Keys are entered on-device. They are not in the repo, not in the IPA, and not
  in CI secrets.

### CI / build

`.github/workflows/ios.yml`, `macos-15`:
1. `swift test` in `AvatarCore/` — the logic suite.
2. `brew install xcodegen`, `xcodegen generate`.
3. `xcodebuild -scheme TemuGray -sdk iphoneos -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build`, then
   `codesign -f -s - --entitlements TemuGray.entitlements TemuGray.app` (ad-hoc + entitlements, see Signing above).
4. Zip `Payload/TemuGray.app` → `TemuGray.ipa`, upload as an artifact on every
   push, and attach it to a GitHub Release on a `v*` tag.
Repo is public (macOS runner minutes are free) but contains no secrets.

Install path: download the IPA from the Release on the Linux host, then install
to the jailbroken iPad (AppSync/ldid-tolerated ad-hoc signature).

### Error handling

Every network failure ends in a short spoken/visible line, never a silent hang:
- STT fails → "my ears glitched" style line, back to idle.
- DeepSeek fails/401 → one retry, then visible error; 401 also nudges the user
  to settings.
- TTS fails → speak nothing, but show the text reply in a caption bubble so the
  answer is not lost.
- No network at all → idle, small "offline" dot; keeps listening locally.
- Keys missing → first launch goes straight to settings.

### Privacy

Mic audio only leaves the device as a discrete utterance clip when the VAD has
decided someone spoke, and never during playback (the input tap is suspended
while speaking, which also prevents the avatar hearing itself). The utterance WAV
is deleted after upload. The **conversation itself** is kept on-device in SQLite
(see Memory) so context survives relaunches; that store is local, inspectable,
exportable and deletable from settings, and credentials are refused at extraction.

## Signing and Keychain (builder's call after review)

Ad-hoc signing alone (`codesign -s -`) produces an app with no `application-identifier`
entitlement, and `SecItemAdd` then fails with `errSecMissingEntitlement` on iOS 16+.
That would silently kill the key storage requirement, so:

- CI signs with `codesign -f -s - --entitlements TemuGray.entitlements` where the
  plist carries `application-identifier` = `TEMUGRAY.temugray` and a matching
  `keychain-access-groups`. Jailbroken installs (AppSync / ldid) accept that signature.
- `KeyStore` tries Keychain first. On `errSecMissingEntitlement` it falls back to a
  single file in `Application Support/keys.plist` with `.complete` file protection,
  and the settings screen says which store is in use. The owner is never left with
  a non-functional app because a signing detail went sideways.
- App container survives reinstall only if the bundle id is stable, so the bundle id
  is fixed at `com.nightwatchmaker.temugray` for all builds.

## Memory (replaces the earlier session-reset idea)

The avatar is **one continuous conversation**. It does not forget when the app
closes. Memory lives on-device in three plain files (no server, no sync, no database):

```
turns.jsonl    append-only log of every message: session_id, role, text, ts
facts.json     durable things worth recalling, written atomically
summaries.json one short digest per past session
```

Files rather than SQLite: at this scale (a few thousand turns, 2000-fact cap) a
database buys nothing, and plain files keep the whole store testable on the Linux
dev box where this code is actually verified. If memory ever outgrows this, the
`MemoryStore` interface is the seam to swap in SQLite.

- **Remembering**: after each reply, a second cheap DeepSeek call
  (`max_tokens ~300`, strict JSON) pulls out durable facts —
  `{"facts":[{"text":"…","importance":0.0-1.0,"kind":"person|preference|event|fact"}]}`.
  Toggleable in settings ("remember things"), on by default.
- **Dedupe**: normalised token Jaccard > 0.8 against an existing fact updates
  importance and `last_used` instead of inserting a duplicate. So "my dog is called
  Bean" said three times stays one fact.
- **Recall**: on every user utterance, the query's content words are matched against
  each fact's words (stopwords dropped); score = 0.6 × overlap + 0.25 × importance +
  0.15 × recency (14-day half-life), and only facts with a real word overlap compete.
  Top 8 are injected into the system prompt as "What you remember about them: …".
  The last 20 turns are always sent verbatim. Ranking is a pure function, so it is
  unit-tested rather than emerged.
- **Consolidation**: when a session has been idle > 6h and has > 10 turns, its
  turns are summarised into one 3-line digest (one DeepSeek call). Transcripts are
  never deleted, so nothing is lost, and the digest keeps prompts short.
- **Budget**: facts capped at 2000; when full, lowest `importance × recency` is
  pruned. Payload per turn stays under ~4k tokens regardless of history length.
- **Privacy**: memory never leaves the device. Settings shows the fact list with
  delete-one and forget-everything, plus export/import as JSON. Anything that looks
  like a credential (contains "api key", "password", "token", or matches a stored key
  string) is refused at extraction time, never written.
- **Inspectable**: the same list is what makes the memory debuggable over the debug
  overlay — "why did it say that" has an answer on screen.

### Context compression (Hermes-style)

`deepseek-flash` has a 1M context, so the limit is never the problem — cost and
latency are. The app therefore enforces its own ~8k-token input budget per turn:

```
[ persona + pinned facts ]   stable prefix, unchanged turn to turn  -> prompt-cache hits
[ rolling recap           ]  compressed older turns, <= 300 words
[ last 12 turns verbatim  ]
[ top-8 recalled facts    ]
[ new utterance           ]
```

When the assembled verbatim window would exceed the budget, **between turns**:

1. take the oldest half of the verbatim turns,
2. merge them into the existing recap with one DeepSeek call
   ("merge into a <=300 word recap, keep names, plans, preferences, open threads,
   drop small talk"),
3. store the new recap in `summaries` for the current session, drop those turns from
   the verbatim window, keep the newest 12.

So it degrades gracefully instead of falling off a cliff: recent conversation stays
word-for-word, older conversation stays as a summary, durable facts live separately
in `facts` and never get compressed away. Compression never happens mid-reply, never
touches the pinned block (which keeps the prompt cache warm), and is skipped entirely
if the "remember things" toggle is off. The debug overlay shows the estimated token
count and the last compression result.

### Why not a vector store

DeepSeek offers no embedding endpoint, and a vector index adds a dependency and a per-turn cost for a device that will hold a few thousand facts at most. Word overlap + importance + recency is enough at this scale, and it runs on the CI runner so it is testable without a device.

## Thinking pose (builder's call)

No fifth frame required. `eyes_half_mouth_closed.png` is optional: if present it is
shown in `thinking`, otherwise the eyes_open frame is drawn with a 55% vertical
squash anchored at the top, which reads as a half-lid without new art. Missing art
never blocks the build.

## Barge-in (builder's call, v1)

Not in v1. The input tap is suspended during playback, which stops the avatar hearing
itself and costs nothing in complexity. Tapping the avatar while it speaks interrupts
it (stops the queue, returns to `idle`). True barge-in needs voice-processing AEC and a
live tap during playback; that lands with the streaming-STT upgrade, not now.

## Art canvas (settled)

iPad 7 is 4:3, and the owner will draw at 1536x2048 portrait, so the avatar fills
the screen exactly with no letterboxing and nothing is cropped. Orientation locked.


## Test strategy

`AvatarCore` unit tests (run on every push, real feedback loop):
- VAD: synthetic sine/noise buffers → correct start/end frame, adaptive floor
  tracks a continuous hum, cough-length blips dropped.
- WakeMatcher: exact, case/punctuation, "temu grey", "team a gray", phrase
  mid-sentence, phrase-only, no-false-positive on "grey" alone.
- Sentence chunker: stream fragments → sentences, no split inside "3.5".
- Envelope: synthesized amplitude ramp → expected open/closed mask, silence →
  all closed, hold-open respected.
- FrameSelector: the four (eyesOpen, mouthOpen) pairs map to the four filenames,
  blink-during-speech picks eyes_closed_mouth_open, missing file degrades to the
  documented nearest frame.
- SphereGeometry: idle/talk diameters, blink squash, thinking pulse all derive from
  the same frame enum the PNG renderer uses, so debug mode genuinely exercises the
  production path.
- ConversationStore: turn cap, system prompt always first, wake phrase stripped.
- Compression: verbatim window over budget → oldest half merged into a ≤300-word
  recap, newest 12 turns kept verbatim, recap persists across relaunch, pinned block
  untouched (cache-friendly), and a second compression re-merges rather than
  duplicating. Off when "remember things" is off.
- MemoryStore: schema creation + migration, turn append, fact insert/dedupe by
  Jaccard, FTS5 recall ordering (relevance beats recency, recency breaks ties),
  pruning at the 2000 cap, credential refusal, summary trigger after 6h idle,
  export → import round-trip preserving ids and timestamps.

Not testable without the device (accept, and verify manually on install):
mic permission flow, actual audio session behaviour, animation smoothness,
real STT accuracy, Keychain UX.

## Open questions

None blocking. Everything the reviewer flagged is either settled above as a builder's
call or answered by the owner.

## Decisions taken as the builder's call

- Native over PWA (owner picked; recorded above).
- Local VAD over streaming STT for v1, protocol seam left for streaming (owner picked).
- `AVAudioEngine` + render-time-driven envelope instead of `AVAudioPlayer` and a
  timer, because mouth/audio drift is the single most visible failure mode.
- Per-sentence TTS requests instead of one request per reply: latency is the
  difference between "it answers" and "it thinks for four seconds".
- Full-frame swapping instead of a layered body/eyes/mouth composite: the owner
  draws four complete frames, so there is nothing to align at runtime and no way
  for a layer to drift. (Owner's call, and the simpler architecture.)
- Memory is not a vector store: FTS5 + importance + recency, because DeepSeek has no
  embedding endpoint and the fact count is small. Compression is Hermes-style
  (recap + verbatim tail) because a 1M window does not make resending 1M tokens free.
- `deepseek-flash` with thinking mode off: thinking mode adds seconds of latency
  before the first spoken word, which for a talking avatar is worse than a
  slightly shallower answer.
- `AvatarCore` as a separate SPM package: without a Mac, the only code we can
  prove is code that runs under `swift test` in CI.
- Art loaded from `Documents/Avatar` before bundle, so the owner can iterate on
  art over SFTP without a rebuild.
