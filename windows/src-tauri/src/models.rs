use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppSettings {
    pub user_name: String,
    pub asr_provider: String,
    pub llm_provider: String,
    pub language: String,
    pub selected_whisper_model_path: String,
    pub hotkey_trigger: String,
    pub double_tap_hands_free_enabled: bool,
    pub auto_cleanup_enabled: bool,
    pub fast_mode_enabled: bool,
    pub strip_fillers_enabled: bool,
    pub context_aware_enabled: bool,
    pub sound_cues_enabled: bool,
    pub restore_clipboard_enabled: bool,
    pub save_audio_recordings: bool,
    pub offline_fallback_enabled: bool,
    pub appearance: String,
    pub preferred_mic_name: String,
    pub whisper_server_port: u16,
    pub auto_check_updates: bool,
    pub launch_at_login: bool,
    pub tried_dictation: bool,
    pub groq_model: String,
    pub openai_model: String,
    pub sarvam_model: String,
    pub deepgram_model: String,
    pub ollama_url: String,
    pub ollama_model: String,
    pub custom_asr_url: String,
    pub custom_asr_model: String,
}

impl Default for AppSettings {
    fn default() -> Self {
        let user = std::env::var("USERNAME")
            .or_else(|_| std::env::var("USER"))
            .unwrap_or_else(|_| "there".to_string());
        Self {
            user_name: user,
            asr_provider: "local_whisper".to_string(),
            llm_provider: "none".to_string(),
            language: "hinglish".to_string(),
            selected_whisper_model_path: String::new(),
            hotkey_trigger: "RightAlt".to_string(),
            double_tap_hands_free_enabled: true,
            auto_cleanup_enabled: true,
            fast_mode_enabled: false,
            strip_fillers_enabled: true,
            context_aware_enabled: true,
            sound_cues_enabled: true,
            restore_clipboard_enabled: true,
            save_audio_recordings: true,
            offline_fallback_enabled: true,
            appearance: "dark".to_string(),
            preferred_mic_name: String::new(),
            whisper_server_port: 18421,
            auto_check_updates: true,
            launch_at_login: false,
            tried_dictation: false,
            groq_model: "whisper-large-v3-turbo".to_string(),
            openai_model: "gpt-4o-mini-transcribe".to_string(),
            sarvam_model: "saarika:v2.5".to_string(),
            deepgram_model: "nova-3".to_string(),
            ollama_url: "http://127.0.0.1:11434".to_string(),
            ollama_model: "llama3.2".to_string(),
            custom_asr_url: "http://127.0.0.1:8080/v1/audio/transcriptions".to_string(),
            custom_asr_model: "whisper-1".to_string(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DictationRecord {
    pub id: String,
    pub created_at: i64,
    pub raw_text: String,
    pub cleaned_text: String,
    pub mode: String,
    pub engine_used: String,
    pub llm_used: String,
    pub language: String,
    pub app_name: String,
    pub app_exe: String,
    pub window_title: String,
    pub style_profile_name: String,
    pub duration_sec: f64,
    pub asr_latency_ms: f64,
    pub llm_latency_ms: f64,
    pub total_latency_ms: f64,
    pub word_count: i64,
    pub fillers_removed: i64,
    pub dictionary_hits: i64,
    pub snippet_used: Option<String>,
    pub audio_path: Option<String>,
    pub is_favorite: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DictionaryEntry {
    pub id: String,
    pub phrase: String,
    pub replacement: String,
    pub is_starred: bool,
    pub is_auto_learned: bool,
    pub frequency_used: i64,
    pub source: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SnippetEntry {
    pub id: String,
    pub trigger: String,
    pub expansion: String,
    pub is_enabled: bool,
    pub usage_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StyleProfile {
    pub id: String,
    pub name: String,
    pub match_app_keywords: Vec<String>,
    pub formality: String,
    pub preferred_mode: String,
    pub is_default: bool,
    pub is_enabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TransformPreset {
    pub id: String,
    pub name: String,
    pub prompt: String,
    pub category: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScratchpadNote {
    pub id: String,
    pub title: String,
    pub content: String,
    pub is_pinned: bool,
    pub created_at: i64,
    pub modified_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MeetingRecord {
    pub id: String,
    pub title: String,
    pub created_at: i64,
    pub duration_sec: f64,
    pub participants: String,
    pub transcript: String,
    pub summary: String,
    pub key_decisions: String,
    pub action_items: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalModelInfo {
    pub id: String,
    pub name: String,
    pub file_name: String,
    pub file_path: String,
    pub size_bytes: u64,
    pub language_summary: String,
    pub download_url: Option<String>,
    pub is_installed: bool,
    pub is_vad: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AppStat {
    pub app_name: String,
    pub count: i64,
    pub words: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct UserStats {
    pub total_dictations: i64,
    pub total_words: i64,
    pub streak_days: i64,
    pub total_fillers_removed: i64,
    pub avg_latency_ms: f64,
    pub avg_words_per_minute: f64,
    pub top_apps: Vec<AppStat>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateReleaseInfo {
    pub tag_name: String,
    pub version: String,
    pub release_notes: String,
    pub published_at: String,
    pub html_url: String,
    pub installer_url: Option<String>,
    pub installer_name: Option<String>,
    pub installer_size_bytes: u64,
    pub checksums_url: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HudSnapshot {
    pub phase: String,
    pub mode: String,
    pub active_app_name: String,
    pub partial_transcript: String,
    pub status_message: String,
    pub audio_levels: Vec<f32>,
    pub elapsed_seconds: f64,
    pub is_locked_hands_free: bool,
    pub last_latency_ms: f64,
    pub last_word_count: i64,
}

impl Default for HudSnapshot {
    fn default() -> Self {
        Self {
            phase: "idle".to_string(),
            mode: "Dictate".to_string(),
            active_app_name: String::new(),
            partial_transcript: String::new(),
            status_message: String::new(),
            audio_levels: vec![0.0; 24],
            elapsed_seconds: 0.0,
            is_locked_hands_free: false,
            last_latency_ms: 0.0,
            last_word_count: 0,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppSnapshot {
    pub version: String,
    pub settings: AppSettings,
    pub phase: String,
    pub whisper_server_healthy: bool,
    pub whisper_server_status: String,
    pub cuda_installed: bool,
    pub cuda_installing: bool,
    pub installed_models: Vec<LocalModelInfo>,
    pub available_microphones: Vec<String>,
    pub dictations: Vec<DictationRecord>,
    pub dictionary: Vec<DictionaryEntry>,
    pub snippets: Vec<SnippetEntry>,
    pub styles: Vec<StyleProfile>,
    pub transforms: Vec<TransformPreset>,
    pub notes: Vec<ScratchpadNote>,
    pub meetings: Vec<MeetingRecord>,
    pub stats: UserStats,
    pub available_update: Option<UpdateReleaseInfo>,
    pub last_hotkey_debug: String,
    pub is_testing_mic: bool,
    pub live_audio_levels: Vec<f32>,
    pub saved_api_keys: Vec<String>,
}

#[derive(Debug, Clone, Default)]
pub struct AppContextSnapshot {
    pub app_name: String,
    pub app_exe: String,
    pub window_title: String,
}

pub fn count_words(text: &str) -> i64 {
    text.split_whitespace().count() as i64
}
