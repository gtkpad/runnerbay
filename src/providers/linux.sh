guest() { "$vm"_exec "$machine" root "$@"; }
linux_prepare() {
  if [ "$power" = absent ]; then
    "$vm"_create
  elif [ "$power" = stopped ]; then
    "$vm"_start
  fi
  "$vm"_ready
  linux_verify
  guest bash -s <<'LINUX'
set -euo pipefail
cd /
[ ! -d /mnt/mac/Users ] || { echo 'Compartilhamento com o Mac encontrado. Verifique o isolamento.' >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive
if [ ! -f /var/lib/orb-actions-ready-v1 ]; then
  echo 'Preparando Git, Python, compiladores, Docker Engine, Compose e Buildx...'
  apt() { apt-get -o Acquire::Retries=3 -o DPkg::Lock::Timeout=180 -q "$@"; }
  apt update
  apt install -y --no-install-recommends ca-certificates curl git git-lfs jq tar gzip unzip zip \
    openssh-client build-essential python3 python3-venv python3-pip libicu74 libssl3t64 \
    libkrb5-3 zlib1g liblttng-ust1t64 libunwind8 rsync
  install -dm0755 /etc/apt/keyrings
  curl -fsSL --retry 3 https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod 0644 /etc/apt/keyrings/docker.asc
  cat > /etc/apt/sources.list.d/docker.sources <<REPO
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: noble
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
REPO
  apt update
  apt install -y --no-install-recommends docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable --now docker.service
  docker compose version
  docker buildx version
  docker run --rm hello-world >/dev/null || {
    echo 'Falha no teste do Docker. Confira a rede, o Docker Hub e, no Mac, a versão do OrbStack (2.2.2 ou mais recente).' >&2
    exit 1
  }
  touch /var/lib/orb-actions-ready-v1
else
  systemctl start docker.service
  docker info >/dev/null
fi
LINUX
}

# O job usa o Docker e pode deixar no workspace arquivos do root, que travam o checkout seguinte.
linux_hook() {
  guest bash -s -- "$user" <<'LINUX'
set -euo pipefail
if ! command -v visudo >/dev/null; then
  apt-get -q update </dev/null
  DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends sudo </dev/null
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/workspace.sh" <<'HOOK'
#!/bin/bash
set -eu
if [ "$(id -u)" != 0 ]; then exec sudo -n "$0" "$GITHUB_REPOSITORY"; fi
[[ "$SUDO_USER" =~ ^gha[0-9]+$ && "$1" =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ ]] || exit 1
name=${1#*/}
[ "$name" != . ] && [ "$name" != .. ] || exit 1
work=/home/$SUDO_USER/actions-runner/_work/$name/$name
cd -P "$work"
[ "$PWD" = "$work" ] || exit 1
find . -xdev ! -user "$SUDO_USER" -exec chown -h "$SUDO_USER:" {} +
find . -xdev -type d ! -perm -700 -exec chmod u+rwx {} +
HOOK
install -d -m 0755 /usr/local/lib/runnerbay
install -m 0755 "$tmp/workspace.sh" /usr/local/lib/runnerbay/.workspace.sh
mv -f /usr/local/lib/runnerbay/.workspace.sh /usr/local/lib/runnerbay/workspace.sh
echo "$1 ALL=(root) NOPASSWD: /usr/local/lib/runnerbay/workspace.sh" > "$tmp/rule"
visudo -qcf "$tmp/rule"
install -m 0440 "$tmp/rule" "/etc/sudoers.d/runnerbay-$1"
LINUX
}

linux_register() {
  local state unit found
  state=$(guest bash -s -- "$user" "$dir" <<'LINUX'
set -euo pipefail
user=$1; dir=$2
cd /
if ! id "$user" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --groups docker "$user"
fi
[ "$(getent passwd "$user" | cut -d: -f6)" = "/home/$user" ]
runuser -u "$user" -- docker info >/dev/null
[ ! -L "$dir" ]
if [ -s "$dir/.runner" ]; then echo registered
elif [ -e "$dir/.credentials" ] || [ -e "$dir/.service" ]; then echo removed
else echo new; fi
LINUX
)
  case "$state" in
    registered)
      # Sem inventário, vale o nome com que a VM se registrou.
      if [ -z "$saved" ]; then
        found=$(guest jq -er .agentName "$dir/.runner") || fail "Registro ilegível em $machine."
        identity
        use_name "$found"
        lookup
      fi
      linux_identity
      reconcile ;;
    # O runner apaga a própria configuração quando o GitHub informa que o registro não existe mais.
    removed) [ -z "$remote" ] || runner_elsewhere ;;
    new)
      [ -z "$saved" ] || fail 'Conflito de registro.'
      [ -z "$remote" ] || runner_elsewhere ;;
    *) fail 'Conflito de registro.' ;;
  esac
  if [ "$state" != new ] && [ -z "$remote" ]; then
    if guest test -s "$dir/.service"; then linux_service; fi
    guest bash -s -- "$dir" <<'LINUX'
set -eu
cd "$1"
if [ -s .service ]; then
  unit=$(cat .service)
  [[ "$unit" =~ ^actions\.runner\.[a-zA-Z0-9_.-]+\.service$ ]]
  systemctl stop "$unit"
  # Sem a configuração, o serviço esgota o limite de partidas e o registro novo não iniciaria.
  systemctl reset-failed "$unit" 2>/dev/null || :
fi
backup=$(mktemp -d .previous.XXXXXXXX)
for file in .runner .runner_migrated .credentials .credentials_migrated .credentials_rsaparams; do
  if [ -e "$file" ]; then mv "$file" "$backup/"; fi
done
LINUX
    state=recover
  fi
  if [ "$state" = new ]; then
    release_for linux "$arch" tar.gz
    guest bash -s -- "$user" "$dir" "$version" "$arch" "${sha#sha256:}" <<'LINUX'
set -euo pipefail
user=$1; dir=$2; version=$3; arch=$4; checksum=$5
archive=actions-runner-linux-$arch-${version#v}.tar.gz
install -d -m 0700 /var/cache/orb-actions
cd /var/cache/orb-actions
if ! echo "$checksum  $archive" | sha256sum --check --status 2>/dev/null; then
  part=$(mktemp .download.XXXXXXXX)
  trap 'rm -f "$part"' EXIT
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    "https://github.com/actions/runner/releases/download/$version/$archive" -o "$part"
  echo "$checksum  $part" | sha256sum --check
  mv "$part" "$archive"
fi
install -d -m 0700 -o "$user" -g "$(id -gn "$user")" "$dir"
runuser -u "$user" -- tar -xzf - -C "$dir" < "$archive"
LINUX
  fi
  if [ "$state" != registered ]; then
    log "Registrando $repo pelo GitHub CLI"
    # shellcheck disable=SC2016
    token |
      "$vm"_exec "$machine" "$user" bash -c '
        set +x
        set -euo pipefail
        cd "$1"
        IFS= read -r ACTIONS_RUNNER_INPUT_TOKEN || [ -n "${ACTIONS_RUNNER_INPUT_TOKEN:-}" ]
        [ -n "$ACTIONS_RUNNER_INPUT_TOKEN" ] && [ "$ACTIONS_RUNNER_INPUT_TOKEN" != null ] || exit 1
        export ACTIONS_RUNNER_INPUT_TOKEN
        exec ./config.sh --unattended --url "https://github.com/$2" --name "$3" --labels "$4" --work _work
      ' _ "$dir" "$repo" "$runner_name" "$label"
  fi
  linux_identity
  confirm_remote
  save
  if guest test -s "$dir/.service"; then linux_service; fi
  linux_hook
  guest bash -s -- "$user" "$dir" <<'LINUX'
set -euo pipefail
cd "$2"
if [ ! -s .service ]; then ./svc.sh install "$1"; fi
unit=$(cat .service)
[[ "$unit" =~ ^actions\.runner\.[a-zA-Z0-9_.-]+\.service$ ]]
[ "$(systemctl show "$unit" -p User --value)" = "$1" ]
[ "$(systemctl show "$unit" -p WorkingDirectory --value)" = "$2" ]
dropin=/etc/systemd/system/$unit.d
install -d -m 0755 "$dropin"
tmp=$(mktemp "$dropin/.runnerbay.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
cat > "$tmp" <<'POLICY'
[Unit]
StartLimitIntervalSec=120
StartLimitBurst=5

[Service]
Environment=ACTIONS_RUNNER_HOOK_JOB_STARTED=/usr/local/lib/runnerbay/workspace.sh
Restart=always
RestartSec=5
KillMode=control-group
POLICY
chmod 0644 "$tmp"
mv -f "$tmp" "$dropin/runnerbay-recovery.conf"
systemctl daemon-reload
[ "$(systemctl show "$unit" -p Restart --value)" = always ]
[ "$(systemctl show "$unit" -p KillMode --value)" = control-group ]
systemctl enable --now "$unit"
systemctl is-active --quiet "$unit"
LINUX
}
linux_power() {
  local listing
  "$vm"_check
  listing=$("$vm"_list)
  power=$(jq -er --arg m "$machine" '
    map(select(.name==$m)) |
    if length==0 then "absent"
    elif length==1 and .[0].compatible then .[0].state
    else error("VM incompatível") end' <<<"$listing")
}

linux_verify() {
  [ "$("$vm"_owner)" = "$scope" ] || fail "Propriedade inválida: $machine"
  case "$(guest dpkg --print-architecture):$host_arch" in
    arm64:arm64) arch=arm64 ;;
    amd64:x64) arch=x64 ;;
    *) fail 'Arquitetura Linux incompatível.' ;;
  esac
}

linux_identity() {
  runner_id=$(guest jq -er --arg n "$runner_name" --arg url "https://github.com/$repo" \
    'select(.agentName==$n and .gitHubUrl==$url) | .agentId' "$dir/.runner")
}

linux_service() {
  unit=$(guest cat "$dir/.service")
  [[ "$unit" =~ ^actions\.runner\.[a-zA-Z0-9_.-]+\.service$ ]] || fail 'Serviço inválido.'
  [ "$(guest systemctl show "$unit" -p User --value)" = "$user" ] || fail 'Usuário de serviço divergente.'
  [ "$(guest systemctl show "$unit" -p WorkingDirectory --value)" = "$dir" ] || fail 'Diretório de serviço divergente.'
  service=$(guest systemctl is-active "$unit" || true)
  service=${service:-unknown}
}
linux_logs() { guest journalctl -u "$unit" -n 40 --no-pager; }
linux_start() { "$vm"_start; "$vm"_ready; }
linux_stop() { "$vm"_stop; }
