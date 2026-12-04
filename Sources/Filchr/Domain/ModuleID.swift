import Foundation

/// Identificador estável de um módulo (também é a chave gravada nos Ajustes).
struct ModuleID: Hashable, RawRepresentable, ExpressibleByStringLiteral, Codable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(stringLiteral value: String) { rawValue = value }

    static let agents: ModuleID = "agents"
    static let music: ModuleID = "music"
    static let notes: ModuleID = "notes"
    static let calendar: ModuleID = "calendar"
    static let ci: ModuleID = "ci"
    static let projects: ModuleID = "projects"
}
