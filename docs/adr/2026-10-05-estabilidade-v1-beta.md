# ADR: Estabilidade para a beta da V1 (2026-10-05)

## Contexto
O Filchr é um app que fica aberto dias seguidos. Até aqui ele foi validado por telas e testes, mas nunca foi medido ao longo do tempo, não abria sozinho, perdia os terminais a cada reinício, era assinado "ad hoc" (o macOS repergunta permissões a cada build), não deixava registro de falhas e refazia a linha de base dos avisos a cada abertura.

## Opções
1. **Só corrigir pelo uso:** esperar os problemas aparecerem. Barato, mas sem evidência quando algo some.
2. **Observabilidade mínima + restauração + identidade estável (escolhida):** registro em arquivo, medida periódica, marcador de queda, memória dos avisos, terminais reabertos, certificado estável.
3. **Telemetria remota / crash reporter de terceiros:** descartada. Um app local, de um usuário, não precisa enviar nada para fora.

## Decisão
- `AppLog` (arquivo rotativo em `~/.filchr/logs`, só eventos, contagens e erros) e `HealthMonitor` (memória/CPU a cada 5 min, alerta de crescimento contínuo).
- `RunMarker`: arquivo "rodando" que sobra se a execução terminar de forma inesperada; a abertura seguinte registra a queda.
- `CIAlertMemory`: a linha de base dos avisos persiste (7 dias), então o que mudou com o app fechado avisa ao abrir.
- `TerminalRestore`: guarda tipo e pasta dos terminais vivos; o Claude volta com `claude --continue`. O processo em si não sobrevive (um PTY morre com o app): aceito e documentado.
- Login item por `SMAppService`, ligado uma vez e depois controlado pelo usuário; a fonte da verdade é o macOS.
- `build-app.sh` assina com o certificado Apple Development do chaveiro (identidade estável, necessária para o Calendário/TCC).
- `scripts/doctor.sh` e a página Avançado dos Ajustes expõem o diagnóstico.

## Consequências
- Há evidência para diagnosticar travamento, vazamento e queda.
- Reiniciar o app deixa de custar a lista de terminais.
- A beta pode ser usada por uma semana com medidas de começo e fim (registro `[SAUDE]`).

## Riscos
- Os hooks do Claude apontam para `.build/release/Filchr`: limpar `.build` quebra os eventos (o doctor avisa).
- O certificado de desenvolvimento gratuito vence em cerca de um ano.
- O leitor das aprovações de ambiente segue sem um caso real; o registro grava a forma da resposta para validar.
