import Foundation

enum ZstdReader {
    static func executable() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/zstd",
            "/usr/local/bin/zstd",
            "/usr/bin/zstd"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func forEachLine(at url: URL, body: (String) throws -> Void) throws {
        guard let zstd = executable() else {
            throw ZstdError.missing
        }
        let process = Process()
        process.executableURL = zstd
        process.arguments = ["-dc", "--", url.path]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        try LineReader.forEachLine(handle: stdout.fileHandleForReading, body: body)
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw ZstdError.decode(url.path)
        }
    }
}

enum ZstdError: Error {
    case missing
    case decode(String)
}

enum LineReader {
    static func forEachLine(at url: URL, body: (String) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try forEachLine(handle: handle, body: body)
    }

    static func forEachLine(handle: FileHandle, body: (String) throws -> Void) throws {
        var buffer = Data()
        while true {
            let chunk = handle.readData(ofLength: 64 * 1024)
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                    try body(line)
                }
            }
        }
        if !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8), !line.isEmpty {
            try body(line)
        }
    }
}
