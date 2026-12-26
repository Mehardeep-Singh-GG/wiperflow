import { useState } from "react";
import { Copy, Download, FolderOpen, Mic, RefreshCw, Search, Star, Trash2, Check } from "lucide-react";
import { api } from "../api";
import type { AppSnapshot, DictationRecord } from "../types";

interface Props {
  snapshot: AppSnapshot;
  onRefresh: () => Promise<void>;
  onToast: (msg: string) => void;
}

function fmtDate(ts: number): string {
  const d = new Date(ts * 1000);
  return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
}

export function HomeView({ snapshot, onRefresh, onToast }: Props) {
  const [query, setQuery] = useState("");
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [downloadingRec, setDownloadingRec] = useState(false);

  const hasLocalModel = snapshot.installedModels.some((m) => m.isInstalled && !m.isVad);
  const filtered = snapshot.dictations.filter((d) => {
    const q = query.trim().toLowerCase();
    if (!q) return true;
    return (
      d.cleanedText.toLowerCase().includes(q) ||
      d.rawText.toLowerCase().includes(q) ||
      d.appName.toLowerCase().includes(q)
    );
  });

  const handleCopy = async (rec: DictationRecord) => {
    await api.copyText(rec.cleanedText);
    setCopiedId(rec.id);
    setTimeout(() => setCopiedId(null), 1500);
    onToast("Copied transcript");
  };

  const handleRetry = async (rec: DictationRecord) => {
    setBusyId(rec.id);
    try {
      await api.retranscribeDictation(rec.id);
      await onRefresh();
      onToast("Re-transcribed & copied!");
    } catch (e) {
      onToast(`Retry failed: ${String(e)}`);
    } finally {
      setBusyId(null);
    }
  };

  const handleExport = async (rec: DictationRecord) => {
    try {
      const path = await api.exportAudio(rec.id);
      onToast(`Saved ${path}`);
    } catch (e) {
      onToast(`Export failed: ${String(e)}`);
    }
  };

  const handleDownloadRecommended = async () => {
    setDownloadingRec(true);
    try {
      await api.downloadRecommendedModels();
      await onRefresh();
      onToast("Recommended Hinglish + VAD models ready!");
    } catch (e) {
      onToast(`Download failed: ${String(e)}`);
    } finally {
      setDownloadingRec(false);
    }
  };

  return (
    <div style={{ maxWidth: 960, display: "flex", flexDirection: "column", gap: 20 }}>
      <div style={{ display: "flex", alignItems: "flex-end", justifyContent: "space-between", gap: 16 }}>
        <div>
          <h1 className="wf-serif" style={{ fontSize: 30 }}>
            Welcome back, {snapshot.settings.userName || "there"}
          </h1>
          <p style={{ fontSize: 13, color: "var(--text-muted)", marginTop: 4 }}>
            Hold <span className="wf-keycap">{snapshot.settings.hotkeyTrigger}</span> anywhere on Windows to dictate, or double-tap for hands-free mode.
          </p>
        </div>

        <button
          className={`wf-btn ${snapshot.phase === "recording" ? "wf-btn-coral" : "wf-btn-amber"}`}
          onClick={() => (snapshot.phase === "recording" ? api.stopDictation() : api.startDictation("Dictate"))}
        >
          <Mic size={13} />
          {snapshot.phase === "recording" ? "Stop Dictation" : "Start Dictation"}
        </button>
      </div>

      {!hasLocalModel && (
        <div
          className="wf-card"
          style={{
            borderColor: "rgba(245, 166, 35, 0.35)",
            background: "var(--accent-soft)",
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: 16,
          }}
        >
          <div>
            <div style={{ fontSize: 14, fontWeight: 600 }}>First-Run Setup — Download Local Speech Model</div>
            <div style={{ fontSize: 12, color: "var(--text-secondary)", marginTop: 3 }}>
              Download <strong>Whisper Hinglish Apex (Q5_0)</strong> + <strong>Silero VAD</strong> (~548 MB) for 100% offline dictation.
            </div>
          </div>
          <button className="wf-btn wf-btn-amber" onClick={handleDownloadRecommended} disabled={downloadingRec}>
            <Download size={13} />
            {downloadingRec ? "Downloading…" : "Download (~548 MB)"}
          </button>
        </div>
      )}

      {/* Stats Grid */}
      <div style={{ display: "grid", gridTemplateColumns: "repeat(4, minmax(0, 1fr))", gap: 12 }}>
        <StatCard label="Total Words" value={snapshot.stats.totalWords.toLocaleString()} />
        <StatCard label="Day Streak" value={`${snapshot.stats.streakDays}d`} />
        <StatCard label="Avg Speed" value={snapshot.stats.avgLatencyMs > 0 ? `${Math.round(snapshot.stats.avgLatencyMs)}ms` : "—"} />
        <StatCard label="Fillers Cut" value={snapshot.stats.totalFillersRemoved.toLocaleString()} />
      </div>

      {/* History Header */}
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
        <div style={{ position: "relative", flex: 1, maxWidth: 360 }}>
          <Search size={13} style={{ position: "absolute", left: 10, top: 10, color: "var(--text-muted)" }} />
          <input
            className="wf-input"
            style={{ width: "100%", paddingLeft: 30 }}
            placeholder="Search dictations or apps…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>

        <button className="wf-btn" onClick={() => api.openRecordingsFolder()}>
          <FolderOpen size={13} />
          Recordings Folder
        </button>
      </div>

      {/* Dictation Feed */}
      <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        {filtered.length === 0 ? (
          <div className="wf-card" style={{ textAlign: "center", padding: "38px 20px", color: "var(--text-muted)" }}>
            <div style={{ fontSize: 14, color: "var(--text-primary)", fontWeight: 500, marginBottom: 4 }}>No dictations yet</div>
            <div style={{ fontSize: 12.5 }}>Hold {snapshot.settings.hotkeyTrigger} in any Windows app or click Start Dictation above.</div>
          </div>
        ) : (
          filtered.map((rec) => (
            <div key={rec.id} className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 8 }}>
              <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 10 }}>
                <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
                  <span className="wf-mono" style={{ fontSize: 11, color: "var(--text-muted)" }}>
                    {fmtDate(rec.createdAt)}
                  </span>
                  {rec.appName && <span className="wf-badge">{rec.appName}</span>}
                  <span className="wf-badge">{rec.engineUsed}</span>
                  {rec.totalLatencyMs > 0 && (
                    <span className="wf-badge" style={{ color: "var(--emerald)" }}>
                      {Math.round(rec.totalLatencyMs)}ms
                    </span>
                  )}
                </div>

                <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                  <button className="wf-btn" style={{ padding: "4px 8px" }} onClick={() => handleCopy(rec)} title="Copy">
                    {copiedId === rec.id ? <Check size={12} color="var(--emerald)" /> : <Copy size={12} />}
                  </button>
                  {rec.audioPath && (
                    <>
                      <button
                        className="wf-btn"
                        style={{ padding: "4px 8px" }}
                        onClick={() => handleRetry(rec)}
                        disabled={busyId === rec.id}
                        title="Re-transcribe"
                      >
                        <RefreshCw size={12} />
                      </button>
                      <button className="wf-btn" style={{ padding: "4px 8px" }} onClick={() => handleExport(rec)} title="Download WAV">
                        <Download size={12} />
                      </button>
                    </>
                  )}
                  <button
                    className="wf-btn"
                    style={{ padding: "4px 8px" }}
                    onClick={async () => {
                      await api.toggleFavorite(rec.id);
                      await onRefresh();
                    }}
                    title="Favorite"
                  >
                    <Star size={12} fill={rec.isFavorite ? "var(--accent)" : "none"} color={rec.isFavorite ? "var(--accent)" : "currentColor"} />
                  </button>
                  <button
                    className="wf-btn"
                    style={{ padding: "4px 8px" }}
                    onClick={async () => {
                      await api.deleteDictation(rec.id);
                      await onRefresh();
                    }}
                    title="Delete"
                  >
                    <Trash2 size={12} />
                  </button>
                </div>
              </div>

              <div style={{ fontSize: 13.5, lineHeight: 1.55, color: "var(--text-primary)" }}>{rec.cleanedText}</div>
            </div>
          ))
        )}
      </div>
    </div>
  );
}

function StatCard({ label, value }: { label: string; value: string }) {
  return (
    <div className="wf-card" style={{ padding: "14px 16px" }}>
      <div style={{ fontSize: 11, color: "var(--text-muted)", textTransform: "uppercase", letterSpacing: "0.05em" }}>{label}</div>
      <div className="wf-mono" style={{ fontSize: 22, fontWeight: 600, marginTop: 6 }}>
        {value}
      </div>
    </div>
  );
}
