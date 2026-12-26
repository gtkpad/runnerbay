#!/bin/bash
# Partida sob demanda com relógio simulado: cada "sleep 15" do laço avança STEP segundos.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp MOCK=$tmp PATH="$tmp/bin:$PWD/tests/mocks:$PATH" TMPDIR=$tmp/temp
export HOST_OS=Linux HOST_ARCH=x86_64 XDG_RUNTIME_DIR=$tmp/run SOCKET=$tmp/run/docker.sock
general=runnerbay-linux-container-x64
export LABEL=$general,$general-servidor NAME=$general-22 RUNNER=$general-22-servidor
unset GH_TOKEN GITHUB_TOKEN SSH_CONNECTION DBUS_SESSION_BUS_ADDRESS
reject() { if "$@" >"$tmp/out" 2>&1; then echo "Sucesso inesperado: $*"; exit 1; fi; }
trap 'echo "Falha: $BASH_COMMAND (linhas $LINENO ${BASH_LINENO[*]})"; cat "$tmp/out"' ERR
mkdir -p "$tmp/bin" "$tmp/run" "$tmp/temp" "$tmp/.local/bin"
cli=$tmp/.local/bin/runnerbay
unit=$tmp/.config/systemd/user/runnerbay-auto.service
state=$tmp/.config/runnerbay/auto

stub() { cat > "$tmp/bin/$1"; chmod 755 "$tmp/bin/$1"; }
stub timeout <<'STUB'
#!/bin/bash
shift
exec "$@"
STUB
stub date <<'STUB'
#!/bin/bash
[ "$*" = +%s ] || exit 1
cat "$MOCK/clock"
STUB
stub sleep <<'STUB'
#!/bin/bash
[ "$1" = 15 ] || exit 0
echo "$(($(cat "$MOCK/clock")+STEP))" > "$MOCK/clock"
echo . >> "$MOCK/cycles"
cycle=$(($(wc -l < "$MOCK/cycles")))
if [ "$cycle" = "${HOOK_CYCLE:-0}" ]; then eval "$HOOK"; fi
if [ "$cycle" -ge "$CYCLES" ]; then kill -TERM "$PPID"; fi
STUB

bash runnerbay.sh --help > "$tmp/out"
grep -Fq 'runnerbay auto on|off|status' "$tmp/out"
HOST_OS=Darwin reject bash runnerbay.sh auto on
grep -q 'só existe em host Linux' "$tmp/out"
reject bash runnerbay.sh auto
reject bash runnerbay.sh auto on extra
[ ! -e "$tmp/calls" ]

reject bash runnerbay.sh auto on
grep -q 'bash install.sh' "$tmp/out"
cp runnerbay.sh "$cli"
mkdir -p "${unit%/*}"
echo '[Unit]' > "$unit"
for action in on off; do
  reject "$cli" auto "$action"
  grep -q 'não foi criado pelo RunnerBay' "$tmp/out"
done
[ "$(cat "$unit")" = '[Unit]' ]
rm "$unit"
ln -s "$tmp/alheio" "$unit"
reject "$cli" auto on
[ ! -e "$tmp/alheio" ] && [ -L "$unit" ]
rm "$unit"
"$cli" auto off | grep -q 'já está desativada'
[ ! -e "$tmp/calls" ] || { cat "$tmp/calls"; exit 1; }
SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' LINGER=no reject "$cli" auto on
grep -q '^Erro: Sem linger, o runner para quando a sessão termina .*sudo loginctl enable-linger' "$tmp/out"
[ ! -e "$unit" ]
if grep -Eq 'daemon-reload|enable|restart' "$tmp/calls"; then exit 1; fi
LINGER=no "$cli" auto on > "$tmp/out" 2>&1
grep -q '^Aviso: Sem linger, o runner para quando a sessão termina .*sudo loginctl enable-linger' "$tmp/out"
grep -qx 'ExecStart=%h/.local/bin/runnerbay auto run' "$unit"
# Sem limite de tentativas, o serviço volta sozinho depois de uma falha longa, como disco cheio.
grep -qx 'StartLimitIntervalSec=0' "$unit"
SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' "$cli" auto on > "$tmp/out" 2>&1
if grep -q linger "$tmp/out"; then exit 1; fi
ACTIVE=activating reject "$cli" auto on
grep -q 'não ficou ativo' "$tmp/out"
"$cli" auto status > "$tmp/out"
grep -q '^Partida sob demanda: active$' "$tmp/out"
grep -q 'linha do journal' "$tmp/out"
touch "${unit%/*}/outra.service"
"$cli" auto off
[ ! -e "$unit" ] && [ -e "${unit%/*}/outra.service" ]

(cd "$tmp/run" && python3 -I -c 'import socket; socket.socket(socket.AF_UNIX).bind("docker.sock")')
touch "$tmp/removed"
"$cli" register a/b --mode container > "$tmp/out" 2>&1
echo 1000000 > "$tmp/clock"

# Uso: loop CICLOS SEGUNDOS_POR_CICLO. O laço termina com SIGTERM e deve sair limpo.
loop() {
  : > "$tmp/cycles"; : > "$tmp/calls"; : > "$tmp/http"
  CYCLES=$1 STEP=$2 "$cli" auto run > "$tmp/out" 2>&1
}
power() { [ "$(cat "$tmp/state")" = "$1" ]; }
queue() { jq -n --arg label "$general" --arg own "$general-servidor" "$1" > "$tmp/queue.json"; }
stopped() { echo exited > "$tmp/state"; mkdir -p "$state"; touch "$state/linux-container-22.seen"; }

queue '{}'
stopped
loop 2 15
power exited
[ ! -s "$tmp/out" ]
[ "$(sort "$tmp/http" | uniq -c | tr -s ' \n' ' ')" = ' 3 200 3 304 ' ]

for labels in '[$label,"self-hosted"]' '["ubuntu-latest"]' '[$label+"x"]' '[$label+"-outra"]' '[$label,$label+"-outra"]' '[]'; do
  queue "{queued:[{id:5}],\"5\":[{id:50,status:\"queued\",labels:$labels}]}"
  loop 1 15
  power exited
done
for status in completed in_progress waiting; do
  queue "{in_progress:[{id:5}],\"5\":[{id:50,status:\"$status\",labels:[\$label]}]}"
  loop 1 15
  power exited
done

queue '{in_progress:[{id:4},{id:5}],"4":[],"5":[{id:49,status:"completed",labels:["ubuntu-latest"]},{id:50,status:"queued",labels:[$label]}]}'
loop 1 15
power running
grep -q '^linux-container-22: Job na fila, ligando. .*online' "$tmp/out"
[ "$(wc -l < "$tmp/out" | tr -d ' ')" = 1 ]

# Com concurrency, a execução que esperava a vez pode continuar pending com o job já na fila.
stopped
queue '{pending:[{id:5}],"5":[{id:50,status:"queued",labels:[$label]}]}'
loop 1 15
power running

for labels in '[$label|ascii_upcase]' '[$own]' '[$own,$label]'; do
  stopped
  queue "{queued:[{id:5}],\"5\":[{id:50,status:\"queued\",labels:$labels}]}"
  loop 1 15
  power running
done

# O registro anterior à etiqueta por máquina só atende a etiqueta geral.
entry=$tmp/.config/runnerbay/linux-container-22.json
cp "$entry" "$tmp/entry"
jq 'del(.name)' "$tmp/entry" > "$entry"
for expected in 'exited [$own]' 'exited [$label,$own]' 'running [$label]'; do
  stopped
  queue "{queued:[{id:5}],\"5\":[{id:50,status:\"queued\",labels:${expected#* }}]}"
  RUNNER=$NAME LABEL=$general loop 1 15
  power "${expected%% *}"
done
cp "$tmp/entry" "$entry"

# O job que surge depois de uma resposta 304 e fica na segunda página também liga.
queue '{in_progress:[{id:5}],"5":[range(120)|{id:.,status:"queued",labels:["ubuntu-latest"]}]}'
stopped
export HOOK="jq '.\"5\"[110].labels=[\"$general\"]' \$MOCK/queue.json > \$MOCK/next; mv \$MOCK/next \$MOCK/queue.json"
HOOK_CYCLE=2 loop 2 15
power exited
HOOK_CYCLE=2 loop 3 15
power running

# Trabalhando não para. Ocioso só para no prazo, e reiniciar o laço zera a contagem.
queue '{}'
touch "$tmp/worker"
loop 3 300
power running
rm "$tmp/worker"
loop 2 599
power running
loop 2 599
power running
loop 3 300
power exited
grep -q 'Ocioso há 10 minutos, parando' "$tmp/out"
# Um start manual logo após a parada automática recebe um novo prazo.
echo running > "$tmp/state"
HOOK='echo running > $MOCK/state' HOOK_CYCLE=3 loop 4 300
[ "$(grep -c 'Ocioso há 10 minutos' "$tmp/out")" = 1 ]
power running
echo running > "$tmp/state"
HOOK='touch $MOCK/worker' HOOK_CYCLE=1 loop 4 300
power running
rm "$tmp/worker"
queue '{queued:[{id:5}],"5":[{id:50,status:"queued",labels:[$label]}]}'
loop 3 300
power running
[ "$(cat "$tmp/out")" = 'linux-container-22: Job na fila com o runner ligado e ocioso há 10 minutos. Se ele não começar, confira: runnerbay status' ]
# Com um job em andamento, outro na fila é normal.
touch "$tmp/worker"
loop 3 300
[ ! -s "$tmp/out" ]
rm "$tmp/worker"
queue '{}'
BUSY=true loop 3 300
power running
grep -q 'ocupado ou estado incerto. Nova tentativa em 5 minutos' "$tmp/out"

# Falhas geram uma linha e uma pausa de 5 minutos, sem derrubar o laço.
stopped
touch "$tmp/api-error"
loop 3 15
power exited
[ "$(cat "$tmp/out")" = 'linux-container-22: Erro: Consulta à fila de a/b falhou (HTTP 403). Nova tentativa em 5 minutos.' ]
loop 3 300
[ "$(wc -l < "$tmp/out" | tr -d ' ')" = 3 ]
rm "$tmp/api-error"
queue '{queued:[{id:5}],"5":[{id:50,status:"queued",labels:[$label]}]}'
PRIVATE=false loop 2 15
power exited
[ "$(wc -l < "$tmp/out" | tr -d ' ')" = 1 ]
grep -q 'não é um repositório privado ativo' "$tmp/out"
RID=9 loop 2 15
power exited
grep -q 'com outro nome\|Registro órfão' "$tmp/out"
(
  exec 8>>"$tmp/.config/runnerbay/lock"
  flock -n 8
  loop 2 15
)
power exited
# Uma operação manual em curso não atrasa o job em 5 minutos.
[ "$(grep -c 'Outra operação em execução' "$tmp/out")" = 2 ]

# Uma segunda instância é recusada e não toca no cache da primeira.
(
  exec 8>>"$state/lock"
  flock -n 8
  CYCLES=1 STEP=15 reject "$cli" auto run
)
grep -q 'já está em execução' "$tmp/out"

# Cache sem conteúdo válido vira falha visível e é refeito na tentativa seguinte.
cp "$tmp/queue.json" "$tmp/queue.old"
queue '{}'
stopped
loop 1 15
export cache=$state/linux-container-22-queued-1.cache
grep -i '^etag:' "$cache" > "$tmp/broken"
HOOK='cp "$MOCK/broken" "$cache"' HOOK_CYCLE=1 loop 2 15
grep -q 'Resposta inválida' "$tmp/out"
[ ! -e "$cache" ]
mv "$tmp/queue.old" "$tmp/queue.json"
mv "$tmp/state" "$tmp/state.old"
loop 2 15
[ "$(grep -c 'No such container.*Nova tentativa em 5 minutos' "$tmp/out")" = 1 ]
mv "$tmp/state.old" "$tmp/state"
loop 1 15
power running

# Sem ligar há 7 dias, ou sem registro disso, liga uma vez e volta a parar por ociosidade.
queue '{}'
for age in old missing; do
  stopped
  if [ "$age" = old ]; then touch -t 202001010000 "$state/linux-container-22.seen"; else rm "$state/linux-container-22.seen"; fi
  loop 1 15
  power running
  grep -q 'Sem ligar há 7 dias' "$tmp/out"
  loop 3 300
  power exited
done

exec 8>>"$tmp/.config/runnerbay/lock"
flock -n 8
exec 8>&-
[ -z "$(ls -A "$TMPDIR")" ]
"$cli" status | grep -q 'modo=container máquina=stopped'
if grep -r 'fake-secret' "$tmp/calls" "$tmp/.config"; then exit 1; fi
echo 'partida sob demanda OK'
