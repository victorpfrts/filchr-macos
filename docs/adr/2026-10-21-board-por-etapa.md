# ADR: Board agrupado por etapa, com as etapas descobertas no Azure

Data: 2026-10-21 · Status: aceita (desenho validado pelo dono; implementação no branch `board-por-etapa`) · Projeto: Filchr · Continua `2026-10-03-repos-e-ci.md` (decisões 8 a 11)

## Contexto
No print do dono, a aba Board agrupava por posse ("No meu nome") e por etapa ("Em Code Review") ao mesmo tempo: o mesmo item aparecia duas vezes, a etapa era só texto cinza no meio de autor, tempo e PRs, e "seu item" repetia o filtro "Só meus".
A consulta real (só leitura, `az`, org `acme-org`, 2026-10-21) mostrou o que o desenho precisava respeitar:
- Os estados variam **por tipo de item**. Bug e User Story têm 11 a 12 estados (New, Aprovado, Ref. Técnico, Pronto para desenvolver, Em desenvolvimento, Code Review, Homologação, Aguardando liberação para Deploy, Pronto para produção, Done, Removed; o Bug tem ainda "Em análise"). Task tem 4. Correção Homolog tem Em andamento, Resolvido, Invalidado.
- "Fazendo" tem três nomes (`Em desenvolvimento`, `In Progress`, `Em andamento`). A ordem que a API devolve não é confiável entre projetos ("Em análise" vem em segundo no Acme e em último no Planejamento). A **categoria** (Proposed, InProgress, Resolved, Completed, Removed) é estável.
- Coluna do board não é estado (item #1101: estado `Code Review`, coluna `Code Review (PR)`), e as colunas são por time (6 times no Acme).

## Decisões
1. **Agrupar só por etapa** (solução B). Posse deixa de ser grupo e vira a barra azul na borda do card; o nome do dono só aparece quando é outra pessoa. Só aparecem etapas com item.
2. **Tempo que avisa** (solução E), com dois níveis globais (3C): "parado" e "crítico". Padrão de **2 dias (parado) e 7 dias (crítico)**, configuráveis (substitui os 7 e 21 dias de antes, que valiam só para o item em revisão). O tempo é o `StateChangeDate`, que o app já lê.
3. **Etapas descobertas, não escritas no código.** Estados e categorias vêm de `wit/workitemtypes/{tipo}/states`, lidos só para os (projeto, tipo) dos itens que o board trouxe e guardados por 6 horas. A linha do fluxo parte do tipo com mais estados, põe os estados dos outros tipos no fim da própria categoria e ordena por categoria. Ajuste manual na frente (1B). Estado desconhecido vai para "Outros", no fim, e nunca some. Se a descoberta falhar, o board usa o que há nos itens.
4. **"Todos" com etapas escolhidas** (2C). A consulta traz só as etapas marcadas (padrão: Em desenvolvimento e o estado de revisão), o que cabe no teto de 200 do WIQL e evita buscar o time inteiro.
5. **Recolhidos como hoje:** só `ciResolvedStates` (hoje "Resolvido", que é o estado do tipo Correção Homolog). Não recolhe por categoria.
6. **Camadas:** núcleo puro (`BoardStages`: ordenar, agrupar, nível de atraso), descoberta na borda (cliente HTTP), tela só desenha.

## Opções descartadas
- **Colunas do board como fonte de etapas:** dependem de time e de board existente (3 dos times testados nem têm o board "Stories"), e coluna não é estado.
- **Etapas fixas no código:** quebram quando o processo muda e já estavam erradas para dois dos tipos.
- **Unir "In Progress" e "Em desenvolvimento" por apelido (1C):** esconde o estado real e cria uma tabela a manter.
- **"Todos" completo com corte em 200 (2B):** sem paginação, itens antigos somem em silêncio.
- **Limite por etapa (3B):** precisão a mais para uma tabela acoplada aos nomes do Azure. Pode vir depois sobre os dois níveis globais.
- **Chip de etapa no card (A) e trilho de progresso (C):** o dono ficou só com B + E.

## Consequências e riscos
- Cada tipo de item tem o seu fluxo, então a linha única é uma aproximação: "In Progress" da Task aparece depois de "Aguardando liberação para Deploy" até o dono pôr a ordem manual.
- A descoberta custa uma requisição por (projeto, tipo) dos itens lidos, a cada 6 h (em paralelo, só GET). Um processo do Azure alterado leva até 6 h para aparecer, ou um reinício do app.
- "Todos" deixa de ser "todos": mostra só as etapas escolhidas. A tela precisa deixar isso evidente.
- O aviso de "item entrou em Code Review" continua usando o `reviewState` e não muda.
