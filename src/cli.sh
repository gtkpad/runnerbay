#!/bin/bash
# RunnerBay CLI. Execute no macOS com bash, sem sudo.
# Compatível com o Bash 3.2 do macOS. Nenhum login interativo no Linux.
set +x
set -euo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:/Applications/UTM.app/Contents/MacOS:/Applications/OrbStack.app/Contents/MacOS/bin"
export GH_HOST=github.com
unset GH_DEBUG ORBENV
fail() { printf 'Erro: %s\n' "$*" >&2; exit 1; }
log() { printf '\n→ %s\n' "$*"; }
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1
}
need_brew() {
  command -v brew >/dev/null 2>&1 || fail 'Para instalar ferramentas ausentes, instale o Homebrew em https://brew.sh ou instale gh e OrbStack diretamente.'
}
usage() {
  cat <<'HELP'
RunnerBay — runners privados no Mac
  runnerbay --version
  runnerbay skill [--help]  Guia offline e instalação opcional para agentes de IA
  runnerbay doctor [--os SISTEMA]
  runnerbay install [--os linux|macos|windows]
  runnerbay install dono/repo --os macos --mode native
  runnerbay [register] [dono/repo ... | --todos] [--compartilhar] [--os linux,windows,macos]
  runnerbay [register] --ajustar [--compartilhar] [--os SISTEMA] [--mode MODO]
  runnerbay status [linux|windows|macos] [dono/repo]
  runnerbay start|stop|restart|logs linux|windows|macos [dono/repo]
Modos: --mode vm (padrão), --mode container (Linux ARM64, sem Docker interno)
ou --mode native (macOS ARM64, somente código confiável, conta dedicada).
Use a opção também em status, logs e controle. Em caso de ambiguidade, indique o modo.
Linux é o padrão. Sem projeto usa o origin do clone. Aceita URLs do GitHub.
--todos seleciona projetos pessoais privados ativos. Compartilhamento só no Linux
entre projetos de confiança (Docker compartilhado). --ajustar edita somente o clone
atual e permite voltar com USE_GITHUB_RUNNER=true. Windows experimental.
HELP
}

doctor() {
  uname -sm
  if [ "$mode" = native ]; then native_check; capacity; return; fi
  if [ "$mode" = container ]; then docker_check; capacity; return; fi
  sysctl hw.memsize
  df -h "$HOME" "${TMPDIR:-/tmp}"
  for tool in gh jq python3 orb tart utmctl; do command -v "$tool" || echo "$tool ausente"; done
  if command -v tart >/dev/null; then tart --version || echo 'Tart inválido'; fi
  if command -v utmctl >/dev/null; then utmctl exec --help | grep -q -- '--input' || echo 'Atualize UTM'; fi
  if [ "$(uname -m)" != arm64 ]; then echo 'Tart e UTM exigem Apple Silicon.'; fi
  if [ ! -f "${RUNNERBAY_WINDOWS_ISO:-}" ]; then echo 'ISO Windows ausente.'; fi
  gh api user --jq .login || echo 'Confira a autenticação.'
  for os in ${systems//,/ }; do
    resolve_provider
    printf '%s: ' "$os"
    (capacity; echo 'capacidade suficiente') || true
  done
}

main() {
  root=$HOME/.config/runnerbay
  action=register; platform=''; filter=''; systems=linux
  requested=''; mode=vm
  all=0; shared=0; patch=0; count=0; targets=()
  case "${1:-}" in
    --version)
      [ "$#" -eq 1 ] || fail 'Use runnerbay --version sem outros argumentos.'
      printf 'RunnerBay %s\n' "$RUNNERBAY_VERSION"
      return ;;
    skill) shift; skill "$@"; return ;;
    register|install|doctor|status|start|stop|restart|logs) action=$1; shift ;;
  esac
  case "${1:-}" in -h|--help) usage; return;; esac
  [ "$(uname -s)" = Darwin ] && [ "$(id -u)" != 0 ] || fail 'Execute no Mac sem sudo.'
  case "$action" in
    doctor) systems=linux,macos,windows ;;
    status|start|stop|restart|logs)
      case "${1:-}" in linux|macos|windows) platform=$1; shift;; esac
      [ "$action" = status ] || [ -n "$platform" ] || fail 'Informe o sistema.' ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --mode)
        [ -z "$requested" ] && [ "$#" -ge 2 ] && [ -n "$2" ] || fail 'Informe um único modo.'
        requested=$2; shift ;;
      --todos) all=1 ;;
      --compartilhar) shared=1 ;;
      --ajustar) patch=1 ;;
      --os)
        case "$action" in register|install|doctor) shift; systems=${1:-} ;; *) fail 'Use o sistema como argumento posicional.';; esac ;;
      -h|--help) usage; return ;;
      -*) fail "Opção inválida: $1" ;;
      *) targets[count]=$1; count=$((count+1)) ;;
    esac
    shift
  done
  mode=${requested:-vm}
  case "$mode" in vm|container|native) ;; *) fail 'Modo inválido.';; esac
  case "$action" in
    status|start|stop|restart|logs)
      [ $((all+shared+patch)) = 0 ] && [ "$count" -le 1 ] || fail 'Informe um único filtro.'
      filter=${targets[0]:-}
      if [ -n "$platform" ]; then os=$platform; resolve_provider; fi
      case "$action" in status|logs) ;; *) lock;; esac
      operate; return ;;
  esac
  [[ "$systems" =~ ^(linux|windows|macos)(,(linux|windows|macos))*$ ]] || fail 'Sistema inválido.'
  local selected_systems=,
  for os in ${systems//,/ }; do
    [[ "$selected_systems" != *",$os,"* ]] || fail "Sistema repetido: $os"
    selected_systems=$selected_systems$os,
    resolve_provider
  done
  if [ "$action" = doctor ]; then
    [ $((all+count+patch+shared)) = 0 ] || fail 'Use doctor [--os SISTEMA] [--mode MODO].'
    doctor; return
  fi
  [ "$all" = 0 ] || [ "$count" = 0 ] || fail 'Use --todos ou liste projetos.'
  if [ "$mode" = native ]; then
    [ "$all" = 0 ] || fail 'Selecione explicitamente os projetos nativos.'
  fi
  if [ "$mode" != vm ]; then
    [ "$shared" = 0 ] || fail 'Compartilhamento exige --mode vm.'
  fi
  [ "$shared" = 0 ] || [ "$systems" = linux ] || fail 'Compartilhamento apenas Linux.'
  if [ "$patch" = 1 ]; then
    [ $((all+count)) = 0 ] || fail 'Use --ajustar no clone sem listar projetos.'
    python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 8))'
  fi
  if [ "$action:$mode" = install:native ]; then
    [ "$count" = 1 ] && [ "$systems" = macos ] || fail 'Use install dono/repo --os macos --mode native.'
  elif [ "$action" = install ]; then
    [[ "$systems" != *,* && $((all+count+patch+shared)) = 0 ]] || fail 'Use install --os SISTEMA.'
  fi
  lock
  command -v jq >/dev/null || { need_brew; brew install jq; }
  authenticate
  if [ "$action" = install ]; then
    os=$systems; resolve_provider; prepare
    if [ "$mode" = native ]; then metadata "${targets[0]}"; identity; native_install; fi
    return
  fi
  select_targets
  errors=0; total=0
  for os in ${systems//,/ }; do
    resolve_provider
    total=$((total+count))
    set +e
    ( set -e; prepare )
    result=$?
    set -e
    if [ "$result" != 0 ]; then errors=$((errors+count)); continue; fi
    for target in "${targets[@]}"; do
      set +e
      ( set -e; setup_repo "$target" )
      result=$?
      set -e
      if [ "$result" != 0 ]; then errors=$((errors+1)); fi
    done
  done
  printf '%d de %d runner(s) confirmado(s) online.\n' "$((total-errors))" "$total"
  [ "$errors" = 0 ] || exit 1
  if [ "$patch" = 1 ]; then adjust_workflows; else echo 'Workflows intactos.'; fi
}
