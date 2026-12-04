# ADR: Terminal embutido, projetos curados, tela cheia e aparência

Data: 2026-10-02 · Status: aceita, em validação pelo dono (branch `spike-terminal`, sem merge na `main`) · Projeto: Filchr
Substitui em parte: `2026-10-01-projetos-e-terminal.md` (que escolheu o arquivo `.command` e deixou o terminal embutido de fora).

## Contexto

A decisão anterior abria um terminal externo (arquivo `.command`) e descartava o terminal embutido "até o dono pedir". Ele pediu, e o *spike* mostrou que
funciona: o Claude Code desenha a interface inteira, responde às setas, aceita ⌘V e imagens, e o app, sendo dono do terminal, escreve nele sem canal e sem aviso.
O uso real mudou o escopo: o dono deixou o Orca, quer ver e navegar sessões de dentro do notch, e usa o Filchr como terminal para o Claude.

## Decisões

1. **Terminal embutido (SwiftTerm, MIT) atrás da porta `TerminalSession`.** Pseudo-terminal real, shell de login, ambiente limpo de variáveis de outras
   sessões (`ORCA_*`, `CLAUDE_CODE_*`), histórico de 10 mil linhas. Substitui o `.command` como caminho padrão; o Terminal do macOS continua no menu de contexto.
   *Descartadas:* manter só o terminal externo (sem escrever na sessão, sem estado visível) e um terminal "de mentira" (não aceita o Claude).
2. **Estado dos terminais no `ShellState`** (dono dos processos), separado da tela. A pílula e a tela cheia são duas *views* do mesmo estado; esconder e reabrir
   não reinicia nada. Um identificador único por terminal (vários do mesmo tipo e pasta; duplicados numerados).
3. **Projetos curados pelo usuário** (sem varredura): pastas adicionadas à mão, com ou sem `.git`; uma pasta com repositórios vira *grupo* (seção plana, repositórios
   primeiro, sem-git atrás de uma linha). Lista calma: botões só no hover, escolha por teclado (↑↓, ⏎ Claude, ⌘⏎ terminal, ⌥⏎ Terminal do macOS).
4. **Estado do Claude por terminal**, derivado (função pura) da sessão dos hooks ligada ao terminal **pela árvore de processos** (não por pasta): estrela com forma = Claude
   e cor/movimento = estado (pensando respira, ferramenta gira, esperando pulsa, concluído verde por 2 min). O terminal comum usa bolinha (aberto, rodando por `tcgetpgrp`, saiu).
5. **Roteamento de mensagens** (`MessageRouter`, `@MainActor`): canal MCP, depois terminal do Filchr, depois Orca, senão só leitura. Clicar numa sessão de um terminal do Filchr abre o
   terminal; sessões de fora seguem na conversa (*strangler fig*: a conversa só sai quando ninguém mais passar por ela).
6. **Tela cheia = a própria pílula em escala de tela** (mesma janela, mesmo topo), só com **Agentes** (faixa de cards + terminal ou conversa) e **Projetos** (coluna redimensionável + terminal),
   mini player no canto, atalhos só com ⌘. Sai por ⤡, ⌘⇧F, Esc fora do terminal ou **ao trocar de app** (a pílula fica acima de tudo; recolhe de vez).
7. **Aparência:** tema de cor do terminal (Preto, Grafite, Meia-noite, Tokyo), **uma** opacidade e **um** desfoque para tudo, **uma só camada translúcida** (na cor do tema quando há terminal à vista);
   a faixa do notch é sempre opaca. Foco sem borda laranja (o foco é o cursor; campos de texto com borda neutra).
8. **Lembrar a última visão** (opção ligada por padrão): o terminal à vista continua à vista ao recolher; a conversa aberta reabre, salvo se há aprovação pendente.

## Checklist

- **Fronteiras e acoplamento:** `TerminalSession` esconde o emulador; `ShellState` é a fonte única dos terminais; `PanelHeights`, `FullscreenAgents`, `LastViewRestore`, `NowSummary` e `ClaudeTerminalState` são funções puras.
- **Falhas:** terminal que sai (selo "saiu", código); confirmação ao encerrar o que roda ou é Claude (no próprio chip, sem diálogo modal); aviso ao sair do app com terminais vivos.
- **Segurança:** texto enviado ao terminal é uma linha só e sem caracteres de controle; o envio por teclas fica desligado com pedido de aprovação aberto; ambiente do terminal sem variáveis de outras sessões.
- **Concorrência:** estado da casca e roteador confinados à thread principal (`@MainActor`). Uma queda real veio de `assumeIsolated` fora da principal; há teste que envia de uma tarefa de fundo.
- **Observabilidade:** `FILCHR_CURSOR_PROBE` (log do cursor) e `Filchr selftest` (terminal real de dentro do `.app`).
- **Migração e rollback:** nada foi removido (conversa, canal, Orca, `.command`); cada caminho novo é aditivo e se desliga por opção.
- **Testabilidade:** 530+ testes; `scripts/snapshots.sh` (capturas), `scripts/smoke-app.sh` (artefato empacotado).

## Consequências e riscos

- **Desfoque contínuo usa uma camada interna do macOS** (`CABackdropLayer`, filtro `gaussianBlur`): não é API pública. Há teste que confirma a camada e o raio no macOS em uso; se mudar, o app volta ao raio padrão do material. **Em aberto:** o dono ainda não percebe diferença na barra; falta uma captura real.
- **Dependência externa:** SwiftTerm (licença MIT; aviso em `THIRD_PARTY_NOTICES.md`, copiado para o `.app`). Compilar exige o componente *Metal Toolchain* do Xcode.
- **Os processos morrem com o app** (aviso ao sair). Persistir terminais entre reinícios exigiria `tmux`; descartado por ora.
- **Dois lugares para ver uma sessão** (terminal e conversa): custo de manter a conversa; reavaliar em ~2 semanas e esconder/remover se o dono não a usar.
- **A tela cheia cobre a barra de menus e os cliques** do que está por baixo enquanto aberta (por isso sai ao trocar de app). Só o monitor do notch.

## Ainda por fazer

Entregues depois deste texto (2026-10-02): ⌘K (trocador), ⌘J, ⌘T, ⌃Tab, atalhos também na pílula aberta, ⌘Esc, fonte (⌘+/⌘−/⌘0), ⌘F, 5 temas novos, filete de estado e o selo de mudanças do git (com "o que mudou").

Restam: terminais estáveis sob carga nos testes; dois painéis; decisão sobre o desfoque (o dono achou aceitável por enquanto); reavaliar a conversa duplicada em ~2 semanas; Esc dentro da conversa em tela cheia; selo do git também no trocador.
