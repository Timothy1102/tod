import Foundation

/// String keys that sort lexicographically and always leave room in between,
/// so moving one item in a manual order rewrites only that item's file.
///
/// Keys use base-62 digits in ASCII order and never end in "0".
public enum FractionalIndex {
    static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    static let base = digits.count

    public static let first = "V"

    /// A key strictly between `a` and `b`. `nil` means "no bound on that side".
    /// Precondition: `a < b` when both are given.
    public static func between(_ a: String?, _ b: String?) -> String {
        let lower = a ?? ""
        if let b { precondition(lower < b, "FractionalIndex.between: \(lower) is not < \(b)") }
        return midpoint(Array(lower), b.map(Array.init))
    }

    public static func after(_ a: String) -> String { between(a, nil) }
    public static func before(_ b: String) -> String { between(nil, b) }

    /// `n` evenly spread keys, for initial ordering of a list.
    public static func sequence(_ n: Int) -> [String] {
        var keys: [String] = []
        var last: String?
        for _ in 0..<n {
            let k = last.map(after) ?? first
            keys.append(k)
            last = k
        }
        return keys
    }

    private static func value(_ c: Character) -> Int { digits.firstIndex(of: c) ?? 0 }

    private static func midpoint(_ a: [Character], _ b: [Character]?) -> String {
        if let b {
            var n = 0
            while n < b.count, (n < a.count ? a[n] : "0") == b[n] { n += 1 }
            if n > 0 {
                let rest = midpoint(Array(a.dropFirst(min(n, a.count))), Array(b.dropFirst(n)))
                return String(b.prefix(n)) + rest
            }
        }
        let da = a.first.map(value) ?? 0
        let db = b.flatMap { $0.first.map(value) } ?? base
        if db - da > 1 {
            return String(digits[(da + db + 1) / 2])
        }
        if let b, b.count > 1 {
            return String(b[0])
        }
        return String(digits[da]) + midpoint(Array(a.dropFirst()), nil)
    }
}
