#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp MOCK=$tmp PATH="$PWD/tests/mocks:$PATH"
export HOST_OS=Darwin HOST_ARCH=arm64
system=$(/usr/bin/uname -s)
unset GH_TOKEN GITHUB_TOKEN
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
HOST_OS=Linux reject install a/b --os linux --mode native
grep -q 'ainda não está disponível em host Linux' "$tmp/out"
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
work=$tmp/data/runner/_work/b/b
mkdir -p "$work" "$tmp/outside"
touch "$work/.dirty" "$tmp/outside/keep"
ln -s "$tmp/outside" "$work/link"
if [ "$system" != Darwin ]; then sed 's/find -x \./find . -xdev/' "$tmp/CLEAN" > "$tmp/gnu"; mv "$tmp/gnu" "$tmp/CLEAN"; fi
GITHUB_REPOSITORY=a/b bash "$tmp/CLEAN"
[ ! -e "$work/.dirty" ] && [ ! -L "$work/link" ] || exit 1
rmdir "$work"
ln -s "$tmp/outside" "$work"
if GITHUB_REPOSITORY=a/b bash "$tmp/CLEAN"; then exit 1; fi
[ -f "$tmp/outside/keep" ]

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
echo 'nativo OK'
