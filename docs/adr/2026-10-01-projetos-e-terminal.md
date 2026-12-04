# ADR: Módulo de Projetos (ver repositórios e abrir o terminal)

Data: 2026-10-01 · Status: **superada em parte** por `2026-10-02-terminal-embutido-e-tela-cheia.md` (o terminal embutido, antes descartado, foi adotado; a varredura de pastas virou lista curada) · Projeto: Filchr

## Contexto

O dono tem 22 repositórios em quatro pastas (Acme, Hoodie+, Studio, Development) e quer, do notch, **ver os repositórios e abrir o terminal**:
vazio ou já rodando o `claude`. Ver o que mudou no git é uma melhoria, não o núcleo. Ele está deixando de usar o Orca; o único outro terminal
instalado é o Terminal.app. Ideias maiores (perfis de agente, rodar sem terminal, terminal embutido) foram desenhadas e **ficaram de fora** por decisão dele.

Já existe: o canal MCP (`Filchr claude`) que liga uma sessão do Claude ao notch e a deixa receber texto em qualquer terminal; o registro de módulos; o
cartão de alerta. Hoje há código que fala com o Orca (enviar teclas, ir até a aba exata, Esc), usado só quando a sessão roda numa aba do Orca.

## Opções

1. **Arquivo `.command` aberto no terminal escolhido (recomendada).** O app grava um script pequeno (`cd` na pasta e `exec` do comando) e o abre com `open -a <Terminal>`.
   Prós: sem permissão do macOS, sem AppleScript, serve a vários terminais, simples de testar. Contras: cada clique abre uma janela nova; sem controle da aba depois.
2. **AppleScript no Terminal.app (`do script`).** Prós: dá nome à aba e informa o `tty`. Contras: exige permissão de Automação, frágil, só serve ao Terminal.app. Fica reservado para "ir até a aba da sessão", que é outro recurso.
3. **Terminal embutido no notch.** Prós: autossuficiente. Contras: emulador, teclado numa janela que não ativa o app, o desenho exigente do Claude, ~58 × 14 caracteres. Só como experimento, se o dono pedir.
4. **Integrar ao Orca.** Descartada: o dono vai deixá-lo.

## Decisão

**Opção 1.** Uma aba **Projetos** no registro de módulos, com busca, grupos pela pasta de cima, recentes no topo e dois botões por projeto: `>_` (terminal vazio) e **Claude**
(`Filchr claude`, para a sessão aparecer no notch e aceitar notas e respostas).

- **Descoberta:** varre as pastas configuradas (padrão `~/Documents`, até 3 níveis) atrás de `.git` (pasta ou arquivo de worktree); não entra em `.git`, `node_modules` nem pastas ocultas. Resultado em cache, reescaneado em segundo plano ao abrir a aba.
- **Branch:** lida de `.git/HEAD` (sem rodar `git`), instantâneo.
- **Lançamento:** `LaunchScript` (texto do script, com escape de shell testado) e `TerminalLauncher` (porta) com o adaptador `.command`; o terminal vem dos Ajustes (padrão Terminal.app).
- **Melhoria (depois):** `GitStatusReader` com `git status --porcelain=v2 --branch`, em segundo plano, só das linhas visíveis, no máximo 3 ao mesmo tempo, cache de 30 s, tempo limite de 3 s.
- **Orca:** nada novo; o código existente vira adaptador opcional, só ativo se o Orca estiver instalado.

## Checklist

- **Fronteiras:** casca ↔ módulo Projetos; porta `TerminalLauncher`, adaptador `.command`. Escopo fechado em ver e abrir.
- **Dados:** cache `~/.filchr/projects.json` (reconstruível); recentes e pastas nos Ajustes.
- **Falhas:** pasta que sumiu (mostrar e oferecer remover); terminal escolhido não instalado (voltar ao padrão com aviso); `claude` fora do PATH (o script avisa no terminal); varredura lenta (cache e tempo limite).
- **Segurança:** caminho com espaços, aspas, `$`, crases e quebra de linha vai entre aspas simples escapadas; script em pasta temporária `0700`, apagado depois; nunca montar comando com texto digitado pelo usuário além do caminho já descoberto.
- **Desempenho:** varredura fora da thread principal; `git status` nunca na principal (lição do AppleScript do Spotify).
- **Observabilidade:** log do último lançamento e do último erro, nos Ajustes.
- **Testabilidade:** varredura com pastas temporárias; `LaunchScript` com os casos difíceis de escape; `GitStatusReader` com repositórios de teste.
- **Evolução:** novos terminais = novos adaptadores; perfis/agentes e terminal embutido continuam possíveis sem refazer.

## Consequências

- Valor imediato com pouco risco; o notch deixa de ser só observação e passa a ser ponto de partida de trabalho.
- Cada clique abre uma janela nova (sem reaproveitar abas).
- Ir "até a aba exata" no Terminal.app é outro recurso (AppleScript e `tty`), não faz parte deste.
- Some o que dependia do Orca (interromper por Esc, enviar por teclas) para quem abre pelo lançador; o canal MCP cobre o envio de texto.

## Riscos

1. O terminal escolhido não abrir `.command` como esperado: testar com o Terminal.app e deixar o adaptador por terminal.
2. Varredura em pastas enormes (ex.: vídeos em Documents): profundidade limitada e cache.
3. `git status` lento em repositórios grandes: tempo limite, cache e só o que está visível.

## Plano

1. Descoberta de projetos e leitura da branch (com testes).
2. `LaunchScript` e `TerminalLauncher` (com testes de escape) e abertura real do terminal.
3. Aba Projetos: busca, grupos e os dois botões; Ajustes (pastas e terminal).
4. Recentes.
5. Melhoria: o que mudou no git.
