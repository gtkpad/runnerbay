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

# Retire daqui cada provedor que passar a funcionar em host Linux.
provider_ready() {
  case "$host:$provider" in
    linux:linux|linux:docker|linux:systemd) fail "O modo $mode ainda não está disponível em host Linux." ;;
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
    runner_name=runnerbay-linux-$repo_id
    if [ "$mode" != vm ]; then
      label=runnerbay-linux-$mode-$host_arch
      runner_name=$label-$repo_id
    fi
    machine=$runner_name
    if [ "$shared" = 1 ]; then machine=runnerbay-linux-user-$owner_id; fi
  fi
}

save() {
  local tmp
  tmp=$(mktemp "$root/.entry.XXXXXXXX")
  jq -n --arg image "${image_id:-}" --arg instance "${instance:-}" --arg mode "$mode" --arg repo "$repo" --arg os "$os" --arg id "$repo_id" --arg owner "$owner_id" \
    --arg machine "$machine" --arg runner "$runner_id" --arg shared "$shared" \
    '{mode:$mode,repo:$repo,os:$os,id:$id,owner:$owner,machine:$machine,runner:$runner,shared:$shared} + (if $mode=="container" then {instance:$instance,image:$image} else {} end)' > "$tmp"
  mv -f "$tmp" "$file"
}

load() {
  local row expected
  row=$(jq -er 'select(type=="object") | [.repo,.os,.id,.owner,.machine,.runner,.shared,(if has("mode") then .mode else "vm" end),(.instance // "-"),(if has("image") then .image else "legacy" end)]|@tsv' "$1")
  IFS=$'\t' read -r repo os repo_id owner_id expected saved shared mode instance image_id <<<"$row"
  [[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ && "$os" =~ ^(linux|windows|macos)$ && "$repo_id" =~ ^[0-9]+$ && "$owner_id" =~ ^[0-9]+$ && "$saved" =~ ^[0-9]+$ && "$shared" =~ ^[01]$ ]] || fail "Inventário inválido: $1"
  [ "$shared" = 0 ] || [ "$mode:$os" = vm:linux ] || fail 'Compartilhamento inválido.'
  if [ "$mode" = container ]; then
    [[ "$instance" =~ ^[0-9a-f]{64}$ ]] || fail 'ID de container inválido.'
    [[ "$image_id" = legacy || "$image_id" =~ ^sha256:[0-9a-f]{64}$ ]] || fail 'ID de imagem inválido.'
  fi
  identity
  [ "$machine" = "$expected" ] && [ "$file" = "$1" ] || fail 'Inventário inconsistente.'
  runner_id=$saved
}
