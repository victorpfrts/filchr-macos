# Conformidade com os desenhos v2

Lista de verificação do que o app já faz do desenho aprovado (`desenhos-v2.html`). Marcar antes de dizer "pronto".
Estados: **feito**, **adiado** (com o passo previsto) ou **fora desta fase** (módulo que ainda não existe).

| Item do desenho | Estado | Passo |
|---|---|---|
| Ícones de estado com cor e forma nas linhas (E1, E2) | feito | 1.5 |
| Uso com rótulo 5h e 7d, neutro até 85% (E4) | feito | 1.6 |
| Cabeçalho único, estrela cinza (E5) | feito | 1.7 |
| Abas com os nomes Agora, Agentes, Música, vindas do registro (E6) | feito | 1.7 |
| Linhas: etiqueta do agente, tempo relativo, uma ação (E7) | feito | 1.8 |
| Aprovação: espaçamento, nome do agente, fila "1 de N" (E3) | feito (a fila "1 de N" já existia) | 1.9 |
| Atalhos globais de aprovar e negar | adiado | passo próprio (infraestrutura nova) |
| "Sempre permitir" com confirmação | adiado | passo próprio (guarda de regras) |
| Abas: ativa com nome, demais só com ícone, indicador de aviso (M12) | feito | 1.10 |
| Player da aba Agora: título sem corte (E8) | feito, pela alternativa do desenho: o play fica no centro exato (decisão anterior, protegida por teste) e o título quebra em duas linhas; o cartão ficou 8 pt mais alto | 1.10 |
| Cartão de alerta generalizado (M1, M5) | feito (a mini é desenhada a partir do alerta; falta o 2º módulo para usá-lo) | 1.11 |
| Aba Agora como lista única por prioridade | adiado | quando houver 2º módulo com cartões (Notas) |
| Pílula fechada: glifo e contagem, alerta da direita, "+N", estrela neutra (E9, M8) | feito | 1.12 |
| Ajustes: módulos, prioridade dos alertas, atalhos | adiado | fase 2 em diante |
| Estados vazios, sem permissão e erro (M11) | adiado | junto de cada módulo |
| Aba de Notas na casca (aba, tamanho da pílula, acesso sem sessões) | feito | 2.3 |
| Tela de Notas: lista (fixadas, origem Claude, selo de expiração), editor (salva sozinho, fixar, prazo do menu ⋯, apagar), "Apagadas recentemente" (tela 3 do desenho) | feito (o editor de texto não aparece nas capturas de teste: validar no app) | 2.4 |
| Enviar nota ao Claude, com o motivo de quem não pode receber (tela 5) | feito (menu no editor; sessões sem canal ou aguardando aprovação por teclas aparecem apagadas com o motivo) | 2.5 |
| Ajustes das Notas (ligar, prazo padrão, guardar apagadas) | feito (o atalho global fica para depois) | 2.6 |
| Telas de Agenda, CI, Sem notch | fora desta fase | fases 3 a 7 |

Observação: o desenho usa botões de 40 pt; o app usa 22 pt (mais 3 de área clicável). Vale o tamanho do app.
