import Foundation

/// Precios por millón de tokens (API de Anthropic, cacheados 2026-11-03).
/// Es una estimación: con plan Max/Pro no pagas esto, pero sirve para comparar el consumo.
public struct ModelPrice: Equatable {
    public let input: Double
    public let output: Double
    public let cacheRead: Double
    public var cacheWrite5m: Double { input * 1.25 }
    public var cacheWrite1h: Double { input * 2 }

    public init(input: Double, output: Double, cacheRead: Double? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead ?? input * 0.1
    }
}

public enum Pricing {
    /// Orden importante: prefijos más específicos primero.
    static let table: [(prefix: String, price: ModelPrice)] = [
        ("claude-fable-5-2", ModelPrice(input: 8, output: 40, cacheRead: 0.20)),
        ("claude-mythos-5-2", ModelPrice(input: 8, output: 40, cacheRead: 0.20)),
        ("claude-fable-5-1", ModelPrice(input: 10, output: 50)),
        ("claude-mythos-5-1", ModelPrice(input: 10, output: 50)),
        ("claude-fable-5", ModelPrice(input: 10, output: 50)),
        ("claude-opus-5-5", ModelPrice(input: 4, output: 20, cacheRead: 0.20)),
        ("claude-opus-5", ModelPrice(input: 5, output: 25)),
        ("claude-opus-4", ModelPrice(input: 5, output: 25)),
        ("claude-sonnet-5-5", ModelPrice(input: 2, output: 10, cacheRead: 0.10)),
        ("claude-sonnet-5", ModelPrice(input: 2, output: 10)),
        ("claude-sonnet-4", ModelPrice(input: 3, output: 15)),
        ("claude-haiku-5-5", ModelPrice(input: 0.10, output: 0.50)),
        ("claude-haiku-4", ModelPrice(input: 1, output: 5)),
    ]

    public static func price(for model: String) -> ModelPrice? {
        table.first { model.hasPrefix($0.prefix) }?.price
    }

    /// "claude-opus-5-5" → "Opus 5.5"
    public static func displayName(_ model: String) -> String {
        var parts = model.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().filter { $0.count <= 2 && Int($0) != nil }.joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
    }
}

public struct TokenUsage: Equatable, Codable {
    public var input = 0
    public var output = 0
    public var cacheWrite5m = 0
    public var cacheWrite1h = 0
    public var cacheRead = 0
    public var costUSD = 0.0
    public var messages = 0

    public init() {}

    public var totalTokens: Int { input + output + cacheWrite5m + cacheWrite1h + cacheRead }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) {
        lhs.input += rhs.input
        lhs.output += rhs.output
        lhs.cacheWrite5m += rhs.cacheWrite5m
        lhs.cacheWrite1h += rhs.cacheWrite1h
        lhs.cacheRead += rhs.cacheRead
        lhs.costUSD += rhs.costUSD
        lhs.messages += rhs.messages
    }
}
