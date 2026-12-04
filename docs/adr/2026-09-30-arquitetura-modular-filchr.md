> Cópia oficial, versionada com o código. Há uma cópia de estudo em `~/Documents/Arquitetura/adrs/` (não editar lá).

# ADR: Arquitetura modular do Filchr (casca + módulos)

Data: 2026-09-30 · Status: proposta (aguardando OK do dono) · Projeto: `~/Documents/Development/Filchr`

## Contexto

O Filchr (antes AgentNotch) é uma pílula no notch do MacBook, hoje com duas integrações: Claude Code (sessões, aprovação, conversa, uso) e Spotify (música, letra). Cerca de 5.300 linhas de Swift, 284 testes. Roda local, sem `.app` assinado (sem conta Apple Developer por ora; desenvolvimento e validação no MacBook do dono).

Visão do dono: o produto cresce juntando integrações, cada uma um módulo ("carta"). Próximos itens, na prioridade dele:
1. Bloco de notas temporário, conectado ao Claude (o Claude também escreve nas notas).
2. Mac sem notch (e, no futuro, outros dispositivos).
3. Calendário e lembretes (criados pelo Claude ou pelo bloco de notas).
4. Codex e Gemini CLI.
5. GitHub e CI.
Descartado: espelho da câmera.

Restrições: um desenvolvedor, sem conta paga, modelo de negócio ainda aberto (grátis + Pro por módulo), ninguém pode perder os dados nem os hooks já instalados.

### O que já existe no código (lido antes de opinar)

- **Portas e adaptadores já presentes:** `SessionProvider` (fonte de sessões de agentes: mock, arquivo de eventos) e `MusicProvider` (Spotify). `AgentSession` já tem o campo `tool = "Claude Code"`, e o comentário do protocolo cita Codex.
- **O acoplamento está na casca, não nos adaptadores:**
  - `NotchRoot`, `NotchView` e `NotchPanelController` recebem `SessionStore` e `MusicStore` direto no construtor. Cada módulo novo seria mais um argumento em três lugares.
  - `ViewMode { claude, mesclado, spotify }` fixa as abas no código, e `MusicStore` é dono dessa escolha.
  - `SessionStore` conhece a música (`musicPill`), e `PillMode` mistura estados da casca com estados do Claude.
- **Mac sem notch já tem um começo:** `NotchMetrics.fallback` desenha uma barra no topo e a esconde sem sessões. Falta transformar isso em modo de primeira classe.
- **Padrão de comunicação entre processos já existe:** hooks do Claude acrescentam linhas em `~/.filchr/events.jsonl` (app lê); o app grava em `~/.filchr/inbox/<pid>.jsonl` (servidor MCP do canal lê). Só falta o sentido servidor MCP → app para o Claude escrever notas e lembretes.

## Opções

**A. Incremental, sem estrutura nova.** Cada novidade vira mais um store passado ao `NotchRoot`.
- Prós: sem refatoração, rápido nas duas próximas funções.
- Contras: o construtor e o `ViewMode` crescem a cada módulo; as regras de prioridade ficam espalhadas; vender módulos separados (Pro) exige `if` por todo lado.
- Faz sentido se o produto fosse ficar com 2 ou 3 integrações. Não é o caso.

**B. Casca + módulos no mesmo processo (recomendada).** Um protocolo `NotchModule` e um registro. A casca cuida da janela, do hover, dos estados da pílula, das abas e da arbitragem de prioridade. Cada módulo (Agentes, Música, Notas, Calendário, GitHub) entrega: um resumo para as asas da pílula fechada, um alerta com prioridade, a tela da pílula aberta e uma página de Ajustes.
- Prós: adicionar um módulo é criar um tipo e registrá-lo; ligar, desligar e licenciar por módulo; teste de cada módulo isolado; combina com o Pro.
- Contras: exige refatorar o que existe antes de crescer (custo de uma ou duas semanas de trabalho solto) e desenhar bem o contrato.

**C. Plugins externos em tempo de execução** (bundles dinâmicos ou processos separados por XPC).
- Prós: terceiros poderiam criar módulos; isolamento de falhas.
- Contras: assinatura e *library validation* do macOS complicam muito sem conta paga; superfície de segurança grande; é custo alto para um benefício que ninguém pediu.
- Faz sentido só se houver um ecossistema. Deixo como evolução futura: o contrato da opção B já nasce como dados simples para permitir isso depois.

## Decisão

**Opção B**, feita por *strangler fig*: a casca nova convive com a antiga, e Claude e Música migram para módulos um de cada vez, com a suíte de testes verde a cada passo.

### Desenho

```
                    ┌──────────────────────────── Casca (Shell) ───────────────────────────┐
                    │ Janela do notch / pílula flutuante (sem notch)  ·  hover e estados    │
                    │ Faixa de abas dos módulos  ·  Arbitragem de alertas por prioridade    │
                    │ Ajustes (uma página por módulo)  ·  Licença → quais módulos ligam    │
                    └───────▲───────────▲──────────────▲────────────▲───────────▲──────────┘
                            │           │              │            │           │   contrato NotchModule
                    ┌───────┴──┐  ┌─────┴────┐  ┌──────┴─────┐ ┌────┴─────┐ ┌───┴──────┐
                    │ Agentes  │  │ Música   │  │ Notas      │ │Calendário│ │ GitHub/CI│
                    │ Claude   │  │ Spotify  │  │ (+Claude)  │ │Lembretes │ │          │
                    │ Codex    │  │ (Apple   │  └─────┬──────┘ └────┬─────┘ └──────────┘
                    │ Gemini   │  │  Music)  │        │             │
                    └────┬─────┘  └──────────┘        └──────┬──────┘
                         │ SessionProvider                    │  Capacidades (mediador)
                         ▼                                    ▼
              hooks / eventos de cada agente        MessageSink("enviar ao Claude"), ReminderSink,
                                                    NoteStore  ← chamadas do servidor MCP
```

**Contrato do módulo (rascunho):**
- `id`, `title`, `icon`, `isEnabled`, `availability` (disponível, falta permissão, desligado).
- `glance`: o que mostra nas asas da pílula fechada (ícone, contagem, texto curto).
- `alert`: um aviso opcional com prioridade (aprovação do agente > concluído > próxima reunião em 5 min > música).
- `makeExpandedView()`: a tela dentro da pílula aberta.
- `settingsPage`: a página nos Ajustes.

**Comunicação entre módulos:** nenhum módulo importa outro. Eles pedem *capacidades* a um mediador (por exemplo, "enviar texto a uma sessão do Claude" ou "criar lembrete"). Assim, Notas e Calendário não conhecem o Claude, e o Claude pode trocar de implementação.

**Claude escrevendo notas e lembretes:** o servidor MCP (`Filchr channel`) é outro processo e hoje só recebe. Ele ganha ferramentas (`criar_nota`, `criar_lembrete`, `listar_eventos`) que acrescentam pedidos em `~/.filchr/requests.jsonl`, no mesmo padrão dos eventos de hook. O app lê, executa e responde em `~/.filchr/responses/<id>`. Cada pedido tem um id, então repetir é seguro (idempotência). Ações que criam ou alteram algo pedem confirmação no notch.

**Dados:** notas em `~/.filchr/notes/` (um arquivo por nota, texto simples, com data de criação e de expiração). Política de retenção (decidida em 2026-09-30): prazo padrão único nos Ajustes (7 dias); "Fixar" é o único jeito de não expirar; o prazo de uma nota específica fica no menu ⋯; nota expirada vai para "Apagadas recentemente" por 7 dias (exclusão em duas etapas) e mostra um selo discreto quando falta menos de 24 h. Agenda e lembretes ficam no próprio macOS (EventKit), sem cópia nossa.

**Mac sem notch:** a casca decide entre `NotchHost` (encaixado no notch) e `FloatingHost` (pílula flutuante no topo, com atalho para abrir). Os módulos não sabem qual está em uso. Isso também é a porta para outros dispositivos no futuro (uma nova camada de apresentação).

## Checklist

- **Fronteiras e acoplamento:** sim. Casca separada de módulos; mediador no lugar de dependência direta.
- **Dados e consistência:** sim. Um único escritor (o app); pedidos do MCP entram por fila em arquivo, com id.
- **Falhas, retry e idempotência:** sim. Pedido repetido não duplica; app fechado deixa o pedido na fila.
- **Segurança e segredos:** sim. Ferramentas do MCP só criam e leem; confirmação para criar ou apagar; tokens futuros (GitHub) no Keychain; notas ficam em texto no disco (avisar o usuário).
- **Observabilidade:** sim, simples. Um log por módulo em `~/.filchr/logs/`.
- **Testabilidade:** sim. Cada módulo testado sem a casca; a casca testada com módulos falsos.
- **Migração e rollback:** sim. *Strangler fig* em passos; a compatibilidade com o nome antigo já está isolada em `Legacy.swift`.
- **Escala e desempenho / custo:** pouco relevante agora. Cuidar de não consultar o calendário e o GitHub em excesso (tempo mínimo entre consultas).
- **Evolução futura:** sim. O contrato pode virar plugin externo (opção C) e a casca pode ganhar novos hosts.

## Consequências

- Adicionar módulo passa a custar um tipo e um registro, em vez de mexer em três arquivos de interface.
- Há um custo inicial de refatoração antes de qualquer função nova, e um risco de regressão visual (animações da pílula).
- O produto Pro fica simples de expressar: a licença diz quais módulos ligam.
- O servidor MCP deixa de ser só um canal de entrada, e passa a ser uma interface de ação, que precisa de cuidado com permissões.

## Riscos

1. **Refatorar a casca quebra a animação da pílula.** Mitigação: manter os testes de snapshot e migrar um módulo por vez, validando no MacBook.
2. **Contrato do módulo desenhado cedo demais.** Mitigação: desenhá-lo a partir de dois casos reais (Agentes e Música) e só então Notas.
3. **Ferramentas do MCP fazendo ações indesejadas.** Mitigação: confirmação no notch e lista fechada de ferramentas.
4. **Permissões do macOS (calendário, lembretes) exigem `.app` com Info.plist.** Mitigação: empacotamento local com certificado próprio (sem conta paga) antes do módulo de Calendário.
5. **Codex e Gemini exigem acesso pago ou chave para validar.** Mitigação: desenvolver contra eventos gravados e validar depois.

## Plano de ação

**Fase 0 · Desenho e arquitetura (agora)**
- Esta ADR. Maquetes HTML do que muda no desenho: faixa de módulos, bloco de notas, calendário, modo sem notch.
- Entregável: ADR aprovada e maquetes escolhidas. *Pronto quando* o dono aprovar o contrato e as telas.

**Fase 1 · Fundação (casca + módulos)**
- Criar `NotchModule` e o registro. Migrar Música primeiro (menor), depois Agentes. Trocar `ViewMode` por abas geradas dos módulos.
- *Pronto quando* o app se comporta igual ao de hoje, os 284 testes passam e nada mudou visualmente.

**Fase 2 · Bloco de notas + Claude**
- Módulo Notas (criar, expirar, fixar, atalho global, colar). Ferramentas no MCP e fila de pedidos. Enviar nota para uma sessão do Claude.
- *Pronto quando* uma nota criada pelo Claude aparece no notch e uma nota pode ser enviada a uma sessão.

**Fase 3 · Mac sem notch**
- `FloatingHost` e atalho global. Validar com monitor externo.
- *Pronto quando* o app é utilizável sem notch.

**Fase 4 · Empacotamento local**
- Script que monta o `.app` com certificado de assinatura próprio, só para uso no MacBook (mantém as permissões entre builds).

**Fase 5 · Calendário e lembretes**
- EventKit; próxima reunião e link; criar lembretes pelo bloco de notas e pelo Claude.

**Fase 6 · Codex e Gemini**
- Adaptadores de sessão (o Codex tem hooks de aprovação). Antes de implementar, pesquisar a documentação atual e conseguir acesso para validar.

**Fase 7 · Repositórios e CI (GitHub e Azure DevOps)**
- Uma porta `CIProvider` com dois adaptadores. O módulo reconhece o provedor pelo `git remote` da pasta da sessão (`github.com` vs `dev.azure.com` e `*.visualstudio.com`) e usa um modelo comum (`PipelineRun`: repositório, branch, PR, estado, etapas, link, referência do log).
- **7a GitHub:** consulta periódica via `gh` (login já existente, sem guardar token).
- **7b Azure DevOps:** autenticação pelo `az login` (token por `az account get-access-token`, sem guardar PAT; PAT no Keychain só como reserva); APIs de PRs, builds e timeline. Etapas (build, testes, deploy) viram os "checks".
- Aprovações de ambiente do Azure Pipelines entram como estado "precisa de você", mas **somente leitura** no começo: o cartão abre o Azure e não aprova pelo notch (aprovar deploy é decisão sensível).
- Enviar o log de falha ao Claude passa por prévia, destino visível e segredos ocultados, igual nos dois provedores.
- Riscos próprios: políticas da empresa podem bloquear PAT ou exigir conta corporativa; dados de repositórios privados ficam só no Mac; consulta a cada 30 a 60 s respeitando os limites de cada serviço.

**Antes de vender (fora do plano local):** conta Apple Developer, assinatura, notarização, licença, página de apresentação.

## Estudo (padrões usados)

- **Strangler fig:** substituir uma parte do sistema aos poucos, mantendo o antigo funcionando até o novo cobri-lo.
- **Ports & Adapters:** o domínio depende de interfaces; fontes e destinos concretos são adaptadores.
- **Mediador:** objetos conversam por um intermediário, e não diretamente, reduzindo o acoplamento.
- **Registro de módulos (plugin architecture):** um núcleo pequeno descobre e orquestra módulos que seguem um contrato.
- **Fila em arquivo com id (idempotência):** comunicação entre processos por linhas acrescentadas, em que repetir um pedido não repete o efeito.
- **Leitura sugerida:** "Hexagonal Architecture" (Alistair Cockburn) e o termo de busca "strangler fig pattern".

## Quiz

Hoje o servidor MCP do Filchr só recebe mensagens. Para o Claude criar notas, escolhi uma fila em arquivo em vez de o servidor MCP chamar o app diretamente (por exemplo, por socket). Que vantagem essa escolha dá quando o app está fechado, e que desvantagem ela traz para o tempo de resposta?

## Estratégia de implementação (acrescentada em 2026-09-30)

### Princípios
1. **Linha de base antes de refatorar:** o projeto não é um repositório git. Criar `git init`, `.gitignore` (`.build/`) e um commit inicial, e guardar as capturas de tela atuais como referência (golden snapshots). Sem isso o *strangler fig* não tem rollback.
2. **Fatias verticais atrás de uma chave por módulo:** cada módulo entrega do dado à tela, e nasce desligado nos Ajustes até estar pronto.
3. **Riscos primeiro (spikes de 0,5 a 1 dia, descartáveis):**
   - A. `az account get-access-token` + uma chamada real à API de builds do Azure DevOps.
   - B. `.app` local assinado com certificado próprio + pedido de permissão do EventKit.
   - C. Ida e volta: ferramenta do MCP → `requests.jsonl` → app → resposta.
4. **Testes em camadas:** unidade (domínio e provedores com respostas gravadas), captura de tela (infraestrutura que já existe), poucos testes de integração reais ligados por variável de ambiente (padrão do `ORCA_INTEGRATION=1`).
5. **Pronto =** testes verdes + capturas revisadas + roteiro manual no MacBook.

### Ordem proposta
0. Linha de base (git, capturas) e os 3 spikes.
1. Fundação: vocabulário de estados (tokens), contrato `NotchModule`, modelo de alerta, cabeçalho único. Migrar Música e depois Agentes.
2. Notas + ferramentas do MCP (usa o spike C).
3. **CI: Azure DevOps primeiro, GitHub em seguida** (7a e 7b trocados). Motivo: o Azure é o uso diário do dono, então dá feedback real e imediato, e é o mais difícil, então molda o modelo comum; o GitHub, mais simples, prova que a abstração serve para dois.
4. Mac sem notch.
5. Empacotamento local + Calendário e lembretes (usa o spike B).
6. Codex e Gemini (depende de conseguir acesso para validar).

### Módulo de CI, em peças
- `RepoResolver`: pasta da sessão → `git remote` → provedor, organização, projeto, repositório e branch.
- `CIProvider`: `fetchRuns(repo)` e `fetchFailureLog(run)`. Adaptadores `AzureDevOpsProvider` (REST por `URLSession`, token pelo `az`, em memória até vencer) e `GitHubProvider` (`gh ... --json`).
- `CIPoller`: consulta a cada 30 a 60 s, só dos repositórios com sessão ativa, com espera crescente em caso de erro.
- `LogRedactor`: oculta segredos (nomes de variáveis conhecidos e padrões de token) antes de qualquer envio.
- `CIModule`: transforma `PipelineRun` em linhas, alertas e cartões.
- **Cuidado prático:** um app aberto fora do terminal não herda o `PATH` do shell, então `az` e `gh` precisam ser localizados (`/opt/homebrew/bin`, `/usr/local/bin`, ou `zsh -lc 'command -v az'`) e o caminho deve poder ser configurado.
- **Testes:** respostas reais gravadas e sanitizadas em `Tests/Fixtures/ci/{azure,github}/`; teste de contrato único que os dois provedores precisam passar; testes de captura das linhas, cartões e estados vazios; integração real só com `FILCHR_INTEGRATION_AZURE=1`.
- **Onde validar:** Azure em uma organização gratuita pessoal (até 5 usuários) com repositório e pipeline de teste; só depois, leitura nos projetos da empresa. GitHub em um repositório pessoal com Actions.

## Resultado da Fase 0 (2026-09-30)

Branch `fase-0` no repositório do Filchr (commits `24411f6`, `955a2d4`, `3495cce`). Linha de base: tag `baseline-pre-modular`.

**Linha de base visual.** 21 capturas em `Tests/Baseline/screens`, e `scripts/snapshots.sh check|update`. As capturas **não** são iguais pixel a pixel entre rodadas (pulsos e animações): até 0,5% dos pixels em 15 de 27, e cerca de 35% nas minis, cuja borda pulsa com o relógio. A comparação tolera 1% (45% nas minis) e serve para pegar regressões grandes; sempre olhar as imagens.

**Spike C (ferramenta do MCP → fila em arquivo → app): validado com o Claude Code real.**
- `tools/list` e `tools/call` funcionam num servidor de canal. O Claude chamou `criar_nota`, o pedido caiu em `requests.jsonl`, o app respondeu em `responses/<id>.json` e a nota foi criada. Tempo total do `claude -p`, incluindo o modelo: 6,2 s.
- Latência da ida e volta no teste local: 215 ms (consulta a cada 200 ms). Resposta por id torna a repetição segura (idempotente): app reaberto não duplica nota; linha cortada na fila fica para a próxima rodada; app fechado deixa o pedido na fila e o Claude recebe um aviso ao fim de 8 s.
- Em aberto: o Claude pode repetir uma chamada que expirou (id novo, nota duplicada). Falta uma chave de idempotência derivada do conteúdo (pid + hash dos argumentos + janela de tempo).

**Spike B (`.app` local com permissão de calendário): validado, e mais simples do que o previsto.**
- O Mac já tem a identidade gratuita **"Apple Development"** (conta Apple pessoal, via Xcode). Não foi preciso criar certificado próprio. `scripts/build-app.sh "<identidade>"` monta `dist/Filchr.app` e assina com ela.
- Calendário e Lembretes pediram permissão uma vez; depois de recompilar com um binário **diferente** (CDHash novo) e a mesma identidade, o status continuou "acesso total", sem novo pedido. A permissão segue a identidade de assinatura, não o binário.
- Isso **não** serve para distribuir (não notariza), só para uso local.
- Não testado: assinatura "ad hoc" (afirmei que a permissão se perderia a cada build; é o esperado mas não medi) e *hardened runtime* com entitlements, necessário só para notarizar.

**Spike A (Azure DevOps): validado, com uma descoberta importante.**
- `az account get-access-token --resource 499b84ac-1321-427f-aa17-267ca6975798` devolve o token em ~0,8 s (o `az` já estava logado). As APIs de projetos, builds e PRs responderam 200 em 0,2 a 1,5 s com `api-version=7.1`.
- **Builds de PR não usam o nome da branch.** O campo `sourceBranch` vem como `refs/pull/<id>/merge`. Para mostrar o CI de uma sessão é preciso achar o PR pela branch de origem e depois buscar os builds por `refs/pull/<id>/merge` (e também os builds diretos da branch, quando não há PR). O `RepoResolver` precisa dessa regra.
- Um token do `az` vale por cerca de uma hora; guardar em memória e renovar.
- Em aberto: aprovações de ambiente (endpoint e permissões), logs de falha (timeline e logs por id) e nomes de repositório com espaços ou caracteres especiais.

**Testes.** O ruído nas preferências do macOS (centenas de `.plist` em `~/Library/Preferences`) vinha de `UserDefaults(suiteName:)` nos testes. Apagar os arquivos durante a rodada **não resolve**: o `cfprefsd` grava de forma assíncrona e de novo ao fim do processo, e eles voltavam. A correção foi usar `InMemoryDefaults` (subclasse só em memória). Verificado 15 s depois da rodada: nenhum arquivo. Correção de um erro meu: a verificação anterior olhava só logo após os testes e concluiu cedo demais que estava limpo.

## Desenhos v2 aprovados (2026-09-30) e contrato do alerta

O dono aprovou todos os desenhos v2 (dez telas, versão 4 do artefato; cópia em `docs/design/` no repositório). Decisões assumidas e agora confirmadas:
vocabulário de quatro estados com cor e forma; identidade de agente em glifo neutro; estado "mini" generalizado como cartão de alerta;
aprovação com ✕ e ✓ do mesmo tamanho, afastados 20 pt, atalhos globais configuráveis, fila "1 de N" e "sempre permitir" com confirmação;
cabeçalho único e aba "Agora"; notas com prazo padrão nos Ajustes, Fixar como único jeito de não expirar e lixeira de 7 dias;
CI com GitHub e Azure DevOps (Azure em modo somente leitura para aprovações).

**Contrato do alerta (entra na Fase 1).** Um alerta é o dado único do qual a pílula fechada, o cartão e a lista são três visões:

| Campo | Para quê |
|---|---|
| `id` | identifica o alerta; repetir não duplica |
| `module` | quem produziu (agentes, notas, agenda, CI...) |
| `kind` | tipo para a prioridade configurável (aprovação, erro, reunião, concluído, música, uso) |
| `state` | um dos quatro: precisaDeVoce, trabalhando, concluido, erro; ou nenhum (informativo, neutro) |
| `source` | agente ou provedor, em glifo neutro (Claude, Codex, Gemini, GitHub, Azure) |
| `title`, `detail` | texto principal e secundário |
| `queue` | posição e total quando há fila ("1 de 2") |
| `primaryAction` | uma ação principal (aprovar/negar, entrar, enviar ao Claude, abrir) |
| `shortcuts` | atalhos globais associados (aprovar, negar) |
| `wing` | resumo para a asa de 56 pt: glifo e até 3 caracteres |
| `expiresAt` | quando o alerta deixa de valer |

Regras: aprovação de agente é sempre a maior prioridade e não é movível; informação sem estado fica neutra; só um alerta usa a asa direita
e os demais aparecem como "+N". Pedidos do Claude por ferramenta do MCP (criar nota ou lembrete) entram como alerta do tipo aprovação.

**Restrição da integração com o Claude (spike C):** uma chamada de ferramenta que expira pode ser repetida pelo Claude; o pedido precisa de chave
de idempotência derivada do conteúdo (pid, ferramenta, hash dos argumentos, janela de tempo).

**Política de integração:** a branch `fase-0` não vai para a `main` até o dono validar o app local. A Fase 1 parte da `fase-0`.

## Resultado da Fase 1 (2026-10-01)

Fundação e parte visível entregues e **validadas pelo dono no app local**; mergeadas na `main` (merge `5b19b7e`, tag `fase-1-validada`). 326 testes.

**Entregue**
- Estados visuais com cor e forma (`UIState`, `StateIcon`); uso do limite neutro até 85%, rótulos 5h e 7d; cabeçalho único.
- `Alert` (contrato), `AlertPriority` (aprovação sempre primeira), `AlertArbiter`, `ModuleRegistry` (`AlertSource`, `ExternalSwitch`, abas, `attention(for:)`), adaptadores `AgentsAlertSource` e `MusicAlertSource`.
- A casca consome o registro: abas Agora, Agentes e Música (a ativa com nome, as demais só ícone, indicador de aviso), asa da pílula fechada pelo árbitro, `AlertCard` (a mini é desenhada a partir do alerta), etiqueta do agente e tempo relativo nas linhas.
- `docs/design/conformidade-v2.md`: lista de verificação do desenho aprovado.

**Decisões tomadas no caminho**
- O "+N" da asa conta só alertas que importam (`Alert.isNoteworthy`: têm estado, ou são reunião). Música e uso normal são informação de fundo; antes o "+1" aparecia sempre que a música tocava.
- Player da aba Agora: o play fica no centro exato (decisão anterior, protegida por teste) e o título quebra em duas linhas (alternativa que o desenho previa); o cartão ficou 8 pt mais alto. O dono escolheu entre três opções.
- O registro é injetado uma vez na raiz pelo Environment do SwiftUI, e o interruptor da música continua nos Ajustes (sem segunda cópia da escolha).
- A comparação de capturas tolera pequenas diferenças e **não** pega mudanças pequenas: toda mudança visual precisa de conferência de imagem.

**Adiado de propósito**
- Atalhos globais de aprovar e negar; "sempre permitir" com confirmação (infraestrutura nova).
- Aba Agora como lista única por prioridade (só faz diferença com o 2º módulo, as Notas).
- Ajustes de módulos e de prioridade; estados vazios e de erro; telas dos módulos novos (Fases 2 a 7).

**Lições de processo**
- Tratar o desenho aprovado como lista de verificação antes de dizer "pronto" (faltaram itens que eu não listei).
- Não commitar com testes falhando: conferir o resultado antes de encadear o commit.
- Quando duas decisões do dono colidem (player à direita vs. play centralizado), levar a ele em vez de escolher em silêncio.
