native_check() {
  [ "$(uname -m)" = arm64 ] || fail 'Modo nativo requer Apple Silicon.'
  for tool in /bin/launchctl /usr/bin/sudo /usr/bin/dscl /usr/bin/plutil /usr/sbin/visudo; do
    [ -x "$tool" ] || fail "Ferramenta ausente: $tool"
  done
}

native_account() {
  native_user=rb$repo_id
  base=/Library/RunnerBay/$repo_id
  unit=org.runnerbay.$repo_id
  plist=/Library/LaunchDaemons/$unit.plist
  native_uid=$(/usr/bin/id -u "$native_user") || fail "Crie uma conta padrão dedicada chamada $native_user em Ajustes do Sistema."
  [[ "$native_uid" =~ ^[0-9]+$ && "$native_uid" -ge 501 && "$native_uid" != "$(/usr/bin/id -u)" ]] ||
    fail 'A conta dedicada deve ser distinta da conta atual.'
  [ "$(/usr/bin/dscl . -read "/Users/$native_user" UniqueID)" = "UniqueID: $native_uid" ] ||
    fail 'Exige uma conta local dedicada.'
  local groups
  groups=$(/usr/bin/id -G "$native_user")
  [[ " $groups " != *" 80 "* && " $groups " != *" 0 "* ]] || fail 'A conta dedicada não pode ser administradora.'
}

native_install() {
  native_account
  if [ -d "$base" ]; then native_verify; return; fi
  log "Preparando serviço para $repo. Jobs confiáveis terão acesso ao Mac como $native_user."
  /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/sudo /bin/bash -se -- "$repo_id" "$owner_id" "$native_uid" "$(/usr/bin/id -u)" <<'ADMIN'
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022
for arg in "$@"; do [[ "$arg" =~ ^[0-9]+$ ]] || exit 1; done
user=rb$1
base=/Library/RunnerBay/$1
unit=org.runnerbay.$1
plist=/Library/LaunchDaemons/$unit.plist
rule=/private/etc/sudoers.d/runnerbay-$1
[ "$(id -u "$user")" = "$3" ] && [ "$4" = "$SUDO_UID" ] || exit 1
[ ! -e /Library/RunnerBay ] && mkdir /Library/RunnerBay
[ "$(stat -f '%u:%Lp' /Library/RunnerBay)" = 0:755 ] && [ ! -L /Library/RunnerBay ] || exit 1
for path in "$base" "$plist" "$rule"; do [ ! -e "$path" ] && [ ! -L "$path" ] || exit 1; done
mkdir "$base"
printf '%s\n' "$2:$1:$3:$4" > "$base/owner"
mkdir -m 700 "$base/data"
chown "$3" "$base/data"
cat > "$base/control" <<'CONTROL'
#!/bin/bash
set -eu
umask 077
base=${0%/*}
IFS=: read -r owner repo_id uid operator < "$base/owner"
[ "$(/usr/bin/id -u)" = "$uid" ] || exit 1
groups=$(/usr/bin/id -G)
[[ " $groups " != *" 80 "* && " $groups " != *" 0 "* ]] || exit 1
export HOME=$base/data PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd -P "$HOME"
[ "$PWD" = "$HOME" ] || exit 1
if [ "$1" = configure ]; then
  read -r repo
  read -r version
  read -r sha
  [[ "$repo" =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ && "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$sha" =~ ^[0-9a-f]{64}$ ]] || exit 1
  mkdir runner
  cd runner
  curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 "https://github.com/actions/runner/releases/download/$version/actions-runner-osx-arm64-${version#v}.tar.gz" -o runner.tar.gz </dev/null
  echo "$sha  runner.tar.gz" | shasum -a 256 -c -
  tar -xzf runner.tar.gz </dev/null
  rm runner.tar.gz
  read -r ACTIONS_RUNNER_INPUT_TOKEN
  export ACTIONS_RUNNER_INPUT_TOKEN
  exec ./config.sh --unattended --no-default-labels --url "https://github.com/$repo" \
    --name "runnerbay-macos-native-$repo_id" --labels runnerbay-macos-native-arm64 --work _work
fi
cd -P runner
[ "$PWD" = "$HOME/runner" ] || exit 1
case "$1" in
  identity)
    for key in agentName gitHubUrl agentId; do plutil -extract "$key" raw .runner; done ;;
  run)
    export ACTIONS_RUNNER_HOOK_JOB_STARTED=$base/clean.sh
    exec ./run.sh >> "$HOME/service.log" 2>&1 ;;
  logs) tail -n 40 "$HOME/service.log" ;;
  *) exit 1 ;;
esac
CONTROL
cat > "$base/clean.sh" <<'CLEAN'
#!/bin/bash
set -eu
work=${0%/*}/data/runner/_work
[[ "$GITHUB_REPOSITORY" =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ ]] || exit 1
name=${GITHUB_REPOSITORY#*/}
[ "$name" != . ] && [ "$name" != .. ] || exit 1
cd -P "$work/$name/$name"
[ "$PWD" = "$work/$name/$name" ] || exit 1
# Uma pasta somente leitura, como o cache de módulos do Go, impede o -delete.
/usr/bin/find -x . -type d ! -perm -700 -exec /bin/chmod u+rwx {} \;
/usr/bin/find -x . -mindepth 1 -delete
CLEAN
chmod 755 "$base/control" "$base/clean.sh"
cat > "$base/service.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>$unit</string>
<key>UserName</key><string>$user</string>
<key>ProgramArguments</key><array><string>$base/control</string><string>run</string></array>
<key>Disabled</key><true/>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
</dict></plist>
PLIST
plutil -lint "$base/service.plist"
install -m 644 "$base/service.plist" "$plist"
cat > "$base/rules" <<RULES
#$4 ALL=($user) NOPASSWD: $base/control configure, $base/control identity, $base/control logs
#$4 ALL=(root) NOPASSWD: /bin/launchctl enable system/$unit, /bin/launchctl disable system/$unit, /bin/launchctl bootstrap system $plist, /bin/launchctl bootout system/$unit
RULES
chmod 440 "$base/rules"
visudo -cf "$base/rules"
install -m 440 "$base/rules" "$rule"
ADMIN
  native_verify
}

native_verify() {
  native_account
  [ -d "$base" ] || fail "Execute install $repo --os macos --mode native."
  local path
  for path in /Library/RunnerBay "$base" "$base/control" "$base/clean.sh" "$base/owner" "$plist"; do
    [ ! -L "$path" ] && [[ "$(/usr/bin/stat -f '%u:%Lp' "$path")" =~ ^0:(755|644)$ ]] ||
      fail "Controle nativo inseguro: $path"
  done
  [ "$(cat "$base/owner")" = "$owner_id:$repo_id:$native_uid:$(/usr/bin/id -u)" ] &&
    [ "$(/usr/bin/stat -f '%u:%Lp' "$base/data")" = "$native_uid:700" ] &&
    cmp -s "$base/service.plist" "$plist" || fail 'Conta, serviço ou proprietário divergente.'
}

native_control() {
  (cd / && /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/sudo -n -H -u "$native_user" "$base/control" "$1")
}

native_power() {
  native_verify
  local result
  if result=$(/bin/launchctl print "system/$unit" 2>&1); then
    power=running
  elif [[ "$result" = *"Could not find service"* ]]; then
    power=stopped
  else
    fail "Estado do serviço desconhecido: $result"
  fi
}

native_prepare() {
  log "Atenção: jobs de $repo executam no Mac físico como $native_user. Use apenas código confiável."
}

native_identity() {
  local result
  result=$(native_control identity)
  runner_id=${result##*$'\n'}
  [ "$result" = "$runner_name"$'\n'"https://github.com/$repo"$'\n'"$runner_id" ] || fail 'Identidade nativa divergente.'
}

native_register() {
  if [ -z "$saved" ]; then
    [ -z "$remote" ] && [ "$power" = stopped ] || fail 'Instalação nativa conflitante.'
    release_for osx arm64 tar.gz
    { printf '%s\n' "$repo" "$version" "${sha#sha256:}"; token; } | native_control configure
  fi
  native_identity
  reconcile
  confirm_remote
  save
  if [ "$power" = stopped ]; then native_start; fi
}

native_start() {
  native_verify
  confirm_remote
  native_identity
  reconcile
  /usr/bin/sudo -n /bin/launchctl enable "system/$unit"
  if ! /usr/bin/sudo -n /bin/launchctl bootstrap system "$plist"; then
    native_disable
    fail 'Falha ao carregar o serviço nativo. Inicialização no boot desabilitada.'
  fi
}

native_disable() {
  /usr/bin/sudo -n /bin/launchctl disable "system/$unit" || fail 'Não foi possível desabilitar o serviço no boot.'
}

native_stop() {
  native_disable
  /usr/bin/sudo -n /bin/launchctl bootout "system/$unit"
}

native_service() {
  local state
  service=inactive
  state=$(/bin/launchctl print "system/$unit")
  if [[ "$state" = *"state = running"* ]]; then service=active; fi
}
native_logs() { native_control logs; }
