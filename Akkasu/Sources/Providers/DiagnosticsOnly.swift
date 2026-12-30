import Foundation

public enum DiagnosticsOnly {
    public static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SourceDiagnostic] {
        [
            codex(home: home),
            claude(home: home),
            gemini(home: home)
        ]
    }

    private static func codex(home: URL) -> SourceDiagnostic {
        let sessions = home.appendingPathComponent(".codex/sessions")
        let state = home.appendingPathComponent(".codex/state_5.sqlite")
        guard FileManager.default.fileExists(atPath: sessions.path) else {
            return SourceDiagnostic(id: "codex", tool: "codex", status: .unavailable, path: sessions.path, summary: "Unavailable", evidence: "Codex sessions directory missing")
        }
        let plain = countFiles(sessions, suffix: ".jsonl")
        let zst = countFiles(sessions, suffix: ".jsonl.zst")
        var threadInfo = "state_5.sqlite missing"
        if FileManager.default.fileExists(atPath: state.path), let sqlite = try? ReadOnlySQLite(path: state) {
            if let row = try? sqlite.query("SELECT COUNT(*) AS n, SUM(tokens_used) AS tokens FROM threads").first {
                threadInfo = "threads=\(row["n"]?.int64 ?? 0) tokens_used_sum=\(row["tokens"]?.int64 ?? 0)"
            }
        }
        return SourceDiagnostic(
            id: "codex",
            tool: "codex",
            status: .unavailable,
            path: sessions.path,
            summary: "Diagnostics only, not ingested",
            evidence: "plain jsonl=\(plain) zst=\(zst). \(threadInfo). usage is incremental; thread_token_usage is cumulative; threads.tokens_used does not match rollout totals. MVP does not ingest Codex."
        )
    }

    private static func claude(home: URL) -> SourceDiagnostic {
        let root = home.appendingPathComponent(".claude")
        guard FileManager.default.fileExists(atPath: root.path) else {
            return SourceDiagnostic(id: "claude-code", tool: "claude-code", status: .unavailable, path: root.path, summary: "Unavailable", evidence: "Claude Code directory missing")
        }
        let jsonl = countFiles(root, suffix: ".jsonl")
        var stats = "stats-cache.json missing"
        let statsURL = root.appendingPathComponent("stats-cache.json")
        if let data = try? Data(contentsOf: statsURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let modelUsage = json["modelUsage"] as? [String: Any]
            stats = "modelUsage_empty=\(modelUsage?.isEmpty ?? true) totalSessions=\(json["totalSessions"] ?? "unknown")"
        }
        return SourceDiagnostic(
            id: "claude-code",
            tool: "claude-code",
            status: .unavailable,
            path: root.path,
            summary: "Diagnostics only, not ingested",
            evidence: "jsonl=\(jsonl). \(stats). MVP does not ingest Claude Code."
        )
    }

    private static func gemini(home: URL) -> SourceDiagnostic {
        let tmp = home.appendingPathComponent(".gemini/tmp")
        guard FileManager.default.fileExists(atPath: tmp.path) else {
            return SourceDiagnostic(id: "gemini-cli", tool: "gemini-cli", status: .unavailable, path: tmp.path, summary: "Unavailable", evidence: "Gemini CLI tmp directory missing")
        }
        let chats = countFiles(tmp, suffix: ".jsonl")
        return SourceDiagnostic(
            id: "gemini-cli",
            tool: "gemini-cli",
            status: .unavailable,
            path: tmp.path,
            summary: "Diagnostics only, not ingested",
            evidence: "chat jsonl=\(chats). Sample leftover session uses tokens.total = input + output + thoughts. MVP does not ingest Gemini CLI."
        )
    }

    private static func countFiles(_ root: URL, suffix: String) -> Int {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return 0 }
        var count = 0
        for case let url as URL in enumerator {
            if url.path.hasSuffix(suffix) { count += 1 }
        }
        return count
    }
}
