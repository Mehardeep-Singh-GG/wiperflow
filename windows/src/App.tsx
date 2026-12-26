import { useEffect, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import {
  BarChart3,
  BookOpen,
  FileText,
  Home,
  Mic,
  Moon,
  Radio,
  Scissors,
  Settings,
  Sun,
  Type,
  Wand2,
  ArrowUpCircle,
  type LucideIcon,
} from "lucide-react";
import { api } from "./api";
import type { AppSnapshot, DashboardTab } from "./types";
import { HomeView } from "./components/HomeView";
import { DictionaryView, InsightsView, NotetakerView, ScratchpadView, SnippetsView, StyleView, TransformsView } from "./components/SecondaryViews";
import { SettingsView } from "./components/SettingsView";

const NAV_ITEMS: Array<{ id: DashboardTab; label: string; icon: LucideIcon }> = [
  { id: "home", label: "Home", icon: Home },
  { id: "notetaker", label: "Notetaker", icon: Radio },
  { id: "insights", label: "Insights", icon: BarChart3 },
  { id: "dictionary", label: "Dictionary", icon: BookOpen },
  { id: "snippets", label: "Snippets", icon: Scissors },
  { id: "style", label: "Style", icon: Type },
  { id: "transforms", label: "Transforms", icon: Wand2 },
  { id: "scratchpad", label: "Scratchpad", icon: FileText },
];

export function App() {
  const [tab, setTab] = useState<DashboardTab>("home");
  const [snapshot, setSnapshot] = useState<AppSnapshot | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  const showToast = (msg: string) => {
    setToast(msg);
    setTimeout(() => setToast((cur) => (cur === msg ? null : cur)), 3800);
  };

  const refresh = async () => {
    try {
      const snap = await api.getSnapshot();
      setSnapshot(snap);
      document.documentElement.dataset.theme = snap.settings.appearance === "light" ? "light" : "dark";
    } catch (e) {
      showToast(`Backend error: ${String(e)}`);
    }
  };

  useEffect(() => {
    refresh();
    const unlisten = listen<string>("state-changed", () => {
      refresh();
    });
    const unlistenToast = listen<string>("toast", (ev) => showToast(ev.payload));
    return () => {
      unlisten.then((fn) => fn());
      unlistenToast.then((fn) => fn());
    };
  }, []);

  if (!snapshot) {
    return (
      <div style={{ display: "flex", height: "100%", alignItems: "center", justifyContent: "center", color: "var(--text-muted)" }}>
        Loading WiperFlow…
      </div>
    );
  }

  const toggleTheme = async () => {
    const next = snapshot.settings.appearance === "light" ? "dark" : "light";
    await api.saveSettings({ ...snapshot.settings, appearance: next });
    await refresh();
  };

  return (
    <div className="wf-app">
      <aside className="wf-sidebar">
        <div className="wf-brand">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none">
            <rect x="2" y="9" width="3" height="6" rx="1.5" fill="currentColor" />
            <rect x="7" y="5" width="3" height="14" rx="1.5" fill="#F5A623" />
            <rect x="12" y="3" width="3" height="18" rx="1.5" fill="#F5A623" />
            <rect x="17" y="7" width="3" height="10" rx="1.5" fill="currentColor" />
          </svg>
          <span>Flow</span>
        </div>

        <nav style={{ display: "flex", flexDirection: "column", gap: 2, flex: 1 }}>
          {NAV_ITEMS.map(({ id, label, icon: Icon }) => (
            <button key={id} className={`wf-nav-btn ${tab === id ? "active" : ""}`} onClick={() => setTab(id)}>
              <Icon size={14} />
              <span>{label}</span>
            </button>
          ))}
        </nav>

        <div style={{ height: 1, background: "var(--border)", margin: "8px 6px" }} />
        <button className={`wf-nav-btn ${tab === "settings" ? "active" : ""}`} onClick={() => setTab("settings")}>
          <Settings size={14} />
          <span>Settings</span>
        </button>
      </aside>

      <main className="wf-main">
        <header className="wf-topbar">
          {snapshot.availableUpdate && (
            <button className="wf-btn wf-btn-amber" onClick={() => setTab("settings")}>
              <ArrowUpCircle size={13} /> ↑ {snapshot.availableUpdate.tagName}
            </button>
          )}

          <button
            className="wf-pill"
            onClick={async () => {
              const next = await api.toggleSpeedMode();
              setSnapshot(next);
              showToast(next.settings.fastModeEnabled ? "Switched to Fast EN (Small Q5)" : "Switched to Hinglish + EN (Apex Q5)");
            }}
          >
            <span className="wf-dot" style={{ background: snapshot.whisperServerHealthy ? "var(--emerald)" : "var(--accent)" }} />
            {snapshot.settings.fastModeEnabled ? "⚡ Fast EN · Local" : "🇮🇳 Hinglish + EN"}
          </button>

          <button
            className="wf-btn"
            style={{ padding: "5px 8px" }}
            onClick={() => (snapshot.phase === "recording" ? api.stopDictation() : api.startDictation("Dictate"))}
            title="Start / Stop dictation"
          >
            <Mic size={14} color={snapshot.phase === "recording" ? "var(--coral)" : undefined} />
          </button>

          <button className="wf-btn" style={{ padding: "5px 8px" }} onClick={toggleTheme} title="Toggle Theme">
            {snapshot.settings.appearance === "light" ? <Moon size={14} /> : <Sun size={14} />}
          </button>
        </header>

        <section className="wf-content">
          {tab === "home" && <HomeView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "notetaker" && <NotetakerView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "insights" && <InsightsView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "dictionary" && <DictionaryView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "snippets" && <SnippetsView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "style" && <StyleView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "transforms" && <TransformsView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "scratchpad" && <ScratchpadView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
          {tab === "settings" && <SettingsView snapshot={snapshot} onRefresh={refresh} onToast={showToast} />}
        </section>
      </main>

      {toast && (
        <div className="wf-toast">
          <span className="wf-dot" style={{ background: "var(--emerald)" }} />
          <span>{toast}</span>
        </div>
      )}
    </div>
  );
}
