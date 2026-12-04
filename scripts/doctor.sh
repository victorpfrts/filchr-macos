#!/bin/bash
# Confere o ambiente do Filchr: ferramentas, assinatura, hooks, canal do Claude, Azure e logs. Só lê; não muda nada.
APP="${1:-$(cd "$(dirname "$0")/.." && pwd)/dist/Filchr.app}"
ok(){ printf "  \033[32m✓\033[0m %s\n" "$1"; }; bad(){ printf "  \033[31m✗\033[0m %s\n" "$1"; BAD=1; }; warn(){ printf "  \033[33m!\033[0m %s\n" "$1"; }
echo "App"
[ -d "$APP" ] && ok "encontrado: $APP" || bad "não encontrado: $APP (rode scripts/build-app.sh)"
sig=$(codesign -dvv "$APP" 2>&1)
case "$sig" in *"Signature=adhoc"*) warn "assinatura ad hoc: o macOS vai pedir permissões de novo a cada build";; *Authority*) ok "assinatura estável ($(echo "$sig" | sed -n 's/^Authority=//p' | head -1))";; *) bad "sem assinatura legível";; esac
pgrep -x Filchr >/dev/null && ok "rodando (pid $(pgrep -x Filchr | head -1))" || warn "não está rodando"
echo "Ferramentas"
command -v claude >/dev/null && ok "claude: $(claude --version 2>/dev/null | head -1)" || bad "claude não está no PATH"
command -v az >/dev/null && ok "az (Azure CLI) instalado" || warn "az não instalado: o módulo Repos fica sem dados"
az account show >/dev/null 2>&1 && ok "az logado" || warn "az sem login (az login)"
command -v xcrun >/dev/null && xcrun --find metal >/dev/null 2>&1 && ok "toolchain do Metal presente" || warn "toolchain do Metal ausente (xcodebuild -downloadComponent MetalToolchain): só afeta o build"
echo "Dados em ~/.filchr"
[ -d ~/.filchr ] && ok "pasta existe" || warn "pasta ~/.filchr ainda não existe"
[ -f ~/.filchr/events.jsonl ] && ok "events.jsonl: $(wc -l < ~/.filchr/events.jsonl | tr -d ' ') eventos" || warn "sem events.jsonl (os hooks ainda não escreveram)"
hookbin=$(sed -n "s/.*\"'\([^']*\)' hook\".*/\1/p" ~/.claude/settings.json 2>/dev/null | sed 's#\\/#/#g' | head -1)
if [ -z "$hookbin" ]; then warn "hooks do Filchr não encontrados em ~/.claude/settings.json"
elif [ -x "$hookbin" ]; then
  ok "hooks apontam para $hookbin"
  [ -L "$hookbin" ] && ok "caminho estável → $(readlink "$hookbin")" || warn "os hooks apontam direto para o binário; rode Filchr install para usar o caminho estável (~/.filchr/bin/Filchr)"
else bad "hooks apontam para um binário que não existe: $hookbin (os eventos do Claude pararam)"; fi
sl=$(python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.claude/settings.json'))).get('statusLine',{}).get('command',''))" 2>/dev/null)
case "$sl" in *"statusline"*"Filchr"*|*"Filchr"*"statusline"*) ok "linha de status do Filchr ativa (o uso do Claude chega)";; *) warn "a linha de status NÃO é a do Filchr: o uso do Claude não chega (rode Filchr install; outro programa, como o Orca, pode tê-la regravado)";; esac
lu=$(grep '"type":"usage"' ~/.filchr/events.jsonl 2>/dev/null | tail -1 | python3 -c "import sys,json,time;l=sys.stdin.read().strip();print(int((time.time()-json.loads(l)['at'])/3600) if l else -1)" 2>/dev/null)
[ "${lu:--1}" -ge 0 ] 2>/dev/null && { [ "$lu" -le 12 ] && ok "último dado de uso: há ${lu} h" || warn "último dado de uso: há ${lu} h (desatualizado)"; } || warn "nenhum dado de uso recebido ainda"
for f in instance.pid app.pid; do
  if [ -f ~/.filchr/$f ]; then p=$(cat ~/.filchr/$f); name=$(ps -p "$p" -o comm= 2>/dev/null | xargs basename 2>/dev/null)
    if [ -z "$name" ]; then ok "$f guarda o pid $p (sem processo: o app fechou)"; elif [ "$name" = "Filchr" ]; then ok "$f: o pid $p é o Filchr"; else warn "$f guarda o pid $p, que agora é outro processo ($name): resto de um reinício (o Filchr atual ignora, versões antigas se recusavam a abrir)"; fi
  fi
done
echo "Terminais persistentes (ptyd)"
pty=$(ps -axo pid,command | grep "[F]ilchr ptyd" | head -1)
if [ -n "$pty" ]; then ok "ptyd rodando (pid $(echo "$pty" | awk '{print $1}'))"; else warn "ptyd não está rodando (só sobe quando há terminal persistente; ligue em Ajustes › Avançado)"; fi
[ -f ~/.filchr/logs/ptyd.log ] && ok "último registro: $(tail -1 ~/.filchr/logs/ptyd.log | cut -c1-110)" || true
echo "Registro"
LOG=~/.filchr/logs/filchr.log
if [ -f "$LOG" ]; then
  ok "log: $(wc -l < "$LOG" | tr -d ' ') linhas"
  last=$(grep "\[SAUDE\]" "$LOG" | tail -1); [ -n "$last" ] && ok "última medida: ${last#* }"
  n=$(grep -c "\[ERRO\]" "$LOG"); [ "$n" -gt 0 ] && warn "$n erro(s) no log atual (grep ERRO $LOG)" || ok "nenhum erro no log atual"
else warn "sem log ainda"; fi
[ -f ~/.filchr/logs/running ] && ok "marcador de execução presente (app aberto)" || warn "sem marcador: app fechado"
ls ~/Library/Logs/DiagnosticReports/Filchr* >/dev/null 2>&1 && bad "há relatórios de crash em ~/Library/Logs/DiagnosticReports" || ok "sem relatórios de crash do macOS"
exit ${BAD:-0}
