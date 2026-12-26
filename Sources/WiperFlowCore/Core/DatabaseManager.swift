import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class DatabaseManager: @unchecked Sendable {
    public static let shared = DatabaseManager()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.wiperflow.database", qos: .userInitiated)
    public let databasePath: String

    public init(databaseURL: URL? = nil) {
        if let url = databaseURL {
            self.databasePath = url.path
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let dir = support.appendingPathComponent("WiperFlow", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.databasePath = dir.appendingPathComponent("wiperflow.sqlite").path
        }
        openAndMigrate()
        seedDefaultsIfNeeded()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func openAndMigrate() {
        queue.sync {
            if sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
                NSLog("WiperFlow DatabaseManager failed to open %@", databasePath)
                return
            }
            exec("PRAGMA journal_mode = WAL;")
            exec("PRAGMA synchronous = NORMAL;")
            exec("PRAGMA foreign_keys = ON;")

            exec("""
            CREATE TABLE IF NOT EXISTS dictations (
                id TEXT PRIMARY KEY,
                created_at REAL NOT NULL,
                raw_text TEXT NOT NULL,
                cleaned_text TEXT NOT NULL,
                mode TEXT NOT NULL,
                engine_used TEXT NOT NULL,
                llm_used TEXT NOT NULL,
                language TEXT NOT NULL,
                app_name TEXT NOT NULL,
                app_bundle_id TEXT NOT NULL,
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
            CREATE INDEX IF NOT EXISTS idx_dictations_created ON dictations(created_at DESC);
            CREATE INDEX IF NOT EXISTS idx_dictations_app ON dictations(app_name);

            CREATE TABLE IF NOT EXISTS dictionary_entries (
                id TEXT PRIMARY KEY,
                phrase TEXT NOT NULL UNIQUE COLLATE NOCASE,
                replacement TEXT NOT NULL,
                is_starred INTEGER NOT NULL DEFAULT 0,
                is_auto_learned INTEGER NOT NULL DEFAULT 0,
                frequency_used INTEGER NOT NULL DEFAULT 0,
                source TEXT NOT NULL,
                created_at REAL NOT NULL,
                modified_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS snippets (
                id TEXT PRIMARY KEY,
                trigger TEXT NOT NULL UNIQUE COLLATE NOCASE,
                expansion TEXT NOT NULL,
                category TEXT NOT NULL,
                is_enabled INTEGER NOT NULL DEFAULT 1,
                usage_count INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                modified_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS style_profiles (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL UNIQUE,
                match_bundle_ids TEXT NOT NULL,
                match_app_keywords TEXT NOT NULL,
                formality TEXT NOT NULL,
                allow_emojis INTEGER NOT NULL DEFAULT 0,
                preserve_code_switching INTEGER NOT NULL DEFAULT 1,
                remove_fillers INTEGER NOT NULL DEFAULT 1,
                auto_punctuate INTEGER NOT NULL DEFAULT 1,
                custom_instructions TEXT NOT NULL,
                is_default INTEGER NOT NULL DEFAULT 0,
                is_enabled INTEGER NOT NULL DEFAULT 1
            );

            CREATE TABLE IF NOT EXISTS transform_presets (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL UNIQUE,
                icon_name TEXT NOT NULL,
                category TEXT NOT NULL,
                prompt_template TEXT NOT NULL,
                is_built_in INTEGER NOT NULL DEFAULT 0,
                usage_count INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS scratchpad_notes (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                content TEXT NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                modified_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS meetings (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                created_at REAL NOT NULL,
                ended_at REAL,
                duration_sec REAL NOT NULL,
                transcript TEXT NOT NULL,
                summary TEXT NOT NULL,
                key_decisions TEXT NOT NULL,
                action_items TEXT NOT NULL,
                calendar_event_id TEXT,
                participants TEXT NOT NULL,
                chat_history_json TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS voice_profiles (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                json TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """)

            // Idempotent column migration: add preferred_mode to existing style_profiles tables.
            var hasPreferredMode = false
            var infoStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "PRAGMA table_info(style_profiles);", -1, &infoStmt, nil) == SQLITE_OK {
                while sqlite3_step(infoStmt) == SQLITE_ROW {
                    if columnText(infoStmt, 1) == "preferred_mode" {
                        hasPreferredMode = true
                        break
                    }
                }
                sqlite3_finalize(infoStmt)
            }
            if !hasPreferredMode {
                exec("ALTER TABLE style_profiles ADD COLUMN preferred_mode TEXT NOT NULL DEFAULT 'inherit';")
            }
        }
    }

    private func exec(_ sql: String) {
        guard let db else { return }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            if let errMsg {
                NSLog("SQLite error: %s", errMsg)
                sqlite3_free(errMsg)
            }
        }
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            bindText(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private func columnOptionalText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    // MARK: - Seed Defaults

    private func seedDefaultsIfNeeded() {
        if fetchStyleProfiles().isEmpty {
            let defaults: [StyleProfile] = [
                StyleProfile(
                    name: "Natural",
                    formality: .balanced,
                    allowEmojis: false,
                    preserveCodeSwitching: true,
                    removeFillers: true,
                    autoPunctuate: true,
                    customInstructions: "Clean up filler words and false starts while keeping the speaker's natural voice and phrasing intact.",
                    isDefault: true
                ),
                StyleProfile(
                    name: "Messaging Casual",
                    matchBundleIDs: ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "ru.keepcoder.Telegram"],
                    matchAppKeywords: ["whatsapp", "messages", "slack", "discord", "telegram"],
                    formality: .casual,
                    allowEmojis: false,
                    preserveCodeSwitching: true,
                    removeFillers: true,
                    autoPunctuate: true,
                    customInstructions: "Keep messages concise, conversational, and punchy. Avoid stiff email phrasing."
                ),
                StyleProfile(
                    name: "Email Formal",
                    matchBundleIDs: ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail"],
                    matchAppKeywords: ["mail", "gmail", "outlook", "superhuman"],
                    formality: .formal,
                    allowEmojis: false,
                    preserveCodeSwitching: true,
                    removeFillers: true,
                    autoPunctuate: true,
                    customInstructions: "Use crisp paragraph breaks, polite clear phrasing, proper capitalization, and clean punctuation."
                ),
                StyleProfile(
                    name: "Code & Terminal",
                    matchBundleIDs: ["com.microsoft.VSCode", "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.todesktop.230313mzl4w4u92"],
                    matchAppKeywords: ["code", "cursor", "terminal", "iterm", "warp", "xcode", "github"],
                    formality: .technical,
                    allowEmojis: false,
                    preserveCodeSwitching: true,
                    removeFillers: true,
                    autoPunctuate: true,
                    customInstructions: "Preserve exact technical terms, file paths, flags, CLI commands, camelCase, snake_case, and API names without altering casing."
                ),
                StyleProfile(
                    name: "Notes Structured",
                    matchBundleIDs: ["com.apple.Notes", "notion.id", "md.obsidian", "com.apple.TextEdit"],
                    matchAppKeywords: ["notes", "notion", "obsidian", "craft", "docs"],
                    formality: .balanced,
                    allowEmojis: false,
                    preserveCodeSwitching: true,
                    removeFillers: true,
                    autoPunctuate: true,
                    customInstructions: "Organize multi-item thoughts cleanly with crisp sentences and bullet points when listing items."
                )
            ]
            for p in defaults { upsertStyleProfile(p) }
        }

        if fetchDictionaryEntries().isEmpty {
            let seeds: [DictionaryEntry] = [
                DictionaryEntry(phrase: "wiper flow", replacement: "WiperFlow", isStarred: true, source: "seed"),
                DictionaryEntry(phrase: "wispflow", replacement: "WiperFlow", isStarred: true, source: "seed"),
                DictionaryEntry(phrase: "wisp flow", replacement: "WiperFlow", isStarred: true, source: "seed"),
                DictionaryEntry(phrase: "wipe a flow", replacement: "WiperFlow", isStarred: true, source: "seed"),
                DictionaryEntry(phrase: "wispr flow", replacement: "Wispr Flow", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "whisper flow", replacement: "Wispr Flow", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "this puflo", replacement: "Wispr Flow", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "function key", replacement: "fn key", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "github", replacement: "GitHub", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "grok api", replacement: "Groq API", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "whisper cpp", replacement: "whisper.cpp", isStarred: false, source: "seed")
            ]
            for e in seeds { upsertDictionaryEntry(e) }
        } else {
            // Idempotently seed common mishearing fixes for existing databases as well.
            let fixes: [DictionaryEntry] = [
                DictionaryEntry(phrase: "whisper flow", replacement: "Wispr Flow", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "this puflo", replacement: "Wispr Flow", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "function key", replacement: "fn key", isStarred: false, source: "seed"),
                DictionaryEntry(phrase: "wispflow", replacement: "WiperFlow", isStarred: true, source: "seed"),
                DictionaryEntry(phrase: "wisp flow", replacement: "WiperFlow", isStarred: true, source: "seed"),
                DictionaryEntry(phrase: "wipe a flow", replacement: "WiperFlow", isStarred: true, source: "seed")
            ]
            queue.sync {
                let sql = """
                INSERT OR IGNORE INTO dictionary_entries (
                    id, phrase, replacement, is_starred, is_auto_learned, frequency_used, source, created_at, modified_at
                ) VALUES (?,?,?,?,?,?,?,?,?);
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
                defer { sqlite3_finalize(stmt) }
                for entry in fixes {
                    sqlite3_reset(stmt)
                    bindText(stmt, 1, entry.id.uuidString)
                    bindText(stmt, 2, entry.phrase)
                    bindText(stmt, 3, entry.replacement)
                    sqlite3_bind_int(stmt, 4, entry.isStarred ? 1 : 0)
                    sqlite3_bind_int(stmt, 5, entry.isAutoLearned ? 1 : 0)
                    sqlite3_bind_int(stmt, 6, Int32(entry.frequencyUsed))
                    bindText(stmt, 7, entry.source)
                    sqlite3_bind_double(stmt, 8, entry.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(stmt, 9, entry.modifiedAt.timeIntervalSince1970)
                    sqlite3_step(stmt)
                }
            }
        }

        if fetchSnippets().isEmpty {
            let seeds: [SnippetEntry] = [
                SnippetEntry(trigger: "todays date", expansion: "{date}", category: "Dynamic"),
                SnippetEntry(trigger: "current time", expansion: "{time}", category: "Dynamic"),
                SnippetEntry(trigger: "paste selection", expansion: "{selected}", category: "Dynamic"),
                SnippetEntry(trigger: "quick follow up", expansion: "Thanks for the update! Let's review this on {date} and finalize next steps.", category: "Email")
            ]
            for s in seeds { upsertSnippet(s) }
        }

        if fetchTransformPresets().isEmpty {
            let seeds: [TransformPreset] = [
                TransformPreset(name: "Polish & Tighten", iconName: "sparkles", category: "Cleanup", promptTemplate: "Rewrite the text so it is crisp, clear, and concise while preserving every fact, name, number, and language style. Return only the final text.", isBuiltIn: true),
                TransformPreset(name: "Bullet Summary", iconName: "list.bullet", category: "Structure", promptTemplate: "Convert the text into clean, scannable bullet points capturing every key point and action item. Return only the bullets.", isBuiltIn: true),
                TransformPreset(name: "Email Reply", iconName: "envelope", category: "Work", promptTemplate: "Turn these rough notes into a polished, warm, ready-to-send email reply with clear paragraph breaks. Return only the email text.", isBuiltIn: true),
                TransformPreset(name: "Code Prompt", iconName: "chevron.left.forwardslash.chevron.right", category: "Dev", promptTemplate: "Convert this spoken idea into a precise, unambiguous engineering prompt or specification preserving all identifiers and constraints. Return only the prompt.", isBuiltIn: true),
                TransformPreset(name: "Hinglish → Clean English", iconName: "globe", category: "Translate", promptTemplate: "Translate this Hindi, Punjabi, or Hinglish text into natural, crisp English while preserving proper nouns, brand names, and numbers exactly. Return only the English text.", isBuiltIn: true),
                TransformPreset(name: "Slack Casual", iconName: "bubble.left.and.text.bubble.right", category: "Work", promptTemplate: "Rewrite this as a short, friendly, punchy Slack or WhatsApp message without sounding robotic. Return only the message.", isBuiltIn: true),
                TransformPreset(name: "Fix Grammar Only", iconName: "checkmark.seal", category: "Cleanup", promptTemplate: "Fix only spelling, grammar, and punctuation errors. Do not rewrite sentences or change vocabulary or language. Return only the corrected text.", isBuiltIn: true)
            ]
            for t in seeds { upsertTransformPreset(t) }
        }
    }

    // MARK: - Dictations

    public func insertDictation(_ record: DictationRecord) {
        queue.sync {
            let sql = """
            INSERT OR REPLACE INTO dictations (
                id, created_at, raw_text, cleaned_text, mode, engine_used, llm_used, language,
                app_name, app_bundle_id, window_title, style_profile_name, duration_sec,
                asr_latency_ms, llm_latency_ms, total_latency_ms, word_count, fillers_removed,
                dictionary_hits, snippet_used, audio_path, is_favorite
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, record.id.uuidString)
            sqlite3_bind_double(stmt, 2, record.createdAt.timeIntervalSince1970)
            bindText(stmt, 3, record.rawText)
            bindText(stmt, 4, record.cleanedText)
            bindText(stmt, 5, record.mode.rawValue)
            bindText(stmt, 6, record.engineUsed)
            bindText(stmt, 7, record.llmUsed)
            bindText(stmt, 8, record.language)
            bindText(stmt, 9, record.appName)
            bindText(stmt, 10, record.appBundleID)
            bindText(stmt, 11, record.windowTitle)
            bindText(stmt, 12, record.styleProfileName)
            sqlite3_bind_double(stmt, 13, record.durationSec)
            sqlite3_bind_double(stmt, 14, record.asrLatencyMs)
            sqlite3_bind_double(stmt, 15, record.llmLatencyMs)
            sqlite3_bind_double(stmt, 16, record.totalLatencyMs)
            sqlite3_bind_int(stmt, 17, Int32(record.wordCount))
            sqlite3_bind_int(stmt, 18, Int32(record.fillersRemoved))
            sqlite3_bind_int(stmt, 19, Int32(record.dictionaryHits))
            bindOptionalText(stmt, 20, record.snippetUsed)
            bindOptionalText(stmt, 21, record.audioPath)
            sqlite3_bind_int(stmt, 22, record.isFavorite ? 1 : 0)
            sqlite3_step(stmt)
        }
    }

    public func fetchDictations(limit: Int = 200, search: String = "") -> [DictationRecord] {
        queue.sync {
            let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
            let sql: String
            if trimmed.isEmpty {
                sql = "SELECT * FROM dictations ORDER BY created_at DESC LIMIT ?;"
            } else {
                sql = "SELECT * FROM dictations WHERE cleaned_text LIKE ? OR raw_text LIKE ? OR app_name LIKE ? ORDER BY created_at DESC LIMIT ?;"
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            if trimmed.isEmpty {
                sqlite3_bind_int(stmt, 1, Int32(limit))
            } else {
                let pattern = "%\(trimmed)%"
                bindText(stmt, 1, pattern)
                bindText(stmt, 2, pattern)
                bindText(stmt, 3, pattern)
                sqlite3_bind_int(stmt, 4, Int32(limit))
            }
            var results: [DictationRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                results.append(DictationRecord(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                    rawText: columnText(stmt, 2),
                    cleanedText: columnText(stmt, 3),
                    mode: DictationMode(rawValue: columnText(stmt, 4)) ?? .dictate,
                    engineUsed: columnText(stmt, 5),
                    llmUsed: columnText(stmt, 6),
                    language: columnText(stmt, 7),
                    appName: columnText(stmt, 8),
                    appBundleID: columnText(stmt, 9),
                    windowTitle: columnText(stmt, 10),
                    styleProfileName: columnText(stmt, 11),
                    durationSec: sqlite3_column_double(stmt, 12),
                    asrLatencyMs: sqlite3_column_double(stmt, 13),
                    llmLatencyMs: sqlite3_column_double(stmt, 14),
                    totalLatencyMs: sqlite3_column_double(stmt, 15),
                    wordCount: Int(sqlite3_column_int(stmt, 16)),
                    fillersRemoved: Int(sqlite3_column_int(stmt, 17)),
                    dictionaryHits: Int(sqlite3_column_int(stmt, 18)),
                    snippetUsed: columnOptionalText(stmt, 19),
                    audioPath: columnOptionalText(stmt, 20),
                    isFavorite: sqlite3_column_int(stmt, 21) != 0
                ))
            }
            return results
        }
    }

    public func toggleDictationFavorite(id: UUID) {
        queue.sync {
            let sql = "UPDATE dictations SET is_favorite = CASE WHEN is_favorite = 1 THEN 0 ELSE 1 END WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    public func deleteDictation(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM dictations WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Dictionary

    public func upsertDictionaryEntry(_ entry: DictionaryEntry) {
        queue.sync {
            let sql = """
            INSERT INTO dictionary_entries (id, phrase, replacement, is_starred, is_auto_learned, frequency_used, source, created_at, modified_at)
            VALUES (?,?,?,?,?,?,?,?,?)
            ON CONFLICT(phrase) DO UPDATE SET
                replacement = excluded.replacement,
                is_starred = excluded.is_starred,
                is_auto_learned = excluded.is_auto_learned,
                frequency_used = MAX(dictionary_entries.frequency_used, excluded.frequency_used),
                source = excluded.source,
                modified_at = excluded.modified_at;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, entry.id.uuidString)
            bindText(stmt, 2, entry.phrase)
            bindText(stmt, 3, entry.replacement)
            sqlite3_bind_int(stmt, 4, entry.isStarred ? 1 : 0)
            sqlite3_bind_int(stmt, 5, entry.isAutoLearned ? 1 : 0)
            sqlite3_bind_int(stmt, 6, Int32(entry.frequencyUsed))
            bindText(stmt, 7, entry.source)
            sqlite3_bind_double(stmt, 8, entry.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 9, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    public func fetchDictionaryEntries() -> [DictionaryEntry] {
        queue.sync {
            let sql = "SELECT * FROM dictionary_entries ORDER BY is_starred DESC, frequency_used DESC, phrase COLLATE NOCASE ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [DictionaryEntry] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(DictionaryEntry(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    phrase: columnText(stmt, 1),
                    replacement: columnText(stmt, 2),
                    isStarred: sqlite3_column_int(stmt, 3) != 0,
                    isAutoLearned: sqlite3_column_int(stmt, 4) != 0,
                    frequencyUsed: Int(sqlite3_column_int(stmt, 5)),
                    source: columnText(stmt, 6),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7)),
                    modifiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
                ))
            }
            return out
        }
    }

    public func incrementDictionaryUsage(phrase: String) {
        queue.sync {
            let sql = "UPDATE dictionary_entries SET frequency_used = frequency_used + 1, modified_at = ? WHERE phrase = ? COLLATE NOCASE;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
            bindText(stmt, 2, phrase)
            sqlite3_step(stmt)
        }
    }

    public func deleteDictionaryEntry(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM dictionary_entries WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Snippets

    public func upsertSnippet(_ snippet: SnippetEntry) {
        queue.sync {
            let sql = """
            INSERT INTO snippets (id, trigger, expansion, category, is_enabled, usage_count, created_at, modified_at)
            VALUES (?,?,?,?,?,?,?,?)
            ON CONFLICT(trigger) DO UPDATE SET
                expansion = excluded.expansion,
                category = excluded.category,
                is_enabled = excluded.is_enabled,
                usage_count = MAX(snippets.usage_count, excluded.usage_count),
                modified_at = excluded.modified_at;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, snippet.id.uuidString)
            bindText(stmt, 2, snippet.trigger)
            bindText(stmt, 3, snippet.expansion)
            bindText(stmt, 4, snippet.category)
            sqlite3_bind_int(stmt, 5, snippet.isEnabled ? 1 : 0)
            sqlite3_bind_int(stmt, 6, Int32(snippet.usageCount))
            sqlite3_bind_double(stmt, 7, snippet.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 8, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    public func fetchSnippets() -> [SnippetEntry] {
        queue.sync {
            let sql = "SELECT * FROM snippets ORDER BY usage_count DESC, trigger COLLATE NOCASE ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [SnippetEntry] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(SnippetEntry(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    trigger: columnText(stmt, 1),
                    expansion: columnText(stmt, 2),
                    category: columnText(stmt, 3),
                    isEnabled: sqlite3_column_int(stmt, 4) != 0,
                    usageCount: Int(sqlite3_column_int(stmt, 5)),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6)),
                    modifiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
                ))
            }
            return out
        }
    }

    public func incrementSnippetUsage(trigger: String) {
        queue.sync {
            let sql = "UPDATE snippets SET usage_count = usage_count + 1, modified_at = ? WHERE trigger = ? COLLATE NOCASE;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
            bindText(stmt, 2, trigger)
            sqlite3_step(stmt)
        }
    }

    public func deleteSnippet(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM snippets WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Style Profiles

    public func upsertStyleProfile(_ profile: StyleProfile) {
        queue.sync {
            let sql = """
            INSERT INTO style_profiles (
                id, name, match_bundle_ids, match_app_keywords, formality,
                allow_emojis, preserve_code_switching, remove_fillers, auto_punctuate,
                custom_instructions, is_default, is_enabled, preferred_mode
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(name) DO UPDATE SET
                match_bundle_ids = excluded.match_bundle_ids,
                match_app_keywords = excluded.match_app_keywords,
                formality = excluded.formality,
                allow_emojis = excluded.allow_emojis,
                preserve_code_switching = excluded.preserve_code_switching,
                remove_fillers = excluded.remove_fillers,
                auto_punctuate = excluded.auto_punctuate,
                custom_instructions = excluded.custom_instructions,
                is_default = excluded.is_default,
                is_enabled = excluded.is_enabled,
                preferred_mode = excluded.preferred_mode;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let bundlesJSON = (try? String(data: JSONEncoder().encode(profile.matchBundleIDs), encoding: .utf8)) ?? "[]"
            let keywordsJSON = (try? String(data: JSONEncoder().encode(profile.matchAppKeywords), encoding: .utf8)) ?? "[]"
            bindText(stmt, 1, profile.id.uuidString)
            bindText(stmt, 2, profile.name)
            bindText(stmt, 3, bundlesJSON)
            bindText(stmt, 4, keywordsJSON)
            bindText(stmt, 5, profile.formality.rawValue)
            sqlite3_bind_int(stmt, 6, profile.allowEmojis ? 1 : 0)
            sqlite3_bind_int(stmt, 7, profile.preserveCodeSwitching ? 1 : 0)
            sqlite3_bind_int(stmt, 8, profile.removeFillers ? 1 : 0)
            sqlite3_bind_int(stmt, 9, profile.autoPunctuate ? 1 : 0)
            bindText(stmt, 10, profile.customInstructions)
            sqlite3_bind_int(stmt, 11, profile.isDefault ? 1 : 0)
            sqlite3_bind_int(stmt, 12, profile.isEnabled ? 1 : 0)
            bindText(stmt, 13, profile.preferredMode.rawValue)
            sqlite3_step(stmt)
        }
    }

    public func fetchStyleProfiles() -> [StyleProfile] {
        queue.sync {
            let sql = "SELECT id, name, match_bundle_ids, match_app_keywords, formality, allow_emojis, preserve_code_switching, remove_fillers, auto_punctuate, custom_instructions, is_default, is_enabled, preferred_mode FROM style_profiles ORDER BY is_default DESC, name ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [StyleProfile] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let bundles = (try? JSONDecoder().decode([String].self, from: Data(columnText(stmt, 2).utf8))) ?? []
                let keywords = (try? JSONDecoder().decode([String].self, from: Data(columnText(stmt, 3).utf8))) ?? []
                out.append(StyleProfile(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    name: columnText(stmt, 1),
                    matchBundleIDs: bundles,
                    matchAppKeywords: keywords,
                    formality: FormalityLevel(rawValue: columnText(stmt, 4)) ?? .balanced,
                    allowEmojis: sqlite3_column_int(stmt, 5) != 0,
                    preserveCodeSwitching: sqlite3_column_int(stmt, 6) != 0,
                    removeFillers: sqlite3_column_int(stmt, 7) != 0,
                    autoPunctuate: sqlite3_column_int(stmt, 8) != 0,
                    customInstructions: columnText(stmt, 9),
                    preferredMode: PreferredSpeedMode(rawValue: columnText(stmt, 12)) ?? .inherit,
                    isDefault: sqlite3_column_int(stmt, 10) != 0,
                    isEnabled: sqlite3_column_int(stmt, 11) != 0
                ))
            }
            return out
        }
    }

    public func deleteStyleProfile(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM style_profiles WHERE id = ? AND is_default = 0;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Transform Presets

    public func upsertTransformPreset(_ preset: TransformPreset) {
        queue.sync {
            let sql = """
            INSERT INTO transform_presets (id, name, icon_name, category, prompt_template, is_built_in, usage_count, created_at)
            VALUES (?,?,?,?,?,?,?,?)
            ON CONFLICT(name) DO UPDATE SET
                icon_name = excluded.icon_name,
                category = excluded.category,
                prompt_template = excluded.prompt_template,
                usage_count = MAX(transform_presets.usage_count, excluded.usage_count);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, preset.id.uuidString)
            bindText(stmt, 2, preset.name)
            bindText(stmt, 3, preset.iconName)
            bindText(stmt, 4, preset.category)
            bindText(stmt, 5, preset.promptTemplate)
            sqlite3_bind_int(stmt, 6, preset.isBuiltIn ? 1 : 0)
            sqlite3_bind_int(stmt, 7, Int32(preset.usageCount))
            sqlite3_bind_double(stmt, 8, preset.createdAt.timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    public func fetchTransformPresets() -> [TransformPreset] {
        queue.sync {
            let sql = "SELECT * FROM transform_presets ORDER BY is_built_in DESC, usage_count DESC, name ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [TransformPreset] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(TransformPreset(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    name: columnText(stmt, 1),
                    iconName: columnText(stmt, 2),
                    category: columnText(stmt, 3),
                    promptTemplate: columnText(stmt, 4),
                    isBuiltIn: sqlite3_column_int(stmt, 5) != 0,
                    usageCount: Int(sqlite3_column_int(stmt, 6)),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
                ))
            }
            return out
        }
    }

    public func deleteTransformPreset(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM transform_presets WHERE id = ? AND is_built_in = 0;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Scratchpad Notes

    public func upsertNote(_ note: ScratchpadNote) {
        queue.sync {
            let sql = """
            INSERT OR REPLACE INTO scratchpad_notes (id, title, content, is_pinned, created_at, modified_at)
            VALUES (?,?,?,?,?,?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, note.id.uuidString)
            bindText(stmt, 2, note.title)
            bindText(stmt, 3, note.content)
            sqlite3_bind_int(stmt, 4, note.isPinned ? 1 : 0)
            sqlite3_bind_double(stmt, 5, note.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 6, note.modifiedAt.timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    public func fetchNotes() -> [ScratchpadNote] {
        queue.sync {
            let sql = "SELECT * FROM scratchpad_notes ORDER BY is_pinned DESC, modified_at DESC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [ScratchpadNote] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(ScratchpadNote(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    title: columnText(stmt, 1),
                    content: columnText(stmt, 2),
                    isPinned: sqlite3_column_int(stmt, 3) != 0,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                    modifiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                ))
            }
            return out
        }
    }

    public func deleteNote(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM scratchpad_notes WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Meetings

    public func upsertMeeting(_ meeting: MeetingRecord) {
        queue.sync {
            let sql = """
            INSERT OR REPLACE INTO meetings (
                id, title, created_at, ended_at, duration_sec, transcript,
                summary, key_decisions, action_items, calendar_event_id, participants, chat_history_json
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let chatJSON = (try? String(data: JSONEncoder().encode(meeting.chatHistory), encoding: .utf8)) ?? "[]"
            bindText(stmt, 1, meeting.id.uuidString)
            bindText(stmt, 2, meeting.title)
            sqlite3_bind_double(stmt, 3, meeting.createdAt.timeIntervalSince1970)
            if let ended = meeting.endedAt {
                sqlite3_bind_double(stmt, 4, ended.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 4)
            }
            sqlite3_bind_double(stmt, 5, meeting.durationSec)
            bindText(stmt, 6, meeting.transcript)
            bindText(stmt, 7, meeting.summary)
            bindText(stmt, 8, meeting.keyDecisions)
            bindText(stmt, 9, meeting.actionItems)
            bindOptionalText(stmt, 10, meeting.calendarEventID)
            bindText(stmt, 11, meeting.participants)
            bindText(stmt, 12, chatJSON)
            sqlite3_step(stmt)
        }
    }

    public func fetchMeetings() -> [MeetingRecord] {
        queue.sync {
            let sql = "SELECT * FROM meetings ORDER BY created_at DESC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [MeetingRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let ended: Date? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
                let chat = (try? JSONDecoder().decode([MeetingChatMessage].self, from: Data(columnText(stmt, 11).utf8))) ?? []
                out.append(MeetingRecord(
                    id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
                    title: columnText(stmt, 1),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
                    endedAt: ended,
                    durationSec: sqlite3_column_double(stmt, 4),
                    transcript: columnText(stmt, 5),
                    summary: columnText(stmt, 6),
                    keyDecisions: columnText(stmt, 7),
                    actionItems: columnText(stmt, 8),
                    calendarEventID: columnOptionalText(stmt, 9),
                    participants: columnText(stmt, 10),
                    chatHistory: chat
                ))
            }
            return out
        }
    }

    public func deleteMeeting(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM meetings WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Voice Profile

    public func saveVoiceProfile(_ report: VoiceProfileReport) {
        guard let data = try? JSONEncoder().encode(report),
              let json = String(data: data, encoding: .utf8) else { return }
        queue.sync {
            let sql = "INSERT OR REPLACE INTO voice_profiles (id, json, updated_at) VALUES (1, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, json)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    public func fetchVoiceProfile() -> VoiceProfileReport? {
        queue.sync {
            let sql = "SELECT json FROM voice_profiles WHERE id = 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return try? JSONDecoder().decode(VoiceProfileReport.self, from: Data(columnText(stmt, 0).utf8))
        }
    }

    // MARK: - Analytics

    public func computeStats() -> UserStats {
        let dictations = fetchDictations(limit: 5000)
        let notes = fetchNotes()
        let meetings = fetchMeetings()

        let totalWords = dictations.reduce(0) { $0 + $1.wordCount }
        let totalFillers = dictations.reduce(0) { $0 + $1.fillersRemoved }
        let totalDictHits = dictations.reduce(0) { $0 + $1.dictionaryHits }
        let validWPMs = dictations.map(\.effectiveWPM).filter { $0 >= 20 && $0 <= 350 }
        let avgWPM = validWPMs.isEmpty ? 0 : validWPMs.reduce(0, +) / validWPMs.count
        let validLat = dictations.map(\.totalLatencyMs).filter { $0 > 0 }
        let avgLat = validLat.isEmpty ? 0 : validLat.reduce(0, +) / Double(validLat.count)

        // Compare speaking vs ~40 WPM average typing
        let typingMinutes = Double(totalWords) / 40.0
        let speakingMinutes = dictations.reduce(0.0) { $0 + $1.durationSec } / 60.0
        let savedMinutes = max(0, typingMinutes - speakingMinutes)

        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"

        var dayBuckets: [String: (date: Date, words: Int, sessions: Int)] = [:]
        var uniqueDays: Set<Date> = []
        var appBuckets: [String: (words: Int, sessions: Int)] = [:]

        for rec in dictations {
            let dayStart = cal.startOfDay(for: rec.createdAt)
            uniqueDays.insert(dayStart)
            let key = fmt.string(from: dayStart)
            let cur = dayBuckets[key] ?? (dayStart, 0, 0)
            dayBuckets[key] = (dayStart, cur.words + rec.wordCount, cur.sessions + 1)

            let app = rec.appName.isEmpty ? "Unknown" : rec.appName
            let ac = appBuckets[app] ?? (0, 0)
            appBuckets[app] = (ac.words + rec.wordCount, ac.sessions + 1)
        }

        var streak = 0
        var checkDay = cal.startOfDay(for: Date())
        if !uniqueDays.contains(checkDay), let yday = cal.date(byAdding: .day, value: -1, to: checkDay), uniqueDays.contains(yday) {
            checkDay = yday
        }
        while uniqueDays.contains(checkDay) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: checkDay) else { break }
            checkDay = prev
        }

        var last14: [DailyWordStat] = []
        let today = cal.startOfDay(for: Date())
        for offset in stride(from: -13, through: 0, by: 1) {
            guard let d = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let k = fmt.string(from: d)
            let b = dayBuckets[k]
            last14.append(DailyWordStat(dateKey: k, date: d, wordCount: b?.words ?? 0, sessionCount: b?.sessions ?? 0))
        }

        let topApps = appBuckets
            .map { AppUsageStat(appName: $0.key, wordCount: $0.value.words, sessionCount: $0.value.sessions) }
            .sorted { $0.wordCount > $1.wordCount }
            .prefix(8)
            .map { $0 }

        return UserStats(
            totalWords: totalWords,
            totalDictations: dictations.count,
            totalNotes: notes.count,
            totalMeetings: meetings.count,
            streakDays: streak,
            averageWPM: avgWPM,
            averageLatencyMs: avgLat,
            totalFillersRemoved: totalFillers,
            totalDictionaryHits: totalDictHits,
            estimatedMinutesSaved: savedMinutes,
            dailyStats: last14,
            topApps: topApps
        )
    }
}
