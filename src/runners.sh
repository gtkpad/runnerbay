capacity() {
  local disk ram path memory
  case "$provider" in
    native|systemd|linux|docker) disk=8; ram=4 ;;
    macos) disk=80; ram=12 ;;
    windows) disk=96; ram=12 ;;
  esac
  if [ "$host" = linux ]; then
    memory=$(($(awk '/^MemTotal:/ {print $2}' /proc/meminfo)*1024))
  else
    memory=$(sysctl -n hw.memsize)
  fi
  [ "$memory" -ge "$((ram*1073741824))" ] || fail "RAM mínima: $ram GiB."
  local storage=$HOME temporary=${TMPDIR:-/tmp}
  if [ "$provider" = macos ]; then storage=${TART_HOME:-$HOME}; fi
  # Nenhum provedor do Linux grava em /tmp, que no Debian 13 é um tmpfs limitado pela RAM.
  if [ "$host" = linux ]; then
    [ "$provider" = docker ] || storage=/var/lib
    temporary=$storage
  fi
  for path in "$storage" "$temporary"; do
    [ "$(df -Pk "$path" | awk 'END {print $4}')" -ge "$((disk*1048576))" ] || fail "Requer $disk GiB livres em $path."
  done
}

prepare() {
  capacity
  case "$provider" in
    linux) "$vm"_install ;;
    native|systemd) "$provider"_check ;;
    docker) docker_install ;;
    macos|windows)
      [ "$(uname -m)" = arm64 ] || fail 'Requer Apple Silicon.'
      "$provider"_install ;;
  esac
}

power_state() {
  "$provider"_power
  case "$power" in running|stopped|absent) ;; *) fail "Estado desconhecido: $power";; esac
}

confirm_machine_projects() (
  local selected=$machine entry
  if [ "$shared" = 0 ]; then confirm_project; return; fi
  for entry in "$root"/*.json; do
    [ -f "$entry" ] || continue
    load "$entry"
    if [ "$machine" = "$selected" ]; then confirm_project; fi
  done
)

setup_repo() {
  local instance='' saved='' runner_id='' original suffix
  capacity
  metadata "$1"
  identity
  if [ -f "$file" ]; then
    original=$repo:$machine:$owner_id
    load "$file"
    [ "$original" = "$repo:$machine:$owner_id" ] || fail 'Modo ou identidade mudou. Nada substituído.'
  elif [ "$host" = linux ] && { [ "$provider" != systemd ] || systemd_named; }; then
    suffix=$(machine_suffix)
    use_name "$runner_name-$suffix"
  fi
  lookup
  power_state
  if [ "$provider" = linux ]; then
    local alternate names
    alternate=$(shared=$((1-shared)); identity; echo "$machine")
    names=$("$vm"_list | jq -er 'map(.name)|join(",")')
    if [[ ",$names," == *",$alternate,"* && -z "$saved" ]]; then
      [[ "$shared" = 0 && ( -z "$remote" || "$power" = absent ) ]] || fail 'Possível instalação em outro modo.'
      [ "$("$vm"_list | jq -r --arg m "$alternate" '.[]|select(.name==$m)|.state')" = running ] &&
        "$vm"_exec "$alternate" root test ! -e "$dir" || fail 'Confira a instalação compartilhada antes de prosseguir.'
    fi
  fi
  if [ "$power" = absent ]; then
    [ -z "$saved" ] || fail "Registro órfão: $repo"
    [ -z "$remote" ] || runner_elsewhere
  fi
  if [ "$mode" = vm ] && [ "$os" != linux ]; then exclusive; fi
  if [ -n "$saved" ] && [ -n "$remote" ] && [ "$saved" != "$remote" ]; then fail 'Conflito remoto.'; fi
  if [ "$shared:$power" = 1:stopped ]; then confirm_machine_projects; fi
  "$provider"_prepare
  "$provider"_register
  await_service
  wait_online
}

await_service() {
  local attempt
  for ((attempt=0; attempt<30; attempt++)); do
    "$provider"_service
    if [ "$service" = active ]; then return; fi
    sleep 2
  done
  fail "Serviço inativo: $repo"
}

inspect_guest() {
  "$provider"_verify
  "$provider"_identity
  reconcile
  "$provider"_service
}

operate_machine() {
  local selected=$machine entry affected='' services='' expected
  power_state
  [ "$power" != absent ] || fail "Máquina órfã: $machine"
  if [ "$action" = start ] || [ "$action" = restart ]; then
    capacity
    confirm_machine_projects
    if [ "$mode" = vm ] && [ "$os" != linux ]; then exclusive; fi
  fi
  case "$provider:$power:$action" in
    native:stopped:stop|systemd:stopped:stop) "$provider"_disable; return ;;
  esac
  if [ "$power" = running ] && [ "$action" != start ]; then
    for entry in "$root"/*.json; do
      load "$entry"
      [ "$machine" = "$selected" ] || continue
      affected="$affected $repo"
    done
    printf '%s afeta%s\n' "$selected" "$affected"
    for entry in "$root"/*.json; do
      load "$entry"
      [ "$machine" = "$selected" ] || continue
      confirm_remote
      inspect_guest
      [ "$busy" = false ] && [ "$online" = online ] && [ "$service" = active ] || fail "$repo ocupado ou estado incerto."
      services="$services $unit"
    done
    load "$1"
    if [ "$shared" = 1 ]; then
      expected=$(guest systemctl list-unit-files 'actions.runner.*.service' --no-legend | awk '{print $1}' | sort)
      [ "$expected" = "$(printf '%s\n' $services | sort)" ] || fail 'Serviços fora do inventário.'
    fi
    "$provider"_stop
    power=stopped
  fi
  if [ "$action" != stop ]; then
    if [ "$power" = stopped ]; then
      # Sem o registro no GitHub, a VM ligaria e a parada seria recusada.
      if [ "$mode:$shared" = vm:0 ]; then confirm_remote; fi
      "$provider"_start
    fi
    for entry in "$root"/*.json; do
      load "$entry"
      [ "$machine" = "$selected" ] || continue
      lookup
      inspect_guest
      await_service
      wait_online
    done
  fi
}

consult() {
  power_state
  lookup
  service=desconhecido
  # O runner removido do GitHub apaga a própria configuração, e inspect_guest falharia antes do aviso.
  if [ "$power" = running ] && { [ "$action" = logs ] || [ -n "$remote" ]; }; then inspect_guest; fi
  if [ "$action" = logs ]; then
    [ "$power" = running ] || fail 'Máquina desligada.'
    "$provider"_logs
  else
    printf '%s %s modo=%s máquina=%s serviço=%s GitHub=%s job=%s\n' "$repo" "$machine" "$mode" "$power" "$service" "$online" "$busy"
    if [ "$power" = absent ] || [ "$remote" != "$saved" ]; then echo "Registro órfão ou divergente: $repo" >&2; fi
  fi
}

operate() {
  local entry seen=, failed=0 result
  local selected_mode='' entries=() n=0
  for entry in "$root"/*.json; do
    [ -f "$entry" ] || continue
    if [ "$action" = status ]; then
      set +e
      ( set -e; load "$entry" )
      result=$?
      set -e
      if [ "$result" != 0 ]; then echo "Falha ao ler $entry." >&2; failed=1; continue; fi
    fi
    load "$entry"
    [ -z "$platform" ] || [ "$platform" = "$os" ] || continue
    [ -z "$filter" ] || [ "$filter" = "$repo" ] || continue
    [ -z "$requested" ] || [ "$requested" = "$mode" ] || continue
    if [ "$action" != status ] && [ -n "$selected_mode" ] && [ "$selected_mode" != "$mode" ]; then
      fail 'Seleção ambígua. Informe --mode.'
    fi
    selected_mode=$mode
    entries[n]=$entry; n=$((n+1))
  done
  if [ "$n" = 0 ]; then
    [ "$failed" = 0 ] || return 1
    [ "$action" = status ] || fail 'Nenhuma instalação correspondente.'
    echo 'Nenhum registro no inventário para esta seleção.'
    return
  fi
  if [ "$action" = status ]; then
    for entry in "${entries[@]}"; do
      load "$entry"
      set +e
      ( set -e; consult )
      result=$?
      set -e
      if [ "$result" != 0 ]; then echo "Falha ao consultar $repo (modo $mode)." >&2; failed=1; fi
    done
    return "$failed"
  fi
  for entry in "${entries[@]}"; do
    load "$entry"
    if [ "$action" = logs ]; then consult; continue; fi
    [[ "$seen" != *",$machine,"* ]] || continue
    seen=$seen$machine,
    # O Bash 3.2 do macOS não encerra a função quando um subshell falha.
    set +e
    ( set -e; operate_machine "$entry" )
    result=$?
    set -e
    [ "$result" = 0 ] || return "$result"
  done
}

exclusive() {
  local entry other listing
  [ "$(uname -m)" = arm64 ] || fail 'Requer Apple Silicon.'
  for entry in "$root"/{macos,windows}-*.json; do
    [ -f "$entry" ] || continue
    other=$( (load "$entry"; echo "$provider") )
    case "$other" in native) continue ;; macos) command -v tart >/dev/null || fail 'Tart indisponível.' ;;
      windows) command -v utmctl >/dev/null || fail 'UTM indisponível.' ;;
      *) fail 'Inventário inconsistente.' ;;
    esac
  done
  if command -v tart >/dev/null; then
    listing=$(tart list --source local --format json | jq -er --arg m "$machine" '
      map(select((.Name|startswith("runnerbay-macos-")) and .Name!=$m and (.State|ascii_downcase)!="stopped")) | length')
    [ "$listing" = 0 ] || fail 'Outra VM RunnerBay Tart está ativa.'
  fi
  if command -v utmctl >/dev/null; then
    listing=$(utmctl list | awk -v m="$machine" '
      NR==1 && $1=="UUID" && $2=="Status" {ok=1}
      $3~/^runnerbay-windows-/ && $3!=m && $2!="stopped" {print $3}
      END {if (!ok) exit 1}')
    [ -z "$listing" ] || fail "Outra VM UTM ativa: $listing"
  fi
}
