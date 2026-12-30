import Foundation

public enum Inclusion {
    public static let parserVersion = "akkasu-1"

    /// Antigravity: input excludes cache read. Total = input + cache read + output.
    public static func antigravityDerivedTotal(input: TokenField, cachedInput: TokenField, output: TokenField) -> TokenField {
        guard let inputValue = input.value, input.kind != .unknown,
              let cachedValue = cachedInput.value, cachedInput.kind != .unknown,
              let outputValue = output.value, output.kind != .unknown
        else {
            return .unknown
        }
        return .derived(inputValue + cachedValue + outputValue)
    }

    /// Cursor: cache is unknown, so derived total is input + output and coverage stays partial.
    public static func cursorDerivedTotal(input: TokenField, output: TokenField) -> TokenField {
        guard let inputValue = input.value, input.kind != .unknown,
              let outputValue = output.value, output.kind != .unknown
        else {
            return .unknown
        }
        return .derived(inputValue + outputValue)
    }

    /// Codex diagnostic helper: cached input is already inside input; reasoning is already inside output.
    public static func codexDerivedTotal(input: TokenField, output: TokenField) -> TokenField {
        guard let inputValue = input.value, input.kind != .unknown,
              let outputValue = output.value, output.kind != .unknown
        else {
            return .unknown
        }
        return .derived(inputValue + outputValue)
    }

    /// Gemini CLI diagnostic helper: total = input + output + thoughts.
    public static func geminiDerivedTotal(input: TokenField, output: TokenField, thoughts: TokenField) -> TokenField {
        guard let inputValue = input.value, input.kind != .unknown,
              let outputValue = output.value, output.kind != .unknown,
              let thoughtValue = thoughts.value, thoughts.kind != .unknown
        else {
            return .unknown
        }
        return .derived(inputValue + outputValue + thoughtValue)
    }

    /// Antigravity: input excludes cache read.
    public static func cacheHitRatio(input: TokenField, cachedInput: TokenField) -> Double? {
        guard let inputValue = input.value, input.kind != .unknown,
              let cachedValue = cachedInput.value, cachedInput.kind != .unknown
        else {
            return nil
        }
        let denom = inputValue + cachedValue
        guard denom > 0 else { return nil }
        return Double(cachedValue) / Double(denom)
    }

    /// Codex: cached input is already included in input.
    public static func codexCacheHitRatio(input: TokenField, cachedInput: TokenField) -> Double? {
        guard let inputValue = input.value, input.kind != .unknown,
              let cachedValue = cachedInput.value, cachedInput.kind != .unknown,
              inputValue > 0
        else {
            return nil
        }
        return Double(cachedValue) / Double(inputValue)
    }

    public static func proto3Count(_ value: Int64?, anyTokenFieldPresent: Bool) -> TokenField {
        if let value {
            return .reported(value)
        }
        if anyTokenFieldPresent {
            return .reported(0)
        }
        return .unknown
    }
}
