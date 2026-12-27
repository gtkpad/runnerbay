#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(cd -P "$(mktemp -d)" && pwd)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp PATH="$PWD/tests/mocks:$PATH" MOCK=$tmp
export HOST_OS=Darwin HOST_ARCH=arm64 XDG_RUNTIME_DIR=$tmp/run
unset GH_TOKEN GITHUB_TOKEN SSH_CONNECTION DBUS_SESSION_BUS_ADDRESS
cli=$PWD/runnerbay.sh
reject() { if "$@" >"$tmp/out" 2>&1; then echo "Sucesso inesperado: $*"; exit 1; fi; }
export LABEL=runnerbay-linux-container-arm64 NAME=runnerbay-linux-container-22
reject "$cli" register --ajustar --os linux,linux --mode container
reject "$cli" register --ajustar --os macos,macos --mode native
reject "$cli" install --os windows --mode container
reject "$cli" register a/b --mode container --compartilhar
[ ! -e "$tmp/calls" ]
touch "$tmp/removed"
"$cli" doctor --os linux --mode container
BUILD_ERROR=1 reject "$cli" register a/b --mode container
[ ! -f "$tmp/state" ]
"$cli" register a/b --mode container
# Repetir o registro atualiza a limpeza de um container já existente.
rm "$tmp/clean.sh"
"$cli" register a/b --mode container
work=$tmp/_work/b/b
mkdir -p "$work/readonly"
touch "$work/readonly/file"
chmod 500 "$work/readonly"
sed "s|/home/runner|$tmp|" "$tmp/clean.sh" > "$tmp/clean-local.sh"
GITHUB_REPOSITORY=a/b bash "$tmp/clean-local.sh"
[ -z "$(ls -A "$work")" ]
grep '^create ' "$tmp/calls" | grep -q -- '--cpus 2 --memory 4g --pids-limit 512 --log-driver local '
[ "$(grep -c '^create ' "$tmp/calls")" = 1 ]
grep -Eq '^FROM ghcr.io/actions/actions-runner@sha256:[a-f0-9]{64}$' "$tmp/Dockerfile"
grep -q '^USER 1001:1001' "$tmp/Dockerfile"
[ "$(grep -c '^build ' "$tmp/calls")" = 2 ]
IMAGE_ID=wrong reject "$cli" stop linux --mode container
printf '%s\n' '{"repo":"a/b","id":"22","owner":"1","runner":"8","machine":"gha-repo-22","os":"linux","shared":"0"}' > "$tmp/.config/runnerbay/linux-22.json"
reject "$cli" stop linux a/b
grep -q 'ambígua' "$tmp/out"
PRIV=true reject "$cli" stop linux --mode container
MOUNTS='[{}]' reject "$cli" stop linux --mode container
NETWORK=host reject "$cli" stop linux --mode container
CAP_ADD='["SYS_ADMIN"]' reject "$cli" stop linux --mode container
DEVICES='[{}]' reject "$cli" stop linux --mode container
INSTANCE=$(printf '%064d' 124) reject "$cli" stop linux --mode container
RUNNER=renomeado reject "$cli" stop linux --mode container
grep -q 'ID 7 com outro nome' "$tmp/out"
LABEL="$LABEL,self-hosted" reject "$cli" stop linux --mode container
BUSY=true reject "$cli" stop linux --mode container
[ "$(cat "$tmp/state")" = running ]
PRIVATE=false reject "$cli" restart linux --mode container
[ "$(cat "$tmp/state")" = running ]
PRIVATE=false "$cli" stop linux --mode container
PRIVATE=false reject "$cli" start linux --mode container
PROJECT_OWNER=5 reject "$cli" start linux --mode container
PROJECT_ID=5 reject "$cli" start linux --mode container
ARCHIVED=true reject "$cli" start linux --mode container
[ "$(cat "$tmp/state")" = exited ]
"$cli" start linux --mode container
"$cli" logs linux --mode container
entry=$tmp/.config/runnerbay/linux-container-22.json
mv "$entry" "$tmp/saved-entry"
reject "$cli" register a/b --mode container
grep -Fq "está neste host, mas não no inventário. Restaure $entry ou" "$tmp/out"
if grep -q 'rm -f' "$tmp/out"; then exit 1; fi
mv "$tmp/saved-entry" "$entry"
jq -e --arg image "$(cat "$tmp/image")" '.image==$image' "$entry" >/dev/null
jq 'del(.image)' "$entry" > "$tmp/old-entry"
cp "$tmp/old-entry" "$entry"
reject "$cli" status linux --mode container
sed -n 's/^FROM //p' "$tmp/Dockerfile" > "$tmp/image"
"$cli" status linux --mode container 2>"$tmp/warning"
grep -q 'imagem original' "$tmp/warning"
cmp "$entry" "$tmp/old-entry"
if grep -r 'fake-secret' "$tmp/calls" "$tmp/.config"; then exit 1; fi

# O caminho do socket do sistema é fixo na CLI, a cópia aponta para um socket de teste.
sed "s|/var/run/docker.sock|$tmp/system.sock|" "$cli" > "$tmp/linux.sh"
chmod 755 "$tmp/linux.sh"
socket() (
  cd "${1%/*}"
  python3 -I -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "${1##*/}"
)
linux_host() (
  local arch=$1 cpus=$3 digest=$4 limits general=runnerbay-linux-container-$1
  export HOST_OS=Linux HOST_ARCH=$2 CPUS=$5 HOME=$tmp/$arch MOCK=$tmp/$arch XDG_RUNTIME_DIR=$tmp/$arch/run
  export LABEL=$general,$general-servidor NAME=$general-22 RUNNER=$general-22-servidor
  cli=$tmp/linux.sh
  mkdir -p "$XDG_RUNTIME_DIR" "$HOME/bin"
  printf '#!/bin/bash\ntouch "$MOCK/orb"\n' > "$HOME/bin/orb"
  chmod 755 "$HOME/bin/orb"
  export PATH=$HOME/bin:$PATH

  reject "$cli" doctor --mode container
  grep -q 'dockerd-rootless-setuptool.sh install' "$tmp/out"
  socket "$tmp/system.sock"
  chmod 000 "$tmp/system.sock"
  reject "$cli" doctor --mode container
  grep -q 'sem acesso para seu usuário' "$tmp/out"
  [ ! -e "$MOCK/calls" ]
  chmod 600 "$tmp/system.sock"
  # Por SSH e sem linger, o Docker rootless pode ainda não ter subido. A causa é o linger, e não a instalação.
  mv "$tmp/system.sock" "$tmp/off.sock"
  SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' LINGER=no reject "$cli" install --mode container
  grep -q '^Erro: Sem linger' "$tmp/out"
  mv "$tmp/off.sock" "$tmp/system.sock"
  chmod 000 "$tmp/system.sock"
  SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' LINGER=no reject "$cli" install --mode container
  grep -q '^Erro: Sem linger' "$tmp/out"
  chmod 600 "$tmp/system.sock"
  SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' SOCKET=$tmp/system.sock LINGER=no "$cli" install --mode container > "$tmp/out" 2>&1
  if grep -q linger "$tmp/out"; then exit 1; fi

  # Com os dois sockets, vale o rootless.
  export SOCKET=$XDG_RUNTIME_DIR/docker.sock
  socket "$SOCKET"
  "$cli" doctor --mode container
  if (source src/cli.sh; source src/providers/docker.sh; detect_host; PATH=$tmp; docker_check) 2>"$tmp/out"; then exit 1; fi
  grep -q 'Docker ausente' "$tmp/out"
  ENGINE_ERROR=1 reject "$cli" doctor --mode container
  grep -q "sem resposta em $SOCKET" "$tmp/out"
  ENGINE='linux riscv64' reject "$cli" doctor --mode container
  ENGINE="windows $HOST_ARCH" reject "$cli" doctor --mode container
  grep -q 'arquitetura do host' "$tmp/out"
  for limits in 'false true true' 'true false true' 'true true false'; do
    LIMITS=$limits reject "$cli" register a/b --mode container
    grep -q 'Delegate=cpu cpuset io memory pids' "$tmp/out"
  done
  [ ! -e "$MOCK/state" ]

  "$cli" install --mode container > "$tmp/out" 2>&1
  if grep -q linger "$tmp/out"; then exit 1; fi
  touch "$MOCK/removed"
  # Por SSH, o runner cairia ao fim da sessão, então a recusa vem antes de criar qualquer recurso.
  : > "$MOCK/calls"
  SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' LINGER=no reject "$cli" register a/b --mode container
  grep -q '^Erro: Sem linger, o runner para quando a sessão termina .*sudo loginctl enable-linger' "$tmp/out"
  if grep -Eq '^(image|pull|build|create) ' "$MOCK/calls"; then exit 1; fi
  LINGER=no "$cli" register a/b --mode container > "$tmp/out" 2>&1
  grep -q '^Aviso: Sem linger, o runner para quando a sessão termina .*sudo loginctl enable-linger' "$tmp/out"
  SSH_CONNECTION='192.0.2.1 50000 192.0.2.2 22' "$cli" register a/b --mode container
  [ "$(grep -c '^create ' "$MOCK/calls")" = 1 ]
  grep -q " _ https://github.com/a/b $RUNNER $LABEL\$" "$MOCK/calls"
  grep '^create ' "$MOCK/calls" | grep -q -- "--cpus $cpus --memory 8g --pids-limit 512 --log-driver local --restart unless-stopped "
  grep -qx "FROM ghcr.io/actions/actions-runner@sha256:$digest" "$MOCK/Dockerfile"
  NANO=0 reject "$cli" stop linux --mode container
  grep -q 'configuração insegura' "$tmp/out"
  # O limite de CPUs pode ser alterado com docker update.
  NANO=8000000000 "$cli" status | grep "$NAME modo=container máquina=running serviço=active GitHub=online"
  MEMORY=4294967296 reject "$cli" stop linux --mode container
  PIDS=0 reject "$cli" stop linux --mode container
  PRIV=true reject "$cli" stop linux --mode container
  grep -Fxq 'Erro: Container em estado ou configuração insegura. Estado: running.' "$tmp/out"
  MOUNTS='[{}]' reject "$cli" stop linux --mode container
  [ "$(cat "$MOCK/state")" = running ]
  echo restarting > "$MOCK/state"
  for action in status 'stop linux'; do
    reject "$cli" $action --mode container
    grep -q 'Estado: restarting. .*"Registro removido pelo GitHub"' "$tmp/out"
    grep -Fxq "  docker --host unix://$SOCKET logs --tail 40 $NAME" "$tmp/out"
  done
  echo running > "$MOCK/state"
  "$cli" status | grep "$NAME modo=container máquina=running serviço=active GitHub=online"
  # A API não garante a ordem das etiquetas, e o runner restrito não pode ter outras nem perder uma.
  LABEL=$general-servidor,$general "$cli" status | grep 'GitHub=online'
  for labels in "$LABEL,self-hosted" "$general,extra,$general-servidor"; do
    LABEL=$labels reject "$cli" stop linux --mode container
    grep -q 'Etiquetas adicionais em runner restrito' "$tmp/out"
  done
  for labels in "$general" "$general-servidor" "$general,$general-outra"; do
    LABEL=$labels reject "$cli" stop linux --mode container
    grep -q "etiquetas em conflito: $RUNNER" "$tmp/out"
  done
  # Uma entrada inválida ou um provedor fora do ar não esconde os outros projetos.
  inventory=$HOME/.config/runnerbay
  echo '{}' > "$inventory/linux-1.json"
  printf '{"repo":"a/b","id":"22","owner":"1","runner":"7","machine":"runnerbay-linux-%s-22","os":"linux","shared":"0"}\n' "$arch" > "$inventory/linux-22.json"
  INCUS_ACCESS=0 reject "$cli" status
  grep -Fxq "Falha ao ler $inventory/linux-1.json." "$tmp/out"
  grep -Fxq 'Falha ao consultar a/b (modo vm).' "$tmp/out"
  grep -q "$NAME modo=container máquina=running serviço=active GitHub=online" "$tmp/out"
  rm "$inventory/linux-22.json"
  mv "$inventory/linux-container-22.json" "$tmp/entry"
  reject "$cli" status
  if grep -q 'Nenhum registro' "$tmp/out"; then exit 1; fi
  mv "$tmp/entry" "$inventory/linux-container-22.json"
  rm "$inventory/linux-1.json"
  touch "$MOCK/removed"
  "$cli" status > "$tmp/out" 2>&1
  grep -q "$NAME modo=container máquina=running serviço=desconhecido GitHub=ausente" "$tmp/out"
  grep -Fxq 'Registro órfão ou divergente: a/b' "$tmp/out"
  reject "$cli" logs linux --mode container
  rm "$MOCK/removed"
  "$cli" stop linux --mode container
  [ "$(cat "$MOCK/state")" = exited ]
  "$cli" start linux --mode container
  [ "$(cat "$MOCK/state")" = running ]
  # Sem inventário, o container existente não é adotado, substituído nem duplicado no GitHub.
  entry=$inventory/linux-container-22.json
  mv "$entry" "$tmp/entry"
  : > "$MOCK/calls"
  # O comando para remover só aparece se o runner dele não estiver funcionando.
  for lost in "$RUNNER $LABEL" "$NAME $general"; do
    echo running > "$MOCK/state"
    RUNNER=${lost% *} LABEL=${lost#* } reject "$cli" register a/b --mode container
    grep -Fq "está neste host, mas não no inventário. Restaure $entry ou" "$tmp/out"
    if grep -q 'rm -f' "$tmp/out"; then exit 1; fi
    echo exited > "$MOCK/state"
    RUNNER=${lost% *} LABEL=${lost#* } reject "$cli" register a/b --mode container
    grep -Fq "Se já recebia jobs, restaure $entry." "$tmp/out"
    grep -Fxq "  docker --host unix://$SOCKET rm -f $NAME" "$tmp/out"
  done
  echo running > "$MOCK/state"
  if grep -Eq '^(create|start|stop|rm) |config.sh|registration-token' "$MOCK/calls"; then exit 1; fi
  # Um registro anterior à etiqueta por máquina continua igual, com o nome antigo.
  jq 'del(.name)' "$tmp/entry" > "$tmp/legacy"
  cp "$tmp/legacy" "$entry"
  (
    export RUNNER=$NAME LABEL=$general
    "$cli" register a/b --mode container | grep "Etiquetas: $general\$"
    "$cli" restart linux --mode container
  )
  cmp "$tmp/legacy" "$entry"
  if grep -Eq '^create |config.sh' "$MOCK/calls"; then exit 1; fi
  [ ! -e "$MOCK/orb" ]
  if grep -r 'fake-secret' "$MOCK/calls" "$HOME/.config"; then exit 1; fi
  rm "$tmp/system.sock"
)
linux_host x64 x86_64 4 f785cf777eff0c86b6b5fc77c12879a09f00f89a138ae3dba9a268b2203dac50 16
linux_host arm64 aarch64 2 07b2e8de9e0a6a879578d0103012b6cea1317f765d92d9e163ab72efc25d9da4 2

# Duas máquinas com o mesmo projeto. A outra está sempre ocupada, e as duas têm o mesmo uname -n.
on_machine() (
  local general=runnerbay-linux-container-x64 name=$1 rid=$2 other=$3 other_rid=$4
  shift 4
  export HOST_OS=Linux HOST_ARCH=x86_64 HOST_NAME=alfa HOME=$tmp/$name MOCK=$tmp/$name XDG_RUNTIME_DIR=$tmp/$name/run
  export SOCKET=$XDG_RUNTIME_DIR/docker.sock RID=$rid NAME=$general-22 RUNNER=$general-22-$name LABEL=$general,$general-$name
  if [ ! -e "$tmp/$other/removed" ]; then
    export EXTRA_RUNNERS=$other_rid$'\t'$general-22-$other$'\tonline\ttrue\t'$general,$general-$other
  fi
  "$@"
)
alfa() { on_machine alfa 7 beta 8 "$@"; }
beta() { on_machine beta 8 alfa 7 "$@"; }
for name in alfa beta; do
  mkdir -p "$tmp/$name/run" "$tmp/$name/.config/runnerbay"
  touch "$tmp/$name/removed"
  socket "$tmp/$name/run/docker.sock"
done
alfa "$cli" register a/b --mode container | grep '1 de 1'
beta reject "$cli" register a/b --mode container
grep -q 'container-x64-22-alfa já existe no GitHub (online), .*defina outro para esta em ~/.config/runnerbay/machine' "$tmp/out"
[ ! -e "$tmp/beta/state" ]
echo Beta.exemplo.com > "$tmp/beta/.config/runnerbay/machine"
beta "$cli" register a/b --mode container | grep 'Etiquetas: runnerbay-linux-container-x64, runnerbay-linux-container-x64-beta$'
alfa "$cli" register a/b --mode container | grep '1 de 1'
for pair in alfa:7 beta:8; do
  name=${pair%:*}
  jq -e --arg name "runnerbay-linux-container-x64-22-$name" --arg runner "${pair#*:}" '.name==$name and .runner==$runner' \
    "$tmp/$name/.config/runnerbay/linux-container-22.json" >/dev/null
  [ "$(grep -c '^create ' "$tmp/$name/calls")" = 1 ]
done
alfa "$cli" stop linux --mode container
[ "$(cat "$tmp/alfa/state") $(cat "$tmp/beta/state")" = 'exited running' ]
beta "$cli" status | grep 'máquina=running serviço=active GitHub=online job=false'
alfa "$cli" start linux --mode container
beta "$cli" stop linux --mode container
[ "$(cat "$tmp/alfa/state") $(cat "$tmp/beta/state")" = 'running exited' ]
bash tests/auto.sh
echo 'modos OK'
