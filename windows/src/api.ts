import { invoke } from "@tauri-apps/api/core";
import type {
  AppSettings,
  AppSnapshot,
  DictionaryEntry,
  DictationRecord,
  LocalModelInfo,
  MeetingRecord,
  ScratchpadNote,
  SnippetEntry,
  StyleProfile,
  TransformPreset,
  UpdateReleaseInfo,
} from "./types";

export const api = {
  getSnapshot: () => invoke<AppSnapshot>("get_snapshot"),
  saveSettings: (settings: AppSettings) => invoke<AppSettings>("save_settings", { settings }),
  toggleSpeedMode: () => invoke<AppSnapshot>("toggle_speed_mode"),
  startDictation: (mode: string) => invoke<void>("start_dictation", { mode }),
  stopDictation: () => invoke<void>("stop_dictation"),
  cancelDictation: () => invoke<void>("cancel_dictation"),
  restartWhisper: () => invoke<void>("restart_whisper"),
  toggleMicTest: () => invoke<boolean>("toggle_mic_test"),

  upsertDictionary: (entry: DictionaryEntry) => invoke<void>("upsert_dictionary", { entry }),
  deleteDictionary: (id: string) => invoke<void>("delete_dictionary", { id }),
  upsertSnippet: (entry: SnippetEntry) => invoke<void>("upsert_snippet", { entry }),
  deleteSnippet: (id: string) => invoke<void>("delete_snippet", { id }),
  upsertStyle: (profile: StyleProfile) => invoke<void>("upsert_style", { profile }),
  deleteStyle: (id: string) => invoke<void>("delete_style", { id }),
  upsertTransform: (preset: TransformPreset) => invoke<void>("upsert_transform", { preset }),
  deleteTransform: (id: string) => invoke<void>("delete_transform", { id }),
  upsertNote: (note: ScratchpadNote) => invoke<void>("upsert_note", { note }),
  deleteNote: (id: string) => invoke<void>("delete_note", { id }),
  upsertMeeting: (meeting: MeetingRecord) => invoke<void>("upsert_meeting", { meeting }),
  deleteMeeting: (id: string) => invoke<void>("delete_meeting", { id }),

  toggleFavorite: (id: string) => invoke<void>("toggle_favorite", { id }),
  deleteDictation: (id: string) => invoke<void>("delete_dictation", { id }),
  retranscribeDictation: (id: string) => invoke<DictationRecord>("retranscribe_dictation", { id }),
  exportAudio: (id: string) => invoke<string>("export_audio", { id }),
  openRecordingsFolder: () => invoke<void>("open_recordings_folder"),

  downloadModel: (model: LocalModelInfo) => invoke<string>("download_model", { model }),
  downloadRecommendedModels: () => invoke<void>("download_recommended_models"),
  installCudaPack: () => invoke<string>("install_cuda_pack"),

  saveApiKey: (provider: string, value: string) => invoke<void>("save_api_key", { provider, value }),
  deleteApiKey: (provider: string) => invoke<void>("delete_api_key", { provider }),

  setLaunchAtLogin: (enabled: boolean) => invoke<void>("set_launch_at_login", { enabled }),
  checkForUpdates: () => invoke<UpdateReleaseInfo | null>("check_for_updates"),
  installUpdate: (release: UpdateReleaseInfo) => invoke<void>("install_update", { release }),
  runTransform: (input: string, prompt: string) => invoke<string>("run_transform", { input, prompt }),
  copyText: (text: string) => invoke<void>("copy_text", { text }),
};
