import Foundation

/// Preferências descartáveis para testes, só em memória. Uma suíte de verdade (`UserDefaults(suiteName:)`) vira um .plist
/// em ~/Library/Preferences que o cfprefsd grava de forma assíncrona e de novo ao fim do processo: apagar os arquivos
/// durante a rodada não adianta, eles voltam. Aqui nenhuma escrita chega ao disco.
/// Só implementa o que o código e os testes usam; se algo novo for usado, acrescente aqui (senão cai no disco).
final class InMemoryDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var store: [String: Any] = [:]

    override init?(suiteName suitename: String?) { super.init(suiteName: suitename) }
    convenience init() { self.init(suiteName: "filchr.inmemory.\(UUID().uuidString)")! }

    private func get(_ key: String) -> Any? { lock.lock(); defer { lock.unlock() }; return store[key] }
    private func put(_ value: Any?, _ key: String) { lock.lock(); defer { lock.unlock() }; store[key] = value }

    override func object(forKey key: String) -> Any? { get(key) }
    override func set(_ value: Any?, forKey key: String) { put(value, key) }
    override func set(_ value: Bool, forKey key: String) { put(value, key) }
    override func set(_ value: Int, forKey key: String) { put(value, key) }
    override func set(_ value: Double, forKey key: String) { put(value, key) }
    override func removeObject(forKey key: String) { put(nil, key) }
    override func string(forKey key: String) -> String? { get(key) as? String }
    override func data(forKey key: String) -> Data? { get(key) as? Data }
    override func array(forKey key: String) -> [Any]? { get(key) as? [Any] }
    override func dictionary(forKey key: String) -> [String: Any]? { get(key) as? [String: Any] }
    override func bool(forKey key: String) -> Bool { (get(key) as? Bool) ?? false }
    override func integer(forKey key: String) -> Int { (get(key) as? Int) ?? 0 }
    override func double(forKey key: String) -> Double { (get(key) as? Double) ?? 0 }
    override func removePersistentDomain(forName domainName: String) { lock.lock(); store = [:]; lock.unlock() }
    override func dictionaryRepresentation() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return store }
}

enum ScratchDefaults {
    /// O nome só documenta o uso; cada chamada devolve um armazenamento novo e vazio.
    static func make(_ name: String) -> UserDefaults { InMemoryDefaults() }
}
