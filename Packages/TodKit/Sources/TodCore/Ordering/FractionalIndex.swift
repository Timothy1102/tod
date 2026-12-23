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

extension FractionalIndex {
    /// New keys for a displayed list after some items moved, as `index → key` for the items that need one.
    ///
    /// `keys` is the list in its new order and `moved` the positions of the items that were dragged.
    /// Moved items always get a key between their new neighbours. An unmoved item keeps its key unless it
    /// is out of order with the item before it (lists sorted by something else first, such as overdue
    /// todos at the top of Today, or equal keys made on two devices), so usually one file changes.
    public static func rekey(_ keys: [String], moved: Set<Int>) -> [Int: String] {
        var out: [Int: String] = [:]
        var prev: String?
        for i in keys.indices {
            let fine = !moved.contains(i) && prev.map { $0 < keys[i] } ?? true
            if fine {
                prev = keys[i]
                continue
            }
            // The next unmoved key above `prev`, as the upper bound.
            let upper = keys.indices.dropFirst(i + 1).first { j in
                !moved.contains(j) && prev.map { $0 < keys[j] } ?? true
            }.map { keys[$0] }
            let key = between(prev, upper)
            out[i] = key
            prev = key
        }
        return out
    }

    /// `items` after moving the elements at `offsets` to before `destination` (as `List.onMove` reports it).
    /// Returns the new order and the new positions of the moved elements.
    public static func move<T>(_ items: [T], fromOffsets offsets: IndexSet, toOffset destination: Int) -> (items: [T], moved: Set<Int>) {
        let moving = offsets.map { items[$0] }
        var rest: [T] = []
        var insertAt = 0
        for (i, item) in items.enumerated() where !offsets.contains(i) {
            if i < destination { insertAt += 1 }
            rest.append(item)
        }
        rest.insert(contentsOf: moving, at: insertAt)
        return (rest, Set(insertAt..<(insertAt + moving.count)))
    }
}
