import Foundation

/// Diferença linha a linha entre dois textos (o do disco e o seu, no conflito), no mesmo formato do diff do git. Puro.
enum TextDiff {
    static let maxLines = 20_000

    /// nil = algum dos textos tem linhas demais para comparar aqui.
    static func fileDiff(old: String, new: String, path: String, context: Int = 3) -> FileDiff? {
        let a = lines(old), b = lines(new)
        guard a.count <= maxLines, b.count <= maxLines else { return nil }
        let d = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in d {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var all: [DiffLine] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) { all.append(DiffLine(kind: .removed, oldNumber: i + 1, newNumber: nil, text: a[i])); i += 1 }
            else if j < b.count, inserted.contains(j) { all.append(DiffLine(kind: .added, oldNumber: nil, newNumber: j + 1, text: b[j])); j += 1 }
            else if i < a.count, j < b.count { all.append(DiffLine(kind: .context, oldNumber: i + 1, newNumber: j + 1, text: a[i])); i += 1; j += 1 }
            else { break }
        }
        var file = FileDiff(path: path)
        file.added = all.filter { $0.kind == .added }.count
        file.removed = all.filter { $0.kind == .removed }.count
        // Blocos: cada mudança com `context` linhas em volta; blocos que se tocam viram um só.
        let changed = all.indices.filter { all[$0].kind != .context }
        guard !changed.isEmpty else { return file }
        var ranges: [ClosedRange<Int>] = []
        for idx in changed {
            let r = max(0, idx - context)...min(all.count - 1, idx + context)
            if let last = ranges.last, r.lowerBound <= last.upperBound + 1 { ranges[ranges.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound) }
            else { ranges.append(r) }
        }
        for r in ranges {
            let slice = Array(all[r])
            let oldStart = slice.compactMap(\.oldNumber).first ?? 0, newStart = slice.compactMap(\.newNumber).first ?? 0
            let oldCount = slice.filter { $0.kind != .added }.count, newCount = slice.filter { $0.kind != .removed }.count
            file.hunks.append(DiffHunk(header: "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@", lines: slice))
        }
        return file
    }

    /// As linhas do texto; a quebra final não conta como uma linha vazia.
    private static func lines(_ s: String) -> [String] {
        var l = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if l.last == "" { l.removeLast() }
        return l
    }
}
