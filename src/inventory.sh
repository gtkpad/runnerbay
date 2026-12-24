lock() {
  umask 077
  [ ! -L "$root" ] || fail 'Inventário é um link.'
  mkdir -p "$root"
  chmod 700 "$root"
  if [ "$host" = linux ]; then
    exec 9>>"$root/lock"
    flock -n 9 || fail 'Outra operação em execução.'
    return
  fi
  shlock -p "$$" -f "$root/lock" || fail 'Outra operação em execução.'
  trap 'rm -f "$root/lock"' EXIT
}

resolve_provider() {
  case "$host:$mode:$os" in
    linux:*:macos) fail 'Runner macOS exige um Mac como host.' ;;
    linux:*:windows) fail 'Runner Windows ainda não é suportado em host Linux.' ;;
    linux:native:linux) provider=systemd ;;
    macos:native:macos) provider=native ;;
    *:container:linux) provider=docker ;;
    *:vm:linux|*:vm:macos|*:vm:windows) provider=$os ;;
    *) fail "Combinação incompatível: $os / $mode" ;;
  esac
}

identity() {
  resolve_provider
  if [ "$shared" = 1 ]; then
    machine=gha-user-$owner_id; scope=owner-$owner_id
  else
    machine=gha-repo-$repo_id; scope=repo-$repo_id
  fi
  user=gha$repo_id; dir=/home/$user/actions-runner
  runner_name=orb-$repo_id; label=orbstack
  if [ "$os" != linux ]; then
    label=runnerbay-$os-arm64
    machine=runnerbay-$os-$repo_id
    runner_name=$machine
  fi
  file=$root/$os-$repo_id.json
  if [ "$mode" != vm ]; then
    machine=runnerbay-$os-$mode-$repo_id
    runner_name=$machine
    label=runnerbay-$os-$mode-arm64
    file=$root/$os-$mode-$repo_id.json
  fi
  if [ "$host" = linux ]; then
    label=runnerbay-linux-$host_arch
    if [ "$mode" != vm ]; then label=runnerbay-linux-$mode-$host_arch; fi
    runner_name=$label-$repo_id
    machine=$runner_name
    if [ "$shared" = 1 ]; then machine=runnerbay-linux-user-$owner_id; fi
  fi
}

# Adota o nome gravado no registro. O de um registro novo no Linux termina com o nome da máquina.
use_name() {
  local suffix=${1#"$runner_name-"}
  if [ -z "$1" ] || [ "$1" = "$runner_name" ]; then return; fi
  [[ "$host" = linux && "$1" = "$runner_name-$suffix" && "$suffix" =~ ^[a-z0-9]([a-z0-9-]{0,18}[a-z0-9])?$ ]] || fail "Nome de runner inválido: $1"
  label=$label,$label-$suffix
  runner_name=$1
}

machine_suffix() {
  local value
  if [ -f "$root/machine" ]; then value=$(<"$root/machine"); else value=$(uname -n); fi
  value=$(printf %s "${value%%.*}" | LC_ALL=C tr A-Z a-z | LC_ALL=C tr -cs a-z0-9 -)
  value=${value#-}
  # O GitHub limita o nome do runner a 64 caracteres.
  value=${value:0:20}
  value=${value%-}
  [ -n "$value" ] || fail 'O nome desta máquina não tem letras sem acento nem números. Defina outro em ~/.config/runnerbay/machine.'
  printf '%s\n' "$value"
}

save() {
  local tmp name=''
  if [[ "$label" = *,* ]]; then name=$runner_name; fi
  tmp=$(mktemp "$root/.entry.XXXXXXXX")
  jq -n --arg image "${image_id:-}" --arg instance "${instance:-}" --arg mode "$mode" --arg repo "$repo" --arg os "$os" --arg id "$repo_id" --arg owner "$owner_id" \
    --arg machine "$machine" --arg runner "$runner_id" --arg shared "$shared" --arg name "$name" \
    '{mode:$mode,repo:$repo,os:$os,id:$id,owner:$owner,machine:$machine,runner:$runner,shared:$shared} + (if $mode=="container" then {instance:$instance,image:$image} else {} end) + (if $name=="" then {} else {name:$name} end)' > "$tmp"
  mv -f "$tmp" "$file"
}

load() {
  local row expected name
  row=$(jq -er 'select(type=="object") | [.repo,.os,.id,.owner,.machine,.runner,.shared,(if has("mode") then .mode else "vm" end),(.instance // "-"),(if has("image") then .image else "legacy" end),(.name // "")]|@tsv' "$1")
  IFS=$'\t' read -r repo os repo_id owner_id expected saved shared mode instance image_id name <<<"$row"
  [[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ && "$os" =~ ^(linux|windows|macos)$ && "$repo_id" =~ ^[0-9]+$ && "$owner_id" =~ ^[0-9]+$ && "$saved" =~ ^[0-9]+$ && "$shared" =~ ^[01]$ ]] || fail "Inventário inválido: $1"
  [ "$shared" = 0 ] || [ "$mode:$os" = vm:linux ] || fail 'Compartilhamento inválido.'
  if [ "$mode" = container ]; then
    [[ "$instance" =~ ^[0-9a-f]{64}$ ]] || fail 'ID de container inválido.'
    [[ "$image_id" = legacy || "$image_id" =~ ^sha256:[0-9a-f]{64}$ ]] || fail 'ID de imagem inválido.'
  fi
  identity
  [ "$machine" = "$expected" ] && [ "$file" = "$1" ] || fail 'Inventário inconsistente.'
  use_name "$name"
  runner_id=$saved
}
