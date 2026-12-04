import Foundation

/// O que uma sessão em andamento está fazendo agora. Ordem = quanto mais "ativa".
enum AgentPhase: String, Comparable {
    case idle, thinking, tool
    private var rank: Int { switch self { case .idle: return 0; case .thinking: return 1; case .tool: return 2 } }
    static func < (a: AgentPhase, b: AgentPhase) -> Bool { a.rank < b.rank }
}

enum AgentStatus: String {
    case working, waitingApproval = "waiting", done, error
}

struct AgentSession: Identifiable, Equatable {
    let id: String
    var tool = "Claude Code"
    var project: String
    var cwd = ""
    var status: AgentStatus
    var toolName = ""            // "Bash", "Edit"…
    var command = ""             // comando ou arquivo em uso
    var message = ""             // texto livre: fim de tarefa, erro
    var manual = false           // exige resposta no terminal (ex.: pergunta do Claude); sem aprovar/negar
    var transcript = ""          // arquivo da conversa (fonte da visão "conversa no notch")
    var termApp = ""             // bundle id do app de terminal onde a sessão roda
    var orcaHandle = ""          // aba exata no Orca, quando for o terminal
    var pid: Int32 = 0           // processo do Claude Code; 0 = desconhecido. Enquanto vivo, a sessão fica na lista
    var unseen = false           // concluiu sem você ver (definido pelo app, não vem dos eventos)
    var idleHidden = false       // concluída e parada: fora da pílula fechada, mas ainda na lista ao passar o mouse (definido pelo app)
    var preview: ApprovalPreview?   // o que o Edit/Write vai gravar, enquanto o pedido está aberto
    var todo: TodoProgress?         // andamento da lista de tarefas do Claude (TodoWrite)
    var phase: AgentPhase = .idle   // pensando / rodando ferramenta / parada (só vale com status == .working)
    var startedAt: Date
    var askedAt: Date?           // quando entrou na fila de aprovação (a fila é FIFO)
    var updatedAt: Date
    var interactionAt: Date?     // última interação de verdade (você mandou mensagem, o turno terminou, você respondeu um pedido); evento de ferramenta não conta
    /// Para ordenar: a última interação; sem ela, o último evento.
    var lastInteraction: Date { interactionAt ?? updatedAt }

    /// Concluída e ainda não vista: ganha destaque verde na lista e entra no selo da pílula fechada.
    var isUnseenDone: Bool { status == .done && unseen }

    /// Com um pedido de permissão aberto, o terminal está num diálogo: teclas enviadas o responderiam.
    /// Por isso o campo de texto fica desligado nesse estado.
    var canTypeNow: Bool { status != .waitingApproval }

    var detail: String {
        if !toolName.isEmpty { return command.isEmpty ? toolName : "\(toolName): \(command)" }
        return message.isEmpty ? command : message
    }
}

/// Uso do limite da conta, 0...1 (janela de 5h e semanal).
struct UsageInfo: Equatable {
    var fiveHour: Double
    var fiveHourResetsAt: Date?
    var sevenDay: Double?
    var sevenDayResetsAt: Date?
    var receivedAt: Date?          // quando o dado chegou (o evento traz); sem isto não há como saber que ele ficou velho

    /// O percentual só vale até o horário de reinício: depois disso a janela recomeça do zero (o próprio Claude Code
    /// descarta uma janela vencida). Sem isto o notch mostraria para sempre o último valor recebido.
    func effectiveFiveHour(now: Date = .now) -> Double {
        if let r = fiveHourResetsAt, r <= now { return 0 }
        return fiveHour
    }

    /// Quando ainda vale, o horário de reinício da janela; depois de vencido não há como saber (só na próxima atividade).
    func upcomingFiveHourReset(now: Date = .now) -> Date? {
        guard let r = fiveHourResetsAt, r > now else { return nil }
        return r
    }

    /// Semana: vencida (ou sem dado) não mostra nada, em vez de um número velho.
    func effectiveSevenDay(now: Date = .now) -> Double? {
        guard let v = sevenDay else { return nil }
        if let r = sevenDayResetsAt, r <= now { return nil }
        return v
    }

    func upcomingSevenDayReset(now: Date = .now) -> Date? {
        guard let r = sevenDayResetsAt, r > now else { return nil }
        return r
    }
}

enum SessionEvent {
    case upsert(AgentSession)
    case remove(id: String)
    case usage(UsageInfo)
}

enum AlertKind { case approval, done, tokens, error }

/// Porta: qualquer fonte de sessões (mock, hooks do Claude Code, Codex...) implementa isto.
protocol SessionProvider: AnyObject {
    func start(onEvent: @escaping @MainActor (SessionEvent) -> Void)
    func respond(sessionID: String, approve: Bool)
}

/// Textos do tempo até o reinício de um limite.
enum ResetFormat {
    /// Curto, para o rótulo ao lado da barra: "2h55", "12h30", "2d 4h", "35min".
    static func short(_ interval: TimeInterval) -> String {
        let m = max(Int(interval / 60), 1)
        if m >= 24 * 60 { return "\(m / 1440)d \((m % 1440) / 60)h" }
        if m >= 60 { return "\(m / 60)h" + String(format: "%02d", m % 60) }
        return "\(m)min"
    }

    /// Para o balão: "às 17:27" quando é hoje, "qua, 03:00" nos outros dias.
    static func moment(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) { f.dateFormat = "'às' HH:mm" }
        else {
            f.dateFormat = "EEE, HH:mm"
            return f.string(from: date).replacingOccurrences(of: ".", with: "")
        }
        return f.string(from: date)
    }
}

/// O `orcaHandle` só vale para sessões que rodam DENTRO do Orca. Um terminal comum pode herdar a variável de outro shell
/// (por exemplo, quando o app foi aberto a partir de um terminal do Orca) e apontar para a aba de OUTRA sessão: mensagens
/// digitadas no notch iriam parar lá.
enum OrcaRoute {
    static let bundleID = "com.stablyai.orca"
    static func handle(_ raw: String, termApp: String) -> String { termApp.isEmpty || termApp == bundleID ? raw : "" }
}
