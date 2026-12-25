systemd_check() {
  [ -d /run/systemd/system ] || fail 'O modo nativo no Linux requer systemd.'
  for tool in /usr/bin/systemctl /usr/bin/apt-get /usr/bin/dpkg-query /usr/sbin/useradd; do
    [ -x "$tool" ] || fail "Ferramenta ausente: $tool"
  done
  [ -x /usr/bin/sudo ] && [ -x /usr/sbin/visudo ] ||
    fail 'sudo ausente. A preparação nativa exige um operador com sudo.'
}

systemd_account() {
  systemd_user=rb$repo_id
  base=/var/lib/runnerbay/$repo_id
  unit=runnerbay-$repo_id.service
  unit_file=/etc/systemd/system/$unit
}

# O controle instalado antes da 0.3.0 não recebe o nome da máquina e só registra com o nome antigo.
systemd_named() {
  systemd_account
  grep -qs 'read -r sha machine' "$base/control"
}

systemd_install() {
  systemd_account
  if [ -e "$base" ] || [ -L "$base" ]; then systemd_verify; return; fi
  if /usr/bin/id "$systemd_user" >/dev/null 2>&1; then
    fail "A conta $systemd_user já existe e não foi criada pelo RunnerBay. Nada foi alterado."
  fi
  log "Preparando conta, serviço e dependências para $repo. Jobs confiáveis terão acesso a este host como $systemd_user."
  if ! /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/sudo /bin/bash -se -- "$repo_id" "$owner_id" "$(/usr/bin/id -u)" <<'ADMIN'
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022
cd /
refuse() { printf 'Erro: %s\n' "$*" >&2; exit 1; }
for arg in "$@"; do [[ "$arg" =~ ^[0-9]+$ ]] || exit 1; done
user=rb$1
base=/var/lib/runnerbay/$1
unit=runnerbay-$1.service
unit_file=/etc/systemd/system/$unit
rule=/etc/sudoers.d/runnerbay-$1
[ "$3" = "$SUDO_UID" ] || refuse 'O operador do sudo diverge da conta atual.'
for path in "$base" "$unit_file" "$rule"; do
  [ ! -e "$path" ] && [ ! -L "$path" ] || refuse "Já existe: $path"
done
if getent passwd "$user" >/dev/null || getent group "$user" >/dev/null; then refuse "Conta ou grupo já existe: $user"; fi
mkdir -p /var/lib/runnerbay
[ "$(stat -c '%u:%a' /var/lib/runnerbay)" = 0:755 ] && [ ! -L /var/lib/runnerbay ] || refuse 'Diretório inseguro: /var/lib/runnerbay'
missing=()
for package in ca-certificates curl git jq libatomic1 libkrb5-3 liblttng-ust1t64 libssl3t64 zlib1g 'libicu[0-9][0-9]'; do
  dpkg-query -W -f '${db:Status-Status}\n' "$package" 2>/dev/null | grep -qx installed || missing+=("$package")
done
if [ "${#missing[@]}" != 0 ]; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get -q update </dev/null
  apt-get -q install -y --no-install-recommends "${missing[@]}" </dev/null
fi
undo() {
  rm -f "$rule" "$unit_file"
  rm -rf "$base"
  if getent passwd "$user" >/dev/null; then userdel "$user"; fi
  systemctl daemon-reload
}
trap undo EXIT
useradd --system --user-group --no-create-home --home-dir "$base/data" --shell /usr/sbin/nologin "$user"
mkdir "$base"
printf '%s\n' "$2:$1:$(id -u "$user"):$3" > "$base/owner"
install -d -m 700 -o "$user" -g "$user" "$base/data"
cat > "$base/control" <<'CONTROL'
#!/bin/bash
set -eu
umask 077
base=${0%/*}
IFS=: read -r owner repo_id uid operator < "$base/owner"
[ "$(/usr/bin/id -u)" = "$uid" ] || exit 1
[ "$(/usr/bin/id -G)" = "$(/usr/bin/id -g)" ] || exit 1
export HOME=$base/data SHELL=/bin/bash PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd -P "$HOME"
[ "$PWD" = "$HOME" ] || exit 1
if [ "$1" = configure ]; then
  read -r repo
  read -r version
  read -r sha machine
  [[ "$repo" =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ && "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$sha" =~ ^[0-9a-f]{64}$ ]] || exit 1
  [[ -z "$machine" || "$machine" =~ ^[a-z0-9]([a-z0-9-]{0,18}[a-z0-9])?$ ]] || exit 1
  case "$(uname -m)" in x86_64) arch=x64 ;; aarch64) arch=arm64 ;; *) exit 1 ;; esac
  label=runnerbay-linux-native-$arch
  # Sem .runner, a pasta é resto de uma tentativa interrompida.
  if [ -e runner/.runner ]; then
    echo "Já existe um registro em $HOME/runner. Se o runner não aparece mais no GitHub, remova a pasta e registre de novo: sudo rm -r $HOME/runner" >&2
    exit 1
  fi
  rm -rf runner
  mkdir runner
  cd runner
  curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 "https://github.com/actions/runner/releases/download/$version/actions-runner-linux-$arch-${version#v}.tar.gz" -o runner.tar.gz </dev/null
  echo "$sha  runner.tar.gz" | sha256sum -c -
  tar -xzf runner.tar.gz </dev/null
  rm runner.tar.gz
  read -r ACTIONS_RUNNER_INPUT_TOKEN
  export ACTIONS_RUNNER_INPUT_TOKEN
  exec ./config.sh --unattended --no-default-labels --url "https://github.com/$repo" \
    --name "$label-$repo_id${machine:+-$machine}" --labels "$label${machine:+,$label-$machine}" --work _work
fi
cd -P runner
[ "$PWD" = "$HOME/runner" ] || exit 1
case "$1" in
  identity) jq -er '.agentName, .gitHubUrl, .agentId' .runner ;;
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
/usr/bin/find . -xdev -type d ! -perm -700 -exec /bin/chmod u+rwx {} \;
/usr/bin/find . -xdev -mindepth 1 -delete
CLEAN
chmod 755 "$base/control" "$base/clean.sh"
cat > "$base/service" <<UNIT
[Unit]
Description=RunnerBay $1
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=120
StartLimitBurst=5

[Service]
Type=exec
User=$user
ExecStart=$base/control run
Restart=always
RestartSec=5
KillMode=control-group
NoNewPrivileges=yes
ProtectSystem=strict
ReadWritePaths=$base/data
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
cat > "$base/rules" <<RULES
#$3 ALL=($user) NOPASSWD: $base/control configure, $base/control identity, $base/control logs
#$3 ALL=(root) NOPASSWD: /usr/bin/systemctl enable $unit, /usr/bin/systemctl disable $unit, /usr/bin/systemctl start $unit, /usr/bin/systemctl stop $unit
RULES
chmod 440 "$base/rules"
visudo -cf "$base/rules"
install -m 644 "$base/service" "$unit_file"
systemctl daemon-reload
install -m 440 "$base/rules" "$rule"
trap - EXIT
ADMIN
  then
    fail 'Preparação administrativa recusada ou interrompida. Confira a mensagem acima e use uma conta autorizada no sudo.'
  fi
  systemd_verify
}

systemd_verify() {
  systemd_account
  [ -e "$base" ] || fail "Execute install $repo --os linux --mode native."
  local path uid
  uid=$(/usr/bin/id -u "$systemd_user") || fail "Conta dedicada ausente: $systemd_user"
  [ "$(/usr/bin/id -nG "$systemd_user")" = "$systemd_user" ] ||
    fail "A conta $systemd_user deve pertencer somente ao próprio grupo."
  for path in /var/lib/runnerbay "$base" "$base/control" "$base/clean.sh" "$base/owner" "$unit_file"; do
    [ ! -L "$path" ] && [[ "$(/usr/bin/stat -c '%u:%a' "$path")" =~ ^0:(755|644)$ ]] ||
      fail "Controle nativo inseguro: $path"
  done
  [ "$(cat "$base/owner")" = "$owner_id:$repo_id:$uid:$(/usr/bin/id -u)" ] &&
    [ "$(/usr/bin/stat -c '%u:%a' "$base/data")" = "$uid:700" ] &&
    cmp -s "$base/service" "$unit_file" || fail 'Conta, serviço ou proprietário divergente.'
}

systemd_control() {
  (cd / && /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/sudo -n -H -u "$systemd_user" "$base/control" "$1")
}

systemd_power() {
  systemd_verify
  local state
  state=$(/usr/bin/systemctl show "$unit" -p ActiveState --value) || fail 'systemd indisponível.'
  case "$state" in
    active|activating|deactivating) power=running ;;
    inactive|failed) power=stopped ;;
    *) fail "Estado do serviço desconhecido: $state" ;;
  esac
}

systemd_prepare() {
  log "Atenção: jobs de $repo executam neste host como $systemd_user. Use apenas código confiável."
}

systemd_identity() {
  local result
  result=$(systemd_control identity)
  runner_id=${result##*$'\n'}
  [ "$result" = "$runner_name"$'\n'"https://github.com/$repo"$'\n'"$runner_id" ] || fail 'Identidade nativa divergente.'
}

systemd_register() {
  local suffix=${runner_name#"$machine"}
  if [ -z "$saved" ]; then
    if [ -n "$remote" ]; then
      # A URL do registro fica antiga quando o repositório muda de nome.
      if [ "$(systemd_control identity 2>/dev/null | head -n 1)" = "$runner_name" ]; then runner_unlisted; fi
      runner_elsewhere
    fi
    [ "$power" = stopped ] || fail 'Instalação nativa conflitante.'
    release_for linux "$host_arch" tar.gz
    { printf '%s\n' "$repo" "$version" "${sha#sha256:}${suffix/#-/ }"; token; } | systemd_control configure
  fi
  systemd_identity
  reconcile
  confirm_remote
  save
  if [ "$power" = stopped ]; then systemd_start; fi
}

systemd_start() {
  systemd_verify
  confirm_remote
  systemd_identity
  reconcile
  /usr/bin/sudo -n /usr/bin/systemctl enable "$unit"
  if ! /usr/bin/sudo -n /usr/bin/systemctl start "$unit"; then
    systemd_stop
    fail 'Falha ao iniciar o serviço nativo. Inicialização no boot desabilitada.'
  fi
}

systemd_disable() {
  /usr/bin/sudo -n /usr/bin/systemctl disable "$unit" || fail 'Não foi possível desabilitar o serviço no boot.'
}

systemd_stop() {
  systemd_disable
  /usr/bin/sudo -n /usr/bin/systemctl stop "$unit"
}

systemd_service() {
  service=$(/usr/bin/systemctl is-active "$unit" || true)
}
systemd_logs() { systemd_control logs; }
