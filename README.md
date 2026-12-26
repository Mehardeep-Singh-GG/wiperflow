# WiperFlow

A fast, private, local-first voice dictation & AI voice workspace for **macOS** (native Swift, SwiftUI & AppKit — zero Electron) and **Windows** (lightweight Tauri v2: Rust + React/TS).

Runs 100% locally using Metal / CUDA / CPU-accelerated `whisper.cpp`, on-device Apple Speech & Apple Intelligence on macOS, and optional Bring-Your-Own-Key (BYOK) cloud engines.

## What's New in v1.1.0

- **2.6–2.9× faster local Hinglish & English dictation on macOS** — Tuned `-ac 640 -bo 2 -bs 2` with Silero VAD (`-vt 0.30 -vspd 150 -vsd 500 -vp 180`) cuts real 4–7s Hinglish dictation to **`439–555ms`** (beating typical cloud dictation latency) and Fast EN (`small-q5_1`) to **`123–252ms`**, with **`0`** hallucinations on silence (`13ms`) and safe auto-chunking (`> 11.2s`) for long clips (`22.8s` transcribed cleanly with zero truncation).
- **Windows desktop port (`windows/`)** — Full-parity Tauri v2 Windows app featuring `whisper-server.exe` bundling, optional 1-click **NVIDIA CUDA 12.4** acceleration pack, `WH_KEYBOARD_LL` global hotkeys (`Right Alt`, `Ctrl+Win`, `Right Ctrl`, `Alt+Space`), `SendInput` auto-paste with clipboard restore, quiet-mic normalization, raw WAV backups, Dictionary, Snippets, Style Profiles, Transforms, Scratchpad, Insights, and Launch at Login.
- **Cross-platform GitHub Releases auto-updater** — Both macOS and Windows check GitHub Releases automatically every 6 hours, verify **SHA-256 checksums** (`checksums.txt`), and install updates with 1 click and relaunch.
- **Automated multi-platform Release CI** — Tagging `v*` triggers `.github/workflows/release.yml` to build & publish `WiperFlow-Setup-vX.Y.Z-x64.exe`, `WiperFlow-vX.Y.Z-win-x64-portable.zip`, `WiperFlow-vX.Y.Z-arm64.dmg`, and `checksums.txt`.

## Downloads

Grab the latest installers from [GitHub Releases](https://github.com/Mehardeep-Singh-GG/wiperflow/releases):
- **macOS (Apple Silicon)**: `WiperFlow-v1.1.0-arm64.dmg`
- **Windows (x64 Installer)**: `WiperFlow-Setup-v1.1.0-x64.exe`
- **Windows (x64 Portable)**: `WiperFlow-v1.1.0-win-x64-portable.zip`

## Core Features

- **Wispr-grade global hotkeys**:
  - **macOS**: Hold **`fn`** to dictate; double-tap **`fn`** (or **`fn + Space`**) for hands-free; **`⌥ + fn`** Voice Edit; **`⇧ + fn`** Translate → EN; **`Esc`** cancel.
  - **Windows**: Hold **`Right Alt`** (configurable to `Ctrl+Win`, `Right Ctrl`, or `Alt+Space`) to dictate; double-tap for hands-free; **`Esc`** cancel.
- **Two instant 1-click local modes** in the top bar:
  - **🇮🇳 Hinglish + EN** — Romanized Hinglish & English code-switching via `Whisper-Hindi2Hinglish-Apex` (`~440–555ms` local on Apple Silicon Metal, zero Devanagari drift).
  - **⚡ Fast EN · Metal** — High-accuracy Indian/US English via `ggml-small-q5_1` (`~123–252ms` local on Apple Silicon Metal).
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
