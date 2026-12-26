#!/bin/bash
# RunnerBay CLI. Execute no macOS ou no Linux com bash, sem sudo.
# Compatível com o Bash 3.2 do macOS.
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
detect_host() {
  local system=${1-$(uname -sm)}
  case "${system% *}" in
    Darwin) host=macos; vm=orbstack ;;
    Linux) host=linux; vm=incus ;;
    *) fail 'Execute no Mac ou no Linux.' ;;
  esac
  case "${system#* }" in
    x86_64) host_arch=x64 ;;
    arm64|aarch64) host_arch=arm64 ;;
    *) fail 'Arquitetura não suportada. Use x64 ou ARM64.' ;;
  esac
  [ "$(id -u)" != 0 ] || fail 'Execute sem sudo, com seu usuário.'
}
need_apt() {
  local tool missing=''
  [ "$host" = linux ] || return 0
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
  done
  [ -z "$missing" ] || fail "Ferramenta ausente. Execute: sudo apt install$missing"
}
# Os serviços do usuário, como o Docker rootless, param segundos após a última sessão.
check_linger() {
  local account advice
  account=$(id -un)
  [ "$(loginctl show-user "$account" --property=Linger 2>/dev/null)" = Linger=no ] || return 0
  advice="Sem linger, o runner para quando a sessão termina e não volta após reiniciar o host. Execute: sudo loginctl enable-linger $account"
  [ -z "${SSH_CONNECTION:-}" ] || fail "$advice"
  echo "Aviso: $advice" >&2
}
need_brew() {
  command -v brew >/dev/null 2>&1 || fail 'Para instalar ferramentas ausentes, instale o Homebrew em https://brew.sh ou instale gh e OrbStack diretamente.'
}
check_adjust() {
  [ $((all+count)) = 0 ] || fail 'Use --ajustar no clone sem listar projetos.'
  need_apt git python3
  python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 8))'
}
usage() {
  cat <<'HELP'
RunnerBay — runners privados no Mac e no Linux
  runnerbay --version
  runnerbay skill [--help]  Guia offline e instalação opcional para agentes de IA
  runnerbay doctor [--os SISTEMA]
  runnerbay install [--os linux|macos|windows]
  runnerbay install dono/repo --os linux|macos --mode native
  runnerbay [register] [dono/repo ... | --todos] [--compartilhar] [--os linux,windows,macos]
  runnerbay [register] --ajustar [--compartilhar] [--os SISTEMA] [--mode MODO]
  runnerbay status [linux|windows|macos] [dono/repo]
  runnerbay start|stop|restart|logs linux|windows|macos [dono/repo]
  runnerbay auto on|off|status  Liga o container quando há job na fila (host Linux)
  runnerbay --host MÁQUINA[,MÁQUINA] COMANDO  Executa em outras máquinas por SSH
Modos: --mode vm (padrão), --mode container (Linux, sem Docker interno)
ou --mode native (macOS ARM64 ou Linux com systemd, somente código confiável,
conta dedicada).
Use a opção também em status, logs e controle. Em caso de ambiguidade, indique o modo.
Linux é o padrão. Sem projeto usa o origin do clone. Aceita URLs do GitHub.
--todos seleciona projetos pessoais privados ativos. Compartilhamento só no Linux
entre projetos de confiança (Docker compartilhado). --ajustar edita somente o clone
atual e permite voltar com USE_GITHUB_RUNNER=true. Windows experimental.
HELP
}

doctor() {
  uname -sm
  if [ "$mode" != vm ]; then "$provider"_check; capacity; return; fi
  if [ "$host" = linux ]; then awk '/^MemTotal:/' /proc/meminfo; else sysctl hw.memsize; fi
  df -h "$HOME" "${TMPDIR:-/tmp}"
  if [ "$host" = linux ]; then
    for tool in gh jq python3; do command -v "$tool" || echo "$tool ausente. Execute: sudo apt install $tool"; done
    incus_doctor
  else
    for tool in gh jq python3 orb tart utmctl; do command -v "$tool" || echo "$tool ausente"; done
    if command -v tart >/dev/null; then tart --version || echo 'Tart inválido'; fi
    if command -v utmctl >/dev/null; then utmctl exec --help | grep -q -- '--input' || echo 'Atualize UTM'; fi
    if [ "$(uname -m)" != arm64 ]; then echo 'Tart e UTM exigem Apple Silicon.'; fi
    if [ ! -f "${RUNNERBAY_WINDOWS_ISO:-}" ]; then echo 'ISO Windows ausente.'; fi
  fi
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
  requested=''; mode=vm; host=''
  all=0; shared=0; patch=0; count=0; targets=(); remote_hosts=''
  if [ "${1:-}" = --host ]; then shift; remote_prepare "$@"; shift; fi
  case "${1:-}" in
    --version)
      [ "$#" -eq 1 ] || fail 'Use runnerbay --version sem outros argumentos.'
      printf 'RunnerBay %s\n' "$RUNNERBAY_VERSION"
      return ;;
    skill) shift; skill "$@"; return ;;
    auto) shift; action=auto; auto "$@"; return ;;
    register|install|doctor|status|start|stop|restart|logs) action=$1; shift ;;
  esac
  case "${1:-}" in -h|--help) usage; return;; esac
  [ -n "$remote_hosts" ] || detect_host
  case "$action" in
    doctor) [ "$host" = linux ] || systems=linux,macos,windows ;;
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
      --host) fail 'Use --host antes do comando: runnerbay --host MÁQUINA COMANDO.' ;;
      -*) fail "Opção inválida: $1" ;;
      *) targets[count]=$1; count=$((count+1)) ;;
    esac
    shift
  done
  mode=${requested:-vm}
  case "$mode" in vm|container|native) ;; *) fail 'Modo inválido.';; esac
  if [ -n "$remote_hosts" ]; then remote_all; return; fi
  case "$action" in
    status|start|stop|restart|logs)
      [ $((all+shared+patch)) = 0 ] && [ "$count" -le 1 ] || fail 'Informe um único filtro.'
      filter=${targets[0]:-}
      if [ -n "$platform" ]; then os=$platform; resolve_provider; fi
      need_apt gh jq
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
  if [ "$patch" = 1 ]; then check_adjust; fi
  if [ "$action:$mode" = install:native ]; then
    [ "$count" = 1 ] && [ "$systems" = "$host" ] || fail "Use install dono/repo --os $host --mode native."
  elif [ "$action" = install ]; then
    [[ "$systems" != *,* && $((all+count+patch+shared)) = 0 ]] || fail 'Use install --os SISTEMA.'
  fi
  need_apt gh jq
  # O login pode esperar 15 minutos pela pessoa e não usa o inventário.
  authenticate
  lock
  command -v jq >/dev/null || { need_brew; brew install jq; }
  if [ "$action" = install ]; then
    os=$systems; resolve_provider; prepare
    if [ "$mode" = native ]; then metadata "${targets[0]}"; identity; "$provider"_install; fi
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
  if [ "$patch" = 1 ]; then adjust_workflows; else echo 'Workflows não alterados nesta máquina.'; fi
}
skill_help() {
  cat <<'HELP'
runnerbay skill                                         Guia operacional offline
runnerbay skill --status [--target agents|claude|all]    Instalações globais e locais
runnerbay skill --install   --global|--local [--target agents|claude|all]
runnerbay skill --uninstall --global|--local [--target agents|claude|all]
runnerbay skill --help

Escolha um escopo para instalar, atualizar ou remover a skill runnerbay.
--global usa a pasta pessoal. --local usa a raiz do repositório Git atual.
Por padrão, all seleciona .agents/skills e .claude/skills. Cada destino
recebe runnerbay/SKILL.md. Arquivos externos ou editados são preservados.
HELP
}

skill_state() {
  local base=$1 dir=$2 file=$2/SKILL.md part digest
  for part in "$base" "${dir%/skills/runnerbay}" "${dir%/runnerbay}" "$dir"; do
    if [ -L "$part" ] || { [ -e "$part" ] && [ ! -d "$part" ]; }; then
      echo 'conflito de caminho'; return
    fi
    if [ ! -d "$part" ]; then echo ausente; return; fi
    if [ ! -x "$part" ]; then echo 'conflito de acesso'; return; fi
  done
  if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; then
    echo 'conflito de caminho'
  elif [ ! -e "$file" ]; then
    echo ausente
  elif [ ! -r "$file" ]; then
    echo 'conflito de acesso'
  elif skill_content | cmp -s - "$file"; then
    echo instalada
  else
    # O marcador só vale se o corpo ainda corresponder ao hash da instalação.
    digest=$(LC_ALL=C sed '$d' < "$file" | sha256) || return 1
    if printf '<!-- runnerbay:sha256=%s -->\n' "$digest" | cmp -s - <(tail -n 1 "$file"); then
      echo desatualizada
    else
      echo 'conflito com arquivo externo ou modificado'
    fi
  fi
}

skill_write() (
  local base=$1 dir=$2 state=$3 file=$2/SKILL.md temp
  if [ "$operation" = --install ]; then
    mkdir -p "$dir"
    temp=$(mktemp "$dir/.runnerbay.XXXXXXXX")
    trap 'rm -f "$temp"' EXIT
    skill_content > "$temp"
    chmod 644 "$temp"
  fi
  [ "$(skill_state "$base" "$dir")" = "$state" ] || fail "Destino alterado: $file"
  if [ "$operation" = --uninstall ]; then
    rm "$file"
    rmdir "$dir" 2>/dev/null || true
    echo "Removida: $file"
  else
    mv -f "$temp" "$file"
    trap - EXIT
    if [ "$state" = ausente ]; then echo "Instalada: $file"; else echo "Atualizada: $file"; fi
  fi
)

skill() {
  local operation='' scope='' target='' repo='' names
  if [ "$#" = 0 ]; then skill_guide; return; fi
  if [ "$#" = 1 ]; then
    case "$1" in -h|--help) skill_help; return ;; esac
  fi
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --install|--uninstall|--status)
        [ -z "$operation" ] || fail 'Escolha uma única operação de skill.'
        operation=$1 ;;
      --local|--global)
        [ -z "$scope" ] || fail 'Escolha um único escopo de skill.'
        scope=$1 ;;
      --target)
        [ -z "$target" ] || fail 'Informe --target apenas uma vez.'
        shift
        case "${1:-}" in agents|claude|all) target=$1 ;; *) fail 'Use --target agents, claude ou all.' ;; esac ;;
      *) fail "Opção inválida para skill: $1" ;;
    esac
    shift
  done
  case "$operation" in
    --status) [ -z "$scope" ] || fail 'O status da skill já inclui os dois escopos.' ;;
    --install|--uninstall)
      [ -n "$scope" ] || fail 'Informe --global ou --local.'
      detect_host ;;
    *) fail 'Informe --install, --uninstall ou --status.' ;;
  esac
  case "${target:-all}" in all) names=(agents claude) ;; *) names=("$target") ;; esac
  if [ "$scope" != --global ]; then
    # A substituição de comando descartaria quebras de linha no fim do nome.
    repo=$(git rev-parse --show-toplevel 2>/dev/null && printf .) || repo=''
    repo=${repo%$'\n.'}
    [ "$scope" != --local ] || [ -n "$repo" ] || fail 'Execute --local em um repositório Git.'
  fi
  case "$scope" in
    --global) skill_scope "$HOME" ;;
    --local) skill_scope "$repo" ;;
    *)
      echo 'Global'
      skill_scope "$HOME"
      if [ -n "$repo" ]; then
        echo 'Local'
        skill_scope "$repo"
      else
        echo 'Local indisponível fora de um repositório Git.'
      fi ;;
  esac
}

skill_scope() {
  local base=$1 name dir state parent paths=() states=() count=0 i conflicts=0
  [[ "$base" = /* && -d "$base" ]] || fail "Diretório inválido: $base"
  for name in "${names[@]}"; do
    dir=$base/.$name/skills/runnerbay
    state=$(skill_state "$base" "$dir") || fail "Falha ao conferir $dir/SKILL.md"
    if [ "$operation" = --status ]; then
      printf '%s: %s\n' "$dir/SKILL.md" "$state"
      continue
    fi
    case "$operation:$state" in
      --install:instalada|--uninstall:ausente) echo "Preservada ($state): $dir/SKILL.md"; continue ;;
      *:conflito*) echo "$state: $dir/SKILL.md" >&2; conflicts=1; continue ;;
    esac
    parent=$dir
    while [ -n "$parent" ] && [ ! -d "$parent" ]; do parent=${parent%/*}; done
    [ -w "$parent" ] || fail "Sem permissão de escrita: $parent"
    paths[count]=$dir; states[count]=$state; count=$((count+1))
  done
  [ "$conflicts" = 0 ] || fail 'Conflito na skill. Nenhum arquivo alterado.'
  for ((i=0; i<count; i++)); do
    skill_write "$base" "${paths[i]}" "${states[i]}"
  done
}
authenticate() {
  local code=0 problem
  if ! command -v gh >/dev/null 2>&1; then
    need_brew
    log 'Instalando GitHub CLI pelo Homebrew'
    brew install gh
  fi
  problem=$(gh api user --silent 2>&1) || code=$?
  if [ "$code" != 0 ]; then
    if [ "$code" != 4 ] && [[ "$problem" != *'HTTP 401'* ]]; then
      fail "O GitHub não respondeu. O login salvo foi mantido. $problem"
    fi
    [ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ] || fail 'O token definido no ambiente não autenticou no GitHub. Confira GH_TOKEN ou GITHUB_TOKEN.'
    log 'Autorize o GitHub CLI no navegador'
    gh auth login --hostname github.com --web --git-protocol https
  fi
  account=$(gh api user --jq '.login')
  log "Conta ativa no GitHub: $account"
}
select_targets() {
  if [ "$all" = 1 ]; then
    rows=$(gh api --paginate 'user/repos?affiliation=owner&visibility=private&per_page=100' \
      --jq '.[] | select(.owner.type == "User" and .archived == false and .disabled == false and .private == true) | .full_name')
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      targets[count]=$item; count=$((count+1))
    done <<<"$rows"
    [ "$count" -gt 0 ] || fail 'Nenhum repositório pessoal privado e ativo disponível.'
  elif [ "$count" -eq 0 ]; then
    origin=$(git remote get-url origin 2>/dev/null || true)
    if [ -z "$origin" ]; then
      [ "$patch" = 0 ] || fail 'Execute --ajustar na pasta do projeto com um origin do GitHub.'
      printf 'Repositório privado (dono/nome): ' >&2
      IFS= read -r origin || fail 'Informe dono/nome na linha de comando.'
    fi
    targets[0]=$origin; count=1
  fi
}
# A URL pode conter uma credencial, por isso só dono/nome segue adiante.
normalize_repo() {
  repo=${1%/}
  case "$repo" in
    # O @ depois do caminho não separa a credencial, e o servidor é outro.
    https://*[/?#]*@github.com/*) ;;
    https://github.com/*|https://*@github.com/*) repo=${repo#https://*github.com/}; repo=${repo%.git} ;;
    git@github.com:*) repo=${repo#git@github.com:}; repo=${repo%.git} ;;
    ssh://git@github.com/*) repo=${repo#ssh://git@github.com/}; repo=${repo%.git} ;;
  esac
  [[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] && [ "${repo#*/}" != '..' ] && [ "${repo#*/}" != '.' ] ||
    fail 'Use dono/repositório ou uma URL do github.com.'
}

metadata() {
  normalize_repo "$1"
  meta=$(gh api "repos/$repo" --jq '[.full_name,.owner.id,.id,.private,.archived,.disabled] | @tsv') ||
    fail "Sem acesso a $repo. Verifique a conta do gh e a permissão repo."
  IFS=$'\t' read -r repo owner_id repo_id private archived disabled <<<"$meta"
  [[ "$repo_id" =~ ^[0-9]+$ && "$owner_id" =~ ^[0-9]+$ ]] || fail 'GitHub não retornou os identificadores.'
  [ "$private" = true ] && [ "$archived" = false ] && [ "$disabled" = false ] ||
    fail "$repo não é um repositório privado ativo. Nenhum runner foi instalado para ele."
  if [ "$all" = 1 ] && [ "${repo%%/*}" != "$account" ]; then
    fail 'O proprietário mudou desde a listagem. Execute novamente.'
  fi
}

confirm_project() (
  expected=$repo:$owner_id:$repo_id
  metadata "$repo"
  [ "$repo:$owner_id:$repo_id" = "$expected" ] || fail 'Projeto ou proprietário divergente.'
)

token() {
  local value
  value=$(gh api --method POST "repos/$repo/actions/runners/registration-token" --jq '.token')
  [[ "$value" =~ ^[a-zA-Z0-9_.-]+$ && "$value" != null ]] || fail 'Token temporário inválido.'
  printf '%s\n' "$value"
}

release_for() {
  local release
  release=$(gh api repos/actions/runner/releases/latest --jq \
    ". as \$r | .assets[] | select(.name == (\"actions-runner-$1-$2-\" + (\$r.tag_name | ltrimstr(\"v\")) + \".$3\")) | [\$r.tag_name,.digest] | @tsv")
  IFS=$'\t' read -r version sha <<<"$release"
  [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$sha" =~ ^sha256:[a-f0-9]{64}$ ]] || fail 'Versão ou SHA-256 inválido.'
}

lookup() {
  local rows
  rows=$(gh api --paginate "repos/$repo/actions/runners?per_page=100" --jq '.runners[] | [.id,.name,.status,.busy,([.labels[].name]|join(","))] | @tsv') || fail "Falha ao consultar runners de $repo."
  remote=; online=ausente; busy=desconhecido
  local rid name status active labels wanted
  while IFS=$'\t' read -r rid name status active labels; do
    [ -n "$rid" ] || continue
    [[ "$rid" =~ ^[0-9]+$ && -n "$name" && "$active" =~ ^(true|false)$ && "$status" =~ ^(online|offline)$ ]] || fail 'Resposta de runners inválida.'
    if [ "$name" != "$runner_name" ]; then
      [ "$rid" != "$saved" ] || fail "ID $rid com outro nome."
      continue
    fi
    for wanted in ${label//,/ }; do
      [[ -z "$remote" && ",$labels," == *",$wanted,"* ]] || fail "Nome ou etiquetas em conflito: $runner_name"
    done
    # A API não garante a ordem das etiquetas.
    [ "$mode" = vm ] || [ "$(tr , '\n' <<<"$labels" | sort)" = "$(tr , '\n' <<<"$label" | sort)" ] || fail 'Etiquetas adicionais em runner restrito.'
    remote=$rid; online=$status; busy=$active
  done <<<"$rows"
}

runner_elsewhere() {
  local rename=''
  if [[ "$label" = *,* ]]; then rename=' Se as duas têm o mesmo nome, defina outro para esta em ~/.config/runnerbay/machine e registre de novo.'; fi
  fail "O runner $runner_name já existe no GitHub ($online), mas não neste host. Se ele pertence a outra máquina, não o remova.$rename Se é resto deste host, remova-o em Settings → Actions → Runners e registre de novo."
}

runner_unlisted() {
  fail "O runner de $repo está neste host, mas não no inventário. Restaure $file ou, para recomeçar, siga a seção \"Registro removido pelo GitHub\" de docs/linux.md."
}

reconcile() {
  [[ "$runner_id" =~ ^[0-9]+$ && ( -z "$saved" || "$saved" = "$runner_id" ) && ( -z "$remote" || "$remote" = "$runner_id" ) ]] || fail "Identidade divergente: $repo"
}

confirm_remote() {
  lookup
  [ "$remote" = "$runner_id" ] && [[ "$runner_id" =~ ^[0-9]+$ ]] || fail "Registro órfão ou divergente: $repo"
}

wait_online() {
  local attempt
  for ((attempt=0; attempt<30; attempt++)); do
    confirm_remote
    if [ "$online" = online ]; then
      printf '✓ %s online em %s (%s). Etiquetas: %s\n' "$repo" "$machine" "$runner_id" "${label//,/, }"
      return
    fi
    sleep 3
  done
  fail "GitHub não confirmou $runner_name online."
}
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
# Só estes caracteres chegam ao ssh e ao shell da outra máquina.
remote_match() (
  LC_ALL=C
  [[ "$1" =~ ^$2$ ]]
)

remote_prepare() {
  local arg seen=, one='([A-Za-z0-9][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*'
  remote_match "${1:-}" "$one(,$one)*" || fail 'Use --host MÁQUINA[,MÁQUINA] COMANDO, com nomes do ~/.ssh/config ou usuario@maquina.'
  remote_hosts=$1
  shift
  for arg in ${remote_hosts//,/ }; do
    [[ "$seen" != *",$arg,"* ]] || fail "Máquina repetida: $arg"
    seen=$seen$arg,
  done
  case "${1:-} ${2:-}" in
    '--version '*|'skill '*) fail "A opção --host não vale para $1." ;;
    'auto run'*) fail 'Use runnerbay auto on|off|status.' ;;
  esac
  remote_args=''
  for arg in "$@"; do
    case "$arg" in */*) normalize_repo "$arg"; arg=$repo ;; esac
    remote_match "$arg" '[A-Za-z0-9._/,-]+' || fail 'Argumento vazio ou com caractere inválido.'
    remote_args="$remote_args $arg"
  done
}

remote_all() {
  local target result failed=0 system
  # Quem executa a CLI por um pipe não tem o arquivo para enviar. Nesse caso, $0 é bash e BASH_SOURCE é main.
  remote_file=${BASH_SOURCE[0]:-}
  [ "${remote_file##*/}" = "${0##*/}" ] && grep -qs "^readonly RUNNERBAY_VERSION=$RUNNERBAY_VERSION\$" "$remote_file" ||
    fail 'A opção --host exige a CLI em arquivo. Instale com: bash install.sh'
  remote_digest=$(sha256 < "$remote_file")
  if [ "$action:$patch" = register:1 ]; then
    [[ "$remote_hosts" != *,* ]] || fail 'Use --ajustar com uma máquina por vez.'
    # O ajuste edita o clone desta máquina.
    detect_host
    check_adjust
    git remote get-url origin >/dev/null 2>&1 || fail 'Execute --ajustar na pasta do projeto com um origin do GitHub.'
    remote_args=${remote_args// --ajustar/}
  fi
  if [ "$action:$((all+count))" = register:0 ]; then
    repo=$(git remote get-url origin 2>/dev/null) || fail 'Informe dono/projeto ou execute no clone, com um origin do GitHub.'
    normalize_repo "$repo"
    remote_match "$repo" '[A-Za-z0-9._/-]+' || fail 'O origin tem caractere inválido.'
    remote_args="$remote_args $repo"
  fi
  remote_ssh=(ssh -a -x -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o RemoteCommand=none -o ClearAllForwardings=yes)
  remote_tty=-t
  if ! [ -t 0 ] || ! [ -t 1 ]; then
    remote_tty=-T
    remote_ssh+=(-o BatchMode=yes)
    exec </dev/null
  fi
  # O ssh sem terminal trata o Ctrl-C e sai com 255, o que passaria para a próxima máquina.
  trap 'exit 130' INT
  for target in ${remote_hosts//,/ }; do
    printf '== %s ==\n' "$target"
    set +e
    ( set -e; remote_run "$target" )
    result=$?
    set -e
    case "$result" in
      0) continue ;;
      130) exit 130 ;;
      255) echo "Erro: Sem conexão com $target, ou a conexão caiu. A operação pode ter ficado pela metade. Confira com: runnerbay --host $target status" >&2 ;;
      *) echo "Falha em $target." >&2 ;;
    esac
    failed=1
  done
  [ "$failed" = 0 ] || return 1
  if [ "$action:$patch" = register:1 ]; then
    # Só a última linha vale, pois o .bashrc da outra máquina pode imprimir algo.
    system=$("${remote_ssh[@]}" -T -- "$remote_hosts" 'echo; uname -sm' | tail -n 1) ||
      fail "O runner foi registrado, mas $remote_hosts não informou o sistema. Repita o comando para ajustar os workflows."
    detect_host "$system"
    log 'Ajustando os workflows do clone local'
    adjust_workflows
  fi
}

remote_run() {
  local result=0
  remote_call "$1" || result=$?
  if [ "$result" = 90 ]; then
    remote_update "$1"
    result=0
    remote_call "$1" || result=$?
    [ "$result" != 90 ] || fail 'A CLI da outra máquina mudou durante a operação. Repita o comando.'
  fi
  [ "$result" != 0 ] || fail 'A outra máquina não confirmou a execução do comando. Confira o shell de login dela e a opção ForkAfterAuthentication no ~/.ssh/config.'
  [ "$result" = 91 ] || return "$result"
}

# Sai com 90 se a CLI da outra máquina faltar ou for diferente da local, e com 91 se o comando deu certo.
# O ssh também informa 0 quando o shell de login termina antes de executar o comando.
remote_call() {
  # Este texto vai entre aspas simples: sem aspa simples, barra invertida, exclamação ou quebra de linha, que o csh não aceita.
  local run='trap "exit 130" INT; cli=$HOME/.local/bin/runnerbay; '
  run+='sum=$({ sha256sum < "$cli" || shasum -a 256 < "$cli"; } 2>/dev/null); '
  run+='[ "${sum%% *}" = "$1" ] || exit 90; shift; /bin/bash "$cli" "$@" && exit 91'
  "${remote_ssh[@]}" "$remote_tty" -- "$1" "exec /bin/bash --norc -c '$run' _ $remote_digest$remote_args"
}

# O bash -s lê o script byte a byte e deixa o arquivo, que vem em seguida, para o cat de remote_receive.
remote_update() {
  {
    declare -f fail sha256 detect_host remote_receive
    echo 'remote_receive "$@"; exit'
    cat "$remote_file"
  } | "${remote_ssh[@]}" -T -- "$1" "exec /bin/bash -s -- $RUNNERBAY_VERSION $remote_digest"
}

# Roda na outra máquina, sem o resto da CLI.
remote_receive() {
  set -euo pipefail
  detect_host
  umask 077
  local cli=$HOME/.local/bin/runnerbay version newest
  if [ -L "$cli" ] || { [ -e "$cli" ] && { [ ! -f "$cli" ] || ! grep -Fq '# RunnerBay CLI.' "$cli"; }; }; then
    fail "$cli não é do RunnerBay. Nada foi alterado."
  fi
  if [ -e "$cli" ]; then
    version=$(sed -n 's/^readonly RUNNERBAY_VERSION=//p' "$cli")
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "$cli não informa uma versão válida. Nada foi alterado. Reinstale a CLI nessa máquina."
    newest=$(printf '%s\n' "$version" "$1" | sort -t . -k 1,1n -k 2,2n -k 3,3n | tail -n 1)
    if [ "$version" = "$1" ]; then
      printf 'Substituindo o build %.8s pelo local %.8s (mesma versão, %s).\n' "$(sha256 < "$cli")" "$2" "$1" >&2
    elif [ "$newest" = "$1" ]; then
      echo "Atualizando a CLI de $version para $1." >&2
    else
      fail "A CLI dessa máquina é mais nova ($version) que a local ($1). Atualize a local. Nada foi alterado."
    fi
  else
    echo "Instalando a CLI $1 em $cli." >&2
  fi
  mkdir -p "${cli%/*}"
  temp=$(mktemp "${cli%/*}/.runnerbay.XXXXXXXX")
  trap 'rm -f "$temp"' EXIT
  cat > "$temp"
  [ "$(sha256 < "$temp")" = "$2" ] && /bin/bash -n "$temp" || fail 'A CLI chegou incompleta. Nada foi alterado.'
  chmod 755 "$temp"
  mv -f "$temp" "$cli"
  # O serviço ativo mantém a versão antiga em memória.
  systemctl --user try-restart runnerbay-auto.service 2>/dev/null || :
}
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
start_orb() {
  if ! command -v orb >/dev/null 2>&1; then
    if [ ! -d /Applications/OrbStack.app ] && [ ! -d "$HOME/Applications/OrbStack.app" ]; then
      need_brew
      log 'Instalando OrbStack pelo Homebrew'
      brew install --cask orbstack
    fi
    log 'Conclua a abertura inicial do OrbStack no Mac se for solicitado'
    open -a OrbStack
    for ((i=0; i<120; i++)); do
      if command -v orb >/dev/null 2>&1; then break; fi
      sleep 1
    done
    command -v orb >/dev/null 2>&1 || fail 'Conclua a configuração do OrbStack e execute novamente.'
  fi
  orb start
}
orbstack_install() { start_orb; }
orbstack_check() { orb status >/dev/null || fail 'OrbStack indisponível.'; }
orbstack_list() {
  local listing
  listing=$(orb list -f json) || fail 'Falha ao listar máquinas OrbStack.'
  jq 'if type!="array" then error("lista") else map({name, state,
    compatible: (.config.isolated and .image.distro=="ubuntu" and .image.version=="noble")}) end' <<<"$listing"
}
orbstack_exec() {
  local name=$1 account=$2
  shift 2
  # No terminal, o orb mistura as teclas digitadas à saída que a CLI confere.
  if [ -t 0 ]; then
    orb -m "$name" -u "$account" "$@" </dev/null
  else
    orb -m "$name" -u "$account" "$@"
  fi
}
orbstack_create() {
  orb create --isolated ubuntu:noble "$machine"
  guest bash -c 'set -C; printf "%s\n" "$1" > /etc/orb-actions-owner' _ "$scope"
}
orbstack_owner() { guest cat /etc/orb-actions-owner; }
orbstack_ready() { :; }
orbstack_start() { orb start "$machine"; }
orbstack_stop() { orb stop "$machine"; }
incus_kvm() {
  ls /dev/kvm >/dev/null 2>&1 ||
    fail 'KVM indisponível: /dev/kvm não existe. Ative a virtualização no firmware do host e execute: sudo modprobe kvm_intel (Intel) ou sudo modprobe kvm_amd (AMD).'
}
incus_check() {
  local group='sudo usermod -aG incus "$USER"'
  command -v incus >/dev/null 2>&1 ||
    fail "Incus ausente. Execute: sudo apt install incus && $group. Depois, saia da sessão e entre de novo."
  incus list -f json >/dev/null ||
    fail "Sem acesso ao Incus. Execute: $group. Depois, saia da sessão e entre de novo."
}
incus_install() { incus_kvm; incus_check; }
incus_doctor() {
  (incus_kvm; echo '/dev/kvm disponível') || true
  if command -v incus; then incus version; fi
  (incus_check; echo 'Acesso ao Incus confirmado'; incus_firewall) || true
}
incus_list() {
  incus list -f json | jq 'map({name,
    state: ({Running:"running", Ready:"running", Stopped:"stopped"}[.status] // .status),
    compatible: (.type=="virtual-machine" and .config["image.os"]=="Ubuntu" and .config["image.release"]=="noble")})'
}
incus_exec() {
  local name=$1 account=$2
  shift 2
  # incus exec --user ignora os grupos suplementares, como o docker.
  if [ "$account" != root ]; then set -- runuser -u "$account" -- env HOME="/home/$account" "$@"; fi
  incus exec -T "$name" -- "$@"
}
incus_create() {
  local cpus
  cpus=$(nproc)
  [ "$cpus" -le 4 ] || cpus=4
  log "Criando a VM $machine no Incus"
  # O dono fica na configuração para valer mesmo se a criação for interrompida.
  incus launch images:ubuntu/24.04 "$machine" --vm -q -c limits.cpu="$cpus" -c limits.memory=8GiB \
    -c user.runnerbay-owner="$scope" -d root,size=64GiB </dev/null
}
incus_owner() { incus config get "$machine" user.runnerbay-owner; }
incus_ready() {
  local state='' problem deadline=$((SECONDS+600))
  log "Aguardando a inicialização de $machine"
  # A 6.0 não tem incus wait. O disco só cresce no fim do boot e as falhas de degraded são conferidas a seguir.
  until [ "$state" = running ] || [ "$state" = degraded ]; do
    [ "$SECONDS" -lt "$deadline" ] || fail "$machine não concluiu a inicialização em 10 minutos."
    state=$(guest timeout 60 systemctl is-system-running --wait </dev/null 2>/dev/null) || sleep 2
  done
  [ "$(guest findmnt -bno SIZE /)" -ge 34359738368 ] || fail "O disco de $machine não foi expandido."
  problem=$(guest bash -s <<'LINUX'
while ((SECONDS < 60)); do
  if [ -z "$(ip -4 route show default)" ]; then problem='IPv4'
  elif ! getent ahostsv4 github.com >/dev/null; then problem='DNS'
  elif ! timeout 5 bash -c ': < /dev/tcp/github.com/443' 2>/dev/null; then problem='saída para a internet'
  else exit 0; fi
  sleep 2
done
echo "$problem"
LINUX
)
  [ -z "$problem" ] || fail "$machine está sem $problem. $(incus_firewall)"
}
incus_firewall() {
  local bridge cidr uplink note=''
  bridge=$(incus profile show default | awk '$1=="network:" || $1=="parent:" {print $2; exit}')
  cidr=$(ip -4 route show dev "$bridge" proto kernel | awk '{print $1; exit}')
  uplink=$(ip -4 route show default | awk '{for (i=1; i<NF; i++) if ($i=="dev") print $(i+1)}' | sort -u)
  case "$uplink" in
    ''|*[[:space:]]*)
      note="Troque INTERFACE pela interface de saída do host. Rotas padrão encontradas: ${uplink:-nenhuma}"
      uplink=INTERFACE ;;
  esac
  # Sem a interface de saída, as regras abririam para a VM as redes de containers do host.
  cat <<HELP
O firewall do host pode bloquear a rede das VMs. Com UFW ativo, execute:
  sudo ufw allow in on $bridge to any port 67 proto udp
  sudo ufw allow in on $bridge to any port 53
  sudo ufw route allow in on $bridge out on $uplink from $cidr
O Docker de sistema põe FORWARD em DROP. Com ele no host, execute também:
  sudo iptables -I DOCKER-USER -i $bridge -o $uplink -j ACCEPT
  sudo iptables -I DOCKER-USER -i $uplink -o $bridge -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
Guia: https://linuxcontainers.org/incus/docs/main/howto/network_bridge_firewalld/
HELP
  if [ -n "$note" ]; then printf '%s\n' "${note//$'\n'/, }"; fi
}
incus_start() {
  incus start "$machine" ||
    fail "O Incus não ligou $machine. Se a criação foi interrompida há pouco, espere ela terminar em incus operation list e repita o comando."
}
incus_stop() {
  # O desligamento leva segundos. O kernel do Ubuntu às vezes trava nessa etapa, e o Incus esperaria 10 minutos.
  incus stop "$machine" --timeout 120 ||
    fail "$machine não desligou em 2 minutos. Nenhum job estava em andamento. Para forçar, execute: incus stop --force $machine"
}
windows_install() {
  if ! command -v utmctl >/dev/null; then need_brew; brew install --cask utm; fi
  utmctl exec --help | grep -q -- '--input' || fail 'UTM sem suporte a stdin.'
}

windows_power() {
  power=$(utmctl list | awk -v m="$machine" '
    NR==1 && $1=="UUID" && $2=="Status" {header=1; next}
    $3==m && NF==3 {state=$2; count++}
    END {if(!header || count>1) exit 1; print (count==0?"absent":(state=="started"?"running":state))}')
}

windows_seed() {
  cat > "$1/Autounattend.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
      <InputLocale>en-US</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID><WillWipeDisk>false</WillWipeDisk>
          <CreatePartitions>
            <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>260</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>16</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format></ModifyPartition>
            <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Letter>C</Letter></ModifyPartition>
          </ModifyPartitions>
        </Disk>
      </DiskConfiguration>
      <ImageInstall><OSImage>
        <InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/NAME</Key><Value>Windows 11 Pro</Value></MetaData></InstallFrom>
        <InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo>
      </OSImage></ImageInstall>
      <UserData><AcceptEula>true</AcceptEula><ProductKey><Key></Key><WillShowUI>OnError</WillShowUI></ProductKey></UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Deployment" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>cmd /c for %D in (D E F G H) do if exist %D:\runnerbay.cmd call %D:\runnerbay.cmd</Path></RunSynchronousCommand>
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE><HideEULAPage>true</HideEULAPage><HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE><ProtectYourPC>3</ProtectYourPC></OOBE>
    </component>
  </settings>
</unattend>
XML
  cat > "$1/runnerbay.cmd" <<'CMD'
@echo off
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $pw=ConvertTo-SecureString ([guid]::NewGuid().ToString()+'Aa1!') -AsPlainText -Force; New-LocalUser -Name RunnerBay -Password $pw; Add-LocalGroupMember -Group Administrators -Member RunnerBay"
if errorlevel 1 exit /b 1
copy "%~dp0owner.txt" C:\runnerbay-owner
start /wait "" "%~dp0utm-guest-tools.exe" /S
CMD
  printf '%s\r\n' "$scope" > "$1/owner.txt"
}

windows_create() {
  local iso=${RUNNERBAY_WINDOWS_ISO:-} tools=${RUNNERBAY_WINDOWS_TOOLS:-} seed
  [ "${RUNNERBAY_WINDOWS_LICENSE_ACCEPTED:-}" = yes ] || fail 'Confirme a licença do Windows. Veja docs/windows.md.'
  [[ "$iso" = /*.iso && "$tools" = /*.exe && -f "$iso" && -f "$tools" ]] || fail 'Informe ISO ARM64 e Guest Tools. Veja docs/windows.md.'
  [ "$(shasum -a 256 < "$iso" | cut -d' ' -f1)" = "${RUNNERBAY_WINDOWS_SHA256:-}" ] &&
    [ "$(shasum -a 256 < "$tools" | cut -d' ' -f1)" = "${RUNNERBAY_TOOLS_SHA256:-}" ] || fail 'SHA-256 da mídia não confere.'
  seed=$(mktemp -d "$root/$machine.XXXXXXXX")
  mkdir "$seed/files"
  windows_seed "$seed/files"
  cp "$tools" "$seed/files/utm-guest-tools.exe"
  hdiutil makehybrid -iso -joliet -o "$seed/setup.iso" "$seed/files"
  osascript - "$machine" "$iso" "$seed/setup.iso" <<'APPLESCRIPT'
on run argv
  set vmName to item 1 of argv
  set installMedia to POSIX file (item 2 of argv)
  set answerMedia to POSIX file (item 3 of argv)
  tell application "UTM"
    if exists (virtual machine named vmName) then error "Nome em uso"
    set disks to {{interface:NVMe, guest size:65536}, {interface:USB, removable:true, source:installMedia}, {interface:USB, removable:true, source:answerMedia}}
    set cfg to {name:vmName, architecture:"aarch64", machine:"virt", memory:6144, cpu cores:4, hypervisor:true, uefi:true, tpm:true, drives:disks, network interfaces:{{hardware:"virtio-net-pci", mode:shared, isolate from host:true}}}
    make new virtual machine with properties {backend:qemu, configuration:cfg}
  end tell
end run
APPLESCRIPT
}

win() {
  local script=$1
  shift
  utmctl exec "$machine" "$@" --cmd 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -NoProfile -NonInteractive -Command \
    "\$ErrorActionPreference='Stop'; $script" | tr -d '\r'
}

windows_verify() {
  [ "$(win 'if ($env:PROCESSOR_ARCHITECTURE -ne "ARM64") {exit 1}; Get-Content C:\runnerbay-owner')" = "$scope" ] || fail 'VM UTM incompatível.'
}
windows_start() {
  local i
  utmctl start "$machine"
  for ((i=0;i<360;i++)); do
    if [ "$(win 'if ((Get-ItemProperty HKLM:\SYSTEM\Setup).SystemSetupInProgress -eq 0) {Get-Content C:\runnerbay-owner}' 2>/dev/null)" = "$scope" ]; then return; fi
    sleep 5
  done
  fail 'UTM experimental: instalação ou Guest Tools não confirmados.'
}
windows_stop() {
  local i
  utmctl stop "$machine" --request
  for ((i=0;i<60;i++)); do
    windows_power
    if [ "$power" = stopped ]; then return 0; fi
    sleep 2
  done
  fail 'Windows não desligou.'
}
windows_prepare() {
  if [ "$power" = absent ]; then windows_create; fi
  if [ "$power" != running ]; then windows_start; fi
  windows_verify
}

windows_identity() {
  local record
  record=$(win 'Get-Content C:\actions-runner\.runner -Raw')
  runner_id=$(jq -er --arg n "$runner_name" --arg u "https://github.com/$repo" \
    'select(.agentName==$n and .gitHubUrl==$u)|.agentId' <<<"$record")
}

windows_register() {
  local state
  state=$(win 'Test-Path C:\actions-runner\.runner')
  if [ "$state" = False ]; then
    [ -z "$remote$saved" ] || fail 'Registro Windows órfão.'
    win 'if (Get-Service "actions.runner.*" -ErrorAction SilentlyContinue) {exit 1}'
    release_for win arm64 zip
    win "New-Item -Type Directory C:\actions-runner | Out-Null
      cd C:\actions-runner
      Invoke-WebRequest -UseBasicParsing 'https://github.com/actions/runner/releases/download/$version/actions-runner-win-arm64-${version#v}.zip' -OutFile runner.zip
      if ((Get-FileHash runner.zip).Hash -ne '${sha#sha256:}') {exit 1}
      Expand-Archive runner.zip -DestinationPath .
      Remove-Item runner.zip"
    token | win "cd C:\actions-runner
      \$env:ACTIONS_RUNNER_INPUT_TOKEN=[Console]::ReadLine()
      if (!\$env:ACTIONS_RUNNER_INPUT_TOKEN) {exit 1}
      .\config.cmd --unattended --url https://github.com/$repo --name $runner_name --labels $label --runasservice --work _work
      exit \$LASTEXITCODE" --input
  fi
  windows_identity
  if [ "$state" != False ]; then reconcile; fi
  confirm_remote
  save
  win '$s=Get-Content C:\actions-runner\.service; if ($s -notmatch "^actions\.runner\.[\w.-]+$") {exit 1}; Set-Service $s -StartupType Automatic; Start-Service $s'
}
windows_service() {
  unit=$(win 'Get-Content C:\actions-runner\.service')
  [[ "$unit" =~ ^actions\.runner\.[a-zA-Z0-9_.-]+$ ]] || fail 'Serviço Windows inválido.'
  service=$(win "if ((Get-Service '$unit').Status -eq 'Running') {'active'} else {'inactive'}")
}
windows_logs() { win 'Get-WinEvent -FilterHashtable @{LogName="Application"; ProviderName="ActionsRunnerService"} -MaxEvents 40 | Format-List TimeCreated,Message'; }
macos_install() {
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail 'Tart exec exige macOS 14+.'
  if ! command -v tart >/dev/null; then need_brew; brew install cirruslabs/cli/tart; fi
  local installed
  installed=$(tart --version)
  [[ "$installed" =~ ^([0-9]+)\.([0-9]+)\. ]] && (( BASH_REMATCH[1]>2 || (BASH_REMATCH[1]==2 && BASH_REMATCH[2]>=43) )) || fail 'Requer Tart 2.43+.'
  tart exec --help | grep -q -- '-i' || fail 'Atualize Tart para usar stdin.'
}

macos_power() {
  power=$(tart list --source local --format json | jq -er --arg m "$machine" '
    map(select(.Name==$m)) | if length==0 then "absent" elif length==1 then .[0].State|ascii_downcase else error("duplicada") end')
}

mac() { tart exec "$machine" /bin/bash -ec "$@"; }

macos_start() {
  nohup env -u GH_TOKEN -u GITHUB_TOKEN tart run --no-graphics "$machine" </dev/null >"$root/$machine.log" 2>&1 &
  local pid=$! i
  for ((i=0;i<120;i++)); do
    kill -0 "$pid" || fail "Confira $root/$machine.log"
    if mac 'test "$(uname -m)" = arm64 && test "$(id -u)" != 0 && launchctl print gui/$(id -u) >/dev/null' 2>/dev/null; then return; fi
    sleep 2
  done
  fail 'Guest Agent ou login automático indisponível.'
}

macos_stop() { tart stop "$machine"; }
macos_verify() {
  [ "$(mac 'test "$(uname -m)" = arm64 && cat ~/.runnerbay-owner')" = "$scope" ] || fail 'VM Tart incompatível.'
}

macos_prepare() {
  if [ "$power" = absent ]; then
    TART_NO_AUTO_PRUNE=1 tart clone ghcr.io/cirruslabs/macos-sequoia-base@sha256:9221c8e58f8c16d20571fd17ea6ede7655cfb0256a9a5efc947bf81280949738 "$machine"
    macos_start
    mac 'set -C; echo "$1" > ~/.runnerbay-owner' _ "$scope"
  elif [ "$power" = stopped ]; then
    macos_start
  fi
  macos_verify
}

macos_identity() {
  runner_id=$(mac 'cd ~/actions-runner
    test "$(plutil -extract agentName raw .runner)" = "$1"
    test "$(plutil -extract gitHubUrl raw .runner)" = "$2"
    plutil -extract agentId raw .runner' _ "$runner_name" "https://github.com/$repo")
}

macos_register() {
  local state
  state=$(mac 'if test -s ~/actions-runner/.runner; then echo existing; else echo new; fi')
  if [ "$state" = new ]; then
    [ -z "$remote$saved" ] || fail 'Registro Tart órfão.'
    release_for osx arm64 tar.gz
    mac 'umask 077
      mkdir ~/actions-runner; cd ~/actions-runner
      curl -fsSL --proto "=https" --proto-redir "=https" --retry 3 "https://github.com/actions/runner/releases/download/$1/actions-runner-osx-arm64-${1#v}.tar.gz" -o runner.tar.gz
      echo "$2  runner.tar.gz" | shasum -a 256 -c -
      tar -xzf runner.tar.gz; rm runner.tar.gz' _ "$version" "${sha#sha256:}"
    token | tart exec -i "$machine" /bin/bash -ec '
      cd ~/actions-runner
      read -r ACTIONS_RUNNER_INPUT_TOKEN
      test -n "$ACTIONS_RUNNER_INPUT_TOKEN"
      export ACTIONS_RUNNER_INPUT_TOKEN
      exec ./config.sh --unattended --url "$1" --name "$2" --labels "$3" --work _work' \
      _ "https://github.com/$repo" "$runner_name" "$label"
  fi
  macos_identity
  if [ "$state" != new ]; then reconcile; fi
  confirm_remote
  save
  mac 'cd ~/actions-runner
    if [ ! -s .service ]; then ./svc.sh install; fi
    plist=$(cat .service)
    name=$(plutil -extract Label raw "$plist")
    launchctl print "gui/$(id -u)/$name" >/dev/null 2>&1 || launchctl bootstrap "gui/$(id -u)" "$plist"'
}

macos_service() {
  unit=$(mac 'cd ~/actions-runner; plutil -extract Label raw "$(cat .service)"')
  [[ "$unit" =~ ^actions\.runner\.[a-zA-Z0-9_.-]+$ ]] || fail 'LaunchAgent inesperado.'
  service=$(mac 'if launchctl print "gui/$(id -u)/$1" | grep -q "state = running"; then echo active; else echo inactive; fi' _ "$unit")
}
macos_logs() { mac 'tail -n 40 "$HOME/Library/Logs/$1/"*.log' _ "$unit"; }
# Manifesto linux/arm64 do actions-runner 2.339.0. O de linux/amd64 está em docker_check_linux.
docker_image=ghcr.io/actions/actions-runner@sha256:07b2e8de9e0a6a879578d0103012b6cea1317f765d92d9e163ab72efc25d9da4

engine() {
  docker --host "unix://$docker_socket" "$@"
}

docker_check() {
  if [ "$host" = linux ]; then docker_check_linux; return; fi
  docker_socket=$HOME/.orbstack/run/docker.sock
  docker_cpus=2
  docker_memory=4
  [ "$(uname -m)" = arm64 ] || fail 'Container requer Apple Silicon.'
  [ "$(engine info --format '{{.OperatingSystem}} {{.Architecture}}')" = 'OrbStack aarch64' ] ||
    fail 'Docker ARM64 do OrbStack indisponível.'
}

docker_find_socket() {
  docker_socket=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/docker.sock
  [ -S "$docker_socket" ] || docker_socket=/var/run/docker.sock
}

docker_check_linux() {
  local info engine_os engine_arch cpus limits
  if [ "$host_arch" = x64 ]; then
    docker_image=ghcr.io/actions/actions-runner@sha256:f785cf777eff0c86b6b5fc77c12879a09f00f89a138ae3dba9a268b2203dac50
  fi
  docker_find_socket
  command -v docker >/dev/null 2>&1 && [ -S "$docker_socket" ] && [ -r "$docker_socket" ] && [ -w "$docker_socket" ] ||
    fail 'Docker ausente, parado ou sem acesso para seu usuário. Use o modo rootless, pois o grupo docker equivale a root.
  Instale o Docker: https://docs.docker.com/engine/install/debian/
  Execute: sudo apt install uidmap docker-ce-rootless-extras
  Execute sem sudo: dockerd-rootless-setuptool.sh install
  Se já estiver instalado: systemctl --user start docker'
  info=$(engine info --format '{{.OSType}} {{.Architecture}} {{.NCPU}} {{.CPUCfsQuota}} {{.MemoryLimit}} {{.PidsLimit}}') ||
    fail "Docker sem resposta em $docker_socket."
  read -r engine_os engine_arch cpus limits <<<"$info"
  [ "$engine_os $engine_arch" = "linux $(uname -m)" ] || fail 'O Docker deve ser Linux e ter a arquitetura do host.'
  [ "$limits" = 'true true true' ] ||
    fail "O Docker não aplica todos os limites (CPU, memória, processos): $limits. No rootless, delegue os cgroups e reinicie o host:
  sudo mkdir -p /etc/systemd/system/user@.service.d
  printf '[Service]\nDelegate=cpu cpuset io memory pids\n' | sudo tee /etc/systemd/system/user@.service.d/delegate.conf"
  docker_cpus=4
  # shortcut: mudar o host para menos de 4 CPUs, ou a partir disso, exige recriar o container.
  if [ "$cpus" -lt 4 ]; then docker_cpus=$cpus; fi
  docker_memory=8
}

docker_install() {
  if [ "$host" = macos ]; then start_orb; fi
  if [ "$host" = linux ]; then
    docker_find_socket
    # Sem linger, a sessão SSH pode começar antes de o Docker rootless subir, e docker_check mandaria instalá-lo.
    if [ "$docker_socket" != /var/run/docker.sock ] || [ ! -w "$docker_socket" ]; then check_linger; fi
  fi
  docker_check
  engine image inspect "$docker_image" >/dev/null 2>&1 || engine pull "$docker_image"
}

# Constrói sem contexto local. O Node interno executa actions, o npm do job vem de setup-node.
docker_build() {
  image_id=$({
    printf 'FROM %s\n' "$docker_image"
    cat <<'DOCKERFILE'
USER root
RUN set -eu; \
    apt-get --error-on=any update; \
    DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends; \
    dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libc6)" ge 2.39-0ubuntu8.13; \
    dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libc-bin)" ge 2.39-0ubuntu8.13; \
    rm -rf /var/lib/apt/lists/* /usr/bin/containerd /usr/bin/containerd-shim-runc-v2 /usr/bin/ctr /usr/bin/runc \
      /usr/bin/docker /usr/bin/docker-init /usr/bin/docker-proxy /usr/bin/dockerd /usr/local/lib/docker/cli-plugins/docker-buildx \
      /home/runner/externals/node24/lib/node_modules/npm /home/runner/externals/node24/bin/npm /home/runner/externals/node24/bin/npx
USER 1001:1001
DOCKERFILE
  } | engine build --quiet --no-cache -)
  [[ "$image_id" =~ ^sha256:[0-9a-f]{64}$ ]] || fail 'Build sem ID de imagem válido.'
}

docker_power() {
  local listing
  docker_check
  listing=$(engine ps -a --no-trunc --filter "name=^/$machine$" --format '{{.ID}}')
  if [ -z "$listing" ]; then power=absent; return; fi
  if [ -z "$instance" ]; then
    instance=$listing
    # O container só liga o runner depois que o inventário é salvo.
    docker_service 2>/dev/null
    [ "$service" != active ] || runner_unlisted
    fail "O container $machine existe, mas não está no inventário. Se já recebia jobs, restaure $file. Se veio de um registro interrompido, remova-o e registre de novo:
  docker --host unix://$docker_socket rm -f $machine"
  fi
  [[ "$listing" =~ ^[0-9a-f]{64}$ && "$listing" = "$instance" ]] || fail 'Container desconhecido ou substituído.'
  if [ "$image_id" = legacy ]; then
    echo "Aviso: $repo ainda usa a imagem original. Confira o guia de migração do container." >&2
  fi
  docker_verify
}

docker_verify() {
  power=$(engine container inspect "$instance" | jq -er --arg base "$docker_image" --arg image "$image_id" --arg name "/$machine" \
    --arg repo "$owner_id/$repo_id" --argjson cpus "$docker_cpus" --argjson memory "$docker_memory" '
    .[0] | select(.Name==$name and
      (if $image=="legacy" then .Config.Image==$base else .Image==$image and .Config.Image==$image end)
      and .Config.User=="1001:1001"
      and .Config.Labels["runnerbay.repo"]==$repo and .Mounts==[]
      and (.NetworkSettings.Networks|keys)==["bridge"]
      and (.HostConfig | .Privileged==false and .NetworkMode=="bridge"
        and .CapDrop==["ALL"] and (.CapAdd|length)==0 and (.Devices|length)==0
        and .SecurityOpt==["no-new-privileges"] and .PidMode=="" and .IpcMode=="private"
        and .NanoCpus==$cpus*1000000000 and .Memory==$memory*1073741824 and .PidsLimit==512
        and .RestartPolicy.Name=="unless-stopped"))
    | if .State.Status=="running" then "running" elif .State.Status=="exited" or .State.Status=="created"
      then "stopped" else error("estado inesperado") end') || docker_refuse
}

docker_refuse() {
  local state hint=''
  state=$(engine container inspect --format '{{.State.Status}}' "$instance" 2>/dev/null) || state=desconhecido
  if [ "$state" = restarting ]; then
    hint=" O runner encerra logo após iniciar. Confira a causa e, se o registro não existe mais, siga a seção \"Registro removido pelo GitHub\" de docs/linux.md:
  docker --host unix://$docker_socket logs --tail 40 $machine"
  fi
  fail "Container em estado ou configuração insegura. Estado: $state.$hint"
}

docker_prepare() {
  if [ "$power" = absent ]; then
    docker_build
    instance=$(engine create --name "$machine" --label "runnerbay.repo=$owner_id/$repo_id" \
      --user 1001:1001 --cap-drop ALL --security-opt no-new-privileges --network bridge --ipc private \
      --env ACTIONS_RUNNER_HOOK_JOB_STARTED=/home/runner/clean.sh \
      --cpus "$docker_cpus" --memory "${docker_memory}g" --pids-limit 512 --log-driver local --restart unless-stopped --entrypoint /bin/bash \
      "$image_id" -ec 'umask 077; until test -f .runnerbay-ready; do sleep 1; done; exec ./run.sh')
    [[ "$instance" =~ ^[0-9a-f]{64}$ ]] || fail 'ID de container inválido.'
    docker_verify
    engine start "$instance" >/dev/null
  elif [ "$power" = stopped ]; then
    docker_start
  fi
  # Repetir o registro também atualiza a limpeza de um container já existente.
  engine exec -i "$instance" /bin/bash -ec 'umask 077; cat > clean.new; chmod 700 clean.new; mv clean.new clean.sh' <<'CLEAN'
#!/bin/bash
set -eu
[[ "$GITHUB_REPOSITORY" =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ ]] || exit 1
name=${GITHUB_REPOSITORY#*/}
[ "$name" != . ] && [ "$name" != .. ] || exit 1
work=/home/runner/_work/$name/$name
cd -P "$work"
[ "$PWD" = "$work" ] || exit 1
# Uma pasta somente leitura, como o cache de módulos do Go, impede o -delete.
/usr/bin/find . -xdev -type d ! -perm -700 -exec /bin/chmod u+rwx {} \;
/usr/bin/find . -xdev -mindepth 1 -delete
CLEAN
}

docker_identity() {
  runner_id=$(engine exec "$instance" jq -er --arg n "$runner_name" --arg url "https://github.com/$repo" \
    'select(.agentName==$n and .gitHubUrl==$url) | .agentId' .runner)
}

docker_register() {
  if [ -z "$saved" ]; then
    token | engine exec -i "$instance" /bin/bash -ec '
      umask 077
      read -r ACTIONS_RUNNER_INPUT_TOKEN
      export ACTIONS_RUNNER_INPUT_TOKEN
      # A imagem manda o log interno para a tela, o que só interessa ao runner em execução.
      unset ACTIONS_RUNNER_PRINT_LOG_TO_STDOUT
      exec ./config.sh --unattended --no-default-labels --url "$1" --name "$2" --labels "$3" --work _work' \
      _ "https://github.com/$repo" "$runner_name" "$label"
  fi
  docker_identity
  reconcile
  confirm_remote
  save
  engine exec "$instance" touch .runnerbay-ready
}

docker_start() {
  confirm_remote
  docker_verify
  engine start "$instance" >/dev/null
}
docker_stop() { engine stop "$instance" >/dev/null; }
docker_logs() { engine logs --tail 40 "$instance"; }
docker_service() {
  unit=$machine
  service=inactive
  if engine exec "$instance" /bin/bash -c '
    test -f .runnerbay-ready || exit 1
    for proc in /proc/[0-9]*/exe; do
      if [ "$proc" -ef /home/runner/bin/Runner.Listener ]; then exit 0; fi
    done
    exit 1'; then service=active; fi
}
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
skill_guide() { cat <<'GUIDE'
# RunnerBay para agentes de IA

Use este guia offline com a CLI instalada no Mac ou em host Linux (Debian 13),
sem sudo. Os comandos de operação podem acessar o GitHub. Substitua
dono/projeto pelo nome completo do repositório privado e ativo. Use somente
código e workflows confiáveis.
Antes de alterar recursos, confira o escopo autorizado e os projetos afetados.
Nunca coloque tokens em argumentos, arquivos de inventário ou relatórios.

## Diagnóstico

- Comece com `runnerbay --help` e `runnerbay status`. Sem argumentos,
  `runnerbay` tenta registrar o origin do clone ou solicita um projeto.
- Confira a conta com `gh auth status` e a permissão para administrar runners.
  Use `runnerbay doctor --os linux --mode vm`, substituindo sistema e modo
  pelos escolhidos. Leia os avisos de ferramentas, arquitetura, RAM e disco.
- Confira o origin e a visibilidade antes do registro. Um inventário vazio
  não garante que a máquina ou o registro remoto esteja ausente.

## Escolha do ambiente e etiqueta do job

Confira o host com `uname -sm`. As etiquetas mudam conforme o host.

Em um Mac:

| Sistema | Modo | Quando usar | runs-on |
| --- | --- | --- | --- |
| linux | vm | Ubuntu no OrbStack, Docker, Compose ou serviços | orbstack |
| linux | container | Linux ARM64 sem Docker interno, na VM do OrbStack | runnerbay-linux-container-arm64 |
| macos | native | Mac ARM64 físico, conta padrão dedicada por projeto | runnerbay-macos-native-arm64 |
| macos | vm | Tart ARM64 experimental, sem Xcode completo na base | runnerbay-macos-arm64 |
| windows | vm | UTM ARM64 experimental, requer ISO compatível | runnerbay-windows-arm64 |

Em host Linux, troque x64 por arm64 se `uname -m` indicar aarch64:

| Sistema | Modo | Quando usar | runs-on |
| --- | --- | --- | --- |
| linux | container | Primeira escolha, sem Docker interno nem root | runnerbay-linux-container-x64 |
| linux | vm | VM do Incus com KVM, para Docker, Compose ou serviços | runnerbay-linux-x64 |
| linux | native | Direto no Debian, conta dedicada por projeto | runnerbay-linux-native-x64 |

Runner macOS exige um Mac como host. Windows ainda não é suportado em host
Linux. A CLI recusa os dois. No host Linux, o usuário do runner não tem sudo
em nenhum modo.

O padrão é Linux em VM nos dois hosts. Tart e UTM exigem Apple Silicon e só
uma dessas VMs RunnerBay pode ficar ativa por vez. Os ambientes persistem
entre jobs.
Para container e native, use somente a etiqueta indicada, sem self-hosted.

Em host Linux, um runner registrado a partir da v0.3.0 recebe também a etiqueta
da tabela seguida do nome da máquina, como runnerbay-linux-container-x64-dev.
A da tabela divide a fila entre as máquinas com o mesmo projeto, modo e
arquitetura. A segunda fixa o job em uma delas. O nome vem de `uname -n` ou de
~/.config/runnerbay/machine e só vale para registros novos. A saída do
`register` lista as etiquetas do runner.

## Preparação e registro

`runnerbay install --os linux --mode vm` prepara o ambiente e pode abrir o
navegador para autenticação. No Mac, também pode instalar dependências. Troque
o par de opções conforme a tabela. O exemplo registra e consulta um runner
Linux em VM.

```bash
runnerbay register dono/projeto --os linux --mode vm
runnerbay status linux dono/projeto --mode vm
```

Para macOS nativo, obtenha o ID com `gh api repos/dono/projeto --jq .id`.
O operador deve reservar a conta padrão rbID sem credenciais pessoais.
Somente com autorização específica para a preparação administrativa, use
`runnerbay install dono/projeto --os macos --mode native`. Depois execute
`runnerbay register dono/projeto --os macos --mode native` se autorizado.

Em host Linux, a CLI não instala Docker nem Incus. Se faltar algo, ela imprime
os comandos com sudo. Não os execute sem autorização específica, inclusive os
de firewall mostrados por `runnerbay doctor --os linux --mode vm`. Prefira o
Docker rootless, pois o grupo docker equivale a root no host. O rootless
precisa de linger. Sem ele, o runner para quando a sessão termina e não volta
após o boot. Em sessão SSH, a CLI recusa o registro e o `auto on` até alguém
autorizado executar o comando com sudo que ela imprime.

O modo native do host Linux também exige autorização específica, pois o
install usa sudo para criar a conta rbID e o serviço runnerbay-ID.service. Não
crie a conta antes. Execute
`runnerbay install dono/projeto --os linux --mode native` e depois
`runnerbay register dono/projeto --os linux --mode native`.

O registro aceita vários projetos e, no Mac, uma lista como
`--os linux,macos` em VM. Confira a contagem final. Uma falha parcial preserva
sucessos anteriores. Repita apenas as operações necessárias, mantendo o modo e
o compartilhamento.

## Compartilhamento

`runnerbay register dono/api dono/web --os linux --mode vm --compartilhar`
cria serviços separados na mesma máquina. Compartilhe apenas entre projetos
do mesmo proprietário e de confiança mútua. Docker dá controle sobre a VM.
Mesmo com filtro de projeto, parar ou reiniciar afeta toda a máquina.
Use `--todos` somente se o pedido abranger todos os projetos pessoais
privados ativos. Essa opção substitui a lista e não vale para native.

## Gerenciamento

Use o sistema logo depois do comando e especifique o modo para evitar
ambiguidade. Sem filtro de projeto a operação pode atingir várias máquinas.
Escolha somente a ação solicitada.

```bash
runnerbay status linux dono/projeto --mode vm
runnerbay logs linux dono/projeto --mode vm
runnerbay start linux dono/projeto --mode vm
runnerbay stop linux dono/projeto --mode vm
runnerbay restart linux dono/projeto --mode vm
```

Em host Linux com o modo container, `runnerbay auto on` instala um serviço que
liga o container quando há job na fila e o para após 10 minutos ocioso, mesmo
que tenha sido ligado manualmente. Consulte com `runnerbay auto status` e
desative com `runnerbay auto off`. Só altere se o pedido incluir isso. Depois
de atualizar a CLI pelo instalador, o serviço ativo só usa a versão nova ao
repetir `runnerbay auto on`.

Confira os outros projetos da máquina. Não force parada ou reinício com job
ativo, serviço inacessível ou estado incerto. Revise dados privados nos logs.

## Outras máquinas

`runnerbay --host NOME COMANDO` executa o comando em outra máquina por SSH.
NOME vem de ~/.ssh/config ou é usuario@maquina. Separe várias por vírgula.

```bash
runnerbay --host dev status
runnerbay --host dev,servidor2 status linux dono/projeto --mode container
```

- Use --host só nas máquinas que o pedido citar. Qualquer comando, inclusive
  `status`, instala ou troca a CLI de lá se ela for diferente da local, e
  reinicia a partida sob demanda ativa. Antes do primeiro uso em uma máquina,
  confira a versão com `ssh NOME .local/bin/runnerbay --version`, que não
  altera nada, e a local com `runnerbay --version`. Se a CLI de lá faltar ou a
  versão divergir, peça autorização para atualizar.
- Inventário, login do GitHub e runners são os da outra máquina. Sem projeto,
  o `register` usa o origin do clone local. `skill` e `--version` não aceitam
  --host.
- Um comando sugerido abaixo de `== NOME ==` vale naquela máquina. Acrescente
  --host NOME para repeti-lo daqui. Não execute os que usam sudo sem
  autorização específica.
- Se o `register` mostrar um código do GitHub, informe ao usuário o código e o
  endereço https://github.com/login/device. O código vale 15 minutos.
- Sem terminal, o ssh não pede senha nem confirma uma máquina nova. Peça ao
  usuário para fazer a primeira conexão e para executar em um terminal o
  install do modo native, que usa sudo.
- A saída é 1 se alguma máquina falhar. Após queda da conexão, a operação pode
  ter ficado pela metade ou continuar lá. Confira com `status` antes de repetir.
- `--ajustar` aceita uma máquina por vez, registra lá e edita o clone local.

## Workflows

O registro comum preserva os workflows. Para registrar e ajustar o clone
atual, confira o origin, `git status --short` e a autorização para ambos.
Use `runnerbay register --os linux --mode vm --ajustar` sem listar projetos,
com Python 3.8+ e o mesmo modo e compartilhamento do registro original.
O ajuste só ocorre após o registro bem-sucedido. Preserva arquivos com
edições locais e ignora seleções complexas, como matrizes e expressões.
Revise `git diff -- .github/workflows`, dependências indiretas, arquitetura
e jobs ignorados. Não publique sem autorização. Nos jobs já ajustados e
publicados, a variável de repositório USE_GITHUB_RUNNER=true volta ao GitHub
para novas execuções. Use false para voltar ao runner local.

## Troca do Mac pelo host Linux

1. Registre o projeto no host Linux. Não copie ~/.config/runnerbay entre hosts.
2. Troque a etiqueta no workflow e ajuste jobs que verificam aarch64 em x64.
   A opção --ajustar mantém jobs que já têm a expressão USE_GITHUB_RUNNER.
3. Rode um job autorizado e confira o runner que o executou.
4. Só então pare o runner antigo no Mac e remova o registro dele no GitHub.

Em ARM64, o modo container usa a mesma etiqueta nos dois hosts. Os dois runners
podem receber o job. O nome no GitHub distingue um do outro. Para usar só o
host Linux, escolha a etiqueta com o nome da máquina.

## Recuperação e verificação

- Em 403 ou 404, confira conta, acesso e proprietário. Diante de mudança de
  visibilidade ou identidade, suspenda novas partidas. Preserve inventário,
  serviços e configurações para investigar. Não force uma substituição.
- No Ubuntu com serviço inativo, confira logs, identidade e ausência de jobs
  antes de repetir o registro original. Para container ou serviço nativo sem
  inventário, investigue a divergência antes de registrar novamente.
- Se a CLI informar que o runner já existe no GitHub, mas não neste host, ele
  pode pertencer a outra máquina. Não o remova sem confirmar com o usuário.
- Repita o status com os mesmos filtros. Confira máquina, serviço, GitHub,
  job e eventuais avisos de ID. Depois de iniciar, espere máquina em execução,
  serviço ativo e runner online. Após parar, confirme a máquina parada.
- Para job em fila, confira host ligado e acordado, disponibilidade, etiqueta
  exata, variável de retorno e versão publicada do workflow. Só dispare um job
  se autorizado. Verifique no GitHub o runner selecionado e o resultado.
  Relate separadamente diagnóstico, registro online e execução real.
GUIDE
}
skill_content() { cat <<'SKILL'
---
name: runnerbay
description: Gerencia runners privados do GitHub Actions com RunnerBay em host Mac ou Linux, local ou em outra máquina por SSH. Use para registrar, diagnosticar ou controlar runners e ajustar runs-on. Use for RunnerBay self-hosted runner setup, troubleshooting and workflow routing on macOS, Linux or Windows, on this machine or on other machines over SSH.
---

Confira se `runnerbay --help` lista o subcomando `skill`. Se a CLI ou o
subcomando estiver indisponível, pare e informe o problema. Versões antigas
podem interpretar `skill` como um pedido de registro.
Depois execute `runnerbay skill` e consulte o guia antes de agir. Se falhar,
pare. Não improvise comandos nem execute `runnerbay` sem argumentos, pois
isso pode registrar um runner.

Confirme o projeto privado, o sistema, o modo e o alcance da operação autorizada.
Execute sem sudo. A preparação administrativa nativa exige autorização específica.
Use `--host` só nas máquinas citadas no pedido, pois qualquer comando com essa
opção, inclusive `status`, pode atualizar a CLI de lá.
Preserve tokens, alterações locais e jobs em execução. Confira o resultado com
`runnerbay status` e diferencie registro online de job concluído.
<!-- runnerbay:sha256=9f33465a817d81b1d27c7b958da145759b74da707518ffa6e524c1f7f4474d5d -->
SKILL
}
adjust_workflows() {
  cd "$(git rev-parse --show-toplevel)"
  python3 -I - "$systems" "$mode" "$host" "$host_arch" <<'PY'
import sys, os, re, subprocess, tempfile
from pathlib import Path

def git(*args):
    return subprocess.check_output(["git", *args])

labels = {
    "linux": ("orbstack", {"ubuntu-latest", "ubuntu-24.04"}),
    "macos": ("runnerbay-macos-arm64", {"macos-latest", "macos-15", "macos-14"}),
    "windows": ("runnerbay-windows-arm64", {"windows-latest", "windows-2025", "windows-2022"}),
}
selected = sys.argv[1].split(",")
mode = sys.argv[2] if len(sys.argv) > 2 else "vm"
host, arch = sys.argv[3:5] or ("macos", "arm64")
if host == "linux":
    labels["linux"] = (f"runnerbay-linux-{arch}", labels["linux"][1])
if mode != "vm":
    if (mode, selected) not in (("native", [host]), ("container", ["linux"])):
        raise SystemExit("Sistema incompatível com o modo selecionado.")
    system = selected[0]
    labels[system] = (f"runnerbay-{system}-{mode}-{arch}", labels[system][1])
    print("Revise scripts e actions externas antes de ativar o runner selecionado.")

def compatible(system, fields, body):
    def uses(tools):
        return any(re.search(rf"\b(?:{tools})\b", line, re.I) for _, _, line in body)

    # O usuário do runner não tem sudo no Linux nem no modo native.
    if (system == "linux" or mode != "vm") and uses("sudo"):
        return False
    if mode == "vm" and system == "linux":
        return True
    if {"container", "services"}.intersection(fields):
        return False
    return mode == "vm" or not uses("docker|podman")


def adjust(text):
    lines = text.splitlines(True)
    rows = [(i, len(line)-len(line.lstrip(" ")), line.strip())
            for i, line in enumerate(lines) if line.strip() and not line.lstrip().startswith("#")]
    starts = [pos for pos, (_, n, s) in enumerate(rows)
              if n == 0 and re.fullmatch(r"jobs:\s*(?:#.*)?", s)]
    if len(starts) != 1 or any(s.startswith(("---", "...")) for _, _, s in rows):
        return text, 0, 1
    jobs = []
    for row in rows[starts[0]+1:]:
        if not row[1]:
            break
        jobs.append(row)
    if not jobs:
        return text, 0, 0
    depth = min(n for _, n, _ in jobs)
    boundaries = [i for i, (_, n, _) in enumerate(jobs) if n == depth] + [len(jobs)]
    changed = skipped = 0
    for start, end in zip(boundaries, boundaries[1:]):
        body = jobs[start+1:end]
        if not body or not re.fullmatch(r"[A-Za-z_][\w-]*:\s*(?:#.*)?", jobs[start][2]):
            skipped += 1
            continue
        indent = min(n for _, n, _ in body)
        fields = {}
        for pos, (i, n, s) in enumerate(body):
            if n != indent:
                continue
            key = re.match(r"^([\w-]+)\s*:", s)
            if not key or key[1] in fields:
                break
            fields[key[1]] = (i, pos)
        else:
            if "runs-on" in fields and not {"strategy", "uses"}.intersection(fields):
                i, pos = fields["runs-on"]
                hit = re.fullmatch(r"""( +runs-on\s*:\s*)(['"]?)([\w.-]+)\2([ \t]*(?:#.*)?(?:\r?\n)?)""", lines[i])
                if hit and (pos+1 == len(body) or body[pos+1][1] == indent):
                    system = next((os for os in selected if hit[3] in labels[os][1]), None)
                    if system and compatible(system, fields, body):
                        expr = "${{ vars.USE_GITHUB_RUNNER == 'true' && '" + hit[3] + "' || '" + labels[system][0] + "' }}"
                        lines[i] = hit[1] + expr + hit[4]
                        changed += 1
                        continue
        skipped += 1
    return "".join(lines), changed, skipped

total = 0
for raw in git("ls-files", "-z", "--", ".github/workflows/").split(b"\0"):
    if not raw:
        continue
    p = Path(os.fsdecode(raw))
    if p.parent != Path(".github/workflows") or p.suffix not in (".yml", ".yaml"):
        continue
    if p.is_symlink() or not p.is_file() or any(d.is_symlink() for d in p.parents):
        continue
    if git("status", "--porcelain", "--", str(p)) or git("ls-files", "-v", "--", str(p))[:2] != b"H ":
        print("Preservado (alterações locais):", p)
        continue
    before = p.read_bytes()
    if before != git("show", "HEAD:" + str(p)):
        print("Preservado (diferença no conteúdo local):", p)
        continue
    updated, count, skipped = adjust(before.decode("utf-8"))
    if skipped:
        print(f"{p}: {skipped} seleção(ões) de runner mantida(s). Confira matrizes e outros sistemas.")
    if count:
        with tempfile.NamedTemporaryFile(dir=p.parent, delete=False) as fp:
            temp = Path(fp.name)
            fp.write(updated.encode("utf-8"))
        try:
            temp.chmod(p.stat().st_mode & 0o777)
            if p.read_bytes() != before:
                raise SystemExit(f"Arquivo modificado durante a operação: {p}")
            os.replace(temp, p)
        finally:
            if temp.exists():
                temp.unlink()
        print(f"{p}: {count} job(s) ajustado(s)")
        total += count
if total:
    print("Confira git diff -- .github/workflows, faça commit e push para ativar.")
    print("Para usar o GitHub novamente, defina USE_GITHUB_RUNNER=true nas variáveis do repositório.")
else:
    print("Nenhum job compatível para ajustar. Os arquivos foram preservados.")
PY
}
readonly RUNNERBAY_VERSION=0.3.2
main "$@"
