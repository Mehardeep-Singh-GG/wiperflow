export type DashboardTab =
  | "home"
  | "notetaker"
  | "insights"
  | "dictionary"
  | "snippets"
  | "style"
  | "transforms"
  | "scratchpad"
  | "settings";

export type DictationMode = "Dictate" | "Voice Edit" | "Translate → EN" | "Scratchpad" | "Notetaker";

export type RecordingPhase =
  | "idle"
  | "warmingUp"
  | "recording"
  | "transcribing"
  | "polishing"
  | "pasting"
  | "completed"
  | "error"
  | "cancelled";

export type PreferredSpeedMode = "inherit" | "hinglish" | "fast_en";

export interface AppSettings {
  userName: string;
  asrProvider: string;
  llmProvider: string;
  language: string;
  selectedWhisperModelPath: string;
  hotkeyTrigger: string;
  doubleTapHandsFreeEnabled: boolean;
  autoCleanupEnabled: boolean;
  fastModeEnabled: boolean;
  stripFillersEnabled: boolean;
  contextAwareEnabled: boolean;
  soundCuesEnabled: boolean;
  restoreClipboardEnabled: boolean;
  saveAudioRecordings: boolean;
  offlineFallbackEnabled: boolean;
  appearance: "dark" | "light" | "system";
  preferredMicName: string;
  whisperServerPort: number;
  autoCheckUpdates: boolean;
  launchAtLogin: boolean;
  triedDictation: boolean;
  groqModel: string;
  openaiModel: string;
  sarvamModel: string;
  deepgramModel: string;
  ollamaUrl: string;
  ollamaModel: string;
  customAsrUrl: string;
  customAsrModel: string;
}

export interface DictationRecord {
  id: string;
  createdAt: number;
  rawText: string;
  cleanedText: string;
  mode: string;
  engineUsed: string;
  llmUsed: string;
  language: string;
  appName: string;
  appExe: string;
  windowTitle: string;
  styleProfileName: string;
  durationSec: number;
  asrLatencyMs: number;
  llmLatencyMs: number;
  totalLatencyMs: number;
  wordCount: number;
  fillersRemoved: number;
  dictionaryHits: number;
  snippetUsed: string | null;
  audioPath: string | null;
  isFavorite: boolean;
}

export interface DictionaryEntry {
  id: string;
  phrase: string;
  replacement: string;
  isStarred: boolean;
  isAutoLearned: boolean;
  frequencyUsed: number;
  source: string;
}

export interface SnippetEntry {
  id: string;
  trigger: string;
  expansion: string;
  isEnabled: boolean;
  usageCount: number;
}

export interface StyleProfile {
  id: string;
  name: string;
  matchAppKeywords: string[];
  formality: string;
  preferredMode: PreferredSpeedMode;
  isDefault: boolean;
  isEnabled: boolean;
}

export interface TransformPreset {
  id: string;
  name: string;
  prompt: string;
  category: string;
}

export interface ScratchpadNote {
  id: string;
  title: string;
  content: string;
  isPinned: boolean;
  createdAt: number;
  modifiedAt: number;
}

export interface MeetingRecord {
  id: string;
  title: string;
  createdAt: number;
  durationSec: number;
  participants: string;
  transcript: string;
  summary: string;
  keyDecisions: string;
  actionItems: string;
}

export interface LocalModelInfo {
  id: string;
  name: string;
  fileName: string;
  filePath: string;
  sizeBytes: number;
  languageSummary: string;
  downloadUrl: string | null;
  isInstalled: boolean;
  isVad: boolean;
}

export interface UserStats {
  totalDictations: number;
  totalWords: number;
  streakDays: number;
  totalFillersRemoved: number;
  avgLatencyMs: number;
  avgWordsPerMinute: number;
  topApps: Array<{ appName: string; count: number; words: number }>;
}

export interface UpdateReleaseInfo {
  tagName: string;
  version: string;
  releaseNotes: string;
  publishedAt: string;
  htmlUrl: string;
  installerUrl: string | null;
  installerName: string | null;
  installerSizeBytes: number;
  checksumsUrl: string | null;
}

export interface HudSnapshot {
  phase: RecordingPhase;
  mode: string;
  activeAppName: string;
  partialTranscript: string;
  statusMessage: string;
  audioLevels: number[];
  elapsedSeconds: number;
  isLockedHandsFree: boolean;
  lastLatencyMs: number;
  lastWordCount: number;
}

export interface AppSnapshot {
  version: string;
  settings: AppSettings;
  phase: RecordingPhase;
  whisperServerHealthy: boolean;
  whisperServerStatus: string;
  cudaInstalled: boolean;
  cudaInstalling: boolean;
  installedModels: LocalModelInfo[];
  availableMicrophones: string[];
  dictations: DictationRecord[];
  dictionary: DictionaryEntry[];
  snippets: SnippetEntry[];
  styles: StyleProfile[];
  transforms: TransformPreset[];
  notes: ScratchpadNote[];
  meetings: MeetingRecord[];
  stats: UserStats;
  availableUpdate: UpdateReleaseInfo | null;
  lastHotkeyDebug: string;
  isTestingMic: boolean;
  liveAudioLevels: number[];
  savedApiKeys: string[];
}
