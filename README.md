# WiperFlow

A fast, private, native macOS voice dictation & AI voice workspace built in Swift, SwiftUI, and AppKit — zero Electron.

Runs 100% locally on Apple Silicon using Metal-accelerated `whisper.cpp`, on-device Apple Speech & Apple Intelligence, and optional Bring-Your-Own-Key (BYOK) cloud engines.

## What's New in v1.0.0

- **Background pause-chunked streaming + live pill captions** — On long dictations (10–90s+), WiperFlow transcribes completed speech segments in the background during natural pauses and streams live text inside the Dynamic Island pill, cutting post-release wait dramatically.
- **Screen-aware vocabulary & smarter Hinglish cleanup** — Extracts identifiers and proper nouns from the active window title and surrounding text directly into Whisper's prompt, strips comma-less spoken fillers (`like you know`), and preserves Romanized Hinglish in Voice Edit (`⌥ + fn`) and AI Polish.
- **Per-app auto-mode switching** — Assign **🇮🇳 Hinglish + EN**, **⚡ Fast EN**, or **Follow Top Bar** per app in **Style Profiles**. Switching apps pre-warms the right model while you speak.
- **Zero-dependency packaging & onboarding** — Bundles `whisper-server` + ggml Metal backends inside `WiperFlow.app/Contents/Helpers/whisper/`, adds a 1-click **First-Run Setup** model download card, a **Launch at Login** switch, a live **Test Mic** meter, a stable local signing cert helper, and a DMG packager.

## Core Features

- **Wispr-grade global `fn` hotkey** — Triple-layer listener (`IOHIDManager` + `CGEventTap` + `NSEvent` fallback):
  - Hold **`fn`** to dictate; release anywhere to auto-paste.
  - Double-tap **`fn`** (or press **`fn + Space`**) to lock hands-free mode; tap **`fn`** to stop.
  - **`⌥ + fn`** for Voice Edit mode (English or Hinglish spoken instructions).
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

## Install from DMG (Zero Setup)

1. Download **`WiperFlow-v1.0.0-arm64.dmg`** from [GitHub Releases](https://github.com/Mehardeep-Singh-GG/wiperflow/releases).
2. Drag **WiperFlow.app** into **Applications** and open it.
3. Click **Download (~548 MB)** on the First-Run Setup card to grab `Whisper Hinglish Apex (Q5_0)` + `Silero VAD (v5.1.2)`.

## Build from Source

### Requirements
- macOS 15.0+ (Apple Silicon recommended)
- Swift Command Line Tools (`xcode-select --install`)
- Optional (only needed to bundle `whisper-server` into the app): `brew install whisper-cpp`
- Optional (only for running the test suite): `brew install ffmpeg`

```bash
git clone https://github.com/Mehardeep-Singh-GG/wiperflow.git
cd wiperflow

# Optional: create a local signing cert so macOS Accessibility persists across rebuilds
./scripts/setup_dev_cert.sh

# Build app (auto-bundles whisper-server + ggml Metal backends if Homebrew whisper-cpp is present)
./scripts/bundle_app.sh release
cp -R build/WiperFlow.app /Applications/WiperFlow.app
open /Applications/WiperFlow.app

# Optional: build a distributable DMG
./scripts/create_dmg.sh
```

## Recommended macOS Setup

1. **Accessibility** (*System Settings → Privacy & Security → Accessibility*): Enable **WiperFlow** for global `fn` detection and auto-paste.
2. **Microphone**: Allow microphone access on first dictation (use **Test Mic** in Settings to verify live levels).
3. **Disable Globe/`fn` Language Popup** (optional): Click **Disable Popup** inside **Settings → Hotkeys & Triggers**, or run:
   ```bash
   defaults write com.apple.HIToolbox AppleFnUsageType -int 0
   ```
4. **Launch at Login**: Toggle **Launch WiperFlow at Login** inside **Settings → Audio, HUD & Appearance**.

## Running Tests

```bash
TEST_LIB=$(dirname $(find /Library/Developer/CommandLineTools -name "lib_TestingInterop.dylib" 2>/dev/null | head -n 1))
swift test \
  -Xswiftc -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker "$TEST_LIB"
```

## Privacy

WiperFlow is local-first: audio, transcripts, history, and dictionary entries stay on your Mac unless you explicitly select a BYOK cloud engine. Diagnostic logs (`~/Library/Logs/WiperFlow.log`) record only event metadata — never speech, transcripts, clipboard data, or API keys.

## License

MIT — see [LICENSE](LICENSE).
