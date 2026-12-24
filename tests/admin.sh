#!/bin/bash
# Executa de verdade a etapa de root do modo native. Altera contas e sudo: só em um Debian descartável.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
[ -f /.dockerenv ] && [ ! -d /run/systemd/system ] || { echo 'Execute só em um container descartável.' >&2; exit 1; }
tmp=$(mktemp -d)
trap 'sudo -n rm -rf "$tmp"' EXIT
trap 'echo "Falha: $BASH_COMMAND (linha $LINENO)"; cat "$tmp/out"' ERR
refuse() {
  local message=$1
  shift
  if (set -e; "$@") >"$tmp/out" 2>&1; then echo "Sucesso inesperado: $*"; exit 1; fi
  grep -q "$message" "$tmp/out" || { echo "Recusa ausente: $message"; cat "$tmp/out"; exit 1; }
}
absent() {
  local path
  for path in /var/lib/runnerbay/22 /etc/systemd/system/runnerbay-22.service /etc/sudoers.d/runnerbay-22; do
    sudo -n test ! -e "$path"
  done
  ! getent passwd rb22
}
stub() { cat > "$tmp/stub"; sudo -n install -m 755 "$tmp/stub" "$1"; }
source src/cli.sh
source src/providers/systemd.sh
repo=a/b repo_id=22 owner_id=1 mode=native os=linux

stub /usr/bin/systemctl <<'STUB'
#!/bin/bash
[ ! -e /var/tmp/systemctl-fail ]
STUB
touch /var/tmp/systemctl-fail
refuse 'recusada ou interrompida' systemd_install
absent
rm /var/tmp/systemctl-fail
sed -n "/<<'ADMIN'$/,/^ADMIN$/p" src/providers/systemd.sh | sed '1,/^set -eu$/{/^set -eu$/!d;};$d' > "$tmp/admin"
refuse 'operador do sudo diverge' sudo -n bash "$tmp/admin" 22 1 4242
absent

systemd_install >"$tmp/out" 2>&1
systemd_verify
[ "$(sudo -n stat -c '%u:%a' /etc/sudoers.d/runnerbay-22)" = 0:440 ]
for line in NoNewPrivileges=yes ProtectSystem=strict ProtectHome=yes PrivateTmp=yes User=rb22; do
  grep -qx "$line" "$unit_file"
done

# curl simulado entrega uma distribuição cujo configurador grava o que recebeu.
mkdir "$tmp/dist"
cat > "$tmp/dist/config.sh" <<'CONFIG'
#!/bin/bash
printf '%s\n' "$*" > args
[ "$ACTIONS_RUNNER_INPUT_TOKEN" = fake-secret ] && echo '{"agentName":"n","gitHubUrl":"u","agentId":7}' > .runner
CONFIG
chmod 755 "$tmp/dist/config.sh"
tar -czf "$tmp/dist.tar.gz" -C "$tmp/dist" config.sh
sudo -n install -m 644 "$tmp/dist.tar.gz" /var/tmp/dist.tar.gz
stub /usr/bin/curl <<'STUB'
#!/bin/bash
while [ "$1" != -o ]; do shift; done
cat /var/tmp/dist.tar.gz > "$2"
STUB
sha=$(sha256sum "$tmp/dist.tar.gz" | cut -d' ' -f1)
configure() { printf '%s\n' a/b v1.2.3 "$1" fake-secret | systemd_control configure; }
refuse 'runner.tar.gz: FAILED' configure "$(printf '%064d' 0)"
sudo -n test ! -e "$base/data/runner/config.sh"
for name in Dev dev- -dev 'dev;id' 'dev outra' abcdefghijklmnopqrstu; do
  if configure "$sha $name" >"$tmp/out" 2>&1; then echo "Nome de máquina aceito: $name"; exit 1; fi
done
label='runnerbay-linux-native-(x64|arm64)'
configure "$sha" >"$tmp/out" 2>&1
sudo -n grep -Eq -- "--no-default-labels --url https://github.com/a/b --name $label-22 --labels $label --work" "$base/data/runner/args"
sudo -n rm -r "$base/data/runner"
configure "$sha dev" >"$tmp/out" 2>&1
sudo -n grep -Eq -- "--no-default-labels --url https://github.com/a/b --name $label-22-dev --labels $label,$label-dev --work" "$base/data/runner/args"
if sudo -n grep -q fake-secret "$base/data/runner/args"; then exit 1; fi
[ "$(systemd_control identity | tail -n 1)" = 7 ]
refuse 'Já existe um registro' configure "$sha"
if sudo -n "$base/control" identity >"$tmp/out" 2>&1; then echo 'O controle aceitou o root.'; exit 1; fi

# Workspace de uma VM: o job deixou arquivos do root e pastas sem permissão.
source src/providers/linux.sh
guest() { sudo -n "$@"; }
user=gha22
sudo -n useradd --create-home "$user"
linux_hook
hook=/usr/local/lib/runnerbay/workspace.sh
work=/home/$user/actions-runner/_work/b/b
sudo -n mkdir -p "$work/root/dist" "$work/readonly" /var/tmp/outside
sudo -n touch "$work/root/dist/file" "$work/readonly/file" /var/tmp/outside/keep
sudo -n ln -s /var/tmp/outside "$work/link"
sudo -n chown -R "$user:" "$work/readonly"
sudo -n chmod 500 "$work/readonly"
sudo -n chmod 755 "/home/$user"
# O runner só aceita hook com extensão e o executa com bash -e.
[[ "$hook" = *.sh ]]
as_job() { sudo -n runuser -u "$user" -- env GITHUB_REPOSITORY="$1" bash -e "$hook"; }
as_job a/b
sudo -n runuser -u "$user" -- rm -r "$work/root" "$work/readonly" "$work/link"
[ "$(stat -c %U /var/tmp/outside /var/tmp/outside/keep | sort -u)" = root ]
sudo -n rmdir "$work"
sudo -n ln -s /var/tmp/outside "$work"
for name in a/b a/.. 'a/b;id' b; do
  if as_job "$name" >"$tmp/out" 2>&1; then echo "Aceito: $name"; exit 1; fi
done
[ "$(stat -c %U /var/tmp/outside)" = root ]
if sudo -n runuser -u "$user" -- sudo -n true 2>"$tmp/out"; then echo 'O runner da VM ganhou sudo.'; exit 1; fi

# Sem a permissão ampla do teste, o operador só alcança os controles deste serviço.
sudo -n mv /etc/sudoers.d/ci /var/tmp/ci
systemd_control identity >"$tmp/out"
sudo -n /usr/bin/systemctl stop runnerbay-22.service
allowed=0
for command in 'true' '/usr/bin/systemctl stop ssh.service' '/usr/bin/systemctl edit runnerbay-22.service' '-u rb22 /bin/bash'; do
  # shellcheck disable=SC2086
  if sudo -n $command >"$tmp/out" 2>&1 </dev/null; then echo "Permitido: $command"; allowed=1; fi
done
trap - EXIT
[ "$allowed" = 0 ]
echo 'etapa administrativa OK'
