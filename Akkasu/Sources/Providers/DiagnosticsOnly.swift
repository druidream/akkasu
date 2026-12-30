import Foundation

public enum DiagnosticsOnly {
    public static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SourceDiagnostic] {
        [
            claude(home: home),
            gemini(home: home)
        ]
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
            status: .discovered,
            path: root.path,
            summary: "Discovered, not ingested",
            evidence: "jsonl=\(jsonl). \(stats). Claude Code files are present. This release does not ingest them."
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
            status: .discovered,
            path: tmp.path,
            summary: "Discovered, not ingested",
            evidence: "chat jsonl=\(chats). Sample leftover session uses tokens.total = input + output + thoughts. Gemini CLI files are present. This release does not ingest them."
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
