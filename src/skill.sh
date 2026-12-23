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
      [ "$(uname -s)" = Darwin ] && [ "$(id -u)" != 0 ] || fail 'Execute no Mac sem sudo.' ;;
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
