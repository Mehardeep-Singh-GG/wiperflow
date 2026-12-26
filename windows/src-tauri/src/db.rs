use crate::models::{
    AppSettings, AppStat, DictionaryEntry, DictationRecord, MeetingRecord, ScratchpadNote,
    SnippetEntry, StyleProfile, TransformPreset, UserStats,
};
use anyhow::Result;
use chrono::{NaiveDate, TimeZone, Utc};
use rusqlite::{params, Connection};
use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::sync::Mutex;
use uuid::Uuid;

pub struct DatabaseManager {
    conn: Mutex<Connection>,
}

impl DatabaseManager {
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let conn = Connection::open(path)?;
        conn.execute_batch(
            "PRAGMA journal_mode=WAL;
             PRAGMA synchronous=NORMAL;
             CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS api_keys (provider TEXT PRIMARY KEY, value TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS dictations (
                 id TEXT PRIMARY KEY,
                 created_at INTEGER NOT NULL,
                 raw_text TEXT NOT NULL,
                 cleaned_text TEXT NOT NULL,
                 mode TEXT NOT NULL,
                 engine_used TEXT NOT NULL,
                 llm_used TEXT NOT NULL,
                 language TEXT NOT NULL,
                 app_name TEXT NOT NULL,
                 app_exe TEXT NOT NULL,
                 window_title TEXT NOT NULL,
                 style_profile_name TEXT NOT NULL,
                 duration_sec REAL NOT NULL,
                 asr_latency_ms REAL NOT NULL,
                 llm_latency_ms REAL NOT NULL,
                 total_latency_ms REAL NOT NULL,
                 word_count INTEGER NOT NULL,
                 fillers_removed INTEGER NOT NULL,
                 dictionary_hits INTEGER NOT NULL,
                 snippet_used TEXT,
                 audio_path TEXT,
                 is_favorite INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE IF NOT EXISTS dictionary (
                 id TEXT PRIMARY KEY,
                 phrase TEXT NOT NULL UNIQUE,
                 replacement TEXT NOT NULL,
                 is_starred INTEGER NOT NULL DEFAULT 0,
                 is_auto_learned INTEGER NOT NULL DEFAULT 0,
                 frequency_used INTEGER NOT NULL DEFAULT 0,
                 source TEXT NOT NULL DEFAULT 'manual'
             );
             CREATE TABLE IF NOT EXISTS snippets (
                 id TEXT PRIMARY KEY,
                 trigger TEXT NOT NULL UNIQUE,
                 expansion TEXT NOT NULL,
                 is_enabled INTEGER NOT NULL DEFAULT 1,
                 usage_count INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE IF NOT EXISTS styles (
                 id TEXT PRIMARY KEY,
                 name TEXT NOT NULL,
                 match_app_keywords TEXT NOT NULL,
                 formality TEXT NOT NULL,
                 preferred_mode TEXT NOT NULL DEFAULT 'inherit',
                 is_default INTEGER NOT NULL DEFAULT 0,
                 is_enabled INTEGER NOT NULL DEFAULT 1
             );
             CREATE TABLE IF NOT EXISTS transforms (
                 id TEXT PRIMARY KEY,
                 name TEXT NOT NULL,
                 prompt TEXT NOT NULL,
                 category TEXT NOT NULL
             );
             CREATE TABLE IF NOT EXISTS notes (
                 id TEXT PRIMARY KEY,
                 title TEXT NOT NULL,
                 content TEXT NOT NULL,
                 is_pinned INTEGER NOT NULL DEFAULT 0,
                 created_at INTEGER NOT NULL,
                 modified_at INTEGER NOT NULL
             );
             CREATE TABLE IF NOT EXISTS meetings (
                 id TEXT PRIMARY KEY,
                 title TEXT NOT NULL,
                 created_at INTEGER NOT NULL,
                 duration_sec REAL NOT NULL,
                 participants TEXT NOT NULL,
                 transcript TEXT NOT NULL,
                 summary TEXT NOT NULL,
                 key_decisions TEXT NOT NULL,
                 action_items TEXT NOT NULL
             );",
        )?;
        let mgr = Self { conn: Mutex::new(conn) };
        mgr.seed_defaults()?;
        Ok(mgr)
    }

    fn seed_defaults(&self) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let style_count: i64 = conn.query_row("SELECT COUNT(*) FROM styles", [], |r| r.get(0))?;
        if style_count == 0 {
            let defaults = [
                ("Natural", "[]", "casual", "inherit", 1),
                ("Messaging Casual", r#"["whatsapp","discord","telegram","slack","teams"]"#, "casual", "hinglish", 0),
                ("Email Professional", r#"["outlook","thunderbird","gmail"]"#, "professional", "inherit", 0),
                ("Code & Terminal", r#"["code","cursor","terminal","powershell","cmd","wezterm","alacritty"]"#, "technical", "fast_en", 0),
            ];
            for (name, kw, form, mode, is_def) in defaults {
                conn.execute(
                    "INSERT INTO styles (id, name, match_app_keywords, formality, preferred_mode, is_default, is_enabled) VALUES (?1, ?2, ?3, ?4, ?5, ?6, 1)",
                    params![Uuid::new_v4().to_string(), name, kw, form, mode, is_def],
                )?;
            }
        }

        let dict_count: i64 = conn.query_row("SELECT COUNT(*) FROM dictionary", [], |r| r.get(0))?;
        if dict_count == 0 {
            for (phrase, repl) in [
                ("wispflow", "WiperFlow"),
                ("wisp flow", "WiperFlow"),
                ("wipe a flow", "WiperFlow"),
                ("wiper flow", "WiperFlow"),
                ("whisper flow", "Wispr Flow"),
            ] {
                conn.execute(
                    "INSERT OR IGNORE INTO dictionary (id, phrase, replacement, is_starred, is_auto_learned, frequency_used, source) VALUES (?1, ?2, ?3, 1, 0, 0, 'seed')",
                    params![Uuid::new_v4().to_string(), phrase, repl],
                )?;
            }
        }

        let tr_count: i64 = conn.query_row("SELECT COUNT(*) FROM transforms", [], |r| r.get(0))?;
        if tr_count == 0 {
            for (name, prompt, cat) in [
                ("Polish", "Clean up grammar and punctuation while keeping meaning and Hinglish tone natural.", "Edit"),
                ("Formal Email", "Rewrite as a concise, polite professional email.", "Tone"),
                ("Bullet Summary", "Convert into crisp, scannable bullet points.", "Structure"),
                ("Shorter", "Tighten to half the length without losing any key detail.", "Tone"),
                ("Fix Code Prompt", "Turn into a clear technical prompt for a coding assistant.", "Dev"),
            ] {
                conn.execute(
                    "INSERT INTO transforms (id, name, prompt, category) VALUES (?1, ?2, ?3, ?4)",
                    params![Uuid::new_v4().to_string(), name, prompt, cat],
                )?;
            }
        }
        Ok(())
    }

    pub fn load_settings(&self) -> AppSettings {
        let conn = self.conn.lock().unwrap();
        let res: Result<String, _> = conn.query_row("SELECT value FROM settings WHERE key = 'app_settings'", [], |r| r.get(0));
        match res {
            Ok(json) => serde_json::from_str(&json).unwrap_or_default(),
            Err(_) => AppSettings::default(),
        }
    }

    pub fn save_settings(&self, settings: &AppSettings) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let json = serde_json::to_string(settings)?;
        conn.execute(
            "INSERT INTO settings (key, value) VALUES ('app_settings', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params![json],
        )?;
        Ok(())
    }

    pub fn save_api_key(&self, provider: &str, value: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO api_keys (provider, value) VALUES (?1, ?2) ON CONFLICT(provider) DO UPDATE SET value = excluded.value",
            params![provider, value],
        )?;
        Ok(())
    }

    pub fn delete_api_key(&self, provider: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM api_keys WHERE provider = ?1", params![provider])?;
        Ok(())
    }

    pub fn get_api_key(&self, provider: &str) -> Option<String> {
        let conn = self.conn.lock().unwrap();
        conn.query_row("SELECT value FROM api_keys WHERE provider = ?1", params![provider], |r| r.get(0)).ok()
    }

    pub fn list_saved_api_keys(&self) -> Vec<String> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT provider FROM api_keys") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| r.get::<_, String>(0))
            .ok()
            .map(|iter| iter.filter_map(|x| x.ok()).collect())
            .unwrap_or_default()
    }

    pub fn upsert_dictation(&self, d: &DictationRecord) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO dictations (id, created_at, raw_text, cleaned_text, mode, engine_used, llm_used, language, app_name, app_exe, window_title, style_profile_name, duration_sec, asr_latency_ms, llm_latency_ms, total_latency_ms, word_count, fillers_removed, dictionary_hits, snippet_used, audio_path, is_favorite)
             VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20,?21,?22)
             ON CONFLICT(id) DO UPDATE SET raw_text=excluded.raw_text, cleaned_text=excluded.cleaned_text, engine_used=excluded.engine_used, llm_used=excluded.llm_used, asr_latency_ms=excluded.asr_latency_ms, total_latency_ms=excluded.total_latency_ms, word_count=excluded.word_count, fillers_removed=excluded.fillers_removed, dictionary_hits=excluded.dictionary_hits, audio_path=excluded.audio_path, is_favorite=excluded.is_favorite",
            params![
                d.id, d.created_at, d.raw_text, d.cleaned_text, d.mode, d.engine_used, d.llm_used,
                d.language, d.app_name, d.app_exe, d.window_title, d.style_profile_name,
                d.duration_sec, d.asr_latency_ms, d.llm_latency_ms, d.total_latency_ms,
                d.word_count, d.fillers_removed, d.dictionary_hits, d.snippet_used,
                d.audio_path, if d.is_favorite { 1 } else { 0 }
            ],
        )?;
        Ok(())
    }

    pub fn fetch_dictations(&self, limit: i64) -> Vec<DictationRecord> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare(
            "SELECT id, created_at, raw_text, cleaned_text, mode, engine_used, llm_used, language, app_name, app_exe, window_title, style_profile_name, duration_sec, asr_latency_ms, llm_latency_ms, total_latency_ms, word_count, fillers_removed, dictionary_hits, snippet_used, audio_path, is_favorite FROM dictations ORDER BY created_at DESC LIMIT ?1"
        ) {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map(params![limit], |r| {
            Ok(DictationRecord {
                id: r.get(0)?,
                created_at: r.get(1)?,
                raw_text: r.get(2)?,
                cleaned_text: r.get(3)?,
                mode: r.get(4)?,
                engine_used: r.get(5)?,
                llm_used: r.get(6)?,
                language: r.get(7)?,
                app_name: r.get(8)?,
                app_exe: r.get(9)?,
                window_title: r.get(10)?,
                style_profile_name: r.get(11)?,
                duration_sec: r.get(12)?,
                asr_latency_ms: r.get(13)?,
                llm_latency_ms: r.get(14)?,
                total_latency_ms: r.get(15)?,
                word_count: r.get(16)?,
                fillers_removed: r.get(17)?,
                dictionary_hits: r.get(18)?,
                snippet_used: r.get(19)?,
                audio_path: r.get(20)?,
                is_favorite: r.get::<_, i64>(21)? != 0,
            })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn get_dictation(&self, id: &str) -> Option<DictationRecord> {
        self.fetch_dictations(500).into_iter().find(|d| d.id == id)
    }

    pub fn toggle_favorite(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("UPDATE dictations SET is_favorite = CASE WHEN is_favorite = 0 THEN 1 ELSE 0 END WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn delete_dictation(&self, id: &str) -> Result<Option<String>> {
        let conn = self.conn.lock().unwrap();
        let path: Option<String> = conn
            .query_row("SELECT audio_path FROM dictations WHERE id = ?1", params![id], |r| r.get(0))
            .ok()
            .flatten();
        conn.execute("DELETE FROM dictations WHERE id = ?1", params![id])?;
        Ok(path)
    }

    pub fn fetch_dictionary(&self) -> Vec<DictionaryEntry> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT id, phrase, replacement, is_starred, is_auto_learned, frequency_used, source FROM dictionary ORDER BY is_starred DESC, frequency_used DESC") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| {
            Ok(DictionaryEntry {
                id: r.get(0)?,
                phrase: r.get(1)?,
                replacement: r.get(2)?,
                is_starred: r.get::<_, i64>(3)? != 0,
                is_auto_learned: r.get::<_, i64>(4)? != 0,
                frequency_used: r.get(5)?,
                source: r.get(6)?,
            })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn upsert_dictionary(&self, e: &DictionaryEntry) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO dictionary (id, phrase, replacement, is_starred, is_auto_learned, frequency_used, source) VALUES (?1,?2,?3,?4,?5,?6,?7)
             ON CONFLICT(phrase) DO UPDATE SET replacement=excluded.replacement, is_starred=excluded.is_starred, is_auto_learned=excluded.is_auto_learned",
            params![e.id, e.phrase, e.replacement, if e.is_starred { 1 } else { 0 }, if e.is_auto_learned { 1 } else { 0 }, e.frequency_used, e.source],
        )?;
        Ok(())
    }

    pub fn delete_dictionary(&self, id: &str) -> Result<()> {
        self.conn.lock().unwrap().execute("DELETE FROM dictionary WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn fetch_snippets(&self) -> Vec<SnippetEntry> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT id, trigger, expansion, is_enabled, usage_count FROM snippets ORDER BY usage_count DESC") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| {
            Ok(SnippetEntry {
                id: r.get(0)?,
                trigger: r.get(1)?,
                expansion: r.get(2)?,
                is_enabled: r.get::<_, i64>(3)? != 0,
                usage_count: r.get(4)?,
            })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn upsert_snippet(&self, s: &SnippetEntry) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO snippets (id, trigger, expansion, is_enabled, usage_count) VALUES (?1,?2,?3,?4,?5)
             ON CONFLICT(trigger) DO UPDATE SET expansion=excluded.expansion, is_enabled=excluded.is_enabled",
            params![s.id, s.trigger, s.expansion, if s.is_enabled { 1 } else { 0 }, s.usage_count],
        )?;
        Ok(())
    }

    pub fn delete_snippet(&self, id: &str) -> Result<()> {
        self.conn.lock().unwrap().execute("DELETE FROM snippets WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn fetch_styles(&self) -> Vec<StyleProfile> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT id, name, match_app_keywords, formality, preferred_mode, is_default, is_enabled FROM styles ORDER BY is_default DESC, name ASC") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| {
            let kw_json: String = r.get(2)?;
            Ok(StyleProfile {
                id: r.get(0)?,
                name: r.get(1)?,
                match_app_keywords: serde_json::from_str(&kw_json).unwrap_or_default(),
                formality: r.get(3)?,
                preferred_mode: r.get(4)?,
                is_default: r.get::<_, i64>(5)? != 0,
                is_enabled: r.get::<_, i64>(6)? != 0,
            })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn upsert_style(&self, p: &StyleProfile) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let kw_json = serde_json::to_string(&p.match_app_keywords)?;
        conn.execute(
            "INSERT INTO styles (id, name, match_app_keywords, formality, preferred_mode, is_default, is_enabled) VALUES (?1,?2,?3,?4,?5,?6,?7)
             ON CONFLICT(id) DO UPDATE SET name=excluded.name, match_app_keywords=excluded.match_app_keywords, formality=excluded.formality, preferred_mode=excluded.preferred_mode, is_enabled=excluded.is_enabled",
            params![p.id, p.name, kw_json, p.formality, p.preferred_mode, if p.is_default { 1 } else { 0 }, if p.is_enabled { 1 } else { 0 }],
        )?;
        Ok(())
    }

    pub fn delete_style(&self, id: &str) -> Result<()> {
        self.conn.lock().unwrap().execute("DELETE FROM styles WHERE id = ?1 AND is_default = 0", params![id])?;
        Ok(())
    }

    pub fn fetch_transforms(&self) -> Vec<TransformPreset> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT id, name, prompt, category FROM transforms") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| {
            Ok(TransformPreset { id: r.get(0)?, name: r.get(1)?, prompt: r.get(2)?, category: r.get(3)? })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn upsert_transform(&self, t: &TransformPreset) -> Result<()> {
        self.conn.lock().unwrap().execute(
            "INSERT INTO transforms (id, name, prompt, category) VALUES (?1,?2,?3,?4)
             ON CONFLICT(id) DO UPDATE SET name=excluded.name, prompt=excluded.prompt, category=excluded.category",
            params![t.id, t.name, t.prompt, t.category],
        )?;
        Ok(())
    }

    pub fn delete_transform(&self, id: &str) -> Result<()> {
        self.conn.lock().unwrap().execute("DELETE FROM transforms WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn fetch_notes(&self) -> Vec<ScratchpadNote> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT id, title, content, is_pinned, created_at, modified_at FROM notes ORDER BY is_pinned DESC, modified_at DESC") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| {
            Ok(ScratchpadNote {
                id: r.get(0)?,
                title: r.get(1)?,
                content: r.get(2)?,
                is_pinned: r.get::<_, i64>(3)? != 0,
                created_at: r.get(4)?,
                modified_at: r.get(5)?,
            })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn upsert_note(&self, n: &ScratchpadNote) -> Result<()> {
        self.conn.lock().unwrap().execute(
            "INSERT INTO notes (id, title, content, is_pinned, created_at, modified_at) VALUES (?1,?2,?3,?4,?5,?6)
             ON CONFLICT(id) DO UPDATE SET title=excluded.title, content=excluded.content, is_pinned=excluded.is_pinned, modified_at=excluded.modified_at",
            params![n.id, n.title, n.content, if n.is_pinned { 1 } else { 0 }, n.created_at, n.modified_at],
        )?;
        Ok(())
    }

    pub fn delete_note(&self, id: &str) -> Result<()> {
        self.conn.lock().unwrap().execute("DELETE FROM notes WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn fetch_meetings(&self) -> Vec<MeetingRecord> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = match conn.prepare("SELECT id, title, created_at, duration_sec, participants, transcript, summary, key_decisions, action_items FROM meetings ORDER BY created_at DESC") {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        stmt.query_map([], |r| {
            Ok(MeetingRecord {
                id: r.get(0)?,
                title: r.get(1)?,
                created_at: r.get(2)?,
                duration_sec: r.get(3)?,
                participants: r.get(4)?,
                transcript: r.get(5)?,
                summary: r.get(6)?,
                key_decisions: r.get(7)?,
                action_items: r.get(8)?,
            })
        })
        .ok()
        .map(|rows| rows.filter_map(|x| x.ok()).collect())
        .unwrap_or_default()
    }

    pub fn upsert_meeting(&self, m: &MeetingRecord) -> Result<()> {
        self.conn.lock().unwrap().execute(
            "INSERT INTO meetings (id, title, created_at, duration_sec, participants, transcript, summary, key_decisions, action_items) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)
             ON CONFLICT(id) DO UPDATE SET title=excluded.title, duration_sec=excluded.duration_sec, participants=excluded.participants, transcript=excluded.transcript, summary=excluded.summary, key_decisions=excluded.key_decisions, action_items=excluded.action_items",
            params![m.id, m.title, m.created_at, m.duration_sec, m.participants, m.transcript, m.summary, m.key_decisions, m.action_items],
        )?;
        Ok(())
    }

    pub fn delete_meeting(&self, id: &str) -> Result<()> {
        self.conn.lock().unwrap().execute("DELETE FROM meetings WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn compute_stats(&self) -> UserStats {
        let rows = self.fetch_dictations(2000);
        if rows.is_empty() {
            return UserStats::default();
        }
        let total_dictations = rows.len() as i64;
        let total_words: i64 = rows.iter().map(|d| d.word_count).sum();
        let total_fillers: i64 = rows.iter().map(|d| d.fillers_removed).sum();
        let total_dur: f64 = rows.iter().map(|d| d.duration_sec).sum();
        let lat_sum: f64 = rows.iter().map(|d| d.total_latency_ms).sum();
        let avg_latency = lat_sum / (total_dictations as f64);
        let avg_wpm = if total_dur > 0.0 {
            (total_words as f64) / (total_dur / 60.0)
        } else {
            0.0
        };

        let mut days: HashSet<NaiveDate> = HashSet::new();
        let mut by_app: HashMap<String, (i64, i64)> = HashMap::new();
        for d in &rows {
            if let Some(dt) = Utc.timestamp_opt(d.created_at, 0).single() {
                days.insert(dt.date_naive());
            }
            let entry = by_app.entry(d.app_name.clone()).or_insert((0, 0));
            entry.0 += 1;
            entry.1 += d.word_count;
        }
        let mut streak = 0i64;
        let mut cursor = Utc::now().date_naive();
        if !days.contains(&cursor) {
            cursor = cursor.pred_opt().unwrap_or(cursor);
        }
        while days.contains(&cursor) {
            streak += 1;
            if let Some(prev) = cursor.pred_opt() {
                cursor = prev;
            } else {
                break;
            }
        }
        let mut top_apps: Vec<AppStat> = by_app
            .into_iter()
            .map(|(app_name, (count, words))| AppStat { app_name, count, words })
            .collect();
        top_apps.sort_by(|a, b| b.words.cmp(&a.words));
        top_apps.truncate(8);

        UserStats {
            total_dictations,
            total_words,
            streak_days: streak,
            total_fillers_removed: total_fillers,
            avg_latency_ms: avg_latency,
            avg_words_per_minute: avg_wpm,
            top_apps,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn database_crud_and_stats() {
        let tmp = std::env::temp_dir().join(format!("wf_win_{}.sqlite", Uuid::new_v4()));
        let db = DatabaseManager::open(&tmp).unwrap();
        assert!(db.fetch_styles().len() >= 4);
        assert!(!db.fetch_dictionary().is_empty());

        let rec = DictationRecord {
            id: Uuid::new_v4().to_string(),
            created_at: Utc::now().timestamp(),
            raw_text: "um hello wiper flow".into(),
            cleaned_text: "Hello WiperFlow.".into(),
            mode: "Dictate".into(),
            engine_used: "Whisper Local".into(),
            llm_used: "Rules".into(),
            language: "en".into(),
            app_name: "VS Code".into(),
            app_exe: "Code.exe".into(),
            window_title: "main.rs".into(),
            style_profile_name: "Natural".into(),
            duration_sec: 3.0,
            asr_latency_ms: 420.0,
            llm_latency_ms: 0.0,
            total_latency_ms: 420.0,
            word_count: 2,
            fillers_removed: 1,
            dictionary_hits: 1,
            snippet_used: None,
            audio_path: None,
            is_favorite: false,
        };
        db.upsert_dictation(&rec).unwrap();
        assert_eq!(db.fetch_dictations(10).len(), 1);
        assert_eq!(db.compute_stats().total_words, 2);
        let _ = std::fs::remove_file(tmp);
    }
}
