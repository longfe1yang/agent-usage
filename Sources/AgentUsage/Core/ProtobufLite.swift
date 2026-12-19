import Foundation

/// Minimal zero-dependency Protobuf wire-format decoder used to extract
/// timestamp and token usage metrics from Antigravity `steps.metadata` blobs.
public enum ProtobufWireValue: Sendable {
    case varint(UInt64)
    case fixed64(UInt64)
    case bytes(Data)
    case fixed32(UInt32)
}

public struct ProtobufField: Sendable {
    public let number: Int
    public let value: ProtobufWireValue
}

public enum ProtobufLite {
    public static func decodeFields(_ data: Data) -> [ProtobufField] {
        var fields: [ProtobufField] = []
        let bytes = [UInt8](data)
        var i = 0
        let count = bytes.count

        func readVarint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while i < count {
                let b = bytes[i]
                i += 1
                result |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 {
                    return result
                }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }

        while i < count {
            guard let tag = readVarint() else { break }
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x7)
            if fieldNumber == 0 { break }

            switch wireType {
            case 0: // Varint
                guard let v = readVarint() else { return fields }
                fields.append(ProtobufField(number: fieldNumber, value: .varint(v)))
            case 1: // 64-bit
                guard i + 8 <= count else { return fields }
                var v: UInt64 = 0
                for bIdx in 0..<8 {
                    v |= UInt64(bytes[i + bIdx]) << UInt64(bIdx * 8)
                }
                i += 8
                fields.append(ProtobufField(number: fieldNumber, value: .fixed64(v)))
            case 2: // Length-delimited
                guard let lenU64 = readVarint() else { return fields }
                let len = Int(lenU64)
                guard len >= 0, i + len <= count else { return fields }
                let slice = Data(bytes[i..<(i + len)])
                i += len
                fields.append(ProtobufField(number: fieldNumber, value: .bytes(slice)))
            case 5: // 32-bit
                guard i + 4 <= count else { return fields }
                var v: UInt32 = 0
                for bIdx in 0..<4 {
                    v |= UInt32(bytes[i + bIdx]) << UInt32(bIdx * 8)
                }
                i += 4
                fields.append(ProtobufField(number: fieldNumber, value: .fixed32(v)))
            default:
                // Unknown or deprecated group wire type; stop decoding safely.
                return fields
            }
        }
        return fields
    }

    public struct AntigravityStepUsage: Equatable, Sendable {
        public let unixSeconds: Double
        public let inputTokens: Int64
        public let outputTokens: Int64
        public let cachedTokens: Int64
        public let thinkingTokens: Int64
    }

    /// Parses Antigravity `steps.metadata` blob:
    /// - field 1 (Timestamp message): field 1 = unix seconds
    /// - field 9 (LLM usage message):
    ///   - field 2 = uncached input_tokens
    ///   - field 3 = output_tokens
    ///   - field 5 = cache_read_input_tokens
    ///   - field 9 = thinking_tokens (subset of output_tokens)
    public static func parseAntigravityStepMetadata(_ blob: Data) -> AntigravityStepUsage? {
        let top = decodeFields(blob)
        var timestampSeconds: Double?
        var inputTokens: Int64 = 0
        var outputTokens: Int64 = 0
        var cachedTokens: Int64 = 0
        var thinkingTokens: Int64 = 0
        var hasUsageMessage = false

        for field in top {
            switch (field.number, field.value) {
            case (1, .bytes(let tsData)), (6, .bytes(let tsData)), (7, .bytes(let tsData)):
                if timestampSeconds == nil {
                    for sub in decodeFields(tsData) {
                        if sub.number == 1, case .varint(let sec) = sub.value, sec > 1_500_000_000, sec < 4_102_444_800 {
                            timestampSeconds = Double(sec)
                            break
                        }
                    }
                }
            case (9, .bytes(let usageData)):
                let subFields = decodeFields(usageData)
                var f2: Int64 = 0
                var f3: Int64 = 0
                var f5: Int64 = 0
                var f9: Int64 = 0
                for sub in subFields {
                    switch (sub.number, sub.value) {
                    case (2, .varint(let v)): f2 = Int64(min(v, UInt64(Int64.max)))
                    case (3, .varint(let v)): f3 = Int64(min(v, UInt64(Int64.max)))
                    case (5, .varint(let v)): f5 = Int64(min(v, UInt64(Int64.max)))
                    case (9, .varint(let v)): f9 = Int64(min(v, UInt64(Int64.max)))
                    default: break
                    }
                }
                if f2 > 0 || f3 > 0 || f5 > 0 {
                    inputTokens = f2
                    outputTokens = f3
                    cachedTokens = f5
                    thinkingTokens = f9
                    hasUsageMessage = true
                }
            default:
                break
            }
        }

        guard hasUsageMessage, let ts = timestampSeconds else { return nil }
        return AntigravityStepUsage(
            unixSeconds: ts,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cachedTokens: cachedTokens,
            thinkingTokens: thinkingTokens
        )
    }
}
