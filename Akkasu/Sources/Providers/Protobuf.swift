import Foundation

enum ProtoError: Error {
    case truncated
    case invalid
}

struct ProtoField {
    var number: Int
    var wire: Int
    var varint: UInt64?
    var bytes: Data?
}

enum Protobuf {
    static func parse(_ data: Data) throws -> [ProtoField] {
        var fields: [ProtoField] = []
        var index = data.startIndex
        while index < data.endIndex {
            let key = try readVarint(data, index: &index)
            let number = Int(key >> 3)
            let wire = Int(key & 7)
            if number == 0 { throw ProtoError.invalid }
            switch wire {
            case 0:
                let value = try readVarint(data, index: &index)
                fields.append(ProtoField(number: number, wire: wire, varint: value, bytes: nil))
            case 1:
                guard data.distance(from: index, to: data.endIndex) >= 8 else { throw ProtoError.truncated }
                let end = data.index(index, offsetBy: 8)
                fields.append(ProtoField(number: number, wire: wire, varint: nil, bytes: data[index..<end]))
                index = end
            case 2:
                let length = Int(try readVarint(data, index: &index))
                guard data.distance(from: index, to: data.endIndex) >= length else { throw ProtoError.truncated }
                let end = data.index(index, offsetBy: length)
                fields.append(ProtoField(number: number, wire: wire, varint: nil, bytes: Data(data[index..<end])))
                index = end
            case 5:
                guard data.distance(from: index, to: data.endIndex) >= 4 else { throw ProtoError.truncated }
                let end = data.index(index, offsetBy: 4)
                fields.append(ProtoField(number: number, wire: wire, varint: nil, bytes: data[index..<end]))
                index = end
            default:
                throw ProtoError.invalid
            }
        }
        return fields
    }

    static func messages(_ fields: [ProtoField], _ number: Int) -> [Data] {
        fields.compactMap { $0.number == number && $0.wire == 2 ? $0.bytes : nil }
    }

    static func message(_ fields: [ProtoField], _ number: Int) -> Data? {
        messages(fields, number).first
    }

    static func varint(_ fields: [ProtoField], _ number: Int) -> Int64? {
        fields.first(where: { $0.number == number && $0.wire == 0 }).flatMap { field in
            field.varint.map { Int64(bitPattern: $0) }
        }
    }

    static func string(_ fields: [ProtoField], _ number: Int) -> String? {
        guard let data = message(fields, number) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func encodeVarint(_ value: UInt64) -> Data {
        var value = value
        var out = Data()
        while value > 0x7F {
            out.append(UInt8((value & 0x7F) | 0x80))
            value >>= 7
        }
        out.append(UInt8(value & 0x7F))
        return out
    }

    static func encodeVarintField(_ number: Int, _ value: UInt64) -> Data {
        encodeVarint(UInt64((number << 3) | 0)) + encodeVarint(value)
    }

    static func encodeBytesField(_ number: Int, _ value: Data) -> Data {
        encodeVarint(UInt64((number << 3) | 2)) + encodeVarint(UInt64(value.count)) + value
    }

    static func encodeStringField(_ number: Int, _ value: String) -> Data {
        encodeBytesField(number, Data(value.utf8))
    }

    private static func readVarint(_ data: Data, index: inout Data.Index) throws -> UInt64 {
        var shift = 0
        var value: UInt64 = 0
        while true {
            guard index < data.endIndex else { throw ProtoError.truncated }
            let byte = data[index]
            index = data.index(after: index)
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                return value
            }
            shift += 7
            if shift > 70 { throw ProtoError.invalid }
        }
    }
}
