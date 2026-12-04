import Foundation
import ServiceManagement

/// O estado do "abrir ao iniciar a sessão". A fonte da verdade é o macOS (o usuário pode desligar em Ajustes do Sistema), e não uma preferência nossa.
protocol LoginItemService {
    var isEnabled: Bool { get }
    var needsApproval: Bool { get }
    func register() throws
    func unregister() throws
}

struct SystemLoginItem: LoginItemService {
    private var service: SMAppService { .mainApp }
    var isEnabled: Bool { service.status == .enabled }
    var needsApproval: Bool { service.status == .requiresApproval }
    func register() throws { try service.register() }
    func unregister() throws { try service.unregister() }
}

/// Liga uma vez na primeira execução (flag em `defaults`) e depois respeita a escolha do usuário. Só vale para o .app: o binário solto não tem como se registrar.
struct LoginItemSetup {
    static let flagKey = "filchr.loginItem.autoEnabled"
    let service: LoginItemService
    let defaults: UserDefaults
    let log: AppLog
    var isBundledApp: Bool = Bundle.main.bundlePath.hasSuffix(".app")

    func enableOnFirstRun() {
        guard isBundledApp, !defaults.bool(forKey: Self.flagKey) else { return }
        defaults.set(true, forKey: Self.flagKey)
        set(true)
    }

    @discardableResult
    func set(_ on: Bool) -> Bool {
        do { on ? try service.register() : try service.unregister(); log.info("abrir ao iniciar a sessão: \(on ? "ligado" : "desligado")") }
        catch { log.error("não consegui \(on ? "ligar" : "desligar") o abrir ao iniciar: \(error.localizedDescription)") }
        return service.isEnabled
    }
}
