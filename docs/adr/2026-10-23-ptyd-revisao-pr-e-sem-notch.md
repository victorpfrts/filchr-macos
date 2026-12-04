# ADR: PTY persistente, revisão com comentários, sessão ↔ PR e modo sem notch

Data: 2026-10-23 · Status: aceita (desenhos aprovados pelo dono em 2026-10-23); implementadas a fatia 1 da 5B, a fatia 1 da 5A e a fatia 1 do 4 (ptyd) · Projeto: Filchr · Continua `2026-10-09-app-em-tela-unica-e-papel-do-notch.md` e `2026-09-30-arquitetura-modular-filchr.md`
Desenho navegável: https://claude.ai/artifact/EBUSrAdAj73uMCCwjhKGve (privado do dono); arquivo `filchr-desenhos-roadmap.html`

## Contexto
Depois das aprovações com prévia, regras e auditoria (ADR 2026-10-23), faltavam quatro peças do roadmap: terminais que sobrevivem ao app (4), revisar o que o Claude mudou comentando o diff (5A), ligar a sessão ao PR e ao pipeline da branch (5B) e o Filchr em Macs sem notch (6). Respostas do dono às perguntas dos desenhos: seguir todas as recomendações.

## Decisões
### 4 · PTY persistente (`ptyd`)
1. Um subcomando do mesmo binário, `Filchr ptyd`, é dono dos PTYs; o app o sobe sob demanda com `setsid` (não é LaunchAgent) e fala por socket Unix `~/.filchr/pty/ptyd.sock` (pasta 0700, socket 0600, confere o uid do par). Controle em JSON, bytes em binário, mensagens com tamanho e tipo.
2. O app usa `RemoteTerminal` (SwiftTerm `TerminalView`) atrás da mesma porta `TerminalSession`. Reanexar = replay de um ring de 2 MB por sessão + SIGWINCH. Um app anexado por vez (o segundo pede "assumir"). Cliente lento nunca bloqueia o shell (o ring sobrescreve).
3. Versões: handshake; incompatível → o app novo usa outro socket e o ptyd antigo morre ao esvaziar. Sem conexão → cai para PTY local. Queda do ptyd → aviso "terminais encerrados". `ptyd` sai sem sessões e sem app por 10 min.
4. Ao fechar o app com terminais vivos, o padrão passa a ser **manter** ("Sair e manter" / "Sair e encerrar tudo"). `isBusy` vira pergunta ao ptyd; `TerminalRestore` fica como plano B.
5. Fatias: (1) só shell comum atrás de ajuste desligado; (2) Claude, hooks, `ProcessProbe`, canal; (3) padrão ligado e aviso novo; (4) snapshot de tela por emulador sem janela, só se o replay falhar.

### 5A · Revisão com comentários
1. Gutter clicável no `DiffView` (só no app), comentário por linha ou intervalo, rascunho em `~/.filchr/reviews/`. Âncora = arquivo, lado, linha, texto da linha e uma de contexto; ao recarregar o diff reconcilia (achou, moveu, sumiu = "desatualizado", ainda enviável).
2. Envio em lote como **uma** mensagem pelo `MessageRouter` (canal, terminal do Filchr, Orca); sem rota só "Copiar". Prévia da mensagem antes de enviar (⌘⏎). Até 4 KB dentro da mensagem; acima, arquivo em `~/.filchr/reviews/sent/` e a mensagem aponta para ele.
3. Núcleo puro: `ReviewDraft`, `ReviewComment`, `ReviewAnchor.reconcile`, `ReviewFormatter.message`. Fatia 3: retrato novo ao enviar ("mudanças desde a revisão").

### 5B · Sessão ↔ PR
1. A pasta da sessão dá `origin` e branch (arquivos pequenos do `.git`, cache de 15 s, reaproveitando `GitRemote`/`GitBranch`); `SessionPRLink.match` cruza com os PRs que o `CIStore` já traz. **Sem consulta nova à API.** Só aparecem os PRs que o Filchr já lista (meus e que reviso).
2. Chip no card do app e na linha da lista do notch (não na pílula fechada): checks (falhou > conflitos > rodando > expirado > ok), rascunho e comentários abertos em chip à parte. Clique abre o PR; menu copia o link.
3. Ações sempre por clique do dono: "Pedir ao Claude para corrigir" (fatia 2, mesma rota da 5A) e "levar os comentários do PR" (fatia 3, usa as conversas que o cliente já lê). Fatia 4: sem PR e com commits à frente.

### 6 · Sem notch
1. `FloatingHost` ao lado de `NotchHost`; `NotchMetrics` ganha estilo `.hardware` ou `.floating(gap, centerWidth)`. Cápsula com borda de 1 pt e sombra; asas em volta de um centro configurável (padrão 24 pt).
2. Posição padrão **abaixo da barra de menus**; "colada ao topo" como opção. A janela transparente continua fixa; o afastamento é folga no desenho (altura da barra, zero em tela cheia).
3. Abrir por faixa de 2 pt no topo, atalho global (`⌃⌥Espaço`) e ícone da barra de menus. Escondida = nada desenhado, gatilho ativo se há módulos ligados. Tela: automática, a do mouse ou escolhida.
4. "Forçar sem notch" (Ajustes › Avançado e `FILCHR_FORCE_NOTCHLESS=1`) para validar o desenho neste Mac. Agora só a fatia 1; o resto quando houver decisão de vender.

## Opções descartadas
tmux/dtach e XPC/LaunchAgent (4); enviar comentário a comentário e comentar em arquivo inteiro já na fatia 1 (5A); consultar a API por sessão e mandar o erro ao Claude sozinho (5B); popover só na barra de menus como modo principal e uma pílula por monitor (6).

## Consequências e estado
- 5B fatia 1 está no código: `SessionPRLink.swift`, chip no `SessionRow`, ligação em `main.swift`. Desvio do desenho: o chip tem menu de contexto (abrir PR, copiar link) em vez de popover (popover dentro do painel que não ativa o app é arriscado); "Abrir pipeline" espera a fatia 2 (o modelo de check ainda não guarda link).
- O 4 é o único que cria processo e protocolo novos: precisa de testes de ponta a ponta com `FILCHR_DATA_DIR` e de teste de carga do ring antes de ligar por padrão.
- Os três primeiros compartilham o caminho de envio (`MessageRouter`) e o formatador de mensagem.

## Estado do 4 (ptyd, fatia 1) e o que mudou na implementação
Feito: `PtyProtocol` (mensagens e anel de 2 MB), `PtyDaemon` (`Filchr ptyd`), `PtyClient`/`PtyStream`, `TerminalSession` persistente para **shell comum** atrás do ajuste "Manter os terminais ao fechar o app (beta)" (desligado), `doctor.sh`. 13 testes de integração do daemon (sockets, PTYs e processos de verdade), 4 do terminal do app e 1 do processo real, solto e em sessão própria.
Desvios do desenho:
- **O nome do socket leva a versão do protocolo** (`ptyd-1.sock`): versões incompatíveis nunca se falam e cada uma tem o seu daemon, sem negociação. Pasta de dados comprida (limite de ~104 caracteres do socket Unix): o socket vai para `/tmp/filchr-pty-<uid>-<hash>/`.
- **Reabrir adotando, sem mexer na restauração:** o terminal novo pergunta ao ptyd por um terminal órfão (sem ninguém anexado) do mesmo tipo e pasta e o adota com replay; se não há, abre um. Assim `TerminalRestore` e `ShellState` seguem iguais e nada duplica. Efeito: precisa de "Reabrir os terminais" ligado, e um terminal órfão sem entrada na lista só some em 24 h.
- **Um app por vez:** quem anexa depois assume e o anterior é desconectado.
- **`kill` com esquecer escala para SIGKILL em 3 s** se o processo ignorar o SIGHUP (visto no teste: processos herdam SIGHUP ignorado).
- Sair do app com terminais persistentes não pede confirmação (`liveTerminalCount` não os conta). Ainda não há "Sair e encerrar tudo" (fatia 3).
Lições: (1) no macOS o socket aceito herda o `O_NONBLOCK` do socket de escuta: sem desligar, a leitura falha na hora e a conexão cai; (2) `dispatch_sync` na própria fila trava o desligamento por ociosidade; (3) um subprocesso herda sinais ignorados do pai.
### Fatia 2: o Claude nos terminais persistentes
- Terminais `claude` (novos, com prompt, retomados ou restaurados) também vão para o ptyd. Hooks, `ProcessProbe` e o envio pelo terminal do Filchr seguem funcionando porque o processo do Claude continua descendente do `shellPid` (agora o pid do shell dentro do ptyd).
- **Adoção só na restauração:** `TerminalSession.adoptOrphans` fica ligado apenas enquanto `restoreTerminals()` roda ao abrir o app. Antes qualquer terminal novo adotava um órfão da mesma pasta (clicar em "novo Claude" pegaria uma conversa antiga). Vários Claude na mesma pasta: tanto faz qual órfão cada um adota, o nome da conversa vem do processo (hooks) e não da ordem.
- **Reanexar um Claude manda SIGWINCH** depois do replay, para ele redesenhar a tela de agora. O shell comum não recebe sinal.
- Defeito achado e corrigido: os terminais herdavam do ptyd a **máscara de sinais** da thread que os criava e nunca recebiam SIGWINCH/SIGHUP (visto no teste do reanexar). O fork agora roda com a máscara vazia; o ptyd também não ignora mais SIGPIPE (sinal ignorado é herdado pelos filhos).

### Fatia 3: sair, segundo plano e processo antigo (respostas do dono: perguntar com "lembrar", parados saem sem perguntar, lista em Ajustes, padrão continua desligado)
- `QuitPolicy` (puro): terminal local avisa sempre; só persistentes parados saem sem perguntar; ocupados (comando em primeiro plano ou Claude trabalhando) perguntam com três botões e "Lembrar minha escolha", que grava `quitWithTerminals` (perguntar, manter, encerrar). "Encerrar tudo" usa `ShellState.endAll()` (esvazia a lista de reabrir) e pede ao ptyd um `shutdown` forçado, que também leva os terminais de segundo plano.
- `hello` do ptyd devolve o **build** (tamanho e data do executável, `PtyBuild`); o app compara com o dele. Diferente (ou ausente) e com terminais vivos: aviso em Ajustes com "Reiniciar agora" (diz quantos encerra); sem terminais vivos: pede `shutdown` sem `force` e o próximo terminal sobe um ptyd novo. Mensagem nova do protocolo: `shutdown` (sem `force` recusa com terminais vivos).
- Terminais em segundo plano (vivos, sem ninguém anexado) listados em Ajustes › Avançado com Mostrar (adota por id; se ele já acabou, não vira card e o ptyd o esquece) e Encerrar (confirma se há comando rodando). Sem item no menu da barra de menus (decisão do dono).
- O padrão **continua desligado**; ligar por padrão (opção A do desenho) fica para depois de uso.
- Defeito achado e corrigido: o ptyd não recolhia (`waitpid`) os processos que encerrava, que ficavam zumbis enquanto ele vivesse.
- Fica para depois: ligar por padrão com o aviso de uma vez, e o snapshot de tela (fatia 4) só se o replay do Claude falhar na prática.

### Continuar uma conversa pelo Filchr: `Filchr claude` por dentro do ptyd (desenho `filchr-continuar-conversa.html`, opção 2; respostas do dono: fazer já, quem se anexa depois assume e derruba o anterior, a conversa que vem para o Filchr vira um card normal)
- Com a persistência ligada, `Filchr claude` cria o Claude no ptyd (`exec claude` pelo shell de login, na pasta atual, com o canal) e prende o terminal onde foi digitado a ele (`PtyAttachRelay`, modo cru, SIGWINCH repassado). `Ctrl-\` solta sem encerrar; fechar a janela também só solta. Sem terminal de verdade, sem ptyd ou com a persistência desligada, segue o jeito de sempre (`FILCHR_PTY=1` força, `FILCHR_NO_PTY=1` impede, `FILCHR_CLAUDE` troca o executável).
- `Filchr attach [id]` entra numa conversa viva (com replay); sem id, entra na única, ou lista. O pedido de anexar passou a dizer **quem** anexa (`client`: "app" ou "cli") e a lista do ptyd devolve `attachedBy`.
- No app, "de segundo plano" passou a ser tudo o que está vivo e não está anexado pelo app (inclusive o aberto em outro terminal). "Mostrar" em Ajustes e "Continuar no Filchr" no menu do card de uma sessão que vive no ptyd assumem a conversa (o terminal de fora é avisado e desconectado: "assumida pelo Filchr/por outro terminal"). Como o card é ligado ao processo, ele passa de "de fora" para terminal do Filchr sozinho.
- Mantém as variáveis do Orca no ambiente (o envio por teclas do Orca cai no terminal e segue para a conversa) e tira as de outro Claude.
- Defeito achado: o cliente fechava o descritor do socket com outra thread ainda lendo dele (número reaproveitável); agora `close()` só desliga e o descritor fecha no `deinit`.

### Continuar no Filchr: mover uma conversa que já roda fora (opção 1 do mesmo desenho; respostas do dono: esperar o ponto seguro, o card some na hora e vira o terminal do Filchr)
- `SessionHandoff.plan` (puro): parada (`done`/`error`) → pronta; trabalhando → esperar o turno; pedindo permissão → bloqueada; sem pid/pasta, processo que não é um `claude` do mesmo usuário (`ProcessProbe.isOwnClaude`), já num terminal do Filchr ou já no ptyd → indisponível, com o motivo.
- `SessionHandoff.run`: SIGTERM, espera até 5 s o processo sumir, só então abre `claude --resume <id>` num terminal do Filchr (`ShellState.continueConversation`, persistente se o ajuste estiver ligado) e tira o card de fora (`dismiss`; os eventos da conversa retomada trazem o card de volta, agora como terminal). Não saiu no prazo: pergunta antes de forçar (SIGKILL, prazo de 2 s); o Filchr nunca força sozinho.
- `HandoffQueue`: "Continuar quando terminar" reavalia a cada mudança das sessões e move quando o turno acaba (vence em 2 h; some se a sessão fechar ou deixar de poder). O card mostra "→ Filchr" enquanto espera.
- Menu do card (`HandoffMenu`): só aparece o que dá para fazer; o motivo de não dar vem num aviso, não no menu. `Interromper e continuar…` fica à parte e oferece "Esperar terminar" como primeira opção.
- Alternativa descartada: matar a sessão de fora ao abrir o app ou ao clicar no card, sem esperar o ponto seguro.
- **Acesso mais fácil (desenho `filchr-continuar-com-um-clique.html`; respostas do dono: V1, faixa sim, texto "Continuar no Filchr", confirmação com "Não perguntar de novo"):** o ícone do terminal vira um menu (`TerminalIconButton`) nas sessões que rodam fora, na lista do notch e nos quatro cabeçalhos da conversa: "Abrir no <terminal de origem>" e "Continuar no Filchr…" (parada), "quando terminar" e "Interromper…" em vermelho (trabalhando), item desabilitado com o motivo (pedindo permissão) e "Assumir no Filchr" (vive no ptyd). Sessão que já está num terminal do Filchr mantém o ícone de sempre. A tela da conversa ganha uma faixa curta com o botão principal (dispensável por conversa); no card do app a etiqueta "de fora" também abre o menu. Os itens e a faixa vêm de `TerminalMenuModel` (puro, testado por tabela); o clique direito usa os mesmos itens. A confirmação do caso "parada" tem "Não perguntar de novo" (`confirmHandoff`, também em Ajustes).
- Fica para validar com uma conversa real do Claude: o sinal que ele trata melhor para sair (o desenho usa SIGTERM e mostra o resultado antes de qualquer força) e se o `--resume` mantém o identificador (nesta sessão manteve).

## Estado do 6 (sem notch, fatia 1)
Feito: `NotchMetrics` com `topInset` e `isFloating` (`.floating(menuBarHeight:)`), `FloatingPlacement` (altura da barra de menus, retângulo da pílula e faixa de gatilho, puro), `PillShape` (topo reto com notch, cápsula flutuando), janela com a folga de cima, borda de 1 pt e sombra, escondida = não desenha nada, ajuste "Forçar o modo sem notch (teste)" e `FILCHR_FORCE_NOTCHLESS=1`. 8 testes e capturas dos estados.
Desvios e limites desta fatia:
- A folga de cima é lida **uma vez, ao abrir o app** (barra de menus + 6 pt). Em apps em tela cheia (barra escondida) a pílula fica 30 pt abaixo do topo em vez de subir; seguir a barra ao vivo (mudança de Space e de tela) fica para a fatia 2.
- "Forçar sem notch" vale **ao abrir o app** (a escolha do hospedeiro é feita na criação da janela).
- Escondida, a pílula flutuante deixa de existir na tela e vira uma faixa de gatilho de 4 pt no topo, na largura da pílula fechada. Atalho global, escolha de tela e a posição "colada ao topo" ficam para as fatias 2 e 3.
- Não consegui capturar a tela real nesta sessão (sem permissão de gravação de tela): o desenho foi conferido por captura de renderização e a geometria por testes puros; a posição real na tela fica a validar pelo dono com o modo forçado.

## Conceitos para estudo
Daemon/client e supervisão de processo, ring buffer e backpressure, strangler fig por fatias, graceful degradation, âncora de comentário com reconciliação, join por chave derivada sem chamada nova, cache com TTL, host abstraction, função pura com injeção de leitura (`readGit`).
