# ADR: Aprovações com prévia, atalhos, regras "sempre permitir" e auditoria

Data: 2026-10-23 · Status: implementada na branch `melhorias-aprovacao` (testes e prévia por captura; ainda não usada no dia a dia) · Projeto: Filchr · Continua `2026-09-30-arquitetura-modular-filchr.md` (agentes) e a regra de segurança do README ("40 s sem resposta, o terminal decide")

## Contexto
O notch existe para **decidir** (ADR 2026-10-09). Hoje cada pedido de permissão interrompe o fluxo, e quem aprova vê só o comando (ou o caminho do arquivo), nunca o que o Edit ou o Write vai gravar. Não havia rastro do que foi aprovado, nem como liberar o que se repete (`git status`, `swift test`) sem abrir mão da leitura.

## Decisões
1. **Prévia do que será gravado.** O hook monta um `ApprovalPreview` a partir do `tool_input` (Edit, MultiEdit, Write; até 3 edições, 2 000 caracteres por lado) e o põe no evento do pedido. A mini desenha até 6 linhas de diff e cresce o necessário (`NotchLayout.miniPreviewHeight`, função pura). Linhas editadas elidem o começo igual (`…`) para a mudança não ficar cortada à direita. Nada é lido do disco: só o que já passa pelo hook.
2. **Atalhos globais só enquanto há pedido.** ⌥⌘Y aprova e ⌥⌘N nega o da vez (FIFO, o que a mini mostra), por Carbon `RegisterEventHotKey` (sem permissão de acessibilidade), registrados e liberados conforme existe pedido aberto. A regra da mini vale: perigoso e perguntas do Claude (`manual`) não são aprovados por atalho, o ⌥⌘Y abre a lista (`ApprovalHotkeyAction.resolve`, puro).
3. **"Sempre permitir" é política, não atalho de UI.** `ApprovalPolicy` (puro) cria e avalia regras `ApprovalRule` (ferramenta + prefixo do comando + pasta do projeto + validade de 8 h). O **hook** avalia as regras antes de perguntar (decisão onde o pedido nasce, sem latência de UI); o app só cria, lista e revoga (`rules.json`, gravação atômica; interruptor geral no próprio arquivo). Invariantes testadas: nunca para comando perigoso (`Risk`), comando composto (`; && | $( ) < >` crase, quebra de linha, barra invertida), caminho sensível (`.env`, `.ssh`…), perguntas e planos, MCP; arquivo só dentro da pasta do projeto e sem `..`; programa genérico (`npm`, `python`, `git` fora de subcomandos de leitura…) só vale para o comando inteiro.
4. **Auditoria.** Toda decisão grava uma linha em `~/.filchr/audit.jsonl` (quando, projeto, ferramenta, detalhe de até 240 caracteres, decisão aprovada/negada/automática/terminal, via mini/lista/atalho/regra, id da regra). Rotação em 2 MB. Só local. Quem decide grava: o app nas decisões da UI, o hook nas automáticas e nos tempos esgotados.
5. **Caminho estável dos hooks.** O `settings.json` do Claude guarda `~/.filchr/bin/Filchr`, um link simbólico para o binário real (`StableBinary`). Rebuild ou mudança de pasta repontam o link; `scripts/doctor.sh` confere.
6. **Andamento das tarefas.** O hook lê o `TodoWrite` e o evento carrega `todos {done,total,current}`; as linhas mostram "3/7". A lista é herdada pelos eventos seguintes e some quando um turno novo começa depois de concluída (`SessionStore.carryTodo`).

## Opções descartadas
- **Regra avaliada no app** (o hook sempre pergunta e o app responde sozinho): acrescenta latência e depende do app estar aberto e atento; o hook já é quem decide "sem app, o terminal decide".
- **Regra por padrão amplo (glob/regex do usuário):** poderoso demais para um botão; o prefixo de 1–2 palavras com bloqueio de comando composto cobre o uso real com muito menos risco. Revisitar se faltar.
- **Resumo no fim do turno na mini (cartão de conclusão):** a primeira linha da resposta já aparece na lista; um cartão de conclusão exige a altura da mini virar função do estado da loja. Fica para depois.
- **Atalhos sempre registrados:** roubariam ⌥⌘Y/⌥⌘N do app em primeiro plano o tempo todo.

## Consequências
- O hook ganhou código de segurança (política) e passa a escrever em dois arquivos novos; falha de leitura ou escrita nunca trava o Claude (o hook segue sem decisão e o terminal pergunta).
- A mini fica mais alta quando há prévia; a janela do notch já tem o maior tamanho possível, então só o desenho muda.
- `FILCHR_DATA_DIR` isola a pasta de dados em testes de ponta a ponta (o `Filchr install` ainda grava no `~/.claude/settings.json` real sem `--settings-path`).

## Riscos e lições
- **Um teste mexeu na configuração real:** um `HOME` temporário não vale para o `install` (ele usa o diretório do usuário). O backup que o próprio instalador faz permitiu desfazer byte a byte. Regra: testes de ponta a ponta usam `--settings-path` e `FILCHR_DATA_DIR`, e se conferem com `git diff` / `ls` no diretório real depois.
- **Cópia de binário do sistema perde a assinatura** (o macOS mata o processo e gera relatório de crash que o `doctor` conta): para fingir um processo "Filchr" vivo, reassinar a cópia.
- **Staging de trechos com `-U0` pode ordenar errado** argumentos de uma chamada de duas linhas: sempre compilar a árvore do índice (`git checkout-index`) antes de commitar um commit parcial.

## Conceitos para estudo
Policy engine (política separada da apresentação), allowlist com escopo e TTL, defesa em profundidade (regra + classificador de risco + bloqueio de comando composto), audit log append-only, fail-safe/graceful degradation (sem app, o terminal decide), decisão na fronteira de origem (hook) vs na UI, função pura com `now` por parâmetro, link simbólico como indireção estável.
