import { useEffect, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import type { HudSnapshot } from "../types";

const INITIAL: HudSnapshot = {
  phase: "idle",
  mode: "Dictate",
  activeAppName: "",
  partialTranscript: "",
  statusMessage: "",
  audioLevels: new Array(24).fill(0),
  elapsedSeconds: 0,
  isLockedHandsFree: false,
  lastLatencyMs: 0,
  lastWordCount: 0,
};

function fmtTime(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

export function FloatingHUD() {
  const [snap, setSnap] = useState<HudSnapshot>(INITIAL);

  useEffect(() => {
    document.documentElement.classList.add("hud-mode");
    document.body.classList.add("hud-mode");

    const unlisten = listen<HudSnapshot>("hud-update", (event) => {
      setSnap(event.payload);
    });
    return () => {
      unlisten.then((fn) => fn());
    };
  }, []);

  if (snap.phase === "idle") {
    return <div className="hud-shell" />;
  }

  const bars = snap.audioLevels.length >= 18 ? snap.audioLevels.slice(3, 21) : new Array(18).fill(0.08);
  const isRec = snap.phase === "recording" || snap.phase === "warmingUp";
  const isBusy = snap.phase === "transcribing" || snap.phase === "polishing" || snap.phase === "pasting";
  const isErr = snap.phase === "error";
  const isDone = snap.phase === "completed";

  return (
    <div className="hud-shell">
      <div className="hud-pill">
        <span
          className="wf-dot"
          style={{
            background: isErr ? "#ff5a5f" : isDone ? "#2cc982" : isRec ? "#ff5a5f" : "#f5a623",
            width: 7,
            height: 7,
            flexShrink: 0,
          }}
        />

        {isRec && (
          <>
            <div className="hud-bars">
              {bars.map((lvl, idx) => (
                <div
                  key={idx}
                  className="hud-bar"
                  style={{
                    height: `${Math.max(3, Math.min(20, Math.round(lvl * 20)))}px`,
                    background: snap.isLockedHandsFree ? "#2cc982" : "#f5a623",
                  }}
                />
              ))}
            </div>
            <span className="wf-mono" style={{ fontSize: 11, color: "#c9c7c0" }}>
              {fmtTime(snap.elapsedSeconds)}
            </span>
            {snap.partialTranscript && (
              <span style={{ fontSize: 11.5, color: "#f5f4f0", overflow: "hidden", textOverflow: "ellipsis" }}>
                {snap.partialTranscript.slice(-48)}
              </span>
            )}
          </>
        )}

        {isBusy && (
          <span style={{ color: "#f5f4f0", fontSize: 12 }}>
            {snap.phase === "transcribing" ? "Transcribing…" : snap.phase === "polishing" ? "Refining…" : "Pasting…"}
          </span>
        )}

        {(isDone || isErr || snap.phase === "cancelled") && (
          <span style={{ color: isErr ? "#ff8a8d" : "#f5f4f0", fontSize: 12 }}>
            {snap.statusMessage || (isDone ? `✓ ${snap.lastWordCount} words · ${Math.round(snap.lastLatencyMs)}ms` : "Cancelled")}
          </span>
        )}
      </div>
    </div>
  );
}
