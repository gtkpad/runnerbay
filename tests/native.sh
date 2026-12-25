#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp MOCK=$tmp PATH="$PWD/tests/mocks:$PATH"
export HOST_OS=Darwin HOST_ARCH=arm64 XDG_RUNTIME_DIR=$tmp/run
system=$(/usr/bin/uname -s)
unset GH_TOKEN GITHUB_TOKEN SSH_CONNECTION DBUS_SESSION_BUS_ADDRESS
source src/cli.sh
source src/inventory.sh
source src/github.sh
source src/runners.sh
source src/providers/native.sh
reject() { if bash runnerbay.sh "$@" >"$tmp/out" 2>&1; then exit 1; fi; }
reject register --os macos --mode native --todos
reject install --os macos --mode native
reject register --os windows --mode native a/b
reject register --os linux --mode native a/b
grep -q 'Combinação incompatível' "$tmp/out"
HOST_OS=Linux reject register --os macos --mode native a/b
grep -q 'exige um Mac' "$tmp/out"
HOST_OS=Linux reject register --os linux --mode native --todos
grep -q 'Selecione explicitamente' "$tmp/out"
HOST_OS=Linux reject install --os linux --mode native
grep -q 'install dono/repo --os linux' "$tmp/out"
[ ! -e "$tmp/calls" ]

# Verifica o conteúdo gerado sem chamar sudo ou instalar arquivos no sistema.
provider_file=src/providers/native.sh
sed -n "/^set -eu$/,/^ADMIN$/p" "$provider_file" | sed '/^ADMIN$/,$d' | bash -n
for part in CONTROL CLEAN; do
  sed -n "/<<'$part'$/,/^$part$/p" "$provider_file" | sed '1d;$d' > "$tmp/$part"
  bash -n "$tmp/$part"
done
for part in PLIST RULES; do
  sed -n "/<<$part$/,/^$part$/p" "$provider_file" | sed '1d;$d;s/\$base/\/Library\/RunnerBay\/22/g;s/\$unit/org.runnerbay.22/g;s/\$user/rb22/g;s/\$4/501/g;s@\$plist@/Library/LaunchDaemons/org.runnerbay.22.plist@g' > "$tmp/$part"
done
if [ "$system" = Darwin ]; then
  /usr/bin/plutil -lint "$tmp/PLIST"
else
  echo 'Pulado fora do Mac: plutil e native_check. A limpeza roda com find -xdev no lugar de -x.'
  native_check() { :; }
fi
if [ -x /usr/sbin/visudo ]; then
  /usr/sbin/visudo -cf - < "$tmp/RULES"
else
  echo 'Pulado sem sudo instalado: visudo.'
fi
clean_workspace() {
  local work=$1/data/runner/_work/b/b
  mkdir -p "$work" "$1/outside"
  touch "$work/.dirty" "$1/outside/keep"
  ln -s "$1/outside" "$work/link"
  mkdir -p "$work/readonly/locked"
  touch "$work/readonly/locked/file"
  chmod 000 "$work/readonly/locked"
  chmod 500 "$work/readonly" "$work" "$1/outside"
  GITHUB_REPOSITORY=a/b bash "$1/CLEAN"
  [ -z "$(ls -A "$work")" ] && [ ! -w "$1/outside" ] || exit 1
  chmod 700 "$1/outside"
  rmdir "$work"
  ln -s "$1/outside" "$work"
  if GITHUB_REPOSITORY=a/b bash "$1/CLEAN"; then exit 1; fi
  [ -f "$1/outside/keep" ]
}
if [ "$system" != Darwin ]; then sed 's/find -x \./find . -xdev/' "$tmp/CLEAN" > "$tmp/gnu"; mv "$tmp/gnu" "$tmp/CLEAN"; fi
clean_workspace "$tmp"

function /usr/bin/id() {
  case "$*" in '-u rb22') echo 502 ;; '-u') echo 501 ;; '-G rb22') echo "${GROUP_LIST:-20}" ;; *) exit 1;; esac
}
function /usr/bin/dscl() { echo 'UniqueID: 502'; }
repo_id=22
native_account
if (GROUP_LIST="20 80"; native_account) 2>"$tmp/rejected"; then exit 1; fi
grep -q administradora "$tmp/rejected"
function /bin/launchctl() {
  if [ -e "$tmp/active" ]; then echo 'state = running'; else echo 'Could not find service'; return 1; fi
}
function /usr/bin/sudo() {
  case "$*" in
    '-n /bin/launchctl enable system/org.runnerbay.22') touch "$tmp/enabled" ;;
    '-n /bin/launchctl disable system/org.runnerbay.22') rm -f "$tmp/enabled" ;;
    '-n /bin/launchctl bootstrap system /Library/LaunchDaemons/org.runnerbay.22.plist') [ -z "${BOOT_FAIL:-}" ] || return 1; touch "$tmp/active" ;;
    '-n /bin/launchctl bootout system/org.runnerbay.22') rm "$tmp/active" ;;
    *) exit 1 ;;
  esac
}
native_verify() { native_account; }
release_for() { version=v1.2.3; sha=sha256:abc; }
native_control() {
  case "$1" in
    configure)
      [ "$(cat)" = $'a/b\nv1.2.3\nabc\nfake-secret' ] || exit 1
      rm "$tmp/removed" ;;
    identity) printf '%s\n' "$NAME" https://github.com/a/b 7 ;;
    logs) echo logs ;;
    *) exit 1 ;;
  esac
}
export LABEL=runnerbay-macos-native-arm64 NAME=runnerbay-macos-native-22
touch "$tmp/removed"
(main register a/b --os macos --mode native)
(main register a/b --os macos --mode native)
(main restart macos --mode native)
(main logs macos --mode native)
(main stop macos --mode native)
[ ! -e "$tmp/active" ]
if (set -e; RID=8; export RID; main start macos --mode native) >"$tmp/conflict" 2>&1; then exit 1; fi
grep -q divergente "$tmp/conflict"
[ ! -e "$tmp/active" ]
set +e
(set -e; export PRIVATE=false; main start macos --mode native) >"$tmp/private" 2>&1
result=$?
set -e
[ "$result" != 0 ]
grep -q 'privado ativo' "$tmp/private"
[ ! -e "$tmp/active" ]
touch "$tmp/enabled"
(main stop macos --mode native)
[ ! -e "$tmp/enabled" ]
if (BOOT_FAIL=1; main start macos --mode native) >"$tmp/failed" 2>&1; then exit 1; fi
grep -q 'Falha ao carregar' "$tmp/failed"
[ ! -e "$tmp/enabled" ]
[ ! -e "$tmp/active" ]
(unset remote; main start macos --mode native)
[ -e "$tmp/active" ]
[ -e "$tmp/enabled" ]

(
  tmp=$tmp/systemd
  mkdir -p "$tmp/22/data"
  export HOME=$tmp MOCK=$tmp HOST_OS=Linux HOST_ARCH=x86_64
  general=runnerbay-linux-native-x64
  export LABEL=$general,$general-servidor NAME=$general-22-servidor
  provider_file=src/providers/systemd.sh
  source "$provider_file"
  refuse() {
    local message=$1
    shift
    set +e
    (set -e; "$@") >"$tmp/out" 2>&1
    result=$?
    set -e
    [ "$result" != 0 ] && grep -q "$message" "$tmp/out" || { echo "Recusa ausente: $message"; cat "$tmp/out"; exit 1; }
  }

  sed -n '/^set -eu$/,/^ADMIN$/p' "$provider_file" | sed '$d' | bash -n
  for part in CONTROL CLEAN; do
    sed -n "/<<'$part'$/,/^$part$/p" "$provider_file" | sed '1d;$d' > "$tmp/$part"
    bash -n "$tmp/$part"
  done
  for part in UNIT RULES; do
    sed -n "/<<$part$/,/^$part$/p" "$provider_file" |
      sed "1d;\$d;s@\$base@$tmp/22@g;s/\$unit/runnerbay-22.service/g;s/\$user/rb22/g;s/\$1/22/g;s/\$3/1001/g" > "$tmp/$part"
    if grep -F '$' "$tmp/$part"; then exit 1; fi
  done
  if grep -E 'systemctl (status|edit)|\*' "$tmp/RULES"; then exit 1; fi
  if [ -x /usr/sbin/visudo ]; then /usr/sbin/visudo -cf - < "$tmp/RULES"; fi
  install -m 755 "$tmp/CONTROL" "$tmp/22/control"
  cp "$tmp/UNIT" "$tmp/runnerbay-22.service"
  if command -v systemd-analyze >/dev/null; then
    systemd-analyze verify --recursive-errors=no "$tmp/runnerbay-22.service"
  else
    echo 'Pulado sem systemd: systemd-analyze.'
  fi
  clean_workspace "$tmp"

  systemd_account
  [ "$systemd_user $base $unit_file" = 'rb22 /var/lib/runnerbay/22 /etc/systemd/system/runnerbay-22.service' ]
  systemd_account() {
    systemd_user=rb22
    base=$tmp/22
    unit=runnerbay-22.service
    unit_file=$tmp/$unit
  }
  systemd_check() { :; }
  function /usr/bin/id() {
    case "$*" in
      -u) echo 1001 ;;
      '-u rb22'|rb22) [ -e "$tmp/account" ] && echo 989 ;;
      '-nG rb22') echo "${GROUP_LIST:-rb22}" ;;
      *) exit 1 ;;
    esac
  }
  function /usr/bin/stat() {
    case "$3" in
      */data) echo 989:700 ;;
      */control) echo "${CONTROL_MODE:-0:755}" ;;
      *) echo 0:755 ;;
    esac
  }
  # Simula o sudo da etapa administrativa, que recebe o script pela entrada padrão.
  function /usr/bin/env() {
    [ "$*" = '-i PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/sudo /bin/bash -se -- 22 1 1001' ] || exit 1
    cat >/dev/null
    echo sudo >> "$tmp/admin"
    [ -z "${SUDO_FAIL:-}" ] || return 1
    mv "$tmp/prepared" "$tmp/22"
    touch "$tmp/account"
  }
  function /usr/bin/systemctl() {
    case "$*" in
      'show runnerbay-22.service -p ActiveState --value'|'is-active runnerbay-22.service') cat "$tmp/state" ;;
      *) exit 1 ;;
    esac
  }
  function /usr/bin/sudo() {
    case "$*" in
      '-n /usr/bin/systemctl enable runnerbay-22.service') touch "$tmp/enabled" ;;
      '-n /usr/bin/systemctl disable runnerbay-22.service') rm -f "$tmp/enabled" ;;
      '-n /usr/bin/systemctl start runnerbay-22.service')
        if [ -n "${START_FAIL:-}" ]; then echo activating > "$tmp/state"; return 1; fi
        echo active > "$tmp/state" ;;
      '-n /usr/bin/systemctl stop runnerbay-22.service') echo inactive > "$tmp/state" ;;
      *) exit 1 ;;
    esac
  }
  release_for() { [ "$*" = 'linux x64 tar.gz' ] || exit 1; version=v1.2.3; sha=sha256:abc; }
  systemd_control() {
    case "$1" in
      configure)
        [ "$(cat)" = $'a/b\nv1.2.3\n'"${SENT:-abc servidor}"$'\nfake-secret' ] || exit 1
        rm "$tmp/removed" ;;
      identity) printf '%s\n' "$NAME" "https://github.com/${REGISTERED:-a/b}" 7 ;;
      logs) echo logs ;;
      *) exit 1 ;;
    esac
  }
  printf '%s\n' 1:22:989:1001 > "$tmp/22/owner"
  touch "$tmp/22/clean.sh" "$tmp/removed"
  cp "$tmp/UNIT" "$tmp/22/service"
  mv "$tmp/22" "$tmp/prepared"
  echo inactive > "$tmp/state"

  refuse 'Execute install a/b' main register a/b --os linux --mode native
  install=(main install a/b --os linux --mode native)
  touch "$tmp/account"
  refuse 'não foi criada pelo RunnerBay' "${install[@]}"
  rm "$tmp/account"
  [ ! -e "$tmp/admin" ]
  SUDO_FAIL=1 refuse 'conta autorizada no sudo' "${install[@]}"
  [ ! -e "$tmp/22" ]
  ("${install[@]}")
  ("${install[@]}")
  [ "$(grep -c sudo "$tmp/admin")" = 2 ]
  GROUP_LIST='rb22 docker' refuse 'somente ao próprio grupo' "${install[@]}"
  CONTROL_MODE=0:775 refuse 'Controle nativo inseguro' "${install[@]}"
  CONTROL_MODE=989:755 refuse 'Controle nativo inseguro' "${install[@]}"
  PROJECT_OWNER=5 refuse 'proprietário divergente' "${install[@]}"
  echo '# alterada' >> "$tmp/runnerbay-22.service"
  refuse 'serviço ou proprietário divergente' "${install[@]}"
  cp "$tmp/UNIT" "$tmp/runnerbay-22.service"

  # O controle instalado por uma versão antiga não conhece o nome da máquina.
  entry=$tmp/.config/runnerbay/linux-native-22.json
  sed 's/read -r sha machine/read -r sha/' "$tmp/CONTROL" > "$tmp/22/control"
  (
    export SENT=abc LABEL=$general NAME=$general-22
    main register a/b --os linux --mode native
  )
  [ "$(jq -r '[.machine,.runner,has("name")]|@tsv' "$entry")" = "$general-22"$'\t7\tfalse' ]
  # Sem o inventário, a orientação não cita o arquivo machine, que esse controle ignora.
  mv "$entry" "$tmp/entry"
  LABEL=$general NAME=$general-22 refuse 'está neste host, mas não no inventário' main register a/b --os linux --mode native
  REGISTERED=a/antigo LABEL=$general NAME=$general-22 refuse 'está neste host, mas não no inventário' main register a/b --os linux --mode native
  LABEL=$general RUNNER=$general-22 NAME=ausente refuse 'já existe no GitHub' main register a/b --os linux --mode native
  if grep -q 'runnerbay/machine' "$tmp/out"; then exit 1; fi
  mv "$tmp/entry" "$entry"
  # Trocar só o controle não renomeia o registro existente.
  cp "$tmp/CONTROL" "$tmp/22/control"
  cp "$entry" "$tmp/entry"
  (
    export LABEL=$general NAME=$general-22
    main register a/b --os linux --mode native
    main stop linux --mode native
  )
  cmp "$tmp/entry" "$entry"
  rm "$entry"
  touch "$tmp/removed"

  (main register a/b --os linux --mode native)
  (main register a/b --os linux --mode native)
  jq -e --arg name "$NAME" '.name==$name' "$entry" >/dev/null
  # Daqui em diante o GitHub devolve as etiquetas em outra ordem.
  LABEL=$general-servidor,$general
  (main status linux --mode native) | grep 'GitHub=online'
  LABEL=$LABEL,self-hosted refuse 'Etiquetas adicionais' main stop linux --mode native
  [ -e "$tmp/enabled" ]
  mv "$entry" "$tmp/entry"
  refuse "está neste host, mas não no inventário. Restaure $entry ou" main register a/b --os linux --mode native
  if grep -q 'Settings → Actions' "$tmp/out"; then exit 1; fi
  RUNNER=$NAME NAME=ausente refuse 'outra máquina, não o remova. .*Settings → Actions → Runners' main register a/b --os linux --mode native
  mv "$tmp/entry" "$entry"
  (main status linux --mode native) | grep 'máquina=running serviço=active'
  (main logs linux --mode native)
  BUSY=true refuse 'ocupado' main stop linux --mode native
  BUSY=true refuse 'ocupado' main restart linux --mode native
  [ -e "$tmp/enabled" ] && [ "$(cat "$tmp/state")" = active ]
  (main restart linux --mode native)
  (main stop linux --mode native)
  [ ! -e "$tmp/enabled" ] && [ "$(cat "$tmp/state")" = inactive ]
  PRIVATE=false refuse 'privado ativo' main start linux --mode native
  RID=8 refuse 'divergente' main start linux --mode native
  START_FAIL=1 refuse 'Falha ao iniciar' main start linux --mode native
  [ ! -e "$tmp/enabled" ] && [ "$(cat "$tmp/state")" = inactive ]
  touch "$tmp/enabled"
  echo failed > "$tmp/state"
  (main stop linux --mode native)
  [ ! -e "$tmp/enabled" ]
  echo maintenance > "$tmp/state"
  refuse 'desconhecido' main start linux --mode native
  echo inactive > "$tmp/state"
  (main start linux --mode native)
  [ -e "$tmp/enabled" ] && [ "$(cat "$tmp/state")" = active ]
  if grep -r fake-secret "$tmp/calls" "$tmp/.config"; then exit 1; fi
)
echo 'nativo OK'
