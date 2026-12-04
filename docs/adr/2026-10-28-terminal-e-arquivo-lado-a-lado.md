# ADR: Terminal e arquivo lado a lado (2026-10-28)

Status: fatias 1 a 3 implementadas, a validar no uso pelo dono · Projeto: Filchr · Continua `2026-10-07-v2-mudancas-arquivos-e-edicao.md`

## Contexto
Na tela cheia, abrir um arquivo ou diff trocava o terminal por ele (`ProjectsDetailPane` era um `if / else if / else`). O dono perdia de vista a sessão enquanto lia ou editava, e o terminal era desmontado a cada abertura.

## Opções
1. **Split com o terminal sempre montado (escolhida).** Lado a lado; empilhado quando a coluna é estreita.
2. **Manter a sobreposição e só facilitar a volta (botão, atalho):** descartada. Não resolve ver os dois ao mesmo tempo.
3. **Abas únicas com terminal e arquivos como abas irmãs:** descartada. Obriga a escolher um por vez, como hoje.

## Decisão
1. **Layout separado do conteúdo.** `ProjectsDetailPane` desenha o terminal no mesmo lugar da hierarquia, com ou sem o painel de arquivo ou diff. `AnyLayout` troca o eixo (lado a lado ↔ empilhado) sem recriar o terminal.
2. **Regras puras em `DetailSplit`** (eixo por largura, limites, tamanhos), testadas sem interface. Abaixo de 760 pt de coluna, empilha; nenhum painel passa de 75% nem abaixo de 240 pt.
3. **Divisória arrastável**; a fração vale ao soltar e fica em `UserDefaults` (`filchr.editorFraction`), global por enquanto (por projeto fica para depois).
4. **Pedir um terminal não fecha mais o arquivo** na tela cheia (`dismissViewerForTerminal` só age na pílula, onde o arquivo ocupa o lugar da lista). Arquivo com alterações não salvas segue aberto; a pergunta aparece só ao fechá-lo.
5. O botão do cabeçalho passa de "Voltar ao terminal" a "Fechar o arquivo" (e "Fechar o diff"); Esc continua fechando.

## Fatias 2 e 3 (mesmo dia)
6. **Abas múltiplas (`ViewerTabs`).** Cada aba tem o próprio `FileViewerStore`, então o texto não salvo e o desfazer sobrevivem à troca de aba. `shell.viewer` virou a aba à vista (ou um visualizador vazio). Clique simples abre uma aba de PRÉVIA (itálico) que o próximo clique simples reaproveita; clique duplo (na árvore ou na aba) ou começar a editar FIXA. Fechar uma aba suja pergunta nela; fechar a janela com alterações mostra a primeira aba suja.
7. **O diff não fecha mais os arquivos:** ele ocupa o painel e as abas (com o não salvo) continuam por baixo; fechar o diff devolve a aba.
8. **`⌘\`** mostra ou esconde o painel (`ShellState.editorHidden`); abrir um arquivo ou diff o mostra de novo. Divisória empilhada com cursor vertical.
9. **Barra lateral: o repo abre e expande a árvore ali mesmo (como antes), sem abas.** O desenho "entrar no projeto" (drill-down) e as abas Arquivos | Mudanças foram experimentados e descartados pelo dono: dois blocos ou um nível a mais estranhavam. Um repo aberto vira UM bloco (fundo recuado, cabeçalho fixo no topo da rolagem) com a árvore dentro.
9a. **As mudanças do git ficam DENTRO da árvore** (decoração, não outra lista): arquivo mudado mostra a letra do status (M, A, D, N) e o +/−; pasta mostra o ponto e quantos arquivos mudaram dentro dela, mesmo fechada (`FileTreeRow.status/added/removed/changeCount`, calculados em `FileTree.rows`, pura e testada). O `± N` da linha do repo liga o filtro **Só mudanças** (`ProjectsUIState.onlyChanges`), que mostra só o que mudou com as pastas abertas até lá; a pílula "Só mudanças ✕" o desliga. O diff de um arquivo mudado abre no painel do editor, com a alternância **Arquivo | Diff**.
9b. **Ler a hierarquia:** guias de indentação (uma linha por nível; a do ramo do arquivo aberto fica mais clara), o ramo que contém o arquivo aberto realçado e o resto esmaecido, e a barra de caminho (`apps › web › src › main.tsx`) acima da dica de atalhos.
9c. **A seção "Sessão" (o que o Claude mudou desde o início da sessão) saiu da barra.** O cálculo (`SessionChangesStore`) continua; o ±N do card agora abre o projeto com o filtro "Só mudanças". O acompanhamento da sessão só destaca o projeto na lista (`ProjectsUIState.selected`) e nunca abre nem fecha nada (princípio da menor surpresa).
9d. **A branch não ocupa a linha do projeto** (ela era a primeira a sumir quando faltava espaço, o que deixava a lista irregular: uns repos mostravam e outros não). Três camadas: um **ponto azul** antes do nome quando a branch foge das comuns (`ProjectsMetrics.notableBranch`: fora de master, main, develop, dev, trunk); o **hover** (tooltip do sistema, com a branch inteira, as mudanças e o caminho); e, no **projeto aberto**, uma linha `⎇ branch` com "copiar" no topo da árvore. A linha fica só com nome e selos (± ↑ PR). A abreviação ao ticket foi descartada: as branches da Acme usam o número do work item (`enabler/1007-…`) e a branch inteira agora tem onde aparecer.
10. **Notch:** já abria o app pelo ↗ (`openInApp`); a pílula não mostra arquivo, então não houve mudança.

## Consequências
- O terminal continua visível e ativo ao ler ou editar. Redimensionar o painel redimensiona a grade do PTY (já tratado por `checkGrid`/`onGridChange`).
- Cada aba de arquivo guarda um `FileViewerStore` e um relógio de checagem do disco quando está à vista; muitas abas abertas custam memória proporcional ao texto delas.
- Só um projeto fica aberto por vez na barra (como antes). Os casos `section`/`change`/`sessionChange` de `SubItem` e os booleanos `changesOpen/filesOpen/sessionOpen` ficaram sem uso visual (os testes de teclado ainda os usam): dívida pequena a limpar. A fração do divisor é global, não por projeto.
