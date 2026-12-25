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
