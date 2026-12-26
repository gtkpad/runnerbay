auto() {
  case "$#:${1:-}" in
    1:on|1:off|1:status|1:run) ;;
    1:-h|1:--help) usage; return ;;
    *) fail 'Use runnerbay auto on|off|status.' ;;
  esac
  if [ -n "$remote_hosts" ]; then remote_all; return; fi
  detect_host
  [ "$host" = linux ] || fail 'A partida sob demanda só existe em host Linux.'
  auto_unit=runnerbay-auto.service
  "auto_$1"
}

auto_own() {
  auto_mark='# Criado por runnerbay auto on.'
  auto_file=$HOME/.config/systemd/user/$auto_unit
  if [ -L "$auto_file" ] || { [ -e "$auto_file" ] && [ "$(head -n 1 "$auto_file")" != "$auto_mark" ]; }; then
    fail "$auto_file não foi criado pelo RunnerBay. Nada foi alterado."
  fi
}

auto_on() {
  auto_own
  need_apt gh jq
  [ -x "$HOME/.local/bin/runnerbay" ] || fail 'O serviço usa ~/.local/bin/runnerbay. Execute antes: bash install.sh'
  systemctl --user show-environment >/dev/null || fail 'O systemd do seu usuário não respondeu. Entre no host com esse usuário, sem su.'
  env -u GH_TOKEN -u GITHUB_TOKEN gh api user --silent || fail 'O serviço usa o login salvo do GitHub CLI. Execute: gh auth login'
  check_linger
  mkdir -p "${auto_file%/*}"
  cat > "$auto_file" <<UNIT
$auto_mark
[Unit]
Description=RunnerBay, partida sob demanda dos runners em container
After=docker.service
StartLimitIntervalSec=0

[Service]
ExecStart=%h/.local/bin/runnerbay auto run
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
UNIT
  systemctl --user daemon-reload
  systemctl --user reset-failed "$auto_unit" 2>/dev/null || :
  systemctl --user enable "$auto_unit"
  # O restart também troca a versão da CLI quando o serviço já estava ativo.
  systemctl --user restart "$auto_unit"
  sleep 3
  systemctl --user is-active --quiet "$auto_unit" || fail 'O serviço não ficou ativo. Confira: runnerbay auto status'
  echo 'Partida sob demanda ativa. Os containers param após 10 minutos ociosos.'
}

auto_off() {
  auto_own
  if [ ! -e "$auto_file" ]; then echo 'A partida sob demanda já está desativada.'; return; fi
  systemctl --user disable --now "$auto_unit"
  rm "$auto_file"
  systemctl --user daemon-reload
  echo 'Partida sob demanda desativada. Containers parados só voltam com: runnerbay start linux --mode container'
}

auto_status() {
  printf 'Partida sob demanda: %s\n' "$(systemctl --user is-active "$auto_unit")"
  journalctl --user --unit "$auto_unit" --lines 10 --no-pager
}

auto_run() {
  local state=$root/auto entry key now output result
  need_apt gh jq
  umask 077
  mkdir -p "$state"
  exec 8>>"$state/lock"
  flock -n 8 || fail 'A partida sob demanda já está em execução.'
  rm -f "$state"/*.idle "$state"/*.retry "$state"/*.cache
  trap 'exit 0' TERM INT
  # Reduz a CPU de abrir gh e docker a cada ciclo. O gh 2.46 monta uma tabela de terminal sem o TCELL_MINIMIZE.
  export GOGC=1000 TCELL_MINIMIZE=1
  while :; do
    for entry in "$root"/linux-container-*.json; do
      [ -f "$entry" ] || continue
      key=${entry##*/}
      key=${key%.json}
      now=$(date +%s)
      if [ -f "$state/$key.retry" ] && [ "$now" -lt "$(<"$state/$key.retry")" ]; then continue; fi
      set +e
      output=$(set -e; auto_check "$entry" 2>&1)
      result=$?
      set -e
      # Uma operação manual em curso termina logo, então o próximo ciclo já tenta de novo.
      if [ "$result" != 0 ] && [[ "$output" != *'Outra operação em execução.'* ]]; then
        echo "$((now+300))" > "$state/$key.retry"
        output="$output Nova tentativa em 5 minutos."
      fi
      [ -z "$output" ] || printf '%s: %s\n' "$key" "${output//$'\n'/ }"
    done
    find "$state" -name '*.cache' -mtime +0 -delete
    sleep 15 || :
  done
}

# Consulta leve, repetida a cada ciclo. O start e o stop refazem as verificações completas.
auto_check() {
  local idle=$state/$key.idle seen=$state/$key.seen status processes
  load "$1"
  docker_find_socket
  status=$(engine container inspect --format '{{.State.Status}}' "$instance")
  case "$status" in
    running)
      touch "$seen"
      processes=$(engine top "$instance")
      if [[ "$processes" = *Runner.Worker* ]]; then rm -f "$idle"; return; fi
      [ -f "$idle" ] || echo "$now" > "$idle"
      [ "$((now-$(<"$idle")))" -ge 600 ] || return 0
      if auto_queued; then
        rm -f "$idle"
        echo 'Job na fila com o runner ligado e ocioso há 10 minutos. Se ele não começar, confira: runnerbay status'
        return
      fi
      rm -f "$idle"
      echo 'Ocioso há 10 minutos, parando.'
      timeout 300 bash "$0" stop linux "$repo" --mode container ;;
    exited|created)
      rm -f "$idle"
      # O GitHub remove o runner que passa mais de 14 dias sem conectar.
      if [ -z "$(find "$seen" -mtime -7 2>/dev/null)" ]; then
        echo 'Sem ligar há 7 dias, ligando.'
      elif auto_queued; then
        echo 'Job na fila, ligando.'
      else
        return 0
      fi
      timeout 300 bash "$0" start linux "$repo" --mode container ;;
    *) fail "Container em estado inesperado: $status" ;;
  esac
}

auto_queued() {
  local status run runs='' matching
  # Com concurrency, a execução pode continuar pending com o job já na fila.
  # A ordem segue a da execução, para não perder a que mudar de estado entre as consultas.
  for status in pending queued in_progress; do
    auto_list "$status" "repos/$repo/actions/runs?status=$status" '.workflow_runs[].id'
    runs="$runs $ids"
  done
  # O GitHub entrega o job ao runner que tem todas as etiquetas pedidas.
  matching=".jobs[] | select(.status==\"queued\" and ((.labels|map(ascii_downcase)) as \$l | \$l!=[] and (\$l-(\"$label\"|split(\",\")))==[])) | .id"
  for run in $runs; do
    auto_list "$run" "repos/$repo/actions/runs/$run/jobs?filter=latest" "$matching"
    [ -z "$ids" ] || return 0
  done
  return 1
}

# Repete o ETag de cada página, pois a resposta 304 não conta no limite primário do GitHub.
auto_list() {
  local page=1 cache etag code total rows response=$state/$key.response
  ids=''
  while :; do
    cache=$state/$key-$1-$page.cache
    etag=''
    if [ -f "$cache" ]; then etag=$(sed -n 's/^[Ee][Tt]ag: //p' "$cache" | tr -d '\r'); fi
    if timeout 60 gh api -i "$2&per_page=100&page=$page" -H "If-None-Match: $etag" \
      --jq "[.total_count, ($3)] | join(\" \")" > "$response" 2>/dev/null; then
      mv -f "$response" "$cache"
    else
      code=''
      read -r _ code _ < "$response" || :
      [ "$code" = 304 ] || fail "Consulta à fila de $repo falhou (HTTP ${code:-sem resposta})."
    fi
    read -r total rows <<<"$(tail -n 1 "$cache")"
    if ! [[ "$total" =~ ^[0-9]+$ ]]; then
      rm -f "$cache"
      fail "Resposta inválida na fila de $repo."
    fi
    ids="$ids${rows:+ $rows}"
    [ "$total" -gt "$((page*100))" ] || return 0
    page=$((page+1))
  done
}
