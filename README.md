# Murmur

Hold a key, talk, and your words appear wherever the cursor is. Entirely on-device, no
subscription, with recognition and cleanup performed locally.

A local replacement for Wispr Flow, built on two things macOS 26 already ships: Apple's
`SpeechAnalyzer` for recognition and the on-device Foundation Model for cleanup. Nothing is
sent to a cloud transcription service. macOS may download the required speech assets for your language.

## Requirements

- macOS 26 (Tahoe) on Apple Silicon — the recognition and cleanup engines ship with the OS
- Apple Intelligence enabled for cleanup modes (Verbatim works without it)
- Xcode command-line tools (`swiftc`) to build

## Build

```bash
./build.sh --run
```

That compiles, signs and launches `build/Murmur.app`. No Xcode project needed — `build.sh`
drives `swiftc` directly. There's also `project.yml` if you'd rather open it in Xcode
(`xcodegen generate`).

On first launch, grant **Microphone** and **Accessibility** in System Settings → Privacy &
Security. Accessibility is what lets Murmur type into other apps; it can't work without it.

## Using it

Hold the hotkey (**Globe/fn** by default — configurable) and speak. Release and the text
lands at your cursor. **Double-tap** the hotkey to latch recording open hands-free; one
more tap ends it. **Esc** cancels.

A small black pill shows a live waveform riding your voice, the elapsed time, and a lock
badge when latched. For always-on use, `./install.sh` installs to ~/Applications, starts
Murmur at login, and restarts it if it crashes.

Every transcript is appended to `~/Dictation/YYYY-MM.md`, and the menu bar lists the last
ten with click-to-copy. `Murmur --doctor` prints a full health check;
`--selftest file.wav` and `--miccheck` exercise the pipeline end to end.

## Meetings

When a meeting app (Zoom, Teams, Webex, FaceTime…) opens your microphone, Murmur asks —
per meeting — whether to transcribe **your side** of the call to
`~/Dictation/Meetings/`. Detection is metadata only; no audio is touched until you say
yes. It records microphone input, not a separate system-audio stream; other participants
can still be picked up if their voices play through your speakers. Disable the prompts in
Settings → Behaviour.

## The three modes

| Mode | What it does |
|---|---|
| **Verbatim** | Your exact words. Vocabulary fixes only, no language model at all. |
| **Light** *(default)* | Punctuation, capitalisation, filler words, self-corrections. |
| **Polished** | Also tightens rambling sentences. |

## Why it doesn't mangle what you said

The usual complaint about dictation tools is that they quietly rewrite you. Murmur has a
specific defence: every model rewrite is measured against its input and **thrown away if it
drifted too far**. If the model starts answering your dictation instead of formatting it,
or silently swaps your words for nicer ones, you get your original text and the menu tells
you why. Verbatim mode skips the model entirely.

## Vocabulary

Speech recognition mangles jargon — "Supabase" becomes "sue pa base", "Zustand" becomes
"zoo stand". Murmur fixes this in two passes:

1. **Phonetic repair.** Your vocabulary is indexed by sound, so misheard spans map back to
   the right term deterministically, before the model sees anything. This never invents
   text and runs in every mode, including Verbatim.
2. **The model** gets your vocabulary as context for anything the first pass missed.

The matcher is deliberately conservative: it won't rewrite a word that's already good
English, so "please stand by" never becomes "please Zustand by".

### Teaching it

- **Settings → Vocabulary → Scan a Folder…** reads identifiers out of your own code and
  writing and learns the names you actually use.
- **Settings → History → Correct…** — fix a word and Murmur stores how you said it, so it
  gets it right from then on. This is the important one: corrections generalise, they
  aren't remembered per sentence.
- Or just type terms in by hand.

## Speed

Measured on this machine, for 13.6s of speech:

| Stage | Time |
|---|---|
| Recognition | 0.36s (38x realtime) |
| Cleanup | 0.35–0.67s |
| **Total after you stop talking** | **under a second** |

## Known limits

- **English works best.** Apple ships ~30 locales against Whisper's 100+.
- **Cleanup needs Apple Intelligence enabled.** Without it, Murmur falls back to Verbatim
  and says so rather than failing.
- **Text insertion uses clipboard paste**, with Accessibility used to inspect cursor context.
  Murmur temporarily places the transcript on your clipboard and restores its prior contents
  afterwards. Clipboard managers may retain that temporary text.
- **The conservative matcher declines some real fixes.** "middle where" → "middleware" is
  refused because both words are ordinary English. Correct it once and it's learned.
- **Re-granting Accessibility after a rebuild.** Changing the signature invalidates the
  permission; remove and re-add Murmur in System Settings if it stops typing.
- **The Globe/fn hotkey needs freeing.** Set System Settings → Keyboard → "Press 🌐 key
  to" to "Do Nothing" (then log out once), or pick Right ⌥ in Murmur's settings instead.

## Layout

```
Murmur/
  App/            entry point, settings, dictation state machine
  Core/
    Audio/        microphone capture, level metering, format conversion
    ASR/          SpeechAnalyzer streaming wrapper
    Refine/       phonetics, vocabulary, repair, model cleanup, drift guard
    Input/        global hotkey, text injection, permissions
    Learning/     history, correction learning, vocabulary seeding
  Features/
    Bar/          the floating pill
    Settings/     menu bar + settings windows
```

## Logic checks

```sh
./run-tests.sh
```

These local checks exercise vocabulary repair and correction learning. They do not establish end-to-end recognition quality across microphones, accents or applications. The latency measurements above describe the author's machine, not a cross-device benchmark.

## License

MIT — see [LICENSE](LICENSE).
