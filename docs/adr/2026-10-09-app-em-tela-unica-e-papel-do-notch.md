# ADR: O app em tela única e o papel do notch (2026-10-09)

Status: implementada em 2026-10-09 (branch `editor-v2`); **decisão 1 e a saída da seção Repos do app substituídas por `2026-11-16-notch-de-passagem-e-app-de-trabalho.md`** · Projeto: Filchr · Substitui em parte `2026-10-08-tela-cheia-como-janela.md` (o modo "cobrir a tela" saiu) e `2026-10-07-v2-mudancas-arquivos-e-edicao.md` (ler e editar deixaram a pílula)
Desenho navegável: partes 8 a 13 de https://claude.ai/artifact/E3FtzQitjJgdToVH3J1TB2 (privado do dono)

## Contexto
Depois da V2 e da janela de aplicativo, o mesmo trabalho existia em três lugares: a pílula expandida (detalhe do projeto, diff, arquivo e edição), o painel esticado até a tela e a janela. O dono usa **a janela** (terminal e arquivos) e, nela, Agentes e Projetos; quase não usa CI e CD. As abas do notch e as do app compartilhavam o mesmo estado (`shell.choice`): mexer numa mexia na outra. O app tinha duas telas (Agentes, com cards; Projetos, com coluna e fileira de terminais) para o mesmo conjunto de sessões.

## Decisões
1. **Papel de cada interface.** O **notch** é ambiente e decisão (ver de relance, aprovar ou negar, iniciar um terminal ou Claude, música, notas, **Repos/CI** com o clique que leva à Azure). O **app** é o espaço de trabalho (ler, ver diff, editar, revisar). A passagem é um ponto só: `ShellState.openInApp` (↗ numa linha de projeto, ±N na sessão).
2. **Saíram:** a aba **Agora** (repetia Agentes), o **detalhe do projeto na pílula** (Mudanças, Sessão, Arquivos, diff, arquivo e edição), a seção **Repos do app** (`ReposFullscreen`) e o **painel esticado** (a tela cheia é só a janela; sem o ajuste "Ao abrir a tela cheia").
3. **Uma tela só no app.** No topo a **faixa de sessões** (um card por sessão ou terminal); no centro o terminal, a conversa, o diff ou o arquivo; à esquerda, opcional, a **barra lateral** de projetos (Mudanças, Sessão, Arquivos). Sem abas Agentes | Projetos e sem fileira de terminais. A barra liga com ⌘B ou pelo botão, **começa desligada e lembra a última escolha**; o que chega do notch a mostra só naquela vez, sem trocar a escolha guardada; some sozinha abaixo de 900 pt. **Acompanha o card escolhido** (abre o projeto dele, inclusive o grupo que o contém).
4. **Notch e app independentes.** O app não lê nem grava `shell.choice`; o ⌥Tab só afeta o notch.
5. **Faixa de sessões** (regras puras em `FullscreenAgents`): fila única na ordem da pílula; **trilho** colorido de estado, palavra do estado e cronômetro de quem roda; **contadores** no topo que filtram (sem mudar a ordem); concluída já vista **esmaece aos 15 min e sai aos 30**, só se for de fora (um terminal vivo do Filchr nunca some); etiqueta "de fora" e borda tracejada nas sessões de fora; o Claude usa a **estrela da pílula** (mesmo movimento) e o terminal comum, o bloco `>_`.
6. **Fechar o terminal pelo card** (✕ com confirmação se há o que perder, o mesmo estado do ⌘W).
7. **Atalhos** saíram da barra de baixo e viraram a página **Atalhos** dos Ajustes (catálogo único em `ShortcutCatalog`).

## Opções descartadas
- **Agrupar a faixa por estado ou por projeto** (rótulos e filetes): implementado, testado com o dono e **desfeito** no mesmo dia (a fila única por urgência com trilho e filtro resolve; agrupar movia o card de lugar). A regra de tipo e a de projeto do card ficaram.
- **Manter a edição na pílula:** o dono a pediu na V2, mas deu a prioridade ao app; "Abrir no app" a substitui (reversível).
- **Lista vertical de sessões na barra lateral** e **faixa compacta**: não necessárias.
- **Player dentro da lista de Agentes** (para recuperar o fundo de álbum da aba Agora): descartado a pedido do dono. A aba Música mostra a capa com as barras (como a pílula fechada) tocando, e o ícone do Spotify sem música.

## Consequências
- Menos código e menos testes duplicados: saíram o painel, o resumo e a altura da aba Agora, `GitDetailView`, `ReposFullscreen`, o estacionar da tela cheia ao trocar de app e o ramo de painel nas teclas.
- O app passa a ter **uma** forma; o que é do app não pergunta qual é o hospedeiro.
- Um clique a mais para ler um arquivo a partir do notch.

## Riscos e lições (aprendidas na implementação)
- **Regressão por consolidação (duas vezes):** ao remover a fileira de chips, sumiu o ✕ que fechava o terminal; ao remover a aba Agora, sumiu o player com a capa de fundo. Antes de apagar uma tela, listar as **ações** e os **componentes** que ela continha, não só o que ela é.
- **Dois escritores do mesmo estado:** a pílula escrevia a posição do mouse no campo de hover compartilhado com a janela (o dono alternava 1 ↔ 0 a cada movimento e o card piscava), e o app e o sistema disputavam o cursor com o app ativo. Regra: um dono por modo (a pílula não escreve com o mouse na janela; com o app ativo manda o sistema, por áreas de cursor).
- **Layout estável:** o que depende do mouse para existir muda as áreas de clique sob o mouse. Tempo, ícones e ✕ ocupam o mesmo lugar (só a opacidade troca); a mãozinha só vale com o elemento visível.
- **Estado temporal perdido na persistência:** o aviso de CI guardava que existia, não desde quando; cada reinício recomeçava as 24 h. Agora guarda a hora de origem.
- Medir antes de adivinhar: o diagnóstico por arquivo-bandeira `~/.filchr/hoverlog` (só escreve se o arquivo existir) achou a causa do piscar em um registro de 426 linhas.

## Estado da implementação (2026-10-09, `editor-v2`)
Feito, com testes e capturas: tudo acima. Suíte de 864 testes; 49 capturas de referência.
Não conferido por mim no app (só por testes e captura): o movimento da estrela e do arco do terminal; o cursor da pílula com a janela aberta (corrigido por hipótese, `dc0608c`); o ±N levando ao projeto dentro de um grupo.
Pendências: o ajuste da capa do álbum na aba Agora foi removido; `ViewMode.mesclado` e `ListExtras.strip` ficaram só por compatibilidade com ajustes antigos; filtros do git (`GIT_ATTR_SOURCE`) ainda só nos retratos, não no `status` e no `diff` comuns.

## Atualização (2026-10-15): barra lateral estilo Zen, com modo compacto
A decisão 3 foi revista: a faixa de sessões no topo saiu e a **barra lateral passou a levar a lista de sessões na vertical**, o resumo, o histórico, os ajustes e os botões da janela. Ela **começa ligada** (chave `appSidebarOpen`). ⌘B alterna entre **fixa** (ancorada) e **compacta**: compacta, a barra some de verdade (e os botões da janela com ela); o mouse na borda esquerda (≤ 6 pt) a faz surgir **flutuando** sobre o conteúdo, e ela fecha quando o mouse sai com folga. O botão de fixar a ancora de novo. Regras puras e testadas em `WindowChrome` (`sidebarShown`, `revealed`, `lightsVisible`); o estado transiente é `ShellState.sidebarRevealed`. Alternativa descartada: mostrar os botões com o mouse no canto superior esquerdo (confuso e sem relação com a barra). Padrão: *auto-hide sidebar / compact mode* com histerese (folga na saída para não piscar).
