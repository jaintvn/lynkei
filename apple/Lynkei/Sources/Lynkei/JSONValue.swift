import Foundation

/// JSON kept the way it was written: object keys stay in their order and numbers keep their digits,
/// so editing one value changes nothing else.
indirect enum JSONValue: Equatable {
    struct Member: Equatable {
        var key: String
        var value: JSONValue
    }

    case object([Member])
    case array([JSONValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    var isContainer: Bool {
        switch self {
        case .object, .array: return true
        default: return false
        }
    }

    var children: [(name: String, value: JSONValue)] {
        switch self {
        case .object(let m): return m.map { ($0.key, $0.value) }
        case .array(let a): return a.enumerated().map { ("[\($0.offset)]", $0.element) }
        default: return []
        }
    }

    var childCount: Int {
        switch self {
        case .object(let m): return m.count
        case .array(let a): return a.count
        default: return 0
        }
    }

    /// What a value box shows: a string without quotes, the rest as written.
    var display: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return n
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .object(let m): return "{ \(m.count) }"
        case .array(let a): return "[ \(a.count) ]"
        }
    }

    /// Reads what was typed into a value box. A string stays text; anything else is read as JSON
    /// (`12`, `true`, `null`) and falls back to text.
    static func typed(_ text: String, wasString: Bool) -> JSONValue {
        if wasString { return .string(text) }
        return JSONValue.parse(text.trimmingCharacters(in: .whitespaces)) ?? .string(text)
    }

    // MARK: Reading

    static func parse(_ text: String) -> JSONValue? {
        // Foundation says whether it is JSON; the reader below only has to keep the order.
        guard let data = text.data(using: .utf8), !data.isEmpty,
              (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else { return nil }
        var reader = Reader(bytes: Array(data))
        return reader.value(depth: 0)
    }

    private struct Reader {
        let bytes: [UInt8]
        var i = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { i = 3 }
        }

        mutating func skip() {
            while i < bytes.count, bytes[i] == 32 || bytes[i] == 9 || bytes[i] == 10 || bytes[i] == 13 || bytes[i] == 44 || bytes[i] == 58 { i += 1 }
        }

        mutating func value(depth: Int) -> JSONValue? {
            skip()
            guard i < bytes.count, depth < 500 else { return nil }
            switch bytes[i] {
            case UInt8(ascii: "{"):
                i += 1
                var members: [Member] = []
                while true {
                    skip()
                    guard i < bytes.count else { return nil }
                    if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(members) }
                    guard let key = string(), let v = value(depth: depth + 1) else { return nil }
                    members.append(Member(key: key, value: v))
                }
            case UInt8(ascii: "["):
                i += 1
                var items: [JSONValue] = []
                while true {
                    skip()
                    guard i < bytes.count else { return nil }
                    if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                    guard let v = value(depth: depth + 1) else { return nil }
                    items.append(v)
                }
            case UInt8(ascii: "\""):
                return string().map(JSONValue.string)
            default:
                let start = i
                while i < bytes.count, ![32, 9, 10, 13, 44, 93, 125].contains(bytes[i]) { i += 1 }
                let word = String(decoding: bytes[start..<i], as: UTF8.self)
                switch word {
                case "true": return .bool(true)
                case "false": return .bool(false)
                case "null": return .null
                default: return .number(word)
                }
            }
        }

        mutating func string() -> String? {
            guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { return nil }
            let start = i
            var escaped = false
            i += 1
            while i < bytes.count, bytes[i] != UInt8(ascii: "\"") {
                if bytes[i] == UInt8(ascii: "\\") { escaped = true; i += 1 }
                i += 1
            }
            guard i < bytes.count else { return nil }
            i += 1
            if !escaped { return String(decoding: bytes[(start + 1)..<(i - 1)], as: UTF8.self) }
            return (try? JSONSerialization.jsonObject(with: Data(bytes[start..<i]), options: [.fragmentsAllowed])) as? String
        }
    }

    // MARK: Writing

    /// Two-space indent, `"key": value`, laid out like `JSONFormat.pretty`.
    var pretty: String {
        var out = ""
        write(into: &out, depth: 0)
        return out
    }

    private func write(into out: inout String, depth: Int) {
        func line(_ d: Int) { out += "\n"; out += String(repeating: " ", count: d * 2) }
        switch self {
        case .object(let m):
            if m.isEmpty { out += "{}"; return }
            out += "{"
            for (i, x) in m.enumerated() {
                if i > 0 { out += "," }
                line(depth + 1)
                Self.quote(x.key, into: &out)
                out += ": "
                x.value.write(into: &out, depth: depth + 1)
            }
            line(depth)
            out += "}"
        case .array(let a):
            if a.isEmpty { out += "[]"; return }
            out += "["
            for (i, x) in a.enumerated() {
                if i > 0 { out += "," }
                line(depth + 1)
                x.write(into: &out, depth: depth + 1)
            }
            line(depth)
            out += "]"
        case .string(let s): Self.quote(s, into: &out)
        case .number(let n): out += n
        case .bool(let b): out += b ? "true" : "false"
        case .null: out += "null"
        }
    }

    private static func quote(_ s: String, into out: inout String) {
        out += "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if c.value < 0x20 { out += String(format: "\\u%04x", c.value) } else { out.unicodeScalars.append(c) }
            }
        }
        out += "\""
    }

    // MARK: Changing (a path is the child number at each level)

    subscript(path: ArraySlice<Int>) -> JSONValue? {
        guard let first = path.first else { return self }
        switch self {
        case .object(let m): return first < m.count ? m[first].value[path.dropFirst()] : nil
        case .array(let a): return first < a.count ? a[first][path.dropFirst()] : nil
        default: return nil
        }
    }

    mutating func update(_ path: ArraySlice<Int>, _ change: (inout JSONValue) -> Void) {
        guard let first = path.first else { change(&self); return }
        switch self {
        case .object(var m) where first < m.count:
            self = .null // let go of the old array so changing it does not copy it
            m[first].value.update(path.dropFirst(), change)
            self = .object(m)
        case .array(var a) where first < a.count:
            self = .null
            a[first].update(path.dropFirst(), change)
            self = .array(a)
        default: break
        }
    }

    mutating func rename(_ path: [Int], to key: String) {
        guard let at = path.last else { return }
        update(path.dropLast()) { parent in
            if case .object(var m) = parent, at < m.count { m[at].key = key; parent = .object(m) }
        }
    }

    mutating func remove(_ path: [Int]) {
        guard let at = path.last else { return }
        update(path.dropLast()) { parent in
            switch parent {
            case .object(var m) where at < m.count: m.remove(at: at); parent = .object(m)
            case .array(var a) where at < a.count: a.remove(at: at); parent = .array(a)
            default: break
            }
        }
    }

    mutating func duplicate(_ path: [Int]) {
        guard let at = path.last else { return }
        update(path.dropLast()) { parent in
            switch parent {
            case .object(var m) where at < m.count:
                var copy = m[at]
                copy.key = Self.freeKey(copy.key, in: m)
                m.insert(copy, at: at + 1)
                parent = .object(m)
            case .array(var a) where at < a.count: a.insert(a[at], at: at + 1); parent = .array(a)
            default: break
            }
        }
    }

    /// A new empty field in an object, or item at the end of an array.
    mutating func append(to path: [Int]) {
        update(path[...]) { node in
            switch node {
            case .object(var m): m.append(Member(key: Self.freeKey("newField", in: m), value: .string(""))); node = .object(m)
            case .array(var a): a.append(a.last.map(Self.blank) ?? .string("")); node = .array(a)
            default: break
            }
        }
    }

    /// The same shape with nothing filled in, for a new array item.
    private static func blank(_ v: JSONValue) -> JSONValue {
        switch v {
        case .object(let m): return .object(m.map { Member(key: $0.key, value: blank($0.value)) })
        case .array: return .array([])
        case .string: return .string("")
        case .number: return .number("0")
        case .bool: return .bool(false)
        case .null: return .null
        }
    }

    private static func freeKey(_ base: String, in members: [Member]) -> String {
        let used = Set(members.map(\.key))
        var key = base
        var n = 2
        while used.contains(key) { key = "\(base)\(n)"; n += 1 }
        return key
    }

    /// `$.items[0].name`, as the modify rules write it.
    func pathString(_ path: [Int]) -> String {
        var node = self
        var out = "$"
        for i in path {
            guard i < node.childCount else { break }
            let child = node.children[i]
            if case .array = node {
                out += child.name
            } else if child.name.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil {
                out += "." + child.name
            } else {
                out += "[\"\(child.name)\"]"
            }
            node = child.value
        }
        return out
    }
}
