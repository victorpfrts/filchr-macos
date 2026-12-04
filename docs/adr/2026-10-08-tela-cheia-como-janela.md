# ADR: Tela cheia como janela de aplicativo (2026-10-08)

Status: implementada em 2026-10-08 (as 5 etapas), a validar no uso pelo dono · Projeto: Filchr · Continua `2026-10-02-terminal-embutido-e-tela-cheia.md`
Desenho navegável: parte 7 de https://claude.ai/artifact/E3FtzQitjJgdToVH3J1TB2 (privado do dono)

> **Atualização 2026-10-09:** o modo "cobrir a tela" (painel esticado) foi removido; a tela cheia é só a janela de aplicativo. Ver `2026-10-09-app-em-tela-unica-e-papel-do-notch.md`.

## Contexto
Hoje a "tela cheia" é o mesmo painel do notch (`NSPanel` sem borda, não ativante, acima de todas as janelas) esticado até cobrir a tela. O Filchr é um app sem Dock (`LSUIElement`), não tem menu, e trocar de app com ⌘Tab recolhe a tela cheia de volta ao notch. O dono quer, na tela cheia, um comportamento de aplicativo: janela normal, Dock, ⌘Tab, redimensionar.

## Opções
1. **Janela de aplicativo como modo opcional (escolhida):** uma opção nos Ajustes ("Ao abrir a tela cheia: cobrir a tela | janela de aplicativo"), padrão igual a hoje. O conteúdo (`FullscreenView`) e o estado (`ShellState`: terminais, arquivo aberto, alterações) são os mesmos nos dois modos.
2. **Só afrouxar o painel (sem Dock, mas sem ficar acima de tudo e sem recolher no ⌘Tab):** descartada. Continua sem janela, sem menu e sem redimensionar.
3. **Trocar a tela cheia por janela de vez:** descartada. Tira o que o dono já usa e valida.

## Decisões
1. **Janela e conteúdo:** `NSWindow` titulada, redimensionável, com barra de título integrada (botões do macOS, abas e player na mesma faixa) e sem a faixa reservada ao notch; tamanho e posição lembrados; tela cheia nativa do macOS permitida. O mesmo `FullscreenView`, com uma variante de topo sem o espaço do notch.
2. **Dock e ⌘Tab só com a janela aberta:** a política de ativação vai a `.regular` ao abrir a janela e volta a `.accessory` ao fechá-la. O menu do app (Filchr, Arquivo, Editar, Janela) existe enquanto ela está aberta.
3. **Fechar:** botão vermelho ou ⌘⇧W. **⌘W continua fechando o terminal à vista** (decisão do dono). Fechar a janela não encerra os terminais; a pílula volta ao notch.
4. **O notch continua funcionando** com a janela aberta (alertas e sessões); o botão de tela cheia da pílula traz a janela para a frente.
5. **Teclas e hover pelo sistema na janela:** o monitor de teclas passa a valer também para a janela, reaproveitando `FullscreenKeys.action`; o hover usa o do sistema (a janela é o app ativo), sem o rastreador de mouse da pílula.
6. **Esc** volta ao terminal; sem nada aberto não sai da tela cheia (não há "sair" na janela).

## Consequências
- O Filchr passa a ter dois "hospedeiros" da mesma tela (painel do notch e janela); o que é da tela vira independente de quem a hospeda.
- Há menu e Dock em tempo de execução, o que também dá ⌘C, ⌘V e desfazer padrão nos campos de texto.

## Riscos
- Trocar a política de ativação em tempo de execução tem peculiaridades (o app perde e retoma o foco): precisa de teste manual.
- O hover e as teclas foram feitos para um painel que nunca é o app ativo; precisam funcionar nos dois modos.
- Os terminais (NSView) só podem estar em uma janela por vez: abrir a janela tira o terminal da pílula e vice-versa.

## Plano
1) Janela e conteúdo sem a faixa do notch. 2) Política de ativação e menu. 3) Teclas e hover na janela. 4) Opção nos Ajustes e o botão da pílula. 5) Tamanho e posição lembrados. Cada etapa com testes e capturas.

## Estado da implementação (2026-10-08, branch `editor-v2`)
Feito, com testes e captura:
- **Opção nos Ajustes (Geral › Tela cheia):** "Cobrir a tela" (padrão, como sempre) ou "Janela de aplicativo". Vale na próxima abertura.
- **`AppWindowController`:** janela do macOS (botões, minimizar, redimensionar, tela cheia nativa), tamanho e posição lembrados (`FilchrAppWindow`), mínimo 760×460, conteúdo `AppWindowRoot` (a mesma `FullscreenView` com o estilo `.window`: topo de 38 pt com o espaço dos botões e uma faixa que arrasta a janela).
- **Dock e ⌘Tab só com a janela aberta:** política `.regular` ao abrir, `.accessory` ao fechar; menu do app (Filchr, Arquivo, Editar, Janela) instalado ao abrir.
- **Fechar:** botão vermelho ou ⌘⇧W; com alterações não salvas a janela pergunta antes e fica aberta. ⌘W segue fechando o terminal; Esc e ⌘Esc não saem da tela cheia no modo janela.
- **Notch:** continua funcionando; o botão de tela cheia da pílula traz a janela para a frente. Enquanto a janela está aberta, a pílula não mostra o terminal (uma view de terminal só cabe numa janela).
- **Teclas e hover:** o monitor de teclas vale também para a janela. O hover da janela vem da posição do mouse sobre ela (a pílula não mexe nele enquanto o mouse está lá), e as áreas clicáveis são separadas por hospedeiro (0 = pílula, 1 = janela), porque cada um tem as suas coordenadas.
- **Cursor na janela:** vem das áreas de cursor do **sistema** (`resetCursorRects`, refeitas quando as áreas clicáveis mudam), e não de um relógio. Numa janela ativa o macOS devolve o cursor à seta a cada movimento, e o relógio que o punha de volta na mão fazia o cursor piscar (corrigido em 2026-10-08). Na pílula, que nunca é o app ativo, o relógio continua valendo.

Não conferido por mim no app (só por testes e captura): foco inicial do terminal ao abrir a janela, hover e cursor em uso real, a troca de política de ativação no Mac do dono.

**Armadilha do espaço de coordenadas (corrigida em 2026-10-09):** com `.ignoresSafeArea()` aplicado antes de `.coordinateSpace(name:)`, a origem do hover ficava abaixo da barra de título (−32 pt), e toda área clicável da janela parecia 32 pt acima de onde está: o hover "pegava fora do botão" e a mãozinha idem. A ordem agora é `hoverSpaceFillingWindow()` (espaço primeiro, depois a área de segurança), com um teste que mede onde uma view do canto da janela cai.
