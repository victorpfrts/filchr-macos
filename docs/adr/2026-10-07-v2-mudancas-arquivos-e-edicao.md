# ADR: V2, ver mudanças, ler arquivos e editar texto (2026-10-07)

Status: aceita (desenho aprovado pelo dono em 2026-10-07; implementação em degraus no branch `editor-v2`) · Projeto: Filchr · Continua `2026-10-02-terminal-embutido-e-tela-cheia.md`
Desenho navegável: https://claude.ai/artifact/E3FtzQitjJgdToVH3J1TB2 (privado do dono) · Handoff: `docs/handoff-v2-arquivos-e-edicao.md`

## Contexto
Hoje o Filchr mostra o `git status` (lista de arquivos, só leitura) e um terminal por projeto. O dono quer ver o que mudou (diff), ler arquivos e, por último, editar texto simples ("quase um VS Code, mas simples": sem LSP, extensões nem terminal dentro do editor).
Escrever em arquivos do usuário é a primeira vez que o Filchr cruza a fronteira de **só leitura** (a do `2026-10-03-repos-e-ci.md` vale para o Azure; aqui a questão é o disco). Outro processo, o Claude, edita os mesmos arquivos ao mesmo tempo.

## Opções
1. **Degraus com desenho antes de codar (escolhida):** 1 mudanças e diff (só leitura), 2 árvore e leitura (só leitura), 3 edição. Cada degrau entrega valor e o risco entra por último.
2. **Editor completo de uma vez:** descartada. Mistura leitura (segura) com escrita (arriscada) e atrasa o que já é útil.
3. **Abrir o arquivo no editor externo (VS Code/Xcode):** descartada como solução única; fica como saída ("Revelar no Finder") nos estados que não abrem.

## Decisões
Tela cheia e pílula (desenho das 5 partes):
1. **Tela cheia, variação A:** a coluna 1 (projetos) expande o projeto selecionado em **Mudanças** e **Arquivos**; a direita é só visualizador (terminal por padrão; vira diff ou leitura ao escolher um item). Não há seletor de abas nem terceira coluna. A coluna 1 fica redimensionável (cerca de 260 a 320 pt).
2. **Pílula:** uma coluna, três níveis (projeto, Mudanças ou Arquivos, diff ou leitura), cada um com "‹ voltar". O diff e a leitura crescem a pílula para cerca de 340 pt (altura da conversa) e entram na conta de `NotchLayout.size` e `windowSize`. Sem edição na pílula.
3. **Diff em uma coluna** (lado a lado fica como evolução; o modelo já guarda linhas alinháveis). O selo "● N" abre Mudanças com um clique.
4. **Teclas** no ponto único `FullscreenKeys.action`, com escopos de lista e de visualizador: ⌘⇧D abre Mudanças, ⌘P abre arquivo por nome, ⌘F busca no que está à direita, ↑↓ ↵ →← na lista, Esc devolve o foco ao terminal. Com o foco no terminal nada muda (Esc e setas são do Claude). Na pílula as teclas ficam como estão.
5. **Atualização por evento, sem relógio extra:** a lista atualiza ao voltar o foco ao app, ao concluir uma sessão do Claude e por botão ↻ (o `git status` já tem o seu ciclo de 20 s com a lista à vista).
6. **Estados especiais como valores, não exceções:** vazio, sem git, erro do git, lista cortada, binário, diff grande, renomeado, conflito, arquivo grande, não UTF-8, fora da pasta, sem permissão, sumiu, pastas ocultas. Limites num tipo único (propostos): 500 linhas na lista, 2.000 linhas de diff (mais 2.000 por clique), 1 MB por arquivo, 2.000 caracteres por linha, binário por byte nulo nos primeiros 8 KB. Só UTF-8. A árvore vem de `git ls-files` em repositório e de uma lista fixa de pastas ignoradas fora dele. Nos que não abrem, só "Revelar no Finder".

Escrita (degrau 3):
7. **Porta de escrita:** `FileWriting` (protocolo) com um único adaptador de disco. Só ela grava, depois de uma **política pura** aprovar (caminho real dentro da pasta do projeto, links simbólicos resolvidos antes; texto UTF-8; abaixo do limite; sem conflito de merge). Sem apagar, renomear nem criar arquivo na V2.
8. **Concorrência otimista:** ao abrir para editar guarda a marca (data de modificação, tamanho, SHA-256). No ⌘S relê a marca; se mudou, **não grava**: mostra o conflito com Recarregar, Ver diferenças e Salvar por cima (com segunda confirmação). Nunca sobrescreve em silêncio. Mudança externa em arquivo sem alterações recarrega sozinha, com aviso.
9. **Sem botão Editar (pedido do dono):** o arquivo de texto abre já editável; digitar basta. Como não há um passo deliberado de "entrar em edição", a proteção vem de: ⌘S manual (sem salvar automático), ● de alterações no título com Salvar desativado até a primeira tecla, aviso ao sair com alterações e desfazer do `NSTextView`. Arquivo que a política não aprova abre travado (só leitura), com o motivo escrito. O diff continua só leitura.
10. **Gravação atômica** (temporário na mesma pasta e troca), preservando permissões, fim de linha e a quebra final. Salvar só com ⌘S, sem automático. Desfazer é o do `NSTextView`; a rede de segurança é o git.

## Consequências
- Ver mudanças e ler arquivos não exigem nenhuma mudança de fronteira: os degraus 1 e 2 são só leitura e ficam úteis sozinhos.
- O modelo de diff, as políticas e os limites são funções puras testáveis sem abrir a interface; as duas telas só desenham.
- Há mais um tamanho de janela da pílula (340 pt) e mais escopos de teclado a manter.

## Riscos
- A marca detecta quase todo conflito, mas sobra uma janela curta entre a checagem e a troca do arquivo. Aceito: sem travas de arquivo; o git cobre o resto.
- `git diff` em repositório enorme pode demorar: leitura em fila, com tempo limite e corte por linhas.
- O renderizador do SwiftUI e o `NSTextView` dentro de uma view hospedada: layout tem um dono só (lição do relatório de queda de 2026-10-06).
- O desenho foi validado em HTML, não no app: cada degrau ganha capturas de teste e validação do dono antes do seguinte.

## Plano
Degrau 1 (`GitDiffParser` puro, leitor com limites, lista com +/− e diff, estados de Mudanças e Diff) · degrau 2 (árvore e leitura, ⌘P, ⌘F, estados de Arquivos) · degrau 3 (porta de escrita, edição, conflito) com revisão deste ADR no começo do degrau 3.

## Estado da implementação (2026-10-07, branch `editor-v2`)
Feito, com testes (777 no total) e capturas:
- **Mudanças e diff:** parser puro, leitor com limites e tempo máximo, +/− por arquivo, pasta nova fora do git como "pasta", caminhos entre aspas do `git status` desfeitos.
- **Tela cheia, variação A:** a seta do projeto abre **Mudanças** e **Arquivos** sob ele; o selo ● N abre direto em Mudanças; a direita mostra terminal, diff ou o arquivo.
- **Arquivos:** árvore por `git ls-files` (ou varredura fora do git), ⌘P abre por nome, só texto UTF-8 até 1 MB dentro da pasta do projeto (links simbólicos resolvidos); binário, grande, não UTF-8, fora da pasta, sem permissão e sumido têm mensagem própria.
- **Edição:** o texto abre já editável; ⌘S grava (porta `FileWriting`, gravação atômica, CRLF, BOM e permissões preservados); marca (data, tamanho, SHA-256) conferida antes de gravar; conflito oferece Recarregar, Ver diferenças e Salvar por cima (com confirmação); mudança externa recarrega sozinha sem alterações suas; sair com alterações pergunta.
- **Teclas** em `FullscreenKeys.action`: ⌘S, ⌘F (no arquivo), Esc (volta ao terminal), ⌘P, ⌘⇧D; na lista ↑↓ ↵ → ←.
- **Pílula:** nível 2 com Mudanças | Arquivos, nível 3 com diff ou arquivo **editável** (pedido do dono, 2026-10-07), altura 340 pt. Enquanto há alterações não salvas a pílula não recolhe; ⌘S, ⌘F e Esc valem lá também.
- **Cor de sintaxe e temas:** analisador por regras (Swift, JavaScript, TypeScript, JSON, Markdown, YAML, Shell, Python, Go, C#, CSS, HTML, SQL; acima de 400 KB abre sem cor), 4 temas (Filchr escuro, Alto contraste, Papel claro, Solarizado, todos com contraste conferido por teste) e, na página Editor dos Ajustes, cores soltas por tipo e prévia.

Ficou de fora (pode entrar depois): cor de sintaxe no diff, botão ↻ (a lista atualiza ao mudar o git e ao voltar o foco), "mostrar ocultos" na árvore, "mostrar mais 2.000 linhas" no diff grande, "Ver mudanças" no aviso de sessão concluída, diff lado a lado.

**Atualização (2026-10-09):** a lista de projetos da tela cheia ganhou **foco próprio**: clicar numa linha (ou ⌘⇧D, ou o selo ● N) dá o foco da lista e as setas, ⏎, → ← e Esc passam a valer sem clicar na busca; o terminal ou um campo de texto com foco mantêm as teclas deles, e Esc devolve o foco ao terminal. A decisão de cada tecla é uma função pura (`ProjectsKeyboard`), usada tanto pelo campo de busca quanto pela lista com foco. As linhas de mudança, de arquivo e de seção são as mesmas na pílula e na tela cheia (`ChangeRowView`, `FileNodeRowView`, `SectionRowView`; só o `RowStyle` muda). Tudo isso saiu do `ProjectsPanel` (de 839 para cerca de 450 linhas) para arquivos próprios.
