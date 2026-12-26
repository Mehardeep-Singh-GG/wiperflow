# WiperFlow

A fast, private, native macOS voice dictation & AI voice workspace built in Swift, SwiftUI, and AppKit — zero Electron.

Runs 100% locally on Apple Silicon using Metal-accelerated `whisper.cpp`, on-device Apple Speech & Apple Intelligence, and optional Bring-Your-Own-Key (BYOK) cloud engines.

## Features

- **Wispr-grade global `fn` hotkey** — Triple-layer listener (`IOHIDManager` + `CGEventTap` + `NSEvent` fallback):
  - Hold **`fn`** to dictate; release anywhere to auto-paste.
  - Double-tap **`fn`** (or press **`fn + Space`**) to lock hands-free mode; tap **`fn`** to stop.
  - **`⌥ + fn`** for Voice Edit mode (rewrite selected text by voice).
  - **`⇧ + fn`** for Translate → English mode.
  - **`Esc`** cancels immediately.
- **Two instant 1-click local modes** in the top bar:
  - **🇮🇳 Hinglish + EN** — Romanized Hinglish & English code-switching via `Whisper-Hindi2Hinglish-Apex` (`~1.1s` local on Metal, zero Devanagari drift).
  - **⚡ Fast EN · Metal** — High-accuracy Indian/US English via `ggml-small-q5_1` (`~330ms` local on Metal).
- **Quiet-mic normalization & fluid waveform HUD** — Automatic soft-limited speech gain normalization (up to `+18 dB` on quiet laptop mics, untouched on silence) paired with a responsive center-outward Dynamic Island pill.
- **Always-safe raw audio backups** — Saves the last 100 local `.wav` recordings (and auto-preserves audio if transcription ever fails) so you can **play**, **download (`.wav`)**, or **re-transcribe** any dictation in 1 click.
- **Smart consecutive-dictation spacing** — Uses Accessibility caret inspection (with an app/window fallback for Electron/webviews) so back-to-back dictations never glue together.
- **Built-in power tools** — Meeting Notetaker (mic + system audio), Insights & Voice Profile, Dictionary & auto-learned fixes, Dynamic Snippets (`{date}`, `{time}`, `{clipboard}`, `{selected}`, `{app}`), App-aware Style Profiles, Text Transforms, Scratchpad, and optional read-only Wispr Flow import.
- **Optional BYOK Cloud Engines** — Groq, OpenAI, Sarvam AI, Deepgram, Anthropic, Gemini, Ollama, `llama.cpp`, or custom OpenAI-compatible endpoints. API keys stay strictly in macOS Keychain.

## Requirements

- macOS 15.0+ (Apple Silicon recommended)
- Swift Command Line Tools (`xcode-select --install`)
- [`whisper-cpp`](https://github.com/ggml-org/whisper.cpp) via Homebrew:
  ```bash
  brew install whisper-cpp
  ```
- Optional (for running the test suite): `brew install ffmpeg`

## Build & Install

```bash
git clone https://github.com/Mehardeep-Singh-GG/wiperflow.git
cd wiperflow
./scripts/bundle_app.sh release
cp -R build/WiperFlow.app /Applications/WiperFlow.app
open /Applications/WiperFlow.app
```

Open **Settings → Speech Engine (ASR)** to download models into `~/Library/Application Support/WiperFlow/models/` (recommended: **Whisper Hinglish Apex (Q5_0)**, **Whisper Small (Q5_1)**, and **Silero VAD (v5.1.2)**).

## Recommended macOS Setup

1. **Accessibility** (*System Settings → Privacy & Security → Accessibility*): Enable **WiperFlow** for global `fn` detection and auto-paste.
2. **Microphone**: Allow microphone access on first dictation.
3. **Disable Globe/`fn` Language Popup** (optional, stops macOS switching input sources when holding `fn`):
   - Click **Disable Popup** inside **Settings → Hotkeys & Triggers**, or run:
     ```bash
     defaults write com.apple.HIToolbox AppleFnUsageType -int 0
     ```

## Running Tests

```bash
TEST_LIB=$(dirname $(find /Library/Developer/CommandLineTools -name "lib_TestingInterop.dylib" 2>/dev/null | head -n 1))
swift test \
  -Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker "$TEST_LIB"
```

## Architecture

- `Sources/WiperFlow/` — App entry point, window lifecycle, appearance sync.
- `Sources/WiperFlowCore/Core/` — Models, SQLite WAL storage, Keychain wrapper, settings, Wispr Flow importer.
- `Sources/WiperFlowCore/Engines/` — `AVAudioEngine` capture/normalization/visualizer, `whisper-server` Metal manager, Apple Speech, BYOK cloud ASR, unified router.
- `Sources/WiperFlowCore/Intelligence/` — Accessibility context service, deterministic cleanup/filler/punctuation engine, Apple Intelligence & cloud LLM services.
- `Sources/WiperFlowCore/System/` — Triple-layer `fn` hotkey engine, clipboard-safe text injector, media ducking, Dynamic Island HUD, menu bar controller.
- `Sources/WiperFlowCore/UI/` — Obsidian Dark & Studio Light SwiftUI interface.
- `Tests/WiperFlowTests/` — Swift Testing suite.

## Privacy

WiperFlow is local-first: audio, transcripts, history, and dictionary entries stay on your Mac unless you explicitly select a BYOK cloud engine. Diagnostic logs (`~/Library/Logs/WiperFlow.log`) record only event metadata — never speech, transcripts, clipboard data, or API keys.

## License

MIT — see [LICENSE](LICENSE).
