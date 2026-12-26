mod audio;
mod cloud;
mod context;
mod db;
mod hotkey;
mod injector;
mod models;
mod processor;
mod startup;
mod updater;
mod whisper;

use audio::AudioEngine;
use db::DatabaseManager;
use hotkey::{start_hotkey_listener, HotkeyConfig, HotkeyEvent};
use models::*;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Instant;
use tauri::{AppHandle, Emitter, Manager, State};
use whisper::WhisperServerManager;

struct RuntimeState {
    phase: String,
    whisper_healthy: bool,
    whisper_status: String,
    cuda_installing: bool,
    available_update: Option<UpdateReleaseInfo>,
    last_hotkey_debug: String,
    is_testing_mic: bool,
    live_audio_levels: Vec<f32>,
    active_context: AppContextSnapshot,
    active_mode: String,
    is_hands_free: bool,
    last_latency_ms: f64,
    last_word_count: i64,
}

impl Default for RuntimeState {
    fn default() -> Self {
        Self {
            phase: "idle".into(),
            whisper_healthy: false,
            whisper_status: "Standby".into(),
            cuda_installing: false,
            available_update: None,
            last_hotkey_debug: String::new(),
            is_testing_mic: false,
            live_audio_levels: vec![0.0; 24],
            active_context: AppContextSnapshot::default(),
            active_mode: "Dictate".into(),
            is_hands_free: false,
            last_latency_ms: 0.0,
            last_word_count: 0,
        }
    }
}

struct AppShared {
    db: Arc<DatabaseManager>,
    audio: Arc<AudioEngine>,
    whisper: Arc<WhisperServerManager>,
    runtime: Arc<Mutex<RuntimeState>>,
    hotkey_cfg: Arc<Mutex<HotkeyConfig>>,
    recordings_dir: PathBuf,
}

fn app_data_dir() -> PathBuf {
    directories::ProjectDirs::from("com", "wiperflow", "WiperFlow")
        .map(|d| d.data_local_dir().to_path_buf())
        .unwrap_or_else(|| std::env::temp_dir().join("WiperFlow"))
}

fn prune_recordings(dir: &PathBuf, max_files: usize) {
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    let mut wavs: Vec<(std::time::SystemTime, PathBuf)> = entries
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("wav"))
        .filter_map(|p| {
            let m = std::fs::metadata(&p).ok()?.modified().ok()?;
            Some((m, p))
        })
        .collect();
    if wavs.len() <= max_files {
        return;
    }
    wavs.sort_by(|a, b| b.0.cmp(&a.0));
    for (_, stale) in wavs.into_iter().skip(max_files) {
        let _ = std::fs::remove_file(stale);
    }
}

fn build_snapshot(shared: &AppShared) -> AppSnapshot {
    let rt = shared.runtime.lock().unwrap();
    AppSnapshot {
        version: updater::CURRENT_VERSION.to_string(),
        settings: shared.db.load_settings(),
        phase: rt.phase.clone(),
        whisper_server_healthy: rt.whisper_healthy,
        whisper_server_status: rt.whisper_status.clone(),
        cuda_installed: shared.whisper.cuda_installed(),
        cuda_installing: rt.cuda_installing,
        installed_models: shared.whisper.discover_models(),
        available_microphones: AudioEngine::available_microphones(),
        dictations: shared.db.fetch_dictations(300),
        dictionary: shared.db.fetch_dictionary(),
        snippets: shared.db.fetch_snippets(),
        styles: shared.db.fetch_styles(),
        transforms: shared.db.fetch_transforms(),
        notes: shared.db.fetch_notes(),
        meetings: shared.db.fetch_meetings(),
        stats: shared.db.compute_stats(),
        available_update: rt.available_update.clone(),
        last_hotkey_debug: rt.last_hotkey_debug.clone(),
        is_testing_mic: rt.is_testing_mic,
        live_audio_levels: rt.live_audio_levels.clone(),
        saved_api_keys: shared.db.list_saved_api_keys(),
    }
}

fn emit_hud(app: &AppHandle, snap: &HudSnapshot) {
    if let Some(win) = app.get_webview_window("hud") {
        if snap.phase == "idle" {
            let _ = win.hide();
        } else {
            let _ = win.show();
        }
    }
    let _ = app.emit("hud-update", snap);
}

fn do_start_dictation(app: &AppHandle, shared: &Arc<AppShared>, mode: String) -> Result<(), String> {
    let settings = shared.db.load_settings();
    let ctx = if settings.context_aware_enabled {
        context::capture_foreground_context()
    } else {
        AppContextSnapshot::default()
    };
    {
        let mut rt = shared.runtime.lock().unwrap();
        if rt.phase == "recording" {
            return Ok(());
        }
        rt.active_context = ctx.clone();
        rt.active_mode = mode.clone();
        rt.phase = "recording".into();
        rt.is_hands_free = false;
    }

    let app_clone = app.clone();
    let shared_clone = Arc::clone(shared);
    shared
        .audio
        .start_recording(&settings.preferred_mic_name, move |levels| {
            let snap = {
                let mut rt = shared_clone.runtime.lock().unwrap();
                rt.live_audio_levels = levels.clone();
                HudSnapshot {
                    phase: rt.phase.clone(),
                    mode: rt.active_mode.clone(),
                    active_app_name: rt.active_context.app_name.clone(),
                    audio_levels: levels,
                    elapsed_seconds: shared_clone.audio.elapsed_sec(),
                    is_locked_hands_free: rt.is_hands_free,
                    ..Default::default()
                }
            };
            let _ = app_clone.emit("hud-update", &snap);
        })
        .map_err(|e| e.to_string())?;

    emit_hud(
        app,
        &HudSnapshot {
            phase: "recording".into(),
            mode,
            active_app_name: ctx.app_name,
            ..Default::default()
        },
    );
    let _ = app.emit("state-changed", "recording");
    Ok(())
}

fn do_cancel_dictation(app: &AppHandle, shared: &Arc<AppShared>) {
    shared.audio.cancel_recording();
    {
        let mut rt = shared.runtime.lock().unwrap();
        rt.phase = "idle".into();
        rt.is_hands_free = false;
    }
    emit_hud(app, &HudSnapshot::default());
    let _ = app.emit("state-changed", "idle");
}

fn do_stop_dictation(app: AppHandle, shared: Arc<AppShared>) {
    let settings = shared.db.load_settings();
    let (ctx, mode) = {
        let mut rt = shared.runtime.lock().unwrap();
        if rt.phase != "recording" {
            return;
        }
        rt.phase = "transcribing".into();
        (rt.active_context.clone(), rt.active_mode.clone())
    };
    emit_hud(
        &app,
        &HudSnapshot {
            phase: "transcribing".into(),
            mode: mode.clone(),
            active_app_name: ctx.app_name.clone(),
            ..Default::default()
        },
    );
    let _ = app.emit("state-changed", "transcribing");

    let file_name = format!(
        "dictation_{}_{}.wav",
        chrono::Utc::now().format("%Y%m%d_%H%M%S"),
        &uuid::Uuid::new_v4().to_string()[..6]
    );
    let wav_path = shared.recordings_dir.join(file_name);
    let (dur_sec, samples) = match shared.audio.stop_recording(&wav_path) {
        Ok(res) => res,
        Err(e) => {
            shared.runtime.lock().unwrap().phase = "error".into();
            emit_hud(&app, &HudSnapshot { phase: "error".into(), status_message: e.to_string(), ..Default::default() });
            return;
        }
    };

    if dur_sec < 0.2 || (dur_sec < 1.5 && !audio::has_voice_activity(&samples, 16_000)) {
        let _ = std::fs::remove_file(&wav_path);
        shared.runtime.lock().unwrap().phase = "idle".into();
        emit_hud(&app, &HudSnapshot::default());
        let _ = app.emit("state-changed", "idle");
        return;
    }

    let total_start = Instant::now();
    tauri::async_runtime::spawn(async move {
        let dictionary = shared.db.fetch_dictionary();
        let snippets = shared.db.fetch_snippets();
        let styles = shared.db.fetch_styles();
        let style = processor::resolve_style(&ctx, &styles);
        let style_name = style.map(|s| s.name.clone()).unwrap_or_else(|| "Natural".into());
        let prompt = processor::build_whisper_prompt(&dictionary, &ctx, &settings.language);

        let asr_res = match settings.asr_provider.as_str() {
            "groq" => {
                if let Some(key) = shared.db.get_api_key("groq") {
                    cloud::transcribe_openai_compat(
                        "https://api.groq.com/openai/v1/audio/transcriptions",
                        &key,
                        &settings.groq_model,
                        &wav_path,
                        &settings.language,
                        &prompt,
                        "Groq Cloud",
                    )
                    .await
                } else {
                    shared.whisper.transcribe(&wav_path, &settings.language, &prompt).await
                }
            }
            "openai" => {
                if let Some(key) = shared.db.get_api_key("openai") {
                    cloud::transcribe_openai_compat(
                        "https://api.openai.com/v1/audio/transcriptions",
                        &key,
                        &settings.openai_model,
                        &wav_path,
                        &settings.language,
                        &prompt,
                        "OpenAI Cloud",
                    )
                    .await
                } else {
                    shared.whisper.transcribe(&wav_path, &settings.language, &prompt).await
                }
            }
            _ => shared.whisper.transcribe(&wav_path, &settings.language, &prompt).await,
        };

        let (raw_text, engine_used, asr_ms) = match asr_res {
            Ok(v) => v,
            Err(e) => {
                let _ = app.emit("toast", format!("Audio saved — transcription error: {e}"));
                shared.runtime.lock().unwrap().phase = "error".into();
                emit_hud(&app, &HudSnapshot { phase: "error".into(), status_message: "Error — audio saved".into(), ..Default::default() });
                return;
            }
        };

        if raw_text.trim().is_empty() {
            shared.runtime.lock().unwrap().phase = "idle".into();
            emit_hud(&app, &HudSnapshot::default());
            let _ = app.emit("state-changed", "idle");
            return;
        }

        let clip = injector::get_clipboard_text();
        let processed = processor::process_text(
            &raw_text,
            &dictionary,
            &snippets,
            &ctx,
            settings.strip_fillers_enabled,
            &clip,
        );
        let final_text = processed.text;
        let _ = injector::insert_at_cursor(&final_text, settings.restore_clipboard_enabled).await;
        let total_ms = total_start.elapsed().as_secs_f64() * 1000.0;
        let words = count_words(&final_text);

        let keep_audio = if settings.save_audio_recordings {
            prune_recordings(&shared.recordings_dir, 100);
            Some(wav_path.to_string_lossy().to_string())
        } else {
            let _ = std::fs::remove_file(&wav_path);
            None
        };

        let rec = DictationRecord {
            id: uuid::Uuid::new_v4().to_string(),
            created_at: chrono::Utc::now().timestamp(),
            raw_text,
            cleaned_text: final_text.clone(),
            mode,
            engine_used,
            llm_used: "Rules".into(),
            language: settings.language,
            app_name: ctx.app_name,
            app_exe: ctx.app_exe,
            window_title: ctx.window_title,
            style_profile_name: style_name,
            duration_sec: dur_sec,
            asr_latency_ms: asr_ms,
            llm_latency_ms: 0.0,
            total_latency_ms: total_ms,
            word_count: words,
            fillers_removed: processed.fillers_removed,
            dictionary_hits: processed.dictionary_hits,
            snippet_used: processed.snippet_used,
            audio_path: keep_audio,
            is_favorite: false,
        };
        let _ = shared.db.upsert_dictation(&rec);
        {
            let mut rt = shared.runtime.lock().unwrap();
            rt.phase = "completed".into();
            rt.last_latency_ms = total_ms;
            rt.last_word_count = words;
        }
        emit_hud(
            &app,
            &HudSnapshot {
                phase: "completed".into(),
                partial_transcript: final_text,
                status_message: format!("✓ {words} words · {}ms", total_ms.round() as i64),
                last_latency_ms: total_ms,
                last_word_count: words,
                ..Default::default()
            },
        );
        let _ = app.emit("state-changed", "completed");

        tokio::time::sleep(std::time::Duration::from_millis(1400)).await;
        let should_hide = shared.runtime.lock().unwrap().phase == "completed";
        if should_hide {
            shared.runtime.lock().unwrap().phase = "idle".into();
            emit_hud(&app, &HudSnapshot::default());
            let _ = app.emit("state-changed", "idle");
        }
    });
}

// MARK: - Tauri Commands

#[tauri::command]
fn get_snapshot(shared: State<'_, Arc<AppShared>>) -> AppSnapshot {
    build_snapshot(&shared)
}

#[tauri::command]
fn save_settings(settings: AppSettings, shared: State<'_, Arc<AppShared>>) -> Result<AppSettings, String> {
    shared.db.save_settings(&settings).map_err(|e| e.to_string())?;
    let mut hk = shared.hotkey_cfg.lock().unwrap();
    hk.trigger = settings.hotkey_trigger.clone();
    hk.double_tap_enabled = settings.double_tap_hands_free_enabled;
    Ok(settings)
}

#[tauri::command]
async fn toggle_speed_mode(shared: State<'_, Arc<AppShared>>) -> Result<AppSnapshot, String> {
    let mut s = shared.db.load_settings();
    s.fast_mode_enabled = !s.fast_mode_enabled;
    let models = shared.whisper.discover_models();
    if s.fast_mode_enabled {
        s.language = "en-IN".into();
        if let Some(m) = models.iter().find(|m| m.id == "small-q5_1" && m.is_installed) {
            s.selected_whisper_model_path = m.file_path.clone();
        }
    } else {
        s.language = "hinglish".into();
        if let Some(m) = models.iter().find(|m| m.id == "apex-hinglish-q5_0" && m.is_installed) {
            s.selected_whisper_model_path = m.file_path.clone();
        }
    }
    shared.db.save_settings(&s).map_err(|e| e.to_string())?;
    if let Some(model) = shared.whisper.resolve_default_model(&s.selected_whisper_model_path) {
        let _ = shared.whisper.ensure_running(&model).await;
    }
    Ok(build_snapshot(&shared))
}

#[tauri::command]
fn start_dictation(mode: String, app: AppHandle, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    do_start_dictation(&app, &shared, mode)
}

#[tauri::command]
fn stop_dictation(app: AppHandle, shared: State<'_, Arc<AppShared>>) {
    do_stop_dictation(app, Arc::clone(&shared));
}

#[tauri::command]
fn cancel_dictation(app: AppHandle, shared: State<'_, Arc<AppShared>>) {
    do_cancel_dictation(&app, &shared);
}

#[tauri::command]
async fn restart_whisper(shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    let s = shared.db.load_settings();
    let model = shared
        .whisper
        .resolve_default_model(&s.selected_whisper_model_path)
        .ok_or_else(|| "No local GGML model installed yet.".to_string())?;
    shared.runtime.lock().unwrap().whisper_status = "Restarting…".into();
    match shared.whisper.restart(&model).await {
        Ok(()) => {
            let mut rt = shared.runtime.lock().unwrap();
            rt.whisper_healthy = true;
            rt.whisper_status = "Ready".into();
            Ok(())
        }
        Err(e) => {
            let mut rt = shared.runtime.lock().unwrap();
            rt.whisper_healthy = false;
            rt.whisper_status = "Error".into();
            Err(e.to_string())
        }
    }
}

#[tauri::command]
fn toggle_mic_test(shared: State<'_, Arc<AppShared>>) -> Result<bool, String> {
    let active = shared.runtime.lock().unwrap().is_testing_mic;
    if active {
        shared.audio.cancel_recording();
        shared.runtime.lock().unwrap().is_testing_mic = false;
        Ok(false)
    } else {
        let s = shared.db.load_settings();
        let rt = Arc::clone(&shared.runtime);
        shared
            .audio
            .start_recording(&s.preferred_mic_name, move |lvl| {
                rt.lock().unwrap().live_audio_levels = lvl;
            })
            .map_err(|e| e.to_string())?;
        shared.runtime.lock().unwrap().is_testing_mic = true;
        Ok(true)
    }
}

#[tauri::command]
fn upsert_dictionary(entry: DictionaryEntry, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.upsert_dictionary(&entry).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_dictionary(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_dictionary(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn upsert_snippet(entry: SnippetEntry, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.upsert_snippet(&entry).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_snippet(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_snippet(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn upsert_style(profile: StyleProfile, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.upsert_style(&profile).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_style(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_style(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn upsert_transform(preset: TransformPreset, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.upsert_transform(&preset).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_transform(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_transform(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn upsert_note(note: ScratchpadNote, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.upsert_note(&note).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_note(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_note(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn upsert_meeting(meeting: MeetingRecord, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.upsert_meeting(&meeting).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_meeting(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_meeting(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn toggle_favorite(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.toggle_favorite(&id).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_dictation(id: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    if let Some(p) = shared.db.delete_dictation(&id).map_err(|e| e.to_string())? {
        let _ = std::fs::remove_file(p);
    }
    Ok(())
}

#[tauri::command]
async fn retranscribe_dictation(id: String, shared: State<'_, Arc<AppShared>>) -> Result<DictationRecord, String> {
    let mut rec = shared
        .db
        .get_dictation(&id)
        .ok_or_else(|| "Dictation not found".to_string())?;
    let path = rec
        .audio_path
        .clone()
        .ok_or_else(|| "No saved audio backup for this dictation".to_string())?;
    let s = shared.db.load_settings();
    let dict = shared.db.fetch_dictionary();
    let snips = shared.db.fetch_snippets();
    let ctx = AppContextSnapshot {
        app_name: rec.app_name.clone(),
        app_exe: rec.app_exe.clone(),
        window_title: rec.window_title.clone(),
    };
    let prompt = processor::build_whisper_prompt(&dict, &ctx, &s.language);
    let (raw, eng, ms) = shared
        .whisper
        .transcribe(std::path::Path::new(&path), &s.language, &prompt)
        .await
        .map_err(|e| e.to_string())?;
    let out = processor::process_text(&raw, &dict, &snips, &ctx, s.strip_fillers_enabled, "");
    let _ = injector::copy_text(&out.text);
    rec.raw_text = raw;
    rec.cleaned_text = out.text;
    rec.engine_used = eng;
    rec.asr_latency_ms = ms;
    rec.total_latency_ms = ms;
    rec.word_count = count_words(&rec.cleaned_text);
    shared.db.upsert_dictation(&rec).map_err(|e| e.to_string())?;
    Ok(rec)
}

#[tauri::command]
fn export_audio(id: String, shared: State<'_, Arc<AppShared>>) -> Result<String, String> {
    let rec = shared
        .db
        .get_dictation(&id)
        .ok_or_else(|| "Dictation not found".to_string())?;
    let src = rec.audio_path.ok_or_else(|| "No saved WAV".to_string())?;
    let downloads = directories::UserDirs::new()
        .and_then(|u| u.download_dir().map(|p| p.to_path_buf()))
        .unwrap_or_else(std::env::temp_dir);
    let dest = downloads.join(format!("WiperFlow_{}.wav", &rec.id[..8]));
    std::fs::copy(&src, &dest).map_err(|e| e.to_string())?;
    Ok(dest.to_string_lossy().to_string())
}

#[tauri::command]
fn open_recordings_folder(shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    #[cfg(windows)]
    std::process::Command::new("explorer")
        .arg(&shared.recordings_dir)
        .spawn()
        .map_err(|e| e.to_string())?;
    #[cfg(not(windows))]
    let _ = &shared.recordings_dir;
    Ok(())
}

#[tauri::command]
async fn download_model(model: LocalModelInfo, shared: State<'_, Arc<AppShared>>) -> Result<String, String> {
    let path = shared.whisper.download_model(&model).await.map_err(|e| e.to_string())?;
    Ok(path.to_string_lossy().to_string())
}

#[tauri::command]
async fn download_recommended_models(shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    let models = shared.whisper.discover_models();
    for id in ["apex-hinglish-q5_0", "silero-vad-v5.1.2"] {
        if let Some(m) = models.iter().find(|m| m.id == id && !m.is_installed) {
            shared.whisper.download_model(m).await.map_err(|e| e.to_string())?;
        }
    }
    let s = shared.db.load_settings();
    if let Some(model) = shared.whisper.resolve_default_model(&s.selected_whisper_model_path) {
        let _ = shared.whisper.restart(&model).await;
    }
    Ok(())
}

#[tauri::command]
async fn install_cuda_pack(shared: State<'_, Arc<AppShared>>) -> Result<String, String> {
    shared.runtime.lock().unwrap().cuda_installing = true;
    let res = shared.whisper.install_cuda_pack().await;
    shared.runtime.lock().unwrap().cuda_installing = false;
    res.map_err(|e| e.to_string())
}

#[tauri::command]
fn save_api_key(provider: String, value: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.save_api_key(&provider, &value).map_err(|e| e.to_string())
}
#[tauri::command]
fn delete_api_key(provider: String, shared: State<'_, Arc<AppShared>>) -> Result<(), String> {
    shared.db.delete_api_key(&provider).map_err(|e| e.to_string())
}
#[tauri::command]
fn set_launch_at_login(enabled: bool) -> Result<(), String> {
    startup::set_launch_at_login(enabled).map_err(|e| e.to_string())
}
#[tauri::command]
async fn check_for_updates(shared: State<'_, Arc<AppShared>>) -> Result<Option<UpdateReleaseInfo>, String> {
    let rel = updater::check_latest_release().await.map_err(|e| e.to_string())?;
    shared.runtime.lock().unwrap().available_update = rel.clone();
    Ok(rel)
}
#[tauri::command]
async fn install_update(release: UpdateReleaseInfo) -> Result<(), String> {
    updater::download_and_install(&release).await.map_err(|e| e.to_string())
}
#[tauri::command]
async fn run_transform(input: String, prompt: String, shared: State<'_, Arc<AppShared>>) -> Result<String, String> {
    let s = shared.db.load_settings();
    let key = shared.db.get_api_key(&s.llm_provider);
    cloud::run_llm_transform(&s.llm_provider, key.as_deref(), &s.ollama_url, &s.ollama_model, &input, &prompt)
        .await
        .map_err(|e| e.to_string())
}
#[tauri::command]
fn copy_text(text: String) -> Result<(), String> {
    injector::copy_text(&text).map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            let data_dir = app_data_dir();
            let recordings_dir = data_dir.join("recordings");
            let _ = std::fs::create_dir_all(&recordings_dir);
            let db = Arc::new(DatabaseManager::open(&data_dir.join("wiperflow.sqlite"))?);
            let settings = db.load_settings();
            let res_dir = app.path().resource_dir().ok();
            let whisper = Arc::new(WhisperServerManager::new(
                settings.whisper_server_port,
                &data_dir,
                res_dir.as_deref(),
            ));
            let audio = Arc::new(AudioEngine::new());
            let runtime = Arc::new(Mutex::new(RuntimeState::default()));

            let app_handle = app.handle().clone();
            let shared_holder: Arc<Mutex<Option<Arc<AppShared>>>> = Arc::new(Mutex::new(None));
            let holder_cb = Arc::clone(&shared_holder);

            let hotkey_cfg = start_hotkey_listener(
                settings.hotkey_trigger.clone(),
                settings.double_tap_hands_free_enabled,
                move |ev| {
                    let Some(shared) = holder_cb.lock().unwrap().clone() else { return };
                    match ev {
                        HotkeyEvent::StartDictate => {
                            let _ = do_start_dictation(&app_handle, &shared, "Dictate".into());
                        }
                        HotkeyEvent::StopDictate => {
                            do_stop_dictation(app_handle.clone(), shared);
                        }
                        HotkeyEvent::Cancel => {
                            do_cancel_dictation(&app_handle, &shared);
                        }
                        HotkeyEvent::LatchHandsFree => {
                            shared.runtime.lock().unwrap().is_hands_free = true;
                        }
                        HotkeyEvent::Debug(msg) => {
                            shared.runtime.lock().unwrap().last_hotkey_debug = msg;
                        }
                    }
                },
            );

            let shared = Arc::new(AppShared {
                db,
                audio,
                whisper,
                runtime,
                hotkey_cfg,
                recordings_dir,
            });
            *shared_holder.lock().unwrap() = Some(Arc::clone(&shared));
            app.manage(Arc::clone(&shared));

            // Warm up local whisper-server and check GitHub Releases in the background
            let shared_warm = Arc::clone(&shared);
            let handle_warm = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                let s = shared_warm.db.load_settings();
                if let Some(model) = shared_warm.whisper.resolve_default_model(&s.selected_whisper_model_path) {
                    if shared_warm.whisper.ensure_running(&model).await.is_ok() {
                        let mut rt = shared_warm.runtime.lock().unwrap();
                        rt.whisper_healthy = true;
                        rt.whisper_status = "Ready".into();
                        let _ = handle_warm.emit("state-changed", "ready");
                    }
                }
                if s.auto_check_updates {
                    if let Ok(Some(rel)) = updater::check_latest_release().await {
                        shared_warm.runtime.lock().unwrap().available_update = Some(rel);
                        let _ = handle_warm.emit("state-changed", "update");
                    }
                }
            });

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_snapshot,
            save_settings,
            toggle_speed_mode,
            start_dictation,
            stop_dictation,
            cancel_dictation,
            restart_whisper,
            toggle_mic_test,
            upsert_dictionary,
            delete_dictionary,
            upsert_snippet,
            delete_snippet,
            upsert_style,
            delete_style,
            upsert_transform,
            delete_transform,
            upsert_note,
            delete_note,
            upsert_meeting,
            delete_meeting,
            toggle_favorite,
            delete_dictation,
            retranscribe_dictation,
            export_audio,
            open_recordings_folder,
            download_model,
            download_recommended_models,
            install_cuda_pack,
            save_api_key,
            delete_api_key,
            set_launch_at_login,
            check_for_updates,
            install_update,
            run_transform,
            copy_text,
        ])
        .run(tauri::generate_context!())
        .expect("error while running WiperFlow");
}
