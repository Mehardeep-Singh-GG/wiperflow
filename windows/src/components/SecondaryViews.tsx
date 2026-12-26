import { useState } from "react";
import { Plus, Trash2, Wand2, Copy } from "lucide-react";
import { api } from "../api";
import type { AppSnapshot, PreferredSpeedMode } from "../types";

interface Props {
  snapshot: AppSnapshot;
  onRefresh: () => Promise<void>;
  onToast: (msg: string) => void;
}

export function DictionaryView({ snapshot, onRefresh, onToast }: Props) {
  const [phrase, setPhrase] = useState("");
  const [replacement, setReplacement] = useState("");

  const add = async () => {
    if (!phrase.trim() || !replacement.trim()) return;
    await api.upsertDictionary({
      id: crypto.randomUUID(),
      phrase: phrase.trim(),
      replacement: replacement.trim(),
      isStarred: false,
      isAutoLearned: false,
      frequencyUsed: 0,
      source: "manual",
    });
    setPhrase("");
    setReplacement("");
    await onRefresh();
    onToast("Saved dictionary entry");
  };

  return (
    <div style={{ maxWidth: 880, display: "flex", flexDirection: "column", gap: 18 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Dictionary</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>Teach WiperFlow custom spellings, names, and Hinglish fixes.</p>
      </div>
      <div className="wf-card" style={{ display: "flex", gap: 10 }}>
        <input className="wf-input" style={{ flex: 1 }} placeholder="Spoken phrase (e.g. wisp flow)" value={phrase} onChange={(e) => setPhrase(e.target.value)} />
        <input className="wf-input" style={{ flex: 1 }} placeholder="Replacement (e.g. WiperFlow)" value={replacement} onChange={(e) => setReplacement(e.target.value)} />
        <button className="wf-btn wf-btn-amber" onClick={add}><Plus size={13} /> Add</button>
      </div>
      <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
        {snapshot.dictionary.map((entry) => (
          <div key={entry.id} className="wf-card" style={{ display: "flex", alignItems: "center", justifyContent: "space-between", padding: "11px 14px" }}>
            <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
              <span style={{ color: "var(--text-muted)", fontSize: 12.5 }}>{entry.phrase}</span>
              <span style={{ color: "var(--accent)" }}>→</span>
              <span style={{ fontWeight: 600, fontSize: 13 }}>{entry.replacement}</span>
              {entry.isAutoLearned && <span className="wf-badge">AUTO</span>}
            </div>
            <button className="wf-btn" style={{ padding: "4px 8px" }} onClick={async () => { await api.deleteDictionary(entry.id); await onRefresh(); }}>
              <Trash2 size={12} />
            </button>
          </div>
        ))}
      </div>
    </div>
  );
}

export function SnippetsView({ snapshot, onRefresh, onToast }: Props) {
  const [trigger, setTrigger] = useState("");
  const [expansion, setExpansion] = useState("");

  const add = async () => {
    if (!trigger.trim() || !expansion.trim()) return;
    await api.upsertSnippet({
      id: crypto.randomUUID(),
      trigger: trigger.trim(),
      expansion: expansion.trim(),
      isEnabled: true,
      usageCount: 0,
    });
    setTrigger("");
    setExpansion("");
    await onRefresh();
    onToast("Saved snippet");
  };

  return (
    <div style={{ maxWidth: 880, display: "flex", flexDirection: "column", gap: 18 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Snippets</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>Expand spoken triggers using {"{date}"}, {"{time}"}, {"{clipboard}"}, or {"{app}"}.</p>
      </div>
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        <input className="wf-input" placeholder="Trigger phrase (e.g. my intro)" value={trigger} onChange={(e) => setTrigger(e.target.value)} />
        <textarea className="wf-textarea" rows={3} placeholder="Expanded text…" value={expansion} onChange={(e) => setExpansion(e.target.value)} />
        <div style={{ display: "flex", justifyContent: "flex-end" }}>
          <button className="wf-btn wf-btn-amber" onClick={add}><Plus size={13} /> Save Snippet</button>
        </div>
      </div>
      <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
        {snapshot.snippets.map((s) => (
          <div key={s.id} className="wf-card" style={{ display: "flex", justifyContent: "space-between", gap: 12 }}>
            <div>
              <div className="wf-badge" style={{ marginBottom: 6 }}>{s.trigger}</div>
              <div style={{ fontSize: 13, color: "var(--text-secondary)" }}>{s.expansion}</div>
            </div>
            <button className="wf-btn" style={{ padding: "4px 8px", alignSelf: "flex-start" }} onClick={async () => { await api.deleteSnippet(s.id); await onRefresh(); }}>
              <Trash2 size={12} />
            </button>
          </div>
        ))}
      </div>
    </div>
  );
}

export function StyleView({ snapshot, onRefresh, onToast }: Props) {
  const [name, setName] = useState("");
  const [keywords, setKeywords] = useState("");
  const [formality, setFormality] = useState("casual");
  const [preferredMode, setPreferredMode] = useState<PreferredSpeedMode>("inherit");

  const add = async () => {
    if (!name.trim()) return;
    await api.upsertStyle({
      id: crypto.randomUUID(),
      name: name.trim(),
      matchAppKeywords: keywords.split(",").map((k) => k.trim()).filter(Boolean),
      formality,
      preferredMode,
      isDefault: false,
      isEnabled: true,
    });
    setName("");
    setKeywords("");
    await onRefresh();
    onToast("Saved style profile");
  };

  return (
    <div style={{ maxWidth: 880, display: "flex", flexDirection: "column", gap: 18 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Style Profiles</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>Automatically switch tone and Hinglish vs Fast EN model per Windows app.</p>
      </div>
      <div className="wf-card" style={{ display: "grid", gridTemplateColumns: "1fr 1fr 130px 150px auto", gap: 8 }}>
        <input className="wf-input" placeholder="Profile name" value={name} onChange={(e) => setName(e.target.value)} />
        <input className="wf-input" placeholder="App keywords (slack, code)" value={keywords} onChange={(e) => setKeywords(e.target.value)} />
        <select className="wf-select" value={formality} onChange={(e) => setFormality(e.target.value)}>
          <option value="casual">Casual</option>
          <option value="professional">Professional</option>
          <option value="technical">Technical</option>
        </select>
        <select className="wf-select" value={preferredMode} onChange={(e) => setPreferredMode(e.target.value as PreferredSpeedMode)}>
          <option value="inherit">Follow Top Bar</option>
          <option value="hinglish">Hinglish + EN</option>
          <option value="fast_en">Fast EN</option>
        </select>
        <button className="wf-btn wf-btn-amber" onClick={add}><Plus size={13} /> Add</button>
      </div>
      <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
        {snapshot.styles.map((p) => (
          <div key={p.id} className="wf-card" style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
                <span style={{ fontWeight: 600, fontSize: 13.5 }}>{p.name}</span>
                <span className="wf-badge">{p.formality}</span>
                <span className="wf-badge" style={{ color: p.preferredMode === "fast_en" ? "var(--emerald)" : p.preferredMode === "hinglish" ? "var(--accent)" : undefined }}>
                  {p.preferredMode === "fast_en" ? "⚡ Fast EN" : p.preferredMode === "hinglish" ? "🇮🇳 Hinglish" : "Follow Top Bar"}
                </span>
              </div>
              <div style={{ fontSize: 12, color: "var(--text-muted)" }}>
                {p.isDefault ? "Default fallback profile" : `Matches: ${p.matchAppKeywords.join(", ") || "any app"}`}
              </div>
            </div>
            {!p.isDefault && (
              <button className="wf-btn" style={{ padding: "4px 8px" }} onClick={async () => { await api.deleteStyle(p.id); await onRefresh(); }}>
                <Trash2 size={12} />
              </button>
            )}
          </div>
        ))}
      </div>
    </div>
  );
}

export function TransformsView({ snapshot, onToast }: Props) {
  const [input, setInput] = useState("");
  const [output, setOutput] = useState("");
  const [selected, setSelected] = useState(snapshot.transforms[0]?.id ?? "");
  const [running, setRunning] = useState(false);

  const run = async () => {
    const preset = snapshot.transforms.find((t) => t.id === selected) ?? snapshot.transforms[0];
    if (!preset || !input.trim()) return;
    setRunning(true);
    try {
      const res = await api.runTransform(input, preset.prompt);
      setOutput(res);
    } catch (e) {
      onToast(`Transform failed: ${String(e)}`);
    } finally {
      setRunning(false);
    }
  };

  return (
    <div style={{ maxWidth: 880, display: "flex", flexDirection: "column", gap: 16 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Transforms</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>Test voice-edit and rewrite presets against any text using your configured LLM.</p>
      </div>
      <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
        {snapshot.transforms.map((t) => (
          <button key={t.id} className={`wf-btn ${selected === t.id ? "wf-btn-amber" : ""}`} onClick={() => setSelected(t.id)}>
            {t.name}
          </button>
        ))}
      </div>
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        <textarea className="wf-textarea" rows={5} placeholder="Paste or dictate text to transform…" value={input} onChange={(e) => setInput(e.target.value)} />
        <div style={{ display: "flex", justifyContent: "space-between" }}>
          <button className="wf-btn wf-btn-amber" onClick={run} disabled={running}><Wand2 size={13} /> {running ? "Running…" : "Run Transform"}</button>
          {output && (
            <button className="wf-btn" onClick={() => { api.copyText(output); onToast("Copied result"); }}>
              <Copy size={12} /> Copy Output
            </button>
          )}
        </div>
        {output && (
          <div style={{ background: "var(--recessed)", border: "1px solid var(--border)", borderRadius: 8, padding: 12, fontSize: 13, whiteSpace: "pre-wrap" }}>
            {output}
          </div>
        )}
      </div>
    </div>
  );
}

export function ScratchpadView({ snapshot, onRefresh }: Props) {
  const [selectedId, setSelectedId] = useState<string | null>(snapshot.notes[0]?.id ?? null);
  const current = snapshot.notes.find((n) => n.id === selectedId) ?? snapshot.notes[0] ?? null;

  const createNote = async () => {
    const id = crypto.randomUUID();
    const now = Math.floor(Date.now() / 1000);
    await api.upsertNote({ id, title: "Untitled Note", content: "", isPinned: false, createdAt: now, modifiedAt: now });
    await onRefresh();
    setSelectedId(id);
  };

  return (
    <div style={{ display: "flex", gap: 16, height: "100%" }}>
      <div style={{ width: 240, display: "flex", flexDirection: "column", gap: 8 }}>
        <button className="wf-btn wf-btn-amber" onClick={createNote}><Plus size={13} /> New Note</button>
        {snapshot.notes.map((n) => (
          <button
            key={n.id}
            className={`wf-nav-btn ${current?.id === n.id ? "active" : ""}`}
            style={{ flexDirection: "column", alignItems: "flex-start", gap: 2 }}
            onClick={() => setSelectedId(n.id)}
          >
            <span style={{ fontWeight: 600, fontSize: 12.5 }}>{n.title || "Untitled Note"}</span>
            <span style={{ fontSize: 11, color: "var(--text-muted)", overflow: "hidden", textOverflow: "ellipsis", width: "100%" }}>
              {n.content.slice(0, 48) || "Empty note"}
            </span>
          </button>
        ))}
      </div>
      <div className="wf-card" style={{ flex: 1, display: "flex", flexDirection: "column", gap: 10 }}>
        {current ? (
          <>
            <div style={{ display: "flex", gap: 8 }}>
              <input
                className="wf-input wf-serif"
                style={{ flex: 1, fontSize: 22 }}
                value={current.title}
                onChange={async (e) => {
                  await api.upsertNote({ ...current, title: e.target.value, modifiedAt: Math.floor(Date.now() / 1000) });
                  await onRefresh();
                }}
              />
              <button className="wf-btn" onClick={async () => { await api.deleteNote(current.id); await onRefresh(); setSelectedId(null); }}>
                <Trash2 size={13} />
              </button>
            </div>
            <textarea
              className="wf-textarea"
              style={{ flex: 1, resize: "none", lineHeight: 1.6 }}
              value={current.content}
              placeholder="Write or dictate notes here…"
              onChange={async (e) => {
                await api.upsertNote({ ...current, content: e.target.value, modifiedAt: Math.floor(Date.now() / 1000) });
                await onRefresh();
              }}
            />
          </>
        ) : (
          <div style={{ color: "var(--text-muted)", margin: "auto" }}>Create a note to start writing or dictating.</div>
        )}
      </div>
    </div>
  );
}

export function InsightsView({ snapshot }: Props) {
  const s = snapshot.stats;
  return (
    <div style={{ maxWidth: 880, display: "flex", flexDirection: "column", gap: 18 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Insights</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>Local dictation analytics — 100% private on your PC.</p>
      </div>
      <div style={{ display: "grid", gridTemplateColumns: "repeat(3, minmax(0, 1fr))", gap: 12 }}>
        <div className="wf-card"><div style={{ fontSize: 11, color: "var(--text-muted)" }}>Total Dictations</div><div className="wf-mono" style={{ fontSize: 24, fontWeight: 600, marginTop: 4 }}>{s.totalDictations}</div></div>
        <div className="wf-card"><div style={{ fontSize: 11, color: "var(--text-muted)" }}>Average WPM</div><div className="wf-mono" style={{ fontSize: 24, fontWeight: 600, marginTop: 4 }}>{Math.round(s.avgWordsPerMinute)}</div></div>
        <div className="wf-card"><div style={{ fontSize: 11, color: "var(--text-muted)" }}>Avg Latency</div><div className="wf-mono" style={{ fontSize: 24, fontWeight: 600, marginTop: 4 }}>{Math.round(s.avgLatencyMs)}ms</div></div>
      </div>
      <div className="wf-card">
        <div style={{ fontWeight: 600, marginBottom: 12 }}>Top Apps</div>
        {s.topApps.length === 0 ? (
          <div style={{ fontSize: 12.5, color: "var(--text-muted)" }}>No app data yet.</div>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            {s.topApps.map((app) => (
              <div key={app.appName} style={{ display: "flex", justifyContent: "space-between", fontSize: 13 }}>
                <span>{app.appName || "Unknown"}</span>
                <span className="wf-mono" style={{ color: "var(--text-muted)" }}>{app.words} words · {app.count} sessions</span>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

export function NotetakerView({ snapshot, onRefresh }: Props) {
  const [title, setTitle] = useState("");
  const [transcript, setTranscript] = useState("");

  const add = async () => {
    if (!title.trim()) return;
    await api.upsertMeeting({
      id: crypto.randomUUID(),
      title: title.trim(),
      createdAt: Math.floor(Date.now() / 1000),
      durationSec: 0,
      participants: "",
      transcript,
      summary: "",
      keyDecisions: "",
      actionItems: "",
    });
    setTitle("");
    setTranscript("");
    await onRefresh();
  };

  return (
    <div style={{ maxWidth: 880, display: "flex", flexDirection: "column", gap: 18 }}>
      <div>
        <h1 className="wf-serif" style={{ fontSize: 28 }}>Notetaker</h1>
        <p style={{ fontSize: 13, color: "var(--text-muted)" }}>Organize meeting transcripts and summaries locally.</p>
      </div>
      <div className="wf-card" style={{ display: "flex", flexDirection: "column", gap: 8 }}>
        <input className="wf-input" placeholder="Meeting title" value={title} onChange={(e) => setTitle(e.target.value)} />
        <textarea className="wf-textarea" rows={3} placeholder="Transcript or notes…" value={transcript} onChange={(e) => setTranscript(e.target.value)} />
        <div><button className="wf-btn wf-btn-amber" onClick={add}><Plus size={13} /> Save Meeting</button></div>
      </div>
      {snapshot.meetings.map((m) => (
        <div key={m.id} className="wf-card" style={{ display: "flex", justifyContent: "space-between", gap: 10 }}>
          <div>
            <div style={{ fontWeight: 600 }}>{m.title}</div>
            <div style={{ fontSize: 12.5, color: "var(--text-secondary)", marginTop: 4 }}>{m.transcript}</div>
          </div>
          <button className="wf-btn" style={{ padding: "4px 8px", alignSelf: "flex-start" }} onClick={async () => { await api.deleteMeeting(m.id); await onRefresh(); }}>
            <Trash2 size={12} />
          </button>
        </div>
      ))}
    </div>
  );
}
