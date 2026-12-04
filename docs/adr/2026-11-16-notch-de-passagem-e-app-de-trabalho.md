# ADR: O notch de passagem e o app de trabalho (2026-11-16)

Status: aceita pelo dono em 2026-11-16; fatias 1, 2 e 3 implementadas no mesmo dia (branch `ux-ajustes-ab`, notch novo atrás do ajuste) · Projeto: Filchr · Substitui a decisão 1 ("papel de cada interface") e parte da 2 ("a seção Repos do app saiu") de `2026-10-09-app-em-tela-unica-e-papel-do-notch.md`
Desenhos aprovados (privados do dono): versão escolhida e Repos em https://claude.ai/artifact/SLtniRJSiderMHxj6JkuNj · alternativas de layout em https://claude.ai/artifact/5sKxFuoksiHuPvgfP7hBoE · decisões finais em https://claude.ai/artifact/V5v4xPQiwMytmdmdzGcUAS

## Contexto
A regra de 09/10 dizia "notch para ver e decidir, app para trabalhar". Na prática o dono usa o notch para outras três coisas que a regra deixava de fora: **abrir um projeto** (terminal ou Claude, pelos botões ›_ e ✳ da aba Projetos), **falar com o Claude** pelo terminal dentro da pílula e **saber quando o board quebra** ou chega item no nome dele. Ao mesmo tempo, o notch acumulou quatro abas (Agentes, Projetos, Repos com Board/PRs/Pipelines, Música) e Notas, que não tem uso (pasta vazia em 2026-11-16). Aprovações são raras (41 pedidos em 22.500 eventos), porque o dono usa um modo permissivo do Claude.

Objetivo declarado: uso pessoal e portfólio; venda só depois, se fizer sentido.

## Opções consideradas
1. **Manter a regra antiga e tirar Projetos do notch.** Simples de explicar, mas contraria o uso real (abrir projeto é o uso principal).
2. **Notch sem abas** (sessões em cima, "Abrir projeto…" com recentes embaixo, avisos no meio). Menos cliques para abrir projeto; a pílula fica alta e a fileira de terminais vira linhas de sessão. Foi a primeira escolha do dono e depois trocada.
3. **Seis layouts comparados** com os mesmos dados (abas com contadores, caixa de entrada com filtros, três blocos de resumo, barra de ícones lateral, duas colunas, faixa de terminais).
4. **Abas com contadores (escolhida).** Pouca altura, uma lista por vez, o número na aba diz onde olhar.

## Decisões
1. **Regra nova de fronteira: tempo de interação.** No **notch** fica o que se faz de passagem (menos de 30 s, sem sair do que se está fazendo): ver agentes, aprovar, abrir um projeto, falar com o Claude, saber de um aviso. No **app** fica o que pede atenção por minutos: ler e editar arquivo, diff, revisão, histórico, Board/PRs/Pipelines, ajustes.
2. **Notch aberto com três abas e contadores:** **Agentes** (todas as sessões do Claude, de dentro e de fora, com aprovação na linha), **Terminais** (os terminais abertos no Filchr; clicar abre o terminal na pílula; os de Claude aparecem também em Agentes) e **Repos** (só avisos). O contador é laranja quando algo pede você, vermelho quando algo quebrou, cinza quando é só quantidade; zero não aparece.
3. **"＋ Novo" no cabeçalho**, em qualquer aba: busca de projetos por cima da aba, com os recentes; ⏎ abre o Claude, ⌘⏎ um terminal, ›_ e ✳ na linha; os grupos ficam em "Todos os projetos". Substitui a aba Projetos (os terminais abertos dela viram a aba Terminais).
4. **Avisos de Repos: o que pede ação sua.** Avisam no notch (número na aba, cartão na pílula fechada e, nos marcados, som): build ou check falhou, item novo no seu nome, você revisa / item entrou em revisão, conflito, mudanças pedidas, aprovação de ambiente. Comentário novo e PR pronto viram só contagem no app; parado e crítico são estado, não acontecimento, e ficam só no app.
5. **Cada aviso é um *deep link*.** Clicar na linha abre o app no item, com o detalhe; "Azure ↗" abre o link direto. O cartão da pílula fechada ganha "Ver no app" ao lado de "Dispensar".
6. **Repos volta ao app** como item da barra lateral, abaixo de Projetos, com ponto vermelho quando há aviso; o centro mostra Board, PRs e Pipelines com o item do aviso marcado.
7. **Música vira faixa fina** embaixo das abas, só quando toca (capa, nome, ⏸ e ⏭). A aba Música sai do notch; o player completo continua no app.
8. **Notas sai do notch** (módulo desligado, não apagado: as ferramentas do MCP continuam no código).
9. **Aba ao abrir:** a do aviso mais urgente (pedido → Agentes; quebra → Repos); sem aviso, a última usada. Depois de visto, o aviso deixa de puxar a aba.
10. **Uma tabela de prioridade só, na casca.** Pedido > compromisso em menos de 10 min > concluída não vista > CI falhou > música > limite de uso (a partir de 85% sobe para o 2º lugar). A mesma tabela decide a pílula fechada, o cartão e a aba ao abrir.
11. **Calendário, fatia 1 (só leitura, EventKit):** faixa roxa (cor única, fora das cores de estado) acima das abas quando falta menos de 1 h para um compromisso, com "Entrar" quando há link; clicar mostra o dia (compromissos e lembretes). Fonte: as contas já cadastradas no macOS, sem login próprio nem cópia dos dados. **Fatia 2** (depois): lembretes criados pelo Claude pelo MCP, ligados à sessão que os criou, sempre com confirmação no notch.

## Checklist
- **Fronteiras e acoplamento:** sim. Os módulos (Agentes, Terminais, Repos, Música, Calendário) continuam entregando resumo, alerta e lista pelo contrato `NotchModule`; muda só onde a casca os apresenta. Nenhum módulo conhece outro.
- **Dados e consistência:** a prioridade vira uma tabela única (decisão 10). O calendário não guarda cópia (EventKit é a fonte).
- **Falhas:** sem permissão de calendário, a faixa não aparece e os Ajustes dizem por quê; sem Azure, a aba Repos mostra o estado e some do contador.
- **Segurança:** permissão de Calendário e Lembretes pedida só ao ligar o módulo; a fatia 2 só cria lembrete com confirmação (lista fechada de ferramentas do MCP).
- **Testabilidade:** a tabela de prioridade, a escolha da aba ao abrir, a janela de 1 h e a classificação dos avisos são funções puras com teste; as telas têm capturas de referência.
- **Migração e rollback:** fatias atrás de um ajuste ("Notch novo"), ligado por padrão só quando a fatia 1 estiver validada; o layout antigo continua até lá.
- **Evolução futura:** um módulo novo vira uma aba (ou um contador numa aba) sem mexer nos outros; o mesmo *deep link* serve para notificação do macOS no futuro.

## Consequências
- Abrir um projeto deixa de exigir trocar para a aba Projetos e abrir o grupo (o "＋ Novo" está em todas as abas).
- O board perde espaço no notch; quem quiser ler o board abre o app. Em troca, o notch só fala quando algo pede ação.
- Some do notch: a aba Projetos como lista de grupos (vira "Todos os projetos"), Board/PRs/Pipelines, a aba Música (aleatório, repetir, volume e letra ficam só no app) e Notas.
- Volta trabalho que a ADR de 09/10 tinha tirado: a seção Repos no app.

## Riscos
1. **Regressão por consolidação** (lição da ADR de 09/10). Antes de remover a aba Projetos, inventariar as ações dela e dar um lugar a cada uma: ⏎ Claude, ⌘⏎ terminal, ⌥⏎ Terminal do macOS, ↗ abrir no app, ±N do git, "+" adicionar pasta, arrastar pasta, grupos e "pastas sem git", chips dos terminais abertos. Da aba Música: aleatório, repetir, volume, letra.
2. **Aba que "pula" sozinha** pode irritar. Mitigação: só puxa por aviso ainda não visto, e o teste cobre a sequência ver → fechar → abrir.
3. **Altura variável da pílula** (faixa de compromisso + faixa de música + lista). Mitigação: as faixas entram na conta de altura da casca, com teste de layout como os de hoje.
4. **Permissão do Calendário** num app assinado sem conta paga: validada no spike B da Fase 0; a assinatura estável mantém a permissão entre builds.

## Plano em fatias
1. **Abas novas:** Agentes, Terminais e "＋ Novo" (com o inventário do risco 1); música como faixa; Notas desligada. Atrás do ajuste.
2. **Repos:** aba de avisos com *deep link*; Repos de volta ao app na barra lateral; "Ver no app" no cartão da pílula fechada.
3. **Prioridade única e aba ao abrir:** a tabela da decisão 10 na casca, usada pela pílula fechada e pela abertura.
4. **Calendário, leitura:** faixa de compromisso, dia num clique, lugar na pílula fechada.
5. **Calendário, lembretes pelo Claude** (depois de usar a 4 por algumas semanas).

## Padrões
*Progressive disclosure* (o notch mostra o resumo, o app o detalhe), *event notification* com *deep linking* (o aviso carrega o id do item e qualquer superfície sabe abri-lo), tabela de decisão como *single source of truth* de política, *local-first* (EventKit, sem servidor nem OAuth), *feature toggle* para a migração.

## Estado da implementação (2026-11-16)
- **Fatia 1** (`8dc14f9`): abas com contador, aba Terminais, "＋ Novo" (o painel de Projetos inteiro, sem a fileira de terminais: nenhuma ação da aba Projetos se perdeu), faixa fina de música; atrás de Ajustes › Geral › "Notch novo". Ainda sem a lista de recentes no "＋ Novo".
- **Fatia 2**: aba Repos só com avisos (`ReposAlertsPanel`), Repos no app pela barra lateral (`ReposAppView`, `ReposSidebarRow`) com um ponto de entrada (`ShellState.openReposInApp(alertID:)`), regra de superfície por tipo (`CIAlert.Kind.notchSurface`: cartão, faixa ou só no app). Decidido na implementação: a faixa de notícias fica só com notícia (item novo, item em revisão) e o cartão com pendência; comentário novo deixou de tocar som. O cartão ganhou ✕ e ↗ como ícones para caber "Ver no app" sem cortar. O destaque no app é o aviso em cima do painel; rolar até a linha exata ficou para depois.
- **Fatia 3**: a tabela já existia (`AlertPriority` + `AlertArbiter`); mudou a ordem (`standardOrder`: pedido, compromisso, concluída, erro, música, limite) e entrou `Alert.urgent` para o limite ≥ 85% ficar logo depois do pedido. A aba ao abrir é a regra pura `OpeningTab.decide`, aplicada por `ShellState.applyOpeningTab` quando a pílula abre; uma pendência de CI puxa a aba Repos uma vez (`pulledAlerts`) e volta a puxar só se a causa sumir e voltar. Decidido na implementação: com um terminal à vista na pílula, ela não troca de aba. O erro de agente (sessão do Claude com erro) ficou junto do erro de CI, no mesmo tipo.

## Revisão (2026-11-16, tarde): tela única no lugar das abas
Depois de usar as abas (fatias 1 a 3), o dono pediu uma tela só, sem abas, com três coisas juntas: o que roda agora (agentes e terminais), abrir um novo e o que está no nome dele no Azure (Board, PRs e Pipelines). Desenhos: quatro versões em https://claude.ai/artifact/Dqvy112fCgGSzrLK3a8hyf (escolhida a A, "três seções empilhadas") e cinco formas do "Abrir" em https://claude.ai/artifact/URd7ogppULAEm7Cg2EqW1y (escolhida a 1, "barra de comando").

**Decisões novas** (substituem as decisões 2, 3 e 9; as demais continuam):
- **Uma tela, em três blocos, nesta ordem:** "Agora" (sessões do Claude por urgência e, depois, os terminais comuns vivos; até 3 linhas, "+N" mostra todas), "No seu nome · Azure" (avisos primeiro, depois os itens do board no seu nome; até 4 linhas finas de uma linha; o título leva ao app) e, no pé, o "Abrir".
- **"Abrir" é uma barra de comando** no pé: um campo "Abrir Claude ou terminal em…" e, embaixo, os 3 projetos usados mais recentemente. Digitar troca os recentes pelos resultados (até 4). ⏎ abre o Claude no primeiro resultado, ⌘⏎ um terminal, ↑↓ escolhe; o recente abre o Claude no clique e o terminal pelo ›_ dele. Grupos entram pelas pastas de dentro.
- **Ranking de uso recente:** o Filchr passa a guardar quando cada projeto abriu um terminal ou um Claude (*MRU*), em `UserDefaults`, sem cópia de mais nada.
- **Sem abas, a aba ao abrir (decisão 9 e `OpeningTab`) deixa de valer** no notch novo; a ordem de urgência continua dentro de "Agora" e na asa da pílula fechada (decisão 10).
- A música continua como faixa fina, entre o Azure e o "Abrir".

**Opções descartadas:** seções que abrem e fecham (mais baixa, mas um clique para ver a outra área), duas colunas (cobre muita tela), lista única por urgência (mistura tipos); para o "Abrir": blocos de projeto, botão dividido, dock com iniciais (os projetos da Acme se confundem) e linha com dois botões.

**Consequência:** o código das abas das fatias 1 a 3 (`ViewModeTabs` com contadores, `TerminalsTabPanel`, `ReposAlertsPanel`, `OpeningTab`) fica sem uso no notch novo; sai numa limpeza depois de a tela única ser validada.

**Ajuste do "Abrir" (2026-11-16, fim do dia):** desenho em https://claude.ai/artifact/PE1Z1RjrWc7yudA8di2ns9, escolhida a C ("só fixos; recentes ao focar"). Parado, só os fixos (`LauncherPins`, até 4, guardados nos Ajustes em `launcherPinned`, na ordem do dono); campo com foco e vazio, a lista dos recentes; digitando, os resultados, com os fixos primeiro. A busca acha qualquer pasta dos projetos e grupos, com ou sem git (marcada "sem git"); a tentativa de mostrar só repositórios foi desfeita a pedido do dono. Fixos (escolha do usuário) e recentes (derivados do uso, `ProjectUsage`) ficam separados e só se juntam na tela. Descartadas: fixos e recentes na mesma linha (A) e em duas linhas (B).
- **Fatia 4 (calendário, leitura), 2026-11-17:** feita no desenho B escolhido pelo dono, que ajusta a decisão 11 à tela única: em vez de "acima das abas", a faixa roxa entra no topo do notch aberto a 1 h ou menos do próximo compromisso (com "Entrar" se o evento tem link de reunião); clicar abre o dia ali mesmo, e com mais de 1 h o próximo fica no rodapé. Na pílula fechada o compromisso entra na asa a 10 min ou menos (decisão 10). O módulo é `CalendarStore` (EventKit, relê quando o macOS avisa mudança e a cada 5 min) + `CalendarAlertSource` (o contrato de alertas) + as regras puras de `CalendarDay`. Pendente para depois: um ícone pequeno para abrir o calendário quando quiser (pedido do dono; desenhar), as agendas escolhidas nos Ajustes e a fatia 2 (lembretes).
- **Calendário quando quiser, 2026-11-17:** escolhido A + 2 (desenho em https://claude.ai/artifact/7MJABjLJP5xG6fjUbe6b6Z): ícone no cabeçalho do notch com ponto roxo a 1 h ou menos; abre a semana (7 dias a partir de hoje, um dia por vez), que ocupa o notch sozinha até fechar. A faixa e o rodapé abrem o mesmo calendário (some o "dia embaixo da faixa" da entrega anterior: um jeito só de ver o calendário). O `CalendarStore` passa a ler 7 dias; a semana é a regra pura `CalendarDay.week`. Descartados: ícone no rodapé (B) e na pílula fechada (C); o dia só (1) e o mês (3).
