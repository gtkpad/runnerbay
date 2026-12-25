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
    # O navegador aberto pelo gh herdaria o descritor do flock e manteria o bloqueio.
    gh auth login --hostname github.com --web --git-protocol https 9>&-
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
