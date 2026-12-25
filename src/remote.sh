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
