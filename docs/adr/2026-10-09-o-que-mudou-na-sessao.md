# ADR: O que o Claude mudou nesta sessão (2026-10-09)

Status: implementada em `editor-v2`, a validar no uso pelo dono · Projeto: Filchr · Continua `2026-10-07-v2-mudancas-arquivos-e-edicao.md`

## Contexto
A lista de Mudanças compara a pasta com o **último commit**. Isso responde "o que está sujo", não "o que o Claude fez nesta sessão": se o Claude commita no meio, a pasta volta a ficar limpa e o trabalho some da lista; e o que já estava sujo antes da sessão se mistura com o que ela fez. O dono quer ver, ao fim de uma sessão, exatamente o que mudou desde o começo dela.

## Opções
1. **Retrato do projeto no início da sessão e comparação com agora (escolhida).** Funciona com commits no meio, com sujeira anterior e com arquivos novos.
2. **`git diff` contra o HEAD do início:** descartada. Não vê a sujeira que já existia e some com o que foi commitado (o HEAD andou).
3. **Copiar os arquivos no início:** descartada. Custo proporcional ao tamanho do projeto.
4. **Ler as ferramentas do Claude (Edit/Write) dos eventos:** descartada. Perde o que o Claude faz por comandos (`sed`, scripts) e o que outro processo faz.

## Decisão
1. **O retrato é uma árvore do git** (`GitSnapshot`): o último commit mais o conteúdo cru dos arquivos que mudaram (modificados, novos, apagados; sem os ignorados). Custo proporcional ao que mudou, não ao projeto. Dois retratos se comparam com `git diff-tree` (+/−, status por arquivo) e `git diff` (o patch de um arquivo).
2. **Nada é gravado no repositório do usuário.** Os objetos novos vão para `~/.filchr/snapshots/objects` (`GIT_OBJECT_DIRECTORY`), lendo os do repositório como alternativa; o índice é um arquivo temporário. Um teste confere que a contagem de objetos e o índice do repositório não mudam.
3. **Os retratos não rodam filtros do repositório.** Usam `GIT_ATTR_SOURCE` apontando para a árvore vazia e `hash-object --no-filters`: comparam bytes crus, e o resultado é igual nas duas pontas (sem mudança falsa por fim de linha). Um teste com um filtro-armadilha confere.
4. **Quando é tirado:** ao aparecer uma sessão nova (`SessionChangesStore.observe`), guardado em disco (`~/.filchr/session-baselines.json`, 14 dias). As mudanças são calculadas ao concluir a sessão, ao abrir a seção e a cada 20 s com ela aberta (no mínimo 5 s entre cálculos).
5. **Honestidade sobre o ponto de partida:** se o Filchr viu a sessão só depois de ela começar (o app abriu no meio), a legenda diz "Desde 14:02, quando o Filchr viu a sessão", e não finge que é o início.
6. **Interface:** na tela cheia, a seção **Sessão · N** sob o projeto (entre Mudanças e Arquivos), com o diff entre retratos ao clicar (etiqueta "sessão" no cabeçalho); na pílula, a aba **Sessão · N** dentro do projeto; e um **±N** na linha de uma sessão concluída que abre a lista. O projeto mostra a sessão mais recente dele. Caminhos são comparados pelo caminho real (atalhos resolvidos).

## Consequências
- Mostra o que mudou na sessão mesmo com commits no meio, sem a sujeira anterior, incluindo arquivos novos.
- É um segundo uso do git em segundo plano (um `status` e alguns `hash-object` por cálculo), com limites (5 mil caminhos, 50 MB por arquivo).

## Riscos e limites
- **O retrato inclui qualquer mudança**, não só as do Claude (o que o dono ou outro programa editou no meio entra junto). A legenda fala em "desde o início da sessão", não em "feito pelo Claude".
- **Duas sessões no mesmo repositório ao mesmo tempo** se enxergam (cada uma vê o que a outra mudou).
- **Disco:** cada sessão tem a sua pasta de objetos (`~/.filchr/snapshots/<sessão>/objects`). Ao abrir, o app apaga as pastas sem retrato na lista (sessões esquecidas, mais de 14 dias) e, se o total passar de 1 GB, as das sessões mais antigas, que também saem da lista. Dentro de uma sessão, cada versão nova de um arquivo mudado é um objeto a mais, até a sessão expirar.
- **`git status` e `git diff` de sempre (fora dos retratos) ainda podem executar filtros de limpeza** definidos na configuração do repositório. Os retratos não, porque trabalham sem atributos. Fechar isso para o resto custa mostrar como "modificado" um arquivo com fim de linha convertido pelas regras do repositório; ficou para o dono decidir.
- **Arquivos fora do retrato:** acima de 50 MB, nomes com quebra de linha e submódulos ficam como no último commit.

## Desempenho (medido em 2026-10-09)
Num repositório de 3,5 mil arquivos rastreados, o retrato levava ~700 ms, quase todo em espera: cada chamada ao `git` custava ~75 ms dentro do app contra ~20 ms no shell, porque `Process.waitUntilExit()` confere o término em ciclos de ~50 ms. `GitProcess` passou a esperar por um semáforo no `terminationHandler`: o retrato caiu para ~70–90 ms e o `git status` de 90 para ~15 ms. Isso vale para todo `git` do app (inclusive o status de todos os projetos a cada 20 s). Um teste confere que 20 chamadas rápidas ficam abaixo de 0,9 s.
