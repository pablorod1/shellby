import Foundation

/// Valor TOML. Solo cubre el subconjunto que usa `projects.toml`:
/// tablas, arrays de tablas (también anidados), strings, enteros, decimales,
/// booleanos, arrays y tablas en línea.
public enum TOMLValue: Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([TOMLValue])
    case table([String: TOMLValue])

    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var int: Int? { if case .int(let v) = self { return v }; return nil }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var array: [TOMLValue]? { if case .array(let v) = self { return v }; return nil }
    public var table: [String: TOMLValue]? { if case .table(let v) = self { return v }; return nil }

    public subscript(key: String) -> TOMLValue? { table?[key] }
}

public struct TOMLError: Error, CustomStringConvertible {
    public let line: Int
    public let message: String
    public var description: String { "línea \(line): \(message)" }
}

public enum TOML {
    public static func parse(_ text: String) throws -> [String: TOMLValue] {
        var root: [String: TOMLValue] = [:]
        var current: [String] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0

        while i < lines.count {
            let lineNo = i + 1
            var line = stripComment(lines[i]).trimmingCharacters(in: .whitespaces)
            i += 1
            if line.isEmpty { continue }

            if line.hasPrefix("[[") {
                guard line.hasSuffix("]]") else { throw TOMLError(line: lineNo, message: "falta ]]") }
                let path = try parseKeyPath(String(line.dropFirst(2).dropLast(2)), line: lineNo)
                try appendTable(&root, path: path, line: lineNo)
                current = path
                continue
            }
            if line.hasPrefix("[") {
                guard line.hasSuffix("]") else { throw TOMLError(line: lineNo, message: "falta ]") }
                let path = try parseKeyPath(String(line.dropFirst().dropLast()), line: lineNo)
                try ensureTable(&root, path: path, line: lineNo)
                current = path
                continue
            }

            // Arrays que ocupan varias líneas: acumulamos hasta cerrar corchetes.
            while bracketBalance(line) > 0 && i < lines.count {
                line += " " + stripComment(lines[i]).trimmingCharacters(in: .whitespaces)
                i += 1
            }

            guard let eq = indexOfAssignment(line) else {
                throw TOMLError(line: lineNo, message: "se esperaba clave = valor")
            }
            let keyPart = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let valuePart = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            let keyPath = try parseKeyPath(keyPart, line: lineNo)
            var scanner = Scanner(Array(valuePart), line: lineNo)
            let value = try scanner.parseValue()
            scanner.skipSpaces()
            guard scanner.atEnd else { throw TOMLError(line: lineNo, message: "texto sobrante tras el valor") }

            let full = current + keyPath
            try setValue(&root, path: full, value: value, line: lineNo)
        }
        return root
    }

    // MARK: - Árbol

    private static func modify(
        _ table: inout [String: TOMLValue],
        path: ArraySlice<String>,
        line: Int,
        _ body: (inout [String: TOMLValue]) throws -> Void
    ) throws {
        guard let key = path.first else { return try body(&table) }
        let rest = path.dropFirst()
        switch table[key] {
        case nil:
            var sub: [String: TOMLValue] = [:]
            try modify(&sub, path: rest, line: line, body)
            table[key] = .table(sub)
        case .table(var sub):
            table[key] = nil
            try modify(&sub, path: rest, line: line, body)
            table[key] = .table(sub)
        case .array(var arr):
            guard case .table(var last)? = arr.last else {
                throw TOMLError(line: line, message: "\(key) no es una tabla")
            }
            table[key] = nil
            try modify(&last, path: rest, line: line, body)
            arr[arr.count - 1] = .table(last)
            table[key] = .array(arr)
        default:
            throw TOMLError(line: line, message: "\(key) ya tiene un valor")
        }
    }

    private static func ensureTable(_ root: inout [String: TOMLValue], path: [String], line: Int) throws {
        try modify(&root, path: path[...], line: line) { _ in }
    }

    private static func appendTable(_ root: inout [String: TOMLValue], path: [String], line: Int) throws {
        guard let last = path.last else { throw TOMLError(line: line, message: "tabla vacía") }
        try modify(&root, path: path.dropLast(), line: line) { parent in
            switch parent[last] {
            case nil: parent[last] = .array([.table([:])])
            case .array(var arr):
                arr.append(.table([:]))
                parent[last] = .array(arr)
            default: throw TOMLError(line: line, message: "\(last) no es un array de tablas")
            }
        }
    }

    private static func setValue(_ root: inout [String: TOMLValue], path: [String], value: TOMLValue, line: Int) throws {
        guard let last = path.last else { return }
        try modify(&root, path: path.dropLast(), line: line) { parent in
            if parent[last] != nil { throw TOMLError(line: line, message: "clave duplicada \(last)") }
            parent[last] = value
        }
    }

    // MARK: - Léxico

    static func stripComment(_ line: String) -> String {
        var inBasic = false, inLiteral = false, escaped = false
        for (idx, ch) in zip(line.indices, line) {
            if escaped { escaped = false; continue }
            if inBasic && ch == "\\" { escaped = true; continue }
            if ch == "\"" && !inLiteral { inBasic.toggle() }
            else if ch == "'" && !inBasic { inLiteral.toggle() }
            else if ch == "#" && !inBasic && !inLiteral { return String(line[..<idx]) }
        }
        return line
    }

    private static func bracketBalance(_ line: String) -> Int {
        var depth = 0, inBasic = false, inLiteral = false, escaped = false
        for ch in line {
            if escaped { escaped = false; continue }
            if inBasic && ch == "\\" { escaped = true; continue }
            switch ch {
            case "\"" where !inLiteral: inBasic.toggle()
            case "'" where !inBasic: inLiteral.toggle()
            case "[" where !inBasic && !inLiteral: depth += 1
            case "]" where !inBasic && !inLiteral: depth -= 1
            default: break
            }
        }
        return depth
    }

    private static func indexOfAssignment(_ line: String) -> String.Index? {
        var inBasic = false, inLiteral = false
        for idx in line.indices {
            let ch = line[idx]
            if ch == "\"" && !inLiteral { inBasic.toggle() }
            else if ch == "'" && !inBasic { inLiteral.toggle() }
            else if ch == "=" && !inBasic && !inLiteral { return idx }
        }
        return nil
    }

    static func parseKeyPath(_ raw: String, line: Int) throws -> [String] {
        var keys: [String] = []
        var scanner = Scanner(Array(raw), line: line)
        while true {
            scanner.skipSpaces()
            keys.append(try scanner.parseKey())
            scanner.skipSpaces()
            if scanner.atEnd { break }
            guard scanner.peek == "." else { throw TOMLError(line: line, message: "clave no válida: \(raw)") }
            scanner.advance()
        }
        return keys
    }

    struct Scanner {
        let chars: [Character]
        var pos = 0
        let line: Int

        init(_ chars: [Character], line: Int) { self.chars = chars; self.line = line }

        var atEnd: Bool { pos >= chars.count }
        var peek: Character? { atEnd ? nil : chars[pos] }
        mutating func advance() { pos += 1 }
        mutating func skipSpaces() { while let c = peek, c == " " || c == "\t" { advance() } }

        func fail(_ msg: String) -> TOMLError { TOMLError(line: line, message: msg) }

        mutating func parseKey() throws -> String {
            switch peek {
            case "\"": return try parseBasicString()
            case "'": return try parseLiteralString()
            default:
                var out = ""
                while let c = peek, c.isLetter || c.isNumber || c == "_" || c == "-" { out.append(c); advance() }
                if out.isEmpty { throw fail("clave vacía") }
                return out
            }
        }

        mutating func parseValue() throws -> TOMLValue {
            skipSpaces()
            guard let c = peek else { throw fail("falta el valor") }
            switch c {
            case "\"": return .string(try parseBasicString())
            case "'": return .string(try parseLiteralString())
            case "[": return try parseArray()
            case "{": return try parseInlineTable()
            case "t", "f": return try parseBool()
            default: return try parseNumber()
            }
        }

        mutating func parseBasicString() throws -> String {
            advance()
            var out = ""
            while let c = peek {
                advance()
                if c == "\"" { return out }
                if c == "\\" {
                    guard let e = peek else { break }
                    advance()
                    switch e {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    default: out.append("\\"); out.append(e)
                    }
                } else {
                    out.append(c)
                }
            }
            throw fail("string sin cerrar")
        }

        mutating func parseLiteralString() throws -> String {
            advance()
            var out = ""
            while let c = peek {
                advance()
                if c == "'" { return out }
                out.append(c)
            }
            throw fail("string sin cerrar")
        }

        mutating func parseArray() throws -> TOMLValue {
            advance()
            var items: [TOMLValue] = []
            while true {
                skipSpaces()
                if peek == "]" { advance(); return .array(items) }
                items.append(try parseValue())
                skipSpaces()
                if peek == "," { advance(); continue }
                if peek == "]" { advance(); return .array(items) }
                throw fail("array mal formado")
            }
        }

        mutating func parseInlineTable() throws -> TOMLValue {
            advance()
            var table: [String: TOMLValue] = [:]
            while true {
                skipSpaces()
                if peek == "}" { advance(); return .table(table) }
                let key = try parseKey()
                skipSpaces()
                guard peek == "=" else { throw fail("se esperaba = en tabla en línea") }
                advance()
                table[key] = try parseValue()
                skipSpaces()
                if peek == "," { advance(); continue }
                if peek == "}" { advance(); return .table(table) }
                throw fail("tabla en línea mal formada")
            }
        }

        mutating func parseBool() throws -> TOMLValue {
            let rest = String(chars[pos...])
            if rest.hasPrefix("true") { pos += 4; return .bool(true) }
            if rest.hasPrefix("false") { pos += 5; return .bool(false) }
            throw fail("valor no válido")
        }

        mutating func parseNumber() throws -> TOMLValue {
            var raw = ""
            while let c = peek, c.isNumber || "+-._eE".contains(c) { raw.append(c); advance() }
            let clean = raw.replacingOccurrences(of: "_", with: "")
            if let i = Int(clean) { return .int(i) }
            if let d = Double(clean) { return .double(d) }
            throw fail("valor no válido: \(raw)")
        }
    }
}
