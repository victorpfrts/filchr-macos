# ADR: Repos em janela própria; o app só para arquivos (2026-11-19)

Status: aceita pelo dono em 2026-11-19 (desenho B); fatia 1 implementada (janela de Repos), fatia 2 pendente (tirar sessões e terminais do app) · Projeto: Filchr · Substitui a decisão 6 ("Repos volta ao app") e o trecho "Board/PRs/Pipelines ficam no app" da decisão 1 de `2026-11-16-notch-de-passagem-e-app-de-trabalho.md`
Desenho aprovado (privado do dono): https://claude.ai/artifact/A1Y4obN6L4WySbcBU22fT7

## Contexto
O dono vê agentes e terminais no notch e quer o app só para a parte de arquivos (árvore, editor, diff). O app repetia o notch: "Agora" (sessões e terminais) e "No seu nome · Azure" na barra lateral, mais a tela Repos no centro. Fato do código: o notch mostra só um **resumo** do Repos (avisos e até 3 itens); o Board em colunas, os PRs e os Pipelines só existiam no app. Tirar o app de Repos deixava esse detalhe sem lugar.

## Opções
1. **A · Só arquivos, de verdade.** Sem Repos completo; o notch ficaria só com lista. Perde o Board em colunas que acabou de ficar pronto.
2. **B · Arquivos no app, Repos em janela própria (escolhida).** A tela de Repos é reaproveitada inteira numa segunda janela, aberta pelo notch.
3. **C · Arquivos com o terminal ao lado.** Mantém o terminal no app (ADR 2026-10-28), então o app não fica só arquivos.

## Decisão
1. O **app** fica com projetos, árvore, editor e diff. O **notch** avisa e resume. O **detalhe do Repos** (Board, PRs e Pipelines) vive numa **janela própria** ("Repos").
2. Um ponto único de entrada: `ShellState.openRepos(alertID:area:)`, chamado pela aba Repos do notch ("Board, PRs e Pipelines ↗", "+ N no Repos"), pelo cartão de aviso e pelo cartão da pílula fechada. A casca recebe a ação (`openReposWindow`), como já faz com a tela cheia.
3. A janela de Repos não mexe no Dock nem no menu (o app continua *accessory*), fecha com ⌘W, lembra tamanho e posição e solta o conteúdo ao fechar (o Azure volta ao ritmo lento).
4. O hover das janelas passa a ter um dono por hospedeiro (0 pílula, 1 arquivos, 2 Repos): a pílula só cede o mouse enquanto alguma janela o tem.
5. **Fatia 2 (pendente):** tirar do app "Agora" (sessões e terminais) e o detalhe de terminal e de conversa. Depende de a conversa de sessão de fora ter tela na pílula.

## Consequências
- O alerta que abria o Repos "em foco" no app agora abre a janela de Repos. A barra lateral perde o painel do Azure e a linha "Repos".
- Uma janela a mais para manter, mas sem barra lateral nem abas próprias.
- `CIPanel` e o notch antigo seguem até a limpeza (strangler fig).

## Riscos
- Duas janelas disputam o hover e o cursor: coberto por testes do dono do mouse por hospedeiro, mas só se confirma no app real.
- Sem Azure configurado a janela não abre (não há o que mostrar).

## Padrões
*Separar o que avisa do que detalha* (resumo no notch, detalhe em janela por tarefa); *strangler fig* (mesma tela, outro lugar); *single entry point* (um método abre o Repos).
