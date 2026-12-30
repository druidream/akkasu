import Foundation
import SQLite3
@testable import AkkasuCore

enum FixtureSupport {
    static func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("akkasu-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func usageBlob(
        model: UInt64? = 1319,
        input: UInt64? = nil,
        output: UInt64? = nil,
        cacheRead: UInt64? = nil,
        messageId: String? = nil
    ) -> Data {
        var data = Data()
        if let model { data.append(Protobuf.encodeVarintField(1, model)) }
        if let input { data.append(Protobuf.encodeVarintField(2, input)) }
        if let output { data.append(Protobuf.encodeVarintField(3, output)) }
        if let cacheRead { data.append(Protobuf.encodeVarintField(5, cacheRead)) }
        if let messageId { data.append(Protobuf.encodeStringField(7, messageId)) }
        return data
    }

    static func timestampBlob(_ seconds: UInt64) -> Data {
        Protobuf.encodeVarintField(1, seconds)
    }

    static func retryBlob(_ usage: Data) -> Data {
        Protobuf.encodeBytesField(2, usage)
    }

    static func stepMetadata(seconds: UInt64, usage: Data?, retries: [Data] = []) -> Data {
        var data = Protobuf.encodeBytesField(1, timestampBlob(seconds))
        if let usage {
            data.append(Protobuf.encodeBytesField(9, usage))
        }
        for retry in retries {
            data.append(Protobuf.encodeBytesField(28, retryBlob(retry)))
        }
        return data
    }

    static func genBlob(usage: Data, modelName: String = "gemini-test", retries: [Data] = []) -> Data {
        var inner = Data()
        inner.append(Protobuf.encodeBytesField(4, usage))
        inner.append(Protobuf.encodeStringField(19, modelName))
        for retry in retries {
            inner.append(Protobuf.encodeBytesField(17, retryBlob(retry)))
        }
        return Protobuf.encodeBytesField(1, inner)
    }

    static func writeConversation(db: URL, steps: [(Int, Int, Data)], gens: [Data]) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(db.path, &handle) == SQLITE_OK, let handle else {
            throw SQLiteError.open("fixture open failed")
        }
        defer { sqlite3_close(handle) }
        exec(handle, "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER, metadata BLOB)")
        exec(handle, "CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
        for (idx, stepType, metadata) in steps {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(handle, "INSERT INTO steps(idx, step_type, metadata) VALUES (?, ?, ?)", -1, &statement, nil)
            sqlite3_bind_int(statement, 1, Int32(idx))
            sqlite3_bind_int(statement, 2, Int32(stepType))
            metadata.withUnsafeBytes { buffer in
                sqlite3_bind_blob(statement, 3, buffer.baseAddress, Int32(metadata.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
        for (idx, blob) in gens.enumerated() {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(handle, "INSERT INTO gen_metadata(idx, data) VALUES (?, ?)", -1, &statement, nil)
            sqlite3_bind_int(statement, 1, Int32(idx))
            blob.withUnsafeBytes { buffer in
                sqlite3_bind_blob(statement, 2, buffer.baseAddress, Int32(blob.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
    }

    static func writeCursorDB(db: URL, composers: [(id: String, created: Int64, updated: Int64, subagent: Bool, model: String?)], bubbles: [(composer: String, bubble: String, json: [String: Any])]) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(db.path, &handle) == SQLITE_OK, let handle else {
            throw SQLiteError.open("cursor fixture open failed")
        }
        defer { sqlite3_close(handle) }
        exec(handle, "CREATE TABLE composerHeaders (composerId TEXT PRIMARY KEY, workspaceId TEXT, createdAt INTEGER, lastUpdatedAt INTEGER, isArchived INTEGER, isSubagent INTEGER, recency INTEGER, checkpointAt INTEGER, subagentTypeName TEXT, value TEXT)")
        exec(handle, "CREATE TABLE cursorDiskKV (key TEXT UNIQUE, value BLOB)")
        for composer in composers {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(handle, "INSERT INTO composerHeaders(composerId, createdAt, lastUpdatedAt, isSubagent) VALUES (?, ?, ?, ?)", -1, &statement, nil)
            sqlite3_bind_text(statement, 1, composer.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_int64(statement, 2, composer.created)
            sqlite3_bind_int64(statement, 3, composer.updated)
            sqlite3_bind_int(statement, 4, composer.subagent ? 1 : 0)
            sqlite3_step(statement)
            sqlite3_finalize(statement)
            var payload: [String: Any] = [
                "composerId": composer.id,
                "createdAt": composer.created,
                "lastUpdatedAt": composer.updated
            ]
            if let model = composer.model {
                payload["modelConfig"] = ["modelName": model]
            }
            try insertKV(handle, key: "composerData:\(composer.id)", json: payload)
        }
        for bubble in bubbles {
            try insertKV(handle, key: "bubbleId:\(bubble.composer):\(bubble.bubble)", json: bubble.json)
        }
    }

    static func codexTokenCountEvent(
        timestamp: String,
        lastTotal: Int,
        cumulativeTotal: Int,
        input: Int,
        cached: Int,
        output: Int
    ) -> [String: Any] {
        [
            "timestamp": timestamp,
            "type": "event_msg",
            "payload": [
                "type": "token_count",
                "info": [
                    "last_token_usage": [
                        "input_tokens": input,
                        "cached_input_tokens": cached,
                        "output_tokens": output,
                        "total_tokens": lastTotal
                    ],
                    "total_token_usage": [
                        "input_tokens": input,
                        "cached_input_tokens": cached,
                        "output_tokens": output,
                        "total_tokens": cumulativeTotal
                    ]
                ],
                "rate_limits": ["primary": ["used_percent": 12]]
            ]
        ]
    }

    static func writeCodexRollout(file: URL, records: [[String: Any]]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = try records.map { record -> String in
            let data = try JSONSerialization.data(withJSONObject: record)
            return String(data: data, encoding: .utf8) ?? ""
        }
        try lines.joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static func codexUsageRecord(
        threadId: String,
        responseId: String,
        timestamp: String,
        model: String = "gpt-test",
        input: Int,
        cached: Int,
        output: Int,
        reasoning: Int,
        threadTotal: Int,
        turnTotal: Int? = nil
    ) -> [String: Any] {
        let total = input + output
        return [
            "timestamp": timestamp,
            "ordinal": 1,
            "type": "token_usage_record",
            "payload": [
                "thread_id": threadId,
                "session_id": threadId,
                "turn_id": "turn-\(responseId)",
                "response_id": responseId,
                "model": model,
                "usage": [
                    "input_tokens": input,
                    "cached_input_tokens": cached,
                    "cache_write_input_tokens": 0,
                    "output_tokens": output,
                    "reasoning_output_tokens": reasoning,
                    "total_tokens": total
                ],
                "turn_token_usage": [
                    "input_tokens": input,
                    "cached_input_tokens": cached,
                    "output_tokens": output,
                    "total_tokens": turnTotal ?? total
                ],
                "thread_token_usage": [
                    "input_tokens": input,
                    "cached_input_tokens": cached,
                    "output_tokens": output,
                    "total_tokens": threadTotal
                ]
            ]
        ]
    }

    static func writeCodexState(db: URL, threads: [(id: String, model: String, source: String, parent: String?)], edges: [(parent: String, child: String)]) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(db.path, &handle) == SQLITE_OK, let handle else {
            throw SQLiteError.open("codex fixture open failed")
        }
        defer { sqlite3_close(handle) }
        exec(handle, "CREATE TABLE threads (id TEXT PRIMARY KEY, model TEXT, thread_source TEXT, attached_thread_parent_id TEXT)")
        exec(handle, "CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT)")
        for thread in threads {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(handle, "INSERT INTO threads(id, model, thread_source, attached_thread_parent_id) VALUES (?, ?, ?, ?)", -1, &statement, nil)
            sqlite3_bind_text(statement, 1, thread.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(statement, 2, thread.model, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(statement, 3, thread.source, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            if let parent = thread.parent {
                sqlite3_bind_text(statement, 4, parent, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            } else {
                sqlite3_bind_null(statement, 4)
            }
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
        for edge in edges {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(handle, "INSERT INTO thread_spawn_edges(parent_thread_id, child_thread_id, status) VALUES (?, ?, 'completed')", -1, &statement, nil)
            sqlite3_bind_text(statement, 1, edge.parent, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(statement, 2, edge.child, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
    }

    static func compressZstd(source: URL, destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/zstd")
        process.arguments = ["-q", "-f", "-o", destination.path, source.path]
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw SQLiteError.copy("zstd fixture compression failed")
        }
    }

    static func writeGrokSession(db: URL, value: Data) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(db.path, &handle) == SQLITE_OK, let handle else {
            throw SQLiteError.open("grok fixture open failed")
        }
        defer { sqlite3_close(handle) }
        exec(handle, "CREATE TABLE ItemTable (key TEXT UNIQUE, value BLOB)")
        exec(handle, "CREATE TABLE cursorDiskKV (key TEXT UNIQUE, value BLOB)")
        var statement: OpaquePointer?
        sqlite3_prepare_v2(handle, "INSERT INTO cursorDiskKV(key, value) VALUES (?, ?)", -1, &statement, nil)
        sqlite3_bind_text(statement, 1, "agentKv:blob:fixture", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        value.withUnsafeBytes { buffer in
            sqlite3_bind_blob(statement, 2, buffer.baseAddress, Int32(value.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    private static func insertKV(_ handle: OpaquePointer, key: String, json: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: json)
        var statement: OpaquePointer?
        sqlite3_prepare_v2(handle, "INSERT INTO cursorDiskKV(key, value) VALUES (?, ?)", -1, &statement, nil)
        sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        data.withUnsafeBytes { buffer in
            sqlite3_bind_blob(statement, 2, buffer.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    private static func exec(_ handle: OpaquePointer, _ sql: String) {
        sqlite3_exec(handle, sql, nil, nil, nil)
    }
}
