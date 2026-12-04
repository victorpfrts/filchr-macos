import Foundation

/// Andamento da lista de tarefas do Claude (ferramenta TodoWrite): "3/7" e o que está sendo feito agora.
struct TodoProgress: Equatable {
    var done: Int
    var total: Int
    var current: String            // a tarefa em andamento (forma "fazendo…" quando existe); vazia se nenhuma

    var isComplete: Bool { total > 0 && done >= total }
    var label: String { "\(done)/\(total)" }
    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    /// nil = a lista veio vazia ou sem o formato esperado (não zera o andamento que já tínhamos).
    static func parse(_ input: [String: Any]) -> TodoProgress? {
        guard let items = input["todos"] as? [[String: Any]], !items.isEmpty else { return nil }
        let done = items.filter { ($0["status"] as? String) == "completed" }.count
        let doing = items.first { ($0["status"] as? String) == "in_progress" }
        let text = (doing?["activeForm"] as? String) ?? (doing?["content"] as? String) ?? ""
        return TodoProgress(done: done, total: items.count, current: String(text.prefix(80)))
    }

    var json: [String: Any] { ["done": done, "total": total, "current": current] }

    init(done: Int, total: Int, current: String) { self.done = done; self.total = total; self.current = current }
    init?(json: [String: Any]?) {
        guard let j = json, let d = j["done"] as? Int, let t = j["total"] as? Int, t > 0 else { return nil }
        self.init(done: min(d, t), total: t, current: j["current"] as? String ?? "")
    }
}
