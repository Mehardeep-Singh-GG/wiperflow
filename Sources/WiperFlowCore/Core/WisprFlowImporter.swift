import Foundation
import SQLite3

public enum WisprFlowImporter {
    public static var defaultDatabaseURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Wispr Flow/flow.sqlite")
    }

    public static func isDatabasePresent(at url: URL = defaultDatabaseURL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public static func isWisprFlowRunning() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-x", "Wispr Flow"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        try? task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    /// Strictly read-only import from Wispr Flow's SQLite DB into WiperFlow's DB.
    /// Never modifies, locks for writing, or deletes any Wispr Flow file.
    @discardableResult
    public static func importAll(
        from sourceURL: URL = defaultDatabaseURL,
        into targetDB: DatabaseManager,
        historyLimit: Int = 250
    ) throws -> WisprImportReport {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw NSError(domain: "WisprFlowImporter", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Wispr Flow database not found at \(sourceURL.path)"
            ])
        }

        // Copy to a temporary read-only snapshot if WAL exists so we never contend with live Wispr Flow
        var db: OpaquePointer?
        let openResult = sqlite3_open_v2(
            sourceURL.path,
            &db,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            nil
        )
        guard openResult == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            throw NSError(domain: "WisprFlowImporter", code: Int(openResult), userInfo: [
                NSLocalizedDescriptionKey: "Unable to open Wispr Flow database read-only."
            ])
        }
        defer { sqlite3_close(db) }

        var report = WisprImportReport(sourcePath: sourceURL.path)

        // 1. Dictionary & Snippets
        if tableExists(db, name: "Dictionary") {
            let sql = "SELECT phrase, replacement, isSnippet, isStarred, frequencyUsed FROM Dictionary WHERE isDeleted = 0;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let phrase = colText(stmt, 0).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !phrase.isEmpty else { continue }
                    let replacement = colText(stmt, 1)
                    let isSnippet = sqlite3_column_int(stmt, 2) != 0
                    let isStarred = sqlite3_column_int(stmt, 3) != 0
                    let freq = Int(sqlite3_column_int(stmt, 4))

                    if isSnippet && !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        targetDB.upsertSnippet(SnippetEntry(
                            trigger: phrase,
                            expansion: replacement,
                            category: "Wispr Import",
                            isEnabled: true,
                            usageCount: freq
                        ))
                        report.snippetsImported += 1
                    } else {
                        targetDB.upsertDictionaryEntry(DictionaryEntry(
                            phrase: phrase,
                            replacement: replacement.isEmpty ? phrase : replacement,
                            isStarred: isStarred,
                            isAutoLearned: false,
                            frequencyUsed: freq,
                            source: "wispr_import"
                        ))
                        report.dictionaryImported += 1
                    }
                }
            }
        }

        // 2. Notes
        if tableExists(db, name: "Notes") {
            let sql = "SELECT id, title, content, pinned, createdAt, modifiedAt FROM Notes WHERE isDeleted = 0 ORDER BY modifiedAt DESC LIMIT 200;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let idStr = colText(stmt, 0)
                    let title = colText(stmt, 1).trimmingCharacters(in: .whitespacesAndNewlines)
                    let content = colText(stmt, 2)
                    let pinned = sqlite3_column_int(stmt, 3) != 0
                    let created = parseDate(colText(stmt, 4)) ?? Date()
                    let modified = parseDate(colText(stmt, 5)) ?? created
                    guard !title.isEmpty || !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    let deterministicID = UUID(uuidString: idStr) ?? UUID()
                    targetDB.upsertNote(ScratchpadNote(
                        id: deterministicID,
                        title: title.isEmpty ? "Imported Note" : title,
                        content: content,
                        isPinned: pinned,
                        createdAt: created,
                        modifiedAt: modified
                    ))
                    report.notesImported += 1
                }
            }
        }

        // 3. Recent History (text + metadata only, zero audio BLOBs copied)
        if tableExists(db, name: "History") {
            let sql = """
            SELECT transcriptEntityId, asrText, formattedText, timestamp, app, duration, e2eLatency, numWords, language
            FROM History
            WHERE isArchived = 0 AND (formattedText IS NOT NULL AND length(trim(formattedText)) > 0)
            ORDER BY timestamp DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int(stmt, 1, Int32(historyLimit))
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let idStr = colText(stmt, 0)
                    let raw = colText(stmt, 1)
                    let formatted = colText(stmt, 2)
                    let ts = parseDate(colText(stmt, 3)) ?? Date()
                    let app = colText(stmt, 4)
                    let duration = sqlite3_column_double(stmt, 5)
                    let latencySec = sqlite3_column_double(stmt, 6)
                    let numWords = Int(sqlite3_column_int(stmt, 7))
                    let lang = colText(stmt, 8)
                    guard !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                    targetDB.insertDictation(DictationRecord(
                        id: UUID(uuidString: idStr) ?? UUID(),
                        createdAt: ts,
                        rawText: raw.isEmpty ? formatted : raw,
                        cleanedText: formatted,
                        mode: .dictate,
                        engineUsed: "Wispr Import",
                        llmUsed: "Imported",
                        language: lang.isEmpty ? "auto" : lang,
                        appName: app,
                        appBundleID: app,
                        styleProfileName: "Imported",
                        durationSec: max(0, duration),
                        asrLatencyMs: latencySec > 20 ? latencySec : latencySec * 1000.0,
                        llmLatencyMs: 0,
                        totalLatencyMs: latencySec > 20 ? latencySec : latencySec * 1000.0,
                        wordCount: numWords > 0 ? numWords : DictationRecord.countWords(in: formatted)
                    ))
                    report.historyImported += 1
                }
            }
        }

        return report
    }

    private static func tableExists(_ db: OpaquePointer, name: String) -> Bool {
        let sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private static func colText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }

    private static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let formats = [
            "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ",
            "yyyy-MM-dd HH:mm:ss ZZZZZ",
            "yyyy-MM-dd HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss"
        ]
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        for f in formats {
            fmt.dateFormat = f
            if let d = fmt.date(from: trimmed) { return d }
        }
        return nil
    }
}
