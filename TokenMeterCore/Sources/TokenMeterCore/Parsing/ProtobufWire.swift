import Foundation

/// A minimal, schema-less reader for the protobuf wire format.
///
/// Antigravity CLI stores its conversation metadata as protobuf blobs without
/// publishing the schema, so only the wire format is decoded here: field numbers
/// map to varints or length-delimited byte runs, and the caller decides which
/// field numbers it trusts. Anything malformed yields `nil` instead of a trap,
/// because the input is another application's private storage format.
struct ProtoMessage: Sendable {
    private var varints: [Int: [UInt64]] = [:]
    private var lengthDelimited: [Int: [[UInt8]]] = [:]

    init?(_ bytes: [UInt8]) {
        var i = 0
        while i < bytes.count {
            guard let key = Self.readVarint(bytes, &i) else { return nil }
            let field = Int(key >> 3)
            guard field > 0 else { return nil }
            switch key & 7 {
            case 0:
                guard let v = Self.readVarint(bytes, &i) else { return nil }
                varints[field, default: []].append(v)
            case 1:
                guard i + 8 <= bytes.count else { return nil }
                i += 8
            case 2:
                guard let len = Self.readVarint(bytes, &i), len <= UInt64(bytes.count - i) else { return nil }
                let end = i + Int(len)
                lengthDelimited[field, default: []].append(Array(bytes[i..<end]))
                i = end
            case 5:
                guard i + 4 <= bytes.count else { return nil }
                i += 4
            default:
                // Groups (3/4) are deprecated and never expected here.
                return nil
            }
        }
    }

    init?(_ data: Data) { self.init([UInt8](data)) }

    func varint(_ field: Int) -> UInt64? { varints[field]?.first }

    func int(_ field: Int) -> Int? {
        guard let v = varint(field), v <= UInt64(Int.max) else { return nil }
        return Int(v)
    }

    func message(_ field: Int) -> ProtoMessage? {
        lengthDelimited[field]?.first.flatMap { ProtoMessage($0) }
    }

    func messages(_ field: Int) -> [ProtoMessage] {
        (lengthDelimited[field] ?? []).compactMap { ProtoMessage($0) }
    }

    func string(_ field: Int) -> String? {
        lengthDelimited[field]?.first.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    private static func readVarint(_ bytes: [UInt8], _ i: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while i < bytes.count, shift < 64 {
            let byte = bytes[i]
            i += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }
}
