# Filchr

Pílula no notch do MacBook que mostra seus agentes de IA (Claude Code), pede aprovação e avisa quando terminam.

Estados: **escondida** (só o notch) → **estendida** (ícone + contador | % do limite de 5h) →
**mini** (pedido pendente, borda laranja piscando, ✕ / ✓) → **expandida** (lista por urgência, ao passar o mouse).
Comandos perigosos (`rm -rf`, `git push --force`, `sudo`, `.env`…) não são aprovados pela mini: o botão abre a lista com o comando inteiro.

## Usar

    swift build -c release
    .build/release/Filchr            # app (lê ~/.filchr/events.jsonl)
    .build/release/Filchr --mock     # dados simulados, para ver a UI
    swift test                           # SNAPSHOT_DIR=/pasta swift test --filter Snapshot gera PNGs
    scripts/build-app.sh                 # monta dist/Filchr.app (uso local; assina com o certificado Apple Development do chaveiro, se houver)
    scripts/doctor.sh                    # confere o ambiente: assinatura, claude, az, hooks, registro e crashes
    scripts/smoke-app.sh                 # teste de fumaça do .app empacotado: abre um terminal de verdade de dentro dele
    scripts/snapshots.sh check|update    # compara (ou atualiza) as capturas de tela de referência

**Para compilar:** Xcode com o componente *Metal Toolchain* (o SwiftTerm traz shaders Metal). Se o `swift build` reclamar de
`Shaders.metal`, rode `xcodebuild -downloadComponent MetalToolchain` uma vez. O app em si não usa o renderizador Metal.

## Primeira execução

1. **Compile e abra:** `scripts/build-app.sh && open dist/Filchr.app`. Na primeira vez o Filchr se registra para abrir ao iniciar a sessão (desligue em Ajustes › Avançado).
2. **Ligue ao Claude Code:** `Filchr install` (mescla os hooks, com backup). Os hooks apontam para o binário que rodou o `install` (use `dist/Filchr.app/Contents/MacOS/Filchr install` para apontar para o app empacotado). Se outro programa reescrever o `statusLine` do Claude, a linha de uso mostra "sem dado de uso há…": rode o `install` de novo.
3. **Repos (opcional):** `az login`; a organização vem do `az devops configure -l` ou de Ajustes › Módulos. O app só lê e não grava token.
4. **Permissões do macOS:** Spotify (Automação) e, se o módulo Calendário estiver ligado, Calendário (só leitura, pedido ao ligar). A assinatura estável evita que o macOS pergunte de novo a cada build.
5. **Algo estranho?** `scripts/doctor.sh` e Ajustes › Avançado › Diagnóstico. O registro fica em `~/.filchr/logs/filchr.log` (só eventos, contagens e erros; nunca tokens, títulos de PR ou conversas), com a memória e a CPU medidas a cada 5 min. Se o app fechar sozinho, a abertura seguinte registra a queda.

Os terminais do Filchr reabrem ao abrir o app (pasta e tipo; o Claude retoma a última conversa da pasta com `claude --continue`).

## O notch e o app

O **notch** é para ver e decidir; o **app** é o espaço de trabalho.

- **Notch:** lista de sessões (aprovar ou negar, abrir a conversa ou o terminal), **Projetos** (⏎ abre o Claude, ⌘⏎ um terminal, ⌥⏎ o Terminal do macOS; ↑↓ escolhe;
  pasta com repositórios vira *grupo*), **Repos/CI**, Música e Notas. Em cada linha de projeto, o ↗ abre o app naquele projeto; o ±N da sessão abre o que o Claude mudou nela.
  Cada clique nos botões abre um terminal novo (dá para ter dois Claude na mesma pasta). A estrela mostra o estado do Claude em cada terminal.
- **App** (botão ⤢ da pílula aberta, ou o ↗): uma janela de aplicativo, com Dock e ⌘Tab enquanto está aberta. Uma tela só:
  - **Sessões na barra lateral** (⌘B esconde): um card por sessão ou terminal, na vertical, com o trilho colorido do estado, o cronômetro de quem roda, a estrela do Claude (mesmo movimento da pílula) ou o bloco `>_` do terminal.
    Sessões de fora têm borda tracejada (só leitura). Contadores ("1 rodando · 2 concluídas") filtram a faixa; concluídas já vistas esmaecem aos 15 min e as de fora saem aos 30. ✕ no card fecha o terminal.
  - **Centro:** o terminal, a conversa, o diff ou o arquivo (editável). **⌘S** salva (nunca automático); se o Claude mudou o arquivo, o Filchr avisa e não sobrescreve em silêncio.
  - **Moldura estilo Zen:** a barra lateral leva os botões da janela, o resumo, o histórico e os ajustes, as sessões e os projetos (com Mudanças, Sessão e Arquivos, que acompanham o card escolhido). Começa ligada e lembra a última escolha. Em modo compacto (⌘B) ela some de verdade e o conteúdo ocupa tudo; encostando o mouse na borda esquerda ela surge flutuando, com os botões da janela, e o botão de fixar (⌘B) a ancora de novo.
  - Fecha com o botão vermelho ou ⇧⌘W; os terminais continuam vivos.
- **Atalhos:** a lista completa está em Ajustes › Atalhos. Os principais: ⌘1–9 vai ao terminal, ⌃Tab alterna, ⌘T abre outro na mesma pasta, ⌘J vai a quem espera você,
  ⌘K abre o trocador, ⌘P abre arquivo por nome, ⌘⇧D mostra as mudanças, ⌘B a barra lateral, ⌘F busca, ⌘+ ⌘− ⌘0 mudam a fonte, ⌘W fecha o terminal.
- **Git nos projetos:** o selo ± N mostra os arquivos mudados; ↑N, commits à frente do remoto. Só leitura (os retratos usam um diretório de objetos próprio e nunca tocam no repositório).
- **Repos em janela própria** ("Board, PRs e Pipelines ↗" na aba Repos do notch): Board, PRs e Pipelines do Azure DevOps numa segunda janela (⌘W fecha; lembra tamanho e posição). O app fica só com arquivos.
- **"No seu nome · Azure"** (notch e barra lateral): um bloco por work item, com os PRs abertos dele como chips clicáveis (`✓`, `✕ build`, `⇄ conflito`, `⚠ mudanças`, `💬 3`, `◔ revisor`, `rascunho`). A cor do bloco segue o pior PR e uma linha diz o que quebrou. Com um aviso de CI na asa da pílula, abrir o notch destaca o bloco correspondente por 1,5 s. Falhas do Azure (sem login, sem conexão, erro do servidor) viram uma faixa no topo, com o último dado esmaecido.
- **Música:** com um terminal aberto, aparece no rodapé, na linha do uso. Com "Mostrar a letra da música" (Ajustes) a faixa mostra o verso atual no lugar do título.
- **Aparência** (Ajustes): tema de cor do terminal, uma opacidade e um desfoque para tudo; cor de sintaxe e temas do editor (página Editor).

Avisos de licença de terceiros: `THIRD_PARTY_NOTICES.md`.

## Ligar ao Claude Code

    .build/release/Filchr install      # mescla hooks + statusline em ~/.claude/settings.json (com backup)
    .build/release/Filchr uninstall    # desfaz e restaura o statusline original

- Não apaga nada seu: hooks existentes ficam, e o statusline atual é **encadeado** (`--chain`), então continua funcionando.
- `--settings-path <arquivo>` aplica em outro settings.json (bom para testar).
- A % do limite vem do **statusline** do Claude Code (`rate_limits.five_hour`), sem tocar em credenciais. Só existe em sessões interativas de contas Pro/Max e aparece após a 1ª resposta.
- Segurança: app fechado, erro ou 40 s sem resposta (`FILCHR_WAIT`) => o hook sai sem decisão e o Claude usa o diálogo do terminal. `AskUserQuestion` e `ExitPlanMode` nunca são decididos pelo app.
- `FILCHR_MUTE=1` silencia os sons; `FILCHR_TERMINAL=<bundle id>` escolhe o terminal aberto ao clicar.

## Conversa no notch

Clique numa sessão (na lista ou na mini) para ver a conversa dela, só leitura, com aparência de terminal.
Vem do transcript que o Claude grava (o hook registra o caminho) e acompanha ao vivo; só lê arquivos dentro de `~/.claude`.
O botão de terminal leva à aba certa: Orca (`orca terminal switch`), senão o app do terminal (`__CFBundleIdentifier`), senão o Terminal.app.
Dev: `FILCHR_OPEN_FIRST=1` abre a conversa da 1ª sessão sozinho.

## Escrever para o Claude (versão 2)

Na conversa há um campo de texto. O que você escreve vai para a aba do terminal como se tivesse digitado lá (Enter incluído);
o botão ■ envia Esc para interromper. O destino aparece sempre abaixo do campo.
- Só em terminais com API de envio: hoje **Orca** (`orca terminal send`). Nos outros o rodapé fica só leitura.
- Desligado enquanto há pedido de permissão aberto (teclas iriam para o diálogo). Texto vira uma linha só, sem caracteres de controle.
- O painel só pega o teclado ao clicar no campo (não ativa o app). Esc fecha e devolve o foco ao terminal.
- `ORCA_INTEGRATION=1 swift test` roda o teste real (cria uma aba `cat -v` no Orca, envia texto e Esc, confere e fecha).

## Ajustes

Menu `◖◗` da barra de menus → **Ajustes…** (⌘,), em páginas: Geral, Pílula, Módulos, Editor, Atalhos e Avançado. Largura da lista, largura e altura da conversa, linhas visíveis na lista,
largura das asas, sons e espera para recolher. Cada valor tem limites (o layout não quebra) e é salvo entre aberturas.
"Mostrar exemplo na tela" liga uma prévia (Fechada / Pedido / Lista / Conversa) com dados de exemplo na pílula real.
Dev: `FILCHR_PREVIEW=list|mini|extended|conversation` abre os ajustes já com a prévia.

Engrenagem ⚙ no cabeçalho da lista (ao lado do contador) e da conversa (ponta direita): abre os Ajustes.
Em asa estreita o texto encolhe e o selo de status vira só o ponto, para a engrenagem sempre caber.

## Responder pelo notch em qualquer terminal (canal)

O campo de texto da conversa funciona em **qualquer terminal** (Terminal.app, iTerm, VS Code…) usando um *canal* do Claude Code
(recurso oficial em pré-visualização): o Claude Code inicia um servidor MCP (`Filchr channel`) junto com a sessão, e o app
grava a mensagem numa caixa de entrada (`~/.filchr/inbox/<pid>.jsonl`) que esse servidor empurra para dentro da sessão.

    .build/release/Filchr claude [argumentos]     # abre o Claude com o canal ligado (sugestão: alias cn='…/Filchr claude')

- O servidor de canal vai **só** nessa sessão (`--mcp-config`), nunca na configuração global: numa sessão sem a opção de canal o Claude
  descartaria a mensagem em silêncio, e o app acharia que entregou.
- Aparece um aviso de "desenvolvimento local" a cada abertura (é do Claude Code, porque o canal ainda não está na lista aprovada).
- A entrega é confirmada (`~/.filchr/inbox/<pid>.acks`); sem confirmação em 4 s o campo avisa.
- Sessões abertas de outro jeito continuam só leitura, exceto no Orca (que tem envio por teclas). O botão ■ (Esc) é só do Orca.
- `Filchr channel-send <pid> <texto>` envia uma mensagem de teste. Teste real: `CHANNEL_PID=<pid> swift test`.

### Continuar a conversa pelo Filchr (com "Manter os terminais ao fechar o app" ligado)

Com a persistência ligada (Ajustes › Avançado), `Filchr claude` cria o Claude no **ptyd** e o terminal onde você digitou vira só uma janela para ele:

- **Fechar a janela do Terminal não encerra a conversa.** Ela aparece em Ajustes › Avançado › Terminais em segundo plano.
- **Continuar no Filchr:** "Mostrar" nessa lista (ou "Continuar no Filchr" no menu do card da sessão) assume a conversa no app, com a tela de volta. O terminal de fora é avisado e desconectado.
- **Voltar ao terminal:** `Filchr attach [id]` assume de volta (sem id, entra na única conversa viva; com várias, lista). `Ctrl-\` solta a conversa sem encerrá-la.
- Quem se anexa depois assume e derruba o anterior (um cliente por vez). Sem o ptyd, ou com a persistência desligada, `Filchr claude` funciona como antes.
- Só o `Filchr claude` cria uma conversa que pode ser assumida; um terminal de outro programa não pode ser assumido por ninguém.
- **Conversa que já roda em outro terminal** (Terminal.app, Orca…): no menu do card, **Continuar no Filchr…** encerra o Claude de lá (SIGTERM, só quando ele está parado) e abre a mesma conversa (`claude --resume`) num terminal do Filchr; o card de fora some e vira o do terminal. Se ele está trabalhando: "Continuar no Filchr quando terminar" (espera o turno acabar) ou "Interromper e continuar…". Com pedido de permissão aberto não dá. O Filchr nunca força sozinho (pergunta antes de usar SIGKILL).

## Anexar print e remover conversas

- **Print no campo de texto:** com a conversa aberta e o campo com foco, cada ⌘V com uma imagem na área de transferência **acrescenta**
  uma miniatura numa fileira **acima do campo** (até 5; a pílula cresce ~48 pt), cada uma com o seu ✕ e um "Remover todas". Ao enviar, a imagem é salva em `~/.filchr/pastes/` (apagada após 7 dias) e o **caminho** vai na mensagem
  (`[imagem anexada: …]`); o Claude a abre com a ferramenta de leitura, o que pode gerar um pedido de permissão. Se a área de
  transferência tiver texto junto (copiado de uma página), o ⌘V cola o texto normalmente.
- **Remover da lista:** ✕ ao passar o mouse na linha, ou clique direito → "Remover da lista" / "Limpar sessões concluídas". A sessão só volta
  se tiver atividade nova; a escolha é lembrada entre aberturas do app (30 dias). Quem espera uma resposta sua não pode ser removido.

## Concluídas que você ainda não viu

Quando uma sessão passa de "trabalhando" para "concluída" sem a conversa dela aberta, ela fica **não vista**:
- pílula fechada: selo verde com o número no canto do ícone (além da borda que pisca);
- lista: a linha fica **no mesmo lugar** (a ordem é sempre por status, nunca pelo destaque), em verde suave, com ponto em halo e o tempo em verde;
- some ao **abrir a conversa**, ao **passar o mouse 1,5 s** na linha, pelo clique direito ("Marcar como vista" / "Marcar todas como vistas"),
  ou sozinho após **10 minutos**. O verde apaga no lugar; a linha nunca se move (senão o clique cairia na linha errada).
"Concluída" = terminou de responder (fim do turno). Sessões reconstruídas ao abrir o app entram como vistas.

## Atividade na pílula fechada

- **Estrela viva, a mesma em todo lugar** (pílula fechada, cabeçalho, linhas da lista, cards do app, chips e ⌘K): cinza parada; **azul respirando** enquanto o Claude pensa; **azul girando** rodando uma ferramenta;
  **laranja pulsando com um ponto** quando pede você; **verde com ✓** quando concluiu e você não viu; **vermelha** no erro. Na pílula fechada e no cabeçalho vale a sessão mais urgente
  (pedido > erro > trabalhando > concluída nova > parada). Sessão "trabalhando" sem eventos há 10 min (ex.: você interrompeu com Esc) deixa de contar.
- **Luz na borda de baixo:** um brilho azul suave percorre a base da pílula fechada (mais rápido ao rodar ferramenta). Liga/desliga em
  Ajustes → Comportamento ("Luz na borda enquanto o Claude trabalha"; ligada por padrão). Os alertas (laranja/verde) têm prioridade.
- Com "Reduzir movimento" no macOS não há animação: a cor e o ✓ ou o ponto dizem o estado, e a luz vira uma linha fixa.
- O hook marca a fase de cada evento (`phase`: `tool` no PreToolUse, `thinking` no PostToolUse/UserPromptSubmit, `idle` no resto).

## Atividade na lista e envio sem atraso aparente

- **Linha em atividade:** o ponto azul **respira** ao pensar e ganha um **anel girando** ao rodar uma ferramenta; o detalhe vira "Pensando…"
  com uma faixa clara correndo pelo texto, ou uma frase com o que ele faz ("Rodando `swift test`", "Editando `Risk.swift`"; só o comando ou o arquivo em monoespaçada). Quem trabalha mostra o cronômetro em azul; quem terminou, há quanto tempo. Concluídas e pedidos ficam como estão.
- **Mensagem enviada aparece na hora** ("enviando…") e o campo é limpo no ato. Se o Claude estiver ocupado, ela passa a "na fila" (o arquivo da
  conversa registra a fila em ~0,15 s) e só vira mensagem normal quando ele a processa. Se o envio falhar, o texto (e as imagens) voltam ao campo.
- Medido: canal → Claude confirma em 12–74 ms e a mensagem aparece no arquivo em 110–170 ms; uma chamada ao Orca custa ~85 ms.

## Limites de uso (lista)

Perto do limite (a partir de 85%) aparece uma barra fina sob a pílula fechada (liga e desliga em Ajustes › Avançado). No cabeçalho da lista, duas linhas empilhadas: janela de 5 h (em cima) e semana de 7 dias (embaixo), cada uma com
`↻ tempo até reiniciar`, barra e %. Passar o mouse deixa barra e textos foscos (animação de 350 ms) e, com o mouse
parado por 250 ms, abre um balão com o nome do limite, quanto resta e a hora do reinício. Uma janela vencida some
(a semana) ou zera (5 h) em vez de mostrar número velho. A semana só existe em contas Pro/Max.
