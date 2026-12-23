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
