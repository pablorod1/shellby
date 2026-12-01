import Foundation

/// Coincidencia difusa por subsecuencia (estilo ⌘P de los editores).
/// Ignora mayúsculas y tildes; premia letras consecutivas, inicios de palabra y prefijos.
public enum FuzzyMatch {
    public static func score(_ query: String, in text: String) -> Int? {
        let q = Array(fold(query).filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let t = Array(fold(text))
        guard q.count <= t.count else { return nil }

        // Probamos cada aparición de la primera letra como inicio y nos quedamos con la mejor.
        var best: Int?
        for start in t.indices where t[start] == q[0] {
            if let s = greedy(q, t, from: start), s > (best ?? Int.min) { best = s }
        }
        return best.map { max($0, 1) }
    }

    private static func greedy(_ q: [Character], _ t: [Character], from start: Int) -> Int? {
        var score = 0
        var qi = 0
        var lastMatch = -2
        var ti = start
        while ti < t.count && qi < q.count {
            if t[ti] == q[qi] {
                var s = 1
                if ti == lastMatch + 1 { s += 7 }                                        // consecutiva
                if ti == 0 || !t[ti - 1].isLetter && !t[ti - 1].isNumber { s += 8 }      // inicio de palabra
                else if t[ti].isUppercase && t[ti - 1].isLowercase { s += 6 }            // camelCase
                score += s
                lastMatch = ti
                qi += 1
            }
            ti += 1
        }
        guard qi == q.count else { return nil }
        if start == 0 { score += 4 }
        // Penaliza textos largos y coincidencias dispersas.
        score -= min(t.count / 8, 10)
        score -= max(0, (lastMatch - start + 1) - q.count)
        return score
    }

    /// Mejor puntuación entre varios campos (título pesa más que el subtítulo).
    public static func best(_ query: String, title: String, detail: String?) -> Int? {
        let a = score(query, in: title).map { $0 * 2 }
        let b = detail.flatMap { score(query, in: $0) }
        switch (a, b) {
        case (nil, nil): return nil
        case let (x?, nil): return x
        case let (nil, y?): return y
        case let (x?, y?): return max(x, y)
        }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }
}
