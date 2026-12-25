#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export ZDOTDIR=$tmp HOME=$tmp SHELL=/bin/zsh PATH="$PWD/tests/mocks:$PATH" MOCK=$tmp
export HOST_OS=Darwin HOST_ARCH=arm64 XDG_RUNTIME_DIR=$tmp/run
unset GH_TOKEN GITHUB_TOKEN SSH_CONNECTION DBUS_SESSION_BUS_ADDRESS
echo running > "$tmp/power"
echo stopped > "$tmp/mac"
echo stopped > "$tmp/win"
mkdir "$tmp/build"
cp -R build.sh VERSION src install.sh "$tmp/build/"
bash "$tmp/build/build.sh"
cmp runnerbay.sh "$tmp/build/runnerbay.sh"
cmp install.sh "$tmp/build/install.sh"
cp -R "$tmp/build" "$tmp/invalid"
for version in 01.1.0 0.1 0.1.0-rc.1; do
  printf '%s\n' "$version" > "$tmp/invalid/VERSION"
  if bash "$tmp/invalid/build.sh" >"$tmp/out" 2>&1; then exit 1; fi
  grep -q 'VERSION deve usar' "$tmp/out"
  cmp runnerbay.sh "$tmp/invalid/runnerbay.sh"
  cmp install.sh "$tmp/invalid/install.sh"
done
cp -R "$tmp/build" "$tmp/updated"
echo 'Nova versão' >> "$tmp/updated/src/SKILL.md"
bash "$tmp/updated/build.sh"
printf '\nif broken; then\n' >> "$tmp/build/src/cli.sh"
if bash "$tmp/build/build.sh" >"$tmp/out" 2>&1; then exit 1; fi
cmp runnerbay.sh "$tmp/build/runnerbay.sh"
cmp install.sh "$tmp/build/install.sh"
bash install.sh
bash install.sh
[ "$(grep -c '>>> runnerbay PATH' "$HOME/.zshrc")" = 1 ]
[ ! -e "$HOME/.local/bin/orb-runner" ] && [ ! -L "$HOME/.local/bin/orb-runner" ] || exit 1
cli=$HOME/.local/bin/runnerbay
version=$(<VERSION)
[ "$(cd "$tmp"; "$cli" --version)" = "RunnerBay $version" ]
[ ! -e "$tmp/calls" ] && [ ! -e "$tmp/.config/runnerbay" ] || exit 1
"$cli" --help | grep -q -- --version
"$cli" --help | grep -q -- --todos
"$cli" --help | grep -q 'runnerbay skill'
reject() { if "$@" >"$tmp/out" 2>&1; then echo "unexpected success $*"; exit 1; fi; }
reject "$cli" --version a/b
reject "$cli" --todos a/b
reject "$cli" --ajustar a/b
reject "$cli" --unknown
reject "$cli" register a/b --mode
reject "$cli" status --mode invalid
reject "$cli" stop linux --mode vm --mode vm
reject "$cli" a/public
"$cli" git@github.com:a/b.git | grep '1 de 1'
grep -q 'gha-repo-22' "$tmp/calls"
grep -q '/home/gha22/actions-runner' "$tmp/calls"
cmp "$cli" runnerbay.sh
# A skill não consulta provedores nem depende do checkout para exibir o guia.
cp "$tmp/calls" "$tmp/before"
cp "$tmp/.config/runnerbay/linux-22.json" "$tmp/inventory"
(
  cd "$tmp"
  [ ! -e .agents ] && [ ! -e .claude ] || exit 1
  "$cli" skill > guide
  "$cli" skill --help | grep -q -- --uninstall
  "$cli" skill --status | grep 'fora de um repositório'
  reject "$cli" skill --install
  reject "$cli" skill --uninstall
  reject "$cli" skill --install --local
  reject "$cli" skill --uninstall --local
  reject "$cli" skill --install --global --local
  reject "$cli" skill --install --global --uninstall
  reject "$cli" skill --install --global --target ../out
  reject "$cli" skill --install --global --target
  reject "$cli" skill --install --global --target agents --target claude
  reject "$cli" skill --status --global
  reject "$cli" skill --todos
  [ ! -e .agents ] && [ ! -e .claude ] || exit 1
  git init -q $'nome\n'
  (cd $'nome\n'; "$cli" skill --install --local --target claude)
  [ -f $'nome\n/.claude/skills/runnerbay/SKILL.md' ]
  a=.agents/skills/runnerbay/SKILL.md
  c=.claude/skills/runnerbay/SKILL.md
  "$cli" skill --install --global --target agents
  [ -f "$a" ] && [ ! -L "$a" ] && [ ! -e "$c" ] || exit 1
  grep -Fxq 'name: runnerbay' "$a"
  ln "$a" first
  "$cli" skill --global --install
  [ "$a" -ef first ] && [ ! "$a" -ef "$c" ] || exit 1
  cmp "$a" "$c"
  "$cli" skill --uninstall --target claude --global
  [ ! -e "$c" ] && [ -f "$a" ] || exit 1

  git init -q "meu projeto"
  cd "meu projeto"
  mkdir sub
  for f in AGENTS.md CLAUDE.md .gitignore; do echo original > "$f"; done
  (cd sub; "$cli" skill --install --local --target all)
  [ ! -e sub/.agents ] && [ ! -e sub/.claude ] || exit 1
  cmp "$a" "$HOME/$a"
  cmp "$a" "$c"
  (cd sub; "$cli" skill --status) > "$tmp/status"
  [ "$(grep -c ': instalada$' "$tmp/status")" = 3 ]
  "$cli" skill --uninstall --local
  "$cli" skill --uninstall --local
  [ ! -e "$a" ] && [ ! -e "$c" ] || exit 1
  mkdir -p "${c%/*}"
  echo externo > "$c"
  reject "$cli" skill --install --local
  [ ! -e "$a" ] && [ "$(cat "$c")" = externo ] || exit 1
  reject "$cli" skill --uninstall --local
  rm "$c"
  ln -s "$HOME/$a" "$c"
  reject "$cli" skill --install --local
  reject "$cli" skill --uninstall --local
  [ -L "$c" ] && [ ! -e "$a" ] || exit 1
  rm "$c"
  rmdir "${c%/*}"
  ln -s "$tmp/ausente" "${c%/*}"
  reject "$cli" skill --install --local
  rm "${c%/*}"
  mv .claude "$tmp/externo"
  ln -s "$tmp/externo" .claude
  reject "$cli" skill --install --local
  [ ! -e "$a" ] && [ ! -e "$c" ] || exit 1
  rm .claude

  "$cli" skill --install --local
  sed '1s/^/Alterado /' "$c" > "$tmp/edited"
  cp "$tmp/edited" "$c"
  "$cli" skill --status | grep 'conflito'
  reject "$cli" skill --uninstall --local
  reject "$tmp/updated/runnerbay.sh" skill --install --local
  cmp "$c" "$tmp/edited"
  cmp "$a" "$HOME/$a"
  "$tmp/updated/runnerbay.sh" skill --status --target agents | grep 'desatualizada'
  "$tmp/updated/runnerbay.sh" skill --install --local --target agents | grep 'Atualizada'
  grep -Fxq 'Nova versão' "$a"
  touch "${a%/*}/extra"
  "$cli" skill --uninstall --local --target agents
  [ -f "${a%/*}/extra" ] && [ ! -e "$a" ] || exit 1
  cmp "$c" "$tmp/edited"
  for f in AGENTS.md CLAUDE.md .gitignore; do [ "$(cat "$f")" = original ]; done
  "$cli" skill --uninstall --global
  [ ! -e "$HOME/$a" ] && [ ! -e "$HOME/$c" ] || exit 1
)
cmp src/guide.md "$tmp/guide"
cmp "$tmp/calls" "$tmp/before"
cmp "$tmp/.config/runnerbay/linux-22.json" "$tmp/inventory"
echo 'skill OK'
echo '# corrupt' >> "$tmp/build/runnerbay.sh"
reject bash "$tmp/build/install.sh"
cmp "$cli" runnerbay.sh
"$cli" register a/b | grep '1 de 1'
for setting in Environment=ACTIONS_RUNNER_HOOK_JOB_STARTED=/usr/local/lib/runnerbay/workspace.sh Restart=always RestartSec=5 KillMode=control-group StartLimitIntervalSec=120 StartLimitBurst=5; do
  grep -Fxq "$setting" "$tmp/service.sh"
done
RELOAD_FAILURE=1 reject "$cli" register a/b
entry=$tmp/.config/runnerbay/linux-22.json
jq -e '.mode=="vm"' "$entry" >/dev/null
jq 'del(.mode)' "$entry" > "$tmp/legacy"
cp "$tmp/legacy" "$entry"
"$cli" status linux --mode vm | grep 'modo=vm'
cmp "$tmp/legacy" "$entry"
reject "$cli" --compartilhar a/b
reject "$cli" register a/b a/public
grep '1 de 2' "$tmp/out"
RID=9 reject "$cli" a/b
OWNER=wrong reject "$cli" a/b
touch "$tmp/error"
reject "$cli" a/b
rm "$tmp/error"
if grep -q '^create ' "$tmp/calls"; then exit 1; fi
touch "$tmp/removed"
"$cli" a/b
if grep -r 'fake-secret' "$tmp/calls" "$tmp/.config"; then exit 1; fi
BUSY=true reject "$cli" stop linux
touch "$tmp/api-error"
reject "$cli" stop linux
rm "$tmp/api-error"
[ "$(cat "$tmp/power")" = running ]
"$cli" stop linux a/b
"$cli" status | grep 'máquina=stopped'
[ "$(cat "$tmp/power")" = stopped ]
"$cli" register a/b
"$cli" restart linux
"$cli" logs linux
SPACE=2 reject "$cli" install --os macos
for os in macos windows; do
  export LABEL=runnerbay-$os-arm64 NAME=runnerbay-$os-22
  if [ "$os" = macos ]; then echo running > "$tmp/mac"; else echo started > "$tmp/win"; fi
  "$cli" register a/b --os "$os"
  "$cli" status "$os" | grep 'serviço=active'
  "$cli" restart "$os"
  "$cli" stop "$os"
done
echo running > "$tmp/mac"
reject "$cli" start windows
unset NAME LABEL
export VM=gha-user-1 OWNER=owner-1
mv "$tmp/.config/runnerbay" "$tmp/previous"
"$cli" --compartilhar a/b
jq '.repo="a/public" | .id="23" | .runner="8"' "$tmp/.config/runnerbay/linux-22.json" > "$tmp/linux-23.json"
# A recusa vale mesmo com outro projeto depois na lista, o que o Bash 3.2 do macOS ignorava.
cp "$tmp/linux-23.json" "$tmp/.config/runnerbay/"
BUSY=true reject "$cli" stop linux
grep -q 'a/b ocupado' "$tmp/out"
[ "$(cat "$tmp/power")" = running ]
rm "$tmp/.config/runnerbay/linux-23.json"
"$cli" stop linux | grep 'afeta a/b'
mv "$tmp/linux-23.json" "$tmp/.config/runnerbay/"
reject "$cli" --compartilhar a/b
grep -q 'privado ativo' "$tmp/out"
reject "$cli" start linux a/b
grep -q 'privado ativo' "$tmp/out"
[ "$(cat "$tmp/power")" = stopped ]
unset VM OWNER

"$cli" doctor > "$tmp/doctor"
for os in linux macos windows; do grep -q "^$os: " "$tmp/doctor"; done
mkdir "$tmp/mac-bash"
HOME=$tmp/mac-bash SHELL=/bin/bash bash install.sh
grep -q '>>> runnerbay PATH' "$tmp/mac-bash/.bash_profile"
[ ! -e "$tmp/mac-bash/.bashrc" ]
shlock -p "$$" -f "$tmp/.config/runnerbay/lock"
reject "$cli" stop linux
grep -q 'Outra operação' "$tmp/out"
rm "$tmp/.config/runnerbay/lock"

mkdir "$tmp/root"
printf '#!/bin/bash\necho 0\n' > "$tmp/root/id"
chmod 755 "$tmp/root/id"
for HOST_OS in Darwin Linux; do
  PATH="$tmp/root:$PATH" reject "$cli" status
  grep -q 'sem sudo' "$tmp/out"
done
HOST_OS=FreeBSD
"$cli" --version
"$cli" --help >/dev/null
"$cli" skill >/dev/null
reject "$cli" status
grep -q 'no Mac ou no Linux' "$tmp/out"
reject "$cli" skill --install --global
reject bash install.sh
HOST_OS=Darwin

# Colunas: modo, sistema, compartilhamento, provedor, máquina, runner, etiqueta e inventário.
identities() (
  source src/cli.sh
  source src/inventory.sh
  root=/inventario; repo_id=22; owner_id=1
  detect_host
  while read -r mode os shared expected; do
    identity
    if [ "$provider $machine $runner_name $label ${file##*/}" != "$expected" ]; then
      echo "Identidade inesperada: $provider $machine $runner_name $label $file"; exit 1
    fi
  done
)
for HOST_ARCH in x86_64 arm64; do
  identities <<'CASES'
vm linux 0 linux gha-repo-22 orb-22 orbstack linux-22.json
vm linux 1 linux gha-user-1 orb-22 orbstack linux-22.json
vm macos 0 macos runnerbay-macos-22 runnerbay-macos-22 runnerbay-macos-arm64 macos-22.json
vm windows 0 windows runnerbay-windows-22 runnerbay-windows-22 runnerbay-windows-arm64 windows-22.json
container linux 0 docker runnerbay-linux-container-22 runnerbay-linux-container-22 runnerbay-linux-container-arm64 linux-container-22.json
native macos 0 native runnerbay-macos-native-22 runnerbay-macos-native-22 runnerbay-macos-native-arm64 macos-native-22.json
CASES
done

# O nome da máquina vem de uname -n. O arquivo machine tem preferência e passa pela mesma limpeza.
(
  source src/cli.sh
  source src/inventory.sh
  root=$tmp/names; host=linux; host_arch=arm64; mode=container; os=linux; shared=0; repo_id=1234567890; owner_id=1
  mkdir "$root"
  while IFS='|' read -r value expected; do
    printf '%s\n' "$value" > "$tmp/value"
    for source in uname machine; do
      if [ "$source" = machine ]; then mv "$tmp/value" "$root/machine"; value=ignorado; fi
      suffix=$(HOST_NAME=$value machine_suffix)
      [ "$suffix" = "$expected" ] || { echo "Nome inesperado por $source: $suffix, e não $expected"; exit 1; }
    done
    rm "$root/machine"
    identity
    use_name "$runner_name-$suffix"
    [ "$label" = "runnerbay-linux-container-arm64,runnerbay-linux-container-arm64-$expected" ]
    [ "${#runner_name}" -le 64 ]
  done <<'CASES'
servidor|servidor
138-219-252-3|138-219-252-3
Dev.Exemplo.COM|dev
São Paulo|s-o-paulo
_dev_|dev
servidor-de-integracao-continua|servidor-de-integrac
abcdefghijklmnopqrs-tuv|abcdefghijklmnopqrs
CASES
  for value in '@@@' '.exemplo.com' 'çã'; do
    if (HOST_NAME=$value machine_suffix) 2>"$tmp/out"; then exit 1; fi
    grep -q 'Defina outro em ~/.config/runnerbay/machine' "$tmp/out"
  done
  : > "$root/machine"
  if (machine_suffix) 2>"$tmp/out"; then exit 1; fi

  identity
  prefix=$runner_name
  for value in '' "$prefix"; do
    use_name "$value"
    [ "$runner_name $label" = "$prefix runnerbay-linux-container-arm64" ]
  done
  for value in orb-22 "${prefix}1-dev" "$prefix-" "$prefix--dev" "$prefix-dev-" "$prefix-a,b" "$prefix-a\"b" "$prefix-a b" "$prefix-abcdefghijklmnopqrstu"; do
    if (use_name "$value") 2>"$tmp/out"; then echo "Nome aceito: $value"; exit 1; fi
    grep -Fq "Nome de runner inválido: $value" "$tmp/out"
  done
  host=macos
  identity
  if (use_name "$runner_name-dev") 2>"$tmp/out"; then exit 1; fi
)

(
  export HOST_OS=Linux HOME=$tmp/linux MOCK=$tmp/linux SHELL=/bin/bash
  for pair in x86_64:x64 aarch64:arm64 arm64:arm64; do
    arch=${pair#*:}
    HOST_ARCH=${pair%:*} identities <<CASES
vm linux 0 linux runnerbay-linux-$arch-22 runnerbay-linux-$arch-22 runnerbay-linux-$arch linux-22.json
vm linux 1 linux runnerbay-linux-user-1 runnerbay-linux-$arch-22 runnerbay-linux-$arch linux-22.json
container linux 0 docker runnerbay-linux-container-$arch-22 runnerbay-linux-container-$arch-22 runnerbay-linux-container-$arch linux-container-22.json
native linux 0 systemd runnerbay-linux-native-$arch-22 runnerbay-linux-native-$arch-22 runnerbay-linux-native-$arch linux-native-22.json
CASES
  done
  HOST_ARCH=x86_64
  mkdir "$HOME"
  touch "$HOME/.bash_profile"
  bash install.sh
  bash install.sh
  [ "$(grep -c '>>> runnerbay PATH' "$HOME/.bashrc")" = 1 ]
  [ ! -s "$HOME/.bash_profile" ]
  rm "$HOME/.bashrc"
  SHELL='' bash install.sh
  grep -q '>>> runnerbay PATH' "$HOME/.bashrc"
  cli=$HOME/.local/bin/runnerbay
  HOST_ARCH=riscv64 reject "$cli" status
  grep -q 'Arquitetura' "$tmp/out"

  for mode in vm container native; do
    for action in 'register a/b' install doctor; do
      reject "$cli" $action --os macos --mode "$mode"
      grep -q 'exige um Mac' "$tmp/out"
      reject "$cli" $action --os windows --mode "$mode"
      grep -q 'ainda não é suportado em host Linux' "$tmp/out"
    done
  done
  reject "$cli" register a/b --os linux,macos
  reject "$cli" stop macos
  grep -q 'exige um Mac' "$tmp/out"
  "$cli" status | grep 'Nenhum registro'
  [ ! -e "$HOME/calls" ] && [ ! -e "$HOME/.config" ] || exit 1

  "$cli" doctor > "$HOME/doctor"
  grep -q '^linux: capacidade suficiente$' "$HOME/doctor"
  if grep -Eq '^(macos|windows): |ISO|Apple' "$HOME/doctor"; then exit 1; fi
  grep -Fxq '/dev/kvm disponível' "$HOME/doctor"
  grep -Fxq 'Client version: 6.0.4' "$HOME/doctor"
  grep -Fxq 'Acesso ao Incus confirmado' "$HOME/doctor"
  grep '^  sudo ' "$HOME/doctor" | diff - <(cat <<'RULES'
  sudo ufw allow in on incusbr-7 to any port 67 proto udp
  sudo ufw allow in on incusbr-7 to any port 53
  sudo ufw route allow in on incusbr-7 out on eth0 from 10.7.0.0/24
  sudo iptables -I DOCKER-USER -i incusbr-7 -o eth0 -j ACCEPT
  sudo iptables -I DOCKER-USER -i eth0 -o incusbr-7 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
RULES
)
  if grep -q INTERFACE "$HOME/doctor"; then exit 1; fi
  UPLINK='eth0 eth0' "$cli" doctor | grep 'out on eth0 from'
  UPLINK='wlan0 eth0' "$cli" doctor > "$HOME/doctor"
  [ "$(grep -Ec '(out on|-o|-i) INTERFACE ' "$HOME/doctor")" = 3 ]
  grep -q 'padrão encontradas: eth0, wlan0$' "$HOME/doctor"
  UPLINK='' "$cli" doctor | grep 'padrão encontradas: nenhuma$'
  if grep -E ' (launch|start|exec) ' "$HOME/calls"; then exit 1; fi
  NO_KVM=1 INCUS_ACCESS=0 "$cli" doctor > "$HOME/doctor" 2>&1
  grep -q 'KVM indisponível' "$HOME/doctor"
  grep -q 'Sem acesso ao Incus' "$HOME/doctor"
  grep -q '^linux: capacidade suficiente$' "$HOME/doctor"
  MEMORY_KB=4194303 "$cli" doctor 2>&1 | grep 'RAM mínima: 4 GiB'
  SPACE=2 "$cli" doctor 2>&1 | grep 'Requer 8 GiB livres'
  SMALL_PATH=${TMPDIR:-/tmp} "$cli" doctor | grep 'linux: capacidade suficiente'
  HOST_OS=Darwin HOST_ARCH=arm64 SMALL_PATH=${TMPDIR:-/tmp} "$cli" doctor --os linux 2>&1 | grep 'Requer 8 GiB livres'
  if (source src/cli.sh; detect_host; need_apt bash ausente-a ausente-b) 2>"$tmp/out"; then exit 1; fi
  grep -q 'Execute: sudo apt install ausente-a ausente-b$' "$tmp/out"

  inventory=$HOME/.config/runnerbay
  mkdir "$HOME/.config"
  ln -s "$tmp" "$inventory"
  reject "$cli" stop linux
  grep -q 'Inventário é um link' "$tmp/out"
  rm "$inventory"
  reject "$cli" stop linux
  grep -q 'Nenhuma instalação' "$tmp/out"
  (
    exec 8>>"$inventory/lock"
    flock -n 8
    reject "$cli" stop linux
    grep -q 'Outra operação' "$tmp/out"
  )
  reject "$cli" stop linux
  grep -q 'Nenhuma instalação' "$tmp/out"
  [ -f "$inventory/lock" ]
  # O navegador aberto no login não pode herdar o bloqueio.
  (
    source src/cli.sh
    source src/inventory.sh
    source src/github.sh
    gh() {
      case "$*" in
        *--silent) return 4 ;;
        'auth login'*)
          if { true >&9; } 2>/dev/null; then echo 'Bloqueio herdado'; exit 1; fi
          touch "$HOME/login" ;;
        *) echo a ;;
      esac
    }
    root=$inventory
    detect_host
    lock
    authenticate
    [ -e "$HOME/login" ]
    true >&9
  )
  rm "$HOME/login"
  # Um inventário copiado do Mac é recusado antes de consultar provedores.
  : > "$HOME/calls"
  cp "$tmp/previous/linux-22.json" "$inventory/"
  reject "$cli" status
  grep -q 'Inventário inconsistente' "$tmp/out"
  rm "$inventory/linux-22.json"
  cp "$tmp/previous/macos-22.json" "$inventory/"
  reject "$cli" status
  grep -q 'exige um Mac' "$tmp/out"
  [ ! -s "$HOME/calls" ]

  export NAME=runnerbay-linux-x64-22-servidor LABEL=runnerbay-linux-x64,runnerbay-linux-x64-servidor
  rm "$inventory/macos-22.json"
  touch "$HOME/removed"
  NO_KVM=1 reject "$cli" register a/b
  grep -q 'KVM indisponível' "$tmp/out"
  INCUS_ACCESS=0 reject "$cli" register a/b
  grep -Fq 'sudo usermod -aG incus "$USER"' "$tmp/out"
  if (source src/cli.sh; source src/providers/incus.sh; PATH=''; incus_check) 2>"$tmp/out"; then exit 1; fi
  grep -Fq 'sudo apt install incus && sudo usermod -aG incus "$USER"' "$tmp/out"
  [ ! -e "$HOME/power" ]
  CPUS=2 NO_NETWORK=IPv4 reject "$cli" register a/b
  grep -q 'runnerbay-linux-x64-22 está sem IPv4' "$tmp/out"
  grep -q 'route allow in on incusbr-7 out on eth0 from 10.7.0.0/24' "$tmp/out"
  grep -Fxq 'incus launch images:ubuntu/24.04 runnerbay-linux-x64-22 --vm -q -c limits.cpu=2 -c limits.memory=8GiB -c user.runnerbay-owner=repo-22 -d root,size=64GiB' "$HOME/calls"
  [ ! -e "$HOME/guest" ] && [ ! -e "$inventory/linux-22.json" ] || exit 1

  # A VM que ficou sem rede é aproveitada na nova tentativa.
  "$cli" register a/b > "$tmp/out"
  grep -Fxq '✓ a/b online em runnerbay-linux-x64-22 (7). Etiquetas: runnerbay-linux-x64, runnerbay-linux-x64-servidor' "$tmp/out"
  "$cli" register a/b | grep '1 de 1'
  [ "$(grep -c '^incus launch ' "$HOME/calls")" = 1 ]
  [ "$(grep -c 'exec ./config.sh' "$HOME/calls")" = 1 ]
  grep -q ' _ /home/gha22/actions-runner a/b runnerbay-linux-x64-22-servidor runnerbay-linux-x64,runnerbay-linux-x64-servidor$' "$HOME/calls"
  if grep -r fake-secret "$HOME/calls" "$inventory"; then exit 1; fi
  jq -e '.machine=="runnerbay-linux-x64-22" and .runner=="7" and .name=="runnerbay-linux-x64-22-servidor"' "$inventory/linux-22.json" >/dev/null
  # Quando o GitHub remove o registro, o runner ligado apaga a própria configuração e o serviço fica.
  runner=$HOME/guest
  rm "$runner/.runner" "$runner/.credentials"
  reject "$cli" register a/b
  grep -q 'runnerbay-linux-x64-22-servidor já existe no GitHub (online), mas não neste host. .* não o remova' "$tmp/out"
  [ ! -e "$runner/.runner" ] && [ -z "$(find "$runner" -name '.previous.*')" ] || exit 1
  touch "$HOME/removed" "$HOME/api-error"
  reject "$cli" register a/b
  grep -q 'Falha ao consultar runners' "$tmp/out"
  [ ! -e "$runner/.runner" ] && [ -z "$(find "$runner" -name '.previous.*')" ] || exit 1
  rm "$HOME/api-error"
  RID=8 "$cli" register a/b | grep '1 de 1'
  jq -e '.runner=="8"' "$inventory/linux-22.json" >/dev/null
  [ "$(grep '^systemctl ' "$HOME/calls")" = $'systemctl stop actions.runner.b.service\nsystemctl reset-failed actions.runner.b.service' ]
  # Com a VM desligada, a configuração inteira continua lá e vai para a cópia.
  touch "$HOME/removed" "$runner/.runner_migrated" "$runner/.credentials_migrated"
  RID=8 "$cli" register a/b | grep '1 de 1'
  [ "$(find "$runner"/.previous.* -type f | sed 's|.*/||' | sort | tr '\n' ' ')" = '.credentials .credentials_migrated .runner .runner_migrated ' ]
  # Uma configuração interrompida deixa só a credencial.
  touch "$HOME/removed"
  rm "$runner/.runner" "$runner/.service"
  "$cli" register a/b | grep '1 de 1'
  jq -e '.runner=="7"' "$inventory/linux-22.json" >/dev/null
  # Só a falta de login ou o HTTP 401 abre a autorização. Uma falha passageira mantém o login salvo.
  : > "$HOME/calls"
  GH_ERROR='error connecting to api.github.com' reject "$cli" register a/b
  grep -Fxq 'Erro: O GitHub não respondeu. O login salvo foi mantido. error connecting to api.github.com' "$tmp/out"
  GH_TOKEN=fake-secret GH_ERROR='gh: Server Error (HTTP 502)' reject "$cli" register a/b
  grep -q 'foi mantido. gh: Server Error (HTTP 502)$' "$tmp/out"
  GH_TOKEN=fake-secret GH_ERROR='gh: Bad credentials (HTTP 401)' reject "$cli" register a/b
  grep -q 'Confira GH_TOKEN ou GITHUB_TOKEN' "$tmp/out"
  if grep -q fake-secret "$tmp/out" || grep -q '^auth login' "$HOME/calls"; then exit 1; fi
  GH_ERROR='gh: Bad credentials (HTTP 401)' "$cli" register a/b | grep '1 de 1'
  grep -q '^auth login ' "$HOME/calls"
  rm "$HOME/login"
  BOOT=degraded "$cli" register a/b
  DISK=4000000000 reject "$cli" register a/b
  grep -q 'não foi expandido' "$tmp/out"
  OWNER=repo-9 reject "$cli" register a/b
  grep -q 'Propriedade inválida' "$tmp/out"
  GUEST_ARCH=arm64 reject "$cli" register a/b
  grep -q 'Arquitetura Linux incompatível' "$tmp/out"
  HOST_ARCH=aarch64 reject "$cli" status
  grep -q 'Inventário inconsistente' "$tmp/out"
  cp "$inventory/linux-22.json" "$tmp/x64-entry"
  cp "$runner/.runner" "$tmp/x64-runner"
  sed 's/x64/arm64/' "$tmp/x64-entry" > "$inventory/linux-22.json"
  sed 's/x64/arm64/' "$tmp/x64-runner" > "$runner/.runner"
  HOST_ARCH=aarch64 GUEST_ARCH=arm64 LABEL=${LABEL//x64/arm64} NAME=${NAME/x64/arm64} VM=runnerbay-linux-arm64-22 \
    "$cli" status | grep 'serviço=active'
  cp "$tmp/x64-entry" "$inventory/linux-22.json"
  cp "$tmp/x64-runner" "$runner/.runner"
  VM_TYPE=container reject "$cli" status
  VM_OS=Debian reject "$cli" status
  VM=outra "$cli" status | grep 'máquina=absent'
  # O runner da VM também leva as etiquetas padrão, e o projeto pode ter runners de outras máquinas.
  other=$'offline\ttrue\tself-hosted,Linux,X64,runnerbay-linux-x64'
  LABEL=runnerbay-linux-x64-servidor,self-hosted,Linux,X64,runnerbay-linux-x64 \
    EXTRA_RUNNERS=$'8\trunnerbay-linux-x64-22-outra\t'$other,runnerbay-linux-x64-outra$'\n9\trunnerbay-linux-x64-22\t'$other \
    "$cli" status | grep 'GitHub=online job=false'
  LABEL=self-hosted,Linux,X64,runnerbay-linux-x64 reject "$cli" status
  grep -q "em conflito: $NAME" "$tmp/out"
  EXTRA_RUNNERS=$'8\t'$NAME$'\t'$other,runnerbay-linux-x64-servidor reject "$cli" status
  grep -q "em conflito: $NAME" "$tmp/out"
  echo Frozen > "$HOME/power"
  reject "$cli" register a/b
  grep -q 'Estado desconhecido: Frozen' "$tmp/out"
  echo Ready > "$HOME/power"
  "$cli" status | grep 'máquina=running'
  BUSY=true reject "$cli" stop linux
  [ "$(cat "$HOME/power")" = Ready ]
  "$cli" stop linux a/b
  "$cli" status | grep 'máquina=stopped'
  NO_NETWORK=DNS reject "$cli" start linux
  grep -q 'sem DNS' "$tmp/out"
  NO_NETWORK=TCP reject "$cli" register a/b
  grep -q 'sem saída para a internet' "$tmp/out"
  "$cli" restart linux
  "$cli" stop linux
  "$cli" start linux
  STOP_FAIL=1 reject "$cli" stop linux
  grep -q 'incus stop --force runnerbay-linux-x64-22' "$tmp/out"
  "$cli" stop linux
  # Runner removido no GitHub: não liga a VM, que depois não poderia ser parada.
  touch "$HOME/removed"
  reject "$cli" start linux
  grep -q 'Registro órfão' "$tmp/out"
  [ "$(cat "$HOME/power")" = Stopped ]
  rm "$HOME/removed"
  START_FAIL=1 reject "$cli" start linux
  grep -q 'incus operation list' "$tmp/out"
  "$cli" start linux
  "$cli" logs linux

  # Sem inventário, a VM existente é readotada com o nome que já tem, mesmo que o da máquina tenha mudado.
  cp "$inventory/linux-22.json" "$tmp/entry"
  cp "$runner/.runner" "$tmp/runner"
  : > "$HOME/calls"
  rm "$inventory/linux-22.json"
  echo '@' > "$inventory/machine"
  reject "$cli" register a/b
  grep -q 'Defina outro em ~/.config/runnerbay/machine' "$tmp/out"
  [ ! -e "$inventory/linux-22.json" ]
  echo novo-nome > "$inventory/machine"
  "$cli" register a/b | grep '1 de 1'
  cmp "$tmp/entry" "$inventory/linux-22.json"
  # Os registros anteriores à etiqueta por máquina seguem com o nome antigo, e outro runner pode usar o novo.
  cat > "$tmp/legacy-entry" <<'ENTRY'
{
  "mode": "vm",
  "repo": "a/b",
  "os": "linux",
  "id": "22",
  "owner": "1",
  "machine": "runnerbay-linux-x64-22",
  "runner": "7",
  "shared": "0"
}
ENTRY
  sed 's/-servidor//' "$tmp/runner" > "$runner/.runner"
  (
    export EXTRA_RUNNERS=$'8\trunnerbay-linux-x64-22-novo-nome\t'$other,runnerbay-linux-x64-novo-nome
    export NAME=runnerbay-linux-x64-22 LABEL=self-hosted,Linux,X64,runnerbay-linux-x64
    rm "$inventory/linux-22.json"
    for origin in perdido antigo; do
      "$cli" register a/b > "$tmp/out"
      grep -Fxq '✓ a/b online em runnerbay-linux-x64-22 (7). Etiquetas: runnerbay-linux-x64' "$tmp/out"
      cmp "$tmp/legacy-entry" "$inventory/linux-22.json"
    done
    "$cli" restart linux
    "$cli" status | grep 'serviço=active GitHub=online'
    cmp "$tmp/legacy-entry" "$inventory/linux-22.json"
  )
  rm "$inventory/linux-22.json"
  sed 's/runnerbay-linux-x64-22/outro/' "$tmp/runner" > "$runner/.runner"
  reject "$cli" register a/b
  grep -q 'Nome de runner inválido: outro-servidor' "$tmp/out"
  [ ! -e "$inventory/linux-22.json" ]
  if grep -q 'exec ./config.sh' "$HOME/calls"; then exit 1; fi
  rm "$inventory/machine"
  cp "$tmp/runner" "$runner/.runner"
  cp "$tmp/entry" "$inventory/linux-22.json"

  VM=runnerbay-linux-user-1 reject "$cli" --compartilhar a/b
  grep -q 'Modo ou identidade mudou' "$tmp/out"
  rm "$inventory/linux-22.json"
  # Sem inventário, o runner online pode estar neste host, na VM do outro tipo.
  reject "$cli" --compartilhar a/b
  grep -q 'Possível instalação em outro modo' "$tmp/out"
  VM=runnerbay-linux-user-1 reject "$cli" register a/b
  grep -q 'Confira a instalação compartilhada' "$tmp/out"
  # Uma VM dedicada também impede migrar para a compartilhada em silêncio.
  touch "$HOME/removed"
  reject "$cli" --compartilhar a/b
  grep -q 'Possível instalação em outro modo' "$tmp/out"
  VM=runnerbay-linux-user-1 reject "$cli" register a/b
  grep -q 'Confira a instalação compartilhada' "$tmp/out"
  # A VM compartilhada só tem outros projetos: o runner online é de outra máquina.
  rm -r "$HOME/guest" "$HOME/removed"
  VM=runnerbay-linux-user-1 reject "$cli" register a/b
  grep -q 'outra máquina, não o remova. .*Settings → Actions → Runners' "$tmp/out"
  touch "$HOME/removed"
  rm "$HOME/power"
  export VM=runnerbay-linux-user-1 OWNER=owner-1
  "$cli" --compartilhar a/b | grep '1 de 1'
  # Uma VM compartilhada que ainda não tem este projeto encontra o runner de uma máquina com o mesmo nome.
  mv "$inventory/linux-22.json" "$tmp/entry"
  mv "$HOME/guest" "$HOME/guest.old"
  reject "$cli" --compartilhar a/b
  grep -q 'mesmo nome, defina outro para esta em ~/.config/runnerbay/machine' "$tmp/out"
  mv "$HOME/guest.old" "$HOME/guest"
  mv "$tmp/entry" "$inventory/linux-22.json"
  grep -q '^incus launch images:ubuntu/24.04 runnerbay-linux-user-1 .*limits.cpu=4 .*runnerbay-owner=owner-1 ' "$HOME/calls"
  "$cli" stop linux | grep 'afeta a/b'
  [ ! -e "$HOME/orb-no-linux" ]

  "$cli" skill --install --global
  "$cli" skill --status | grep -c ': instalada$'
  "$cli" skill --uninstall --global
  [ ! -e "$HOME/.claude/skills/runnerbay" ]
)
echo 'smoke OK'
bash tests/workflows.sh
bash tests/remote.sh
mkdir "$tmp/seed"
( source src/providers/utm.sh; scope=repo-22; windows_seed "$tmp/seed" )
python3 -I -c 'import xml.etree.ElementTree as ET, sys; ET.parse(sys.argv[1])' "$tmp/seed/Autounattend.xml"
