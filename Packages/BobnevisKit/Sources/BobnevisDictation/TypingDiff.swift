import Foundation

/// The edit needed to turn what was already typed into the new target text:
/// press backspace `deleteCount` times, then type `insert`.
public struct TypingEdit: Equatable, Sendable {
    public var deleteCount: Int
    public var insert: String

    public var isEmpty: Bool { deleteCount == 0 && insert.isEmpty }

    public init(deleteCount: Int, insert: String) {
        self.deleteCount = deleteCount
        self.insert = insert
    }

    /// Minimal backspace+retype edit, keeping the longest common prefix.
    /// Works on Unicode scalars, because one backspace in macOS text views
    /// removes one scalar for Persian text (letters, ZWNJ and marks alike).
    public static func between(typed: String, target: String) -> TypingEdit {
        let a = Array(typed.unicodeScalars)
        let b = Array(target.unicodeScalars)
        var common = 0
        while common < a.count, common < b.count, a[common] == b[common] {
            common += 1
        }
        var insert = String.UnicodeScalarView()
        insert.append(contentsOf: b[common...])
        return TypingEdit(deleteCount: a.count - common, insert: String(insert))
    }
}
