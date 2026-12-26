import { useState } from "react";
import { Download, RefreshCw, Cpu, CheckCircle2 } from "lucide-react";
import { api } from "../api";
import type { AppSettings, AppSnapshot, LocalModelInfo } from "../types";

interface Props {
  snapshot: AppSnapshot;
  onRefresh: () => Promise<void>;
  onToast: (msg: string) => void;
}

const API_KEYS = [
  { id: "groq", label: "Groq API Key" },
  { id: "openai", label: "OpenAI API Key" },
  { id: "sarvam", label: "Sarvam AI Key" },
  { id: "deepgram", label: "Deepgram Key" },
  { id: "anthropic", label: "Anthropic Key" },
  { id: "gemini", label: "Gemini Key" },
];

export function SettingsView({ snapshot, onRefresh, onToast }: Props) {
  const [settings, setSettings] = useState<AppSettings>(snapshot.settings);
  const [keyDrafts, setKeyDrafts] = useState<Record<string, string>>({});
  const [downloadingModel, setDownloadingModel] = useState<string | null>(null);
  const [checkingUpdate, setCheckingUpdate] = useState(false);
  const [installingCuda, setInstallingCuda] = useState(false);

  const patch = async (next: Partial<AppSettings>) => {
    const merged = { ...settings, ...next };
    setSettings(merged);
    await api.saveSettings(merged);
    await onRefresh();
  };

  const handleDownloadModel = async (m: LocalModelInfo) => {
    setDownloadingModel(m.id);
    try {
      await api.downloadModel(m);
      await onRefresh();
      onToast(`Downloaded ${m.name}`);
    } catch (e) {
      onToast(`Download failed: ${String(e)}`);
    } finally {
      setDownloadingModel(null);
    }
  };

  const handleCheckUpdates = async () => {
    setCheckingUpdate(true);
    try {
      const rel = await api.checkForUpdates();
      await onRefresh();
      if (rel) {
        onToast(`Update ${rel.tagName} available!`);
      } else {
        onToast(`WiperFlow v${snapshot.version} is up to date`);
      }
    } catch (e) {
      onToast(`Update check failed: ${String(e)}`);
    } finally {
      setCheckingUpdate(false);
    }
  };

  const handleInstallCuda = async () => {
    setInstallingCuda(true);
    try {
      const msg = await api.installCudaPack();
      await onRefresh();
      onToast(msg);
    } catch (e) {
      onToast(`CUDA setup failed: ${String(e)}`);
    } finally {
      setInstallingCuda(false);
    }
  };

  return (
    <div style={{ maxWidth: 900, display: "flex", flexDirection: "column", gap: 18 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Settings</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>
          Configure local whisper-server, optional CUDA GPU acceleration, hotkeys, BYOK keys, and auto-updates.
        </p>
      </div>

      {/* Speech Engine & Models */}
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 14 }}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div>
            <h2 className="wf-serif" style={{ fontSize: 20 }}>Speech Engine (ASR)</h2>
            <div style={{ fontSize: 12, color: "var(--text-muted)" }}>
              whisper-server: {snapshot.whisperServerHealthy ? "Running" : snapshot.whisperServerStatus}
            </div>
          </div>
          <div style={{ display: "flex", gap: 8 }}>
            <button className="wf-btn" onClick={handleInstallCuda} disabled={installingCuda || snapshot.cudaInstalled}>
              <Cpu size={13} />
              {snapshot.cudaInstalled ? "CUDA 12.4 Ready" : installingCuda ? "Installing CUDA…" : "Install NVIDIA CUDA Pack"}
            </button>
            <button className="wf-btn wf-btn-amber" onClick={async () => { await api.restartWhisper(); await onRefresh(); onToast("Restarted whisper-server"); }}>
              <RefreshCw size={12} /> Restart Server
            </button>
          </div>
        </div>

        <Row label="Primary ASR Engine">
          <select className="wf-select" value={settings.asrProvider} onChange={(e) => patch({ asrProvider: e.target.value })}>
            <option value="local_whisper">Local Whisper (CPU / CUDA)</option>
            <option value="groq">Groq Whisper (BYOK)</option>
            <option value="openai">OpenAI Transcribe (BYOK)</option>
            <option value="sarvam">Sarvam AI (Indic/Hinglish)</option>
            <option value="deepgram">Deepgram Nova-3 (BYOK)</option>
          </select>
        </Row>

        <Row label="Dictation Language">
          <select className="wf-select" value={settings.language} onChange={(e) => patch({ language: e.target.value })}>
            <option value="hinglish">Hinglish + EN (Roman Script)</option>
            <option value="en-IN">English (India)</option>
            <option value="en-US">English (US)</option>
            <option value="hi">Hindi</option>
            <option value="auto">Auto-detect</option>
          </select>
        </Row>

        <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
          {snapshot.installedModels.map((m) => {
            const active = settings.selectedWhisperModelPath === m.filePath;
            return (
              <div
                key={m.id}
                style={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  padding: "10px 12px",
                  borderRadius: 9,
                  background: "var(--elevated)",
                  border: `1px solid ${active ? "rgba(44, 201, 130, 0.45)" : "var(--border)"}`,
                }}
              >
                <div>
                  <div style={{ fontSize: 12.5, fontWeight: 600, display: "flex", gap: 6, alignItems: "center" }}>
                    {m.name}
                    {active && <span className="wf-badge" style={{ color: "var(--emerald)" }}>ACTIVE</span>}
                    {m.isVad && <span className="wf-badge">VAD</span>}
                  </div>
                  <div className="wf-mono" style={{ fontSize: 10.5, color: "var(--text-muted)", marginTop: 2 }}>
                    {m.fileName} · {(m.sizeBytes / 1048576).toFixed(0)} MB · {m.languageSummary}
                  </div>
                </div>
                {m.isInstalled ? (
                  !active && !m.isVad && (
                    <button className="wf-btn" onClick={() => patch({ selectedWhisperModelPath: m.filePath })}>
                      Use Model
                    </button>
                  )
                ) : (
                  m.downloadUrl && (
                    <button className="wf-btn wf-btn-amber" disabled={downloadingModel === m.id} onClick={() => handleDownloadModel(m)}>
                      <Download size={12} /> {downloadingModel === m.id ? "Downloading…" : "Download"}
                    </button>
                  )
                )}
              </div>
            );
          })}
        </div>
      </div>

      {/* Hotkeys & Audio */}
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 12 }}>
        <h2 className="wf-serif" style={{ fontSize: 20 }}>Hotkeys, Audio & Startup</h2>
        <Row label="Primary Trigger Key">
          <select className="wf-select" value={settings.hotkeyTrigger} onChange={(e) => patch({ hotkeyTrigger: e.target.value })}>
            <option value="RightAlt">Right Alt (Recommended)</option>
            <option value="CtrlWin">Ctrl + Win</option>
            <option value="RightCtrl">Right Ctrl</option>
            <option value="AltSpace">Alt + Space</option>
          </select>
        </Row>
        <Row label="Microphone">
          <div style={{ display: "flex", gap: 8 }}>
            <select className="wf-select" value={settings.preferredMicName} onChange={(e) => patch({ preferredMicName: e.target.value })}>
              <option value="">System Default</option>
              {snapshot.availableMicrophones.map((mic) => (
                <option key={mic} value={mic}>{mic}</option>
              ))}
            </select>
            <button className="wf-btn" onClick={async () => { await api.toggleMicTest(); await onRefresh(); }}>
              {snapshot.isTestingMic ? "Stop Test" : "Test Mic"}
            </button>
          </div>
        </Row>
        <SwitchRow label="Double-Tap Hands-Free Lock" desc="Double-tap trigger to lock recording until tapped again." value={settings.doubleTapHandsFreeEnabled} onChange={(v) => patch({ doubleTapHandsFreeEnabled: v })} />
        <SwitchRow label="Save Audio Recordings (Last 100 WAVs)" desc="Always keep local audio backups for replay and retry." value={settings.saveAudioRecordings} onChange={(v) => patch({ saveAudioRecordings: v })} />
        <SwitchRow label="Restore Clipboard After Paste" desc="Keep your previous clipboard text intact." value={settings.restoreClipboardEnabled} onChange={(v) => patch({ restoreClipboardEnabled: v })} />
        <SwitchRow
          label="Launch WiperFlow at Windows Login"
          desc="Start WiperFlow automatically in the system tray."
          value={settings.launchAtLogin}
          onChange={async (v) => {
            await api.setLaunchAtLogin(v);
            await patch({ launchAtLogin: v });
          }}
        />
      </div>

      {/* BYOK Keys */}
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        <h2 className="wf-serif" style={{ fontSize: 20 }}>API Keys (BYOK)</h2>
        {API_KEYS.map((k) => {
          const saved = snapshot.savedApiKeys.includes(k.id);
          return (
            <div key={k.id} style={{ display: "flex", alignItems: "center", gap: 10 }}>
              <div style={{ width: 170, fontSize: 12.5, display: "flex", alignItems: "center", gap: 6 }}>
                {k.label}
                {saved && <CheckCircle2 size={13} color="var(--emerald)" />}
              </div>
              <input
                type="password"
                className="wf-input wf-mono"
                style={{ flex: 1 }}
                placeholder={saved ? "•••••••••••• (saved)" : "Paste API key…"}
                value={keyDrafts[k.id] ?? ""}
                onChange={(e) => setKeyDrafts({ ...keyDrafts, [k.id]: e.target.value })}
              />
              <button
                className="wf-btn wf-btn-amber"
                onClick={async () => {
                  const val = (keyDrafts[k.id] ?? "").trim();
                  if (!val) return;
                  await api.saveApiKey(k.id, val);
                  setKeyDrafts({ ...keyDrafts, [k.id]: "" });
                  await onRefresh();
                  onToast(`Saved ${k.label}`);
                }}
              >
                Save
              </button>
              {saved && (
                <button className="wf-btn" onClick={async () => { await api.deleteApiKey(k.id); await onRefresh(); }}>
                  Remove
                </button>
              )}
            </div>
          );
        })}
      </div>

      {/* Software Updates */}
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 12 }}>
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
          <div>
            <h2 className="wf-serif" style={{ fontSize: 20 }}>Software Updates</h2>
            <div style={{ fontSize: 12, color: "var(--text-muted)" }}>
              WiperFlow v{snapshot.version} · GitHub Releases SHA-256 verified auto-updater
            </div>
          </div>
          {snapshot.availableUpdate ? (
            <button
              className="wf-btn wf-btn-amber"
              onClick={async () => {
                onToast(`Downloading ${snapshot.availableUpdate!.tagName}…`);
                await api.installUpdate(snapshot.availableUpdate!);
              }}
            >
              Install {snapshot.availableUpdate.tagName} & Relaunch
            </button>
          ) : (
            <button className="wf-btn" onClick={handleCheckUpdates} disabled={checkingUpdate}>
              <RefreshCw size={12} /> {checkingUpdate ? "Checking…" : "Check for Updates"}
            </button>
          )}
        </div>
        <SwitchRow label="Automatically Check for Updates" desc="Checks GitHub Releases every 6 hours." value={settings.autoCheckUpdates} onChange={(v) => patch({ autoCheckUpdates: v })} />
      </div>
    </div>
  );
}

function Row({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
      <span style={{ fontSize: 13, fontWeight: 500 }}>{label}</span>
      {children}
    </div>
  );
}

function SwitchRow({ label, desc, value, onChange }: { label: string; desc: string; value: boolean; onChange: (v: boolean) => void }) {
  return (
    <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
      <div>
        <div style={{ fontSize: 13, fontWeight: 500 }}>{label}</div>
        <div style={{ fontSize: 11.5, color: "var(--text-muted)" }}>{desc}</div>
      </div>
      <button className={`wf-switch ${value ? "on" : ""}`} onClick={() => onChange(!value)} aria-pressed={value} />
    </div>
  );
}
