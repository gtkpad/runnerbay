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
