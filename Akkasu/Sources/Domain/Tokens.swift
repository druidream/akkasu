import Foundation

public enum TokenKind: String, Codable, Sendable, CaseIterable {
    case reported
    case derived
    case estimated
    case unknown
}

public struct TokenField: Codable, Sendable, Equatable {
    public var value: Int64?
    public var kind: TokenKind

    public init(value: Int64?, kind: TokenKind) {
        self.value = value
        self.kind = kind
    }

    public static let unknown = TokenField(value: nil, kind: .unknown)

    public static func reported(_ value: Int64) -> TokenField {
        TokenField(value: value, kind: .reported)
    }

    public static func derived(_ value: Int64) -> TokenField {
        TokenField(value: value, kind: .derived)
    }

    public var isKnown: Bool {
        kind != .unknown && value != nil
    }

    public var display: String {
        guard let value, kind != .unknown else {
            return kind == .unknown ? "Unknown" : "Unavailable"
        }
        return TokenFormat.exact(value)
    }
}

public enum Coverage: String, Codable, Sendable {
    case complete
    case partial
    case unavailable
}

/// Source availability is separate from record coverage.
/// `discovered` means the store is present and readable, but this release does not ingest it.
public enum SourceStatus: String, Codable, Sendable {
    case complete
    case partial
    case discovered
    case unavailable

    public var coverage: Coverage {
        switch self {
        case .complete: return .complete
        case .partial, .discovered: return .partial
        case .unavailable: return .unavailable
        }
    }
}

public enum TokenFormat {
    public static func exact(_ value: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    public static func compact(_ value: Int64) -> String {
        let absValue = abs(Double(value))
        let sign = value < 0 ? "-" : ""
        if absValue >= 1_000_000_000 {
            return String(format: "%@%.2fB", sign, absValue / 1_000_000_000)
        }
        if absValue >= 1_000_000 {
            return String(format: "%@%.2fM", sign, absValue / 1_000_000)
        }
        if absValue >= 1_000 {
            return String(format: "%@%.2fK", sign, absValue / 1_000)
        }
        return exact(value)
    }

    public static func compact(_ field: TokenField) -> String {
        guard let value = field.value, field.kind != .unknown else {
            return "Unknown"
        }
        return compact(value)
    }
}
