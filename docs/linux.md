# Host Linux

A CLI roda em Debian 13, x64 ou ARM64, com os modos `container`, `vm` e `native`. Consulte a [evidência por modo](#validação) antes de adotar. Para controlar este host a partir de outra máquina, siga o guia de [outras máquinas](remote.md).

O host Linux só oferece runners Linux. Runner macOS exige um Mac como host, por [licença da Apple](https://www.apple.com/legal/sla/). Runner Windows ainda não é suportado em host Linux.

## Escolha do modo

Comece por `container`. Use `vm` se o job precisar de Docker, `services:`, `container:` ou root. Use `native` só se o job precisar executar direto no Debian.

| Modo | Onde o job roda | Limites | O que falta ao job |
| --- | --- | --- | --- |
| `container` | Container Ubuntu 24.04 no Docker do host | Até 4 CPUs ([ajustável](container.md#limite-de-cpus)), 8 GiB e 512 processos | Docker e root |
| `vm` (padrão) | VM Ubuntu 24.04 do Incus com KVM, com Docker, Compose e Buildx | Até 4 CPUs, 8 GiB e disco de 64 GiB | `sudo` |
| `native` | Debian do host, em conta dedicada e serviço systemd | Nenhum além dos do host | Docker e root |

O usuário do runner não tem `sudo` em nenhum modo. Na VM, o job obtém root por meio de containers. Para instalar um pacote na VM, use `incus exec MÁQUINA -- apt-get install PACOTE` no host.

## Etiquetas e nomes

`ID` é o número do repositório, `DONO` é o número do proprietário e `MAQUINA` é o [nome da máquina](remote.md#nome-da-máquina). Troque `x64` por `arm64` em host ARM64.

| Modo | Etiqueta geral | Nome no GitHub | Recurso no host |
| --- | --- | --- | --- |
| `container` | `runnerbay-linux-container-x64` | `runnerbay-linux-container-x64-ID-MAQUINA` | Container `runnerbay-linux-container-x64-ID` |
| `vm` | `runnerbay-linux-x64` | `runnerbay-linux-x64-ID-MAQUINA` | VM `runnerbay-linux-x64-ID` ou `runnerbay-linux-user-DONO`, se compartilhada |
| `native` | `runnerbay-linux-native-x64` | `runnerbay-linux-native-x64-ID-MAQUINA` | Conta `rbID` e serviço `runnerbay-ID.service` |

Use a etiqueta geral em `runs-on`. Cada runner novo recebe também a etiqueta geral seguida de `-MAQUINA`, que serve para [fixar um job em uma máquina](remote.md#divida-a-fila-entre-duas-máquinas). Somente os runners em `vm` recebem as etiquetas padrão do GitHub, como `self-hosted`.

### Registros anteriores à v0.3.0

Eles continuam funcionando com o nome sem `-MAQUINA` e só com a etiqueta geral. Repetir o `register` não muda isso. Para ganhar a segunda etiqueta, o runner precisa ser removido no GitHub e registrado do zero. Em `container`, siga os passos de [descarte](#registro-removido-pelo-github), que apagam os caches. Em `vm` e `native`, seria preciso também recriar a VM ou a conta dedicada. Dividir a fila não exige isso.

## Preparação no Debian 13

Instale as ferramentas, autentique o GitHub CLI e siga a [instalação da CLI](../README.md#instalação). O RunnerBay não instala pacotes no host Linux, exceto as dependências do modo `native`.

Se o Debian foi instalado com senha de root, seu usuário ainda não pode usar o `sudo`. Nesse caso, entre com `su -`, execute `apt install sudo` e `adduser USUARIO sudo` e abra uma nova sessão.

```bash
sudo apt update
sudo apt install curl git gh jq python3
gh auth login
```

### Docker rootless para o modo container

1. Configure o repositório `apt` do Docker conforme o [guia oficial para Debian](https://docs.docker.com/engine/install/debian/#install-using-the-repository).
2. Instale os pacotes.

   ```bash
   sudo apt install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-ce-rootless-extras uidmap
   ```

3. Desative o Docker de sistema. **Pule esta etapa se outros serviços do host dependerem dele**, pois os containers param.

   ```bash
   sudo systemctl disable --now docker.service docker.socket
   sudo rm -f /var/run/docker.sock
   ```

4. Ative o [modo rootless](https://docs.docker.com/engine/security/rootless/) em uma sessão aberta com seu usuário, por SSH ou login. O instalador não detecta o systemd em uma sessão aberta com `sudo su`.

   ```bash
   dockerd-rootless-setuptool.sh install
   sudo loginctl enable-linger "$USER"
   ```

5. Confira o ambiente e registre o projeto.

   ```bash
   runnerbay install --os linux --mode container
   runnerbay doctor --os linux --mode container
   runnerbay register dono/projeto --os linux --mode container
   ```

O linger mantém o Docker ativo sem sessão aberta. Sem ele, o runner para quando a sessão termina e não volta após reiniciar o host. Em uma sessão SSH, a CLI recusa `install`, `register` e `auto on` até o linger ser ativado. Fora do SSH, apenas avisa.

A CLI recusa um Docker que não aplique limites de CPU, memória e processos. Nesse caso, [delegue os cgroups](https://docs.docker.com/engine/security/rootless/tips/#limiting-resources) e reinicie o host.

```bash
sudo mkdir -p /etc/systemd/system/user@.service.d
printf '[Service]\nDelegate=cpu cpuset io memory pids\n' | sudo tee /etc/systemd/system/user@.service.d/delegate.conf
```

O socket rootless tem preferência. Sem ele, a CLI usa `/var/run/docker.sock` se seu usuário tiver acesso. **O grupo `docker` [equivale a root](https://docs.docker.com/engine/install/linux-postinstall/) no host.**

### Incus para o modo vm

1. Confira se `/dev/kvm` existe. Se faltar, ative a virtualização no firmware e carregue `kvm_intel` ou `kvm_amd` com `sudo modprobe`.
2. Instale o [Incus do Debian](https://linuxcontainers.org/incus/docs/main/installing/) e entre no grupo `incus`.

   ```bash
   sudo apt install incus
   sudo usermod -aG incus "$USER"
   ```

3. Saia da sessão e entre de novo. O primeiro acesso cria um projeto restrito e uma rede só para seu usuário. Não é preciso executar `incus admin init`.
4. Confira o ambiente, aplique as [regras de firewall](#firewall-das-vms) se necessário e registre o projeto.

   ```bash
   runnerbay doctor --os linux --mode vm
   runnerbay register dono/projeto --os linux --mode vm
   ```

Use o grupo `incus`. O grupo `incus-admin` dá controle total do Incus e equivale a root no host.

### Firewall das VMs

As regras são necessárias se o host tiver UFW ativo ou Docker de sistema. O `doctor` do modo `vm` imprime os comandos com a rede e a interface de saída do host. O exemplo usa a rede `incusbr-1000` e a saída `eth0`.

```text
O firewall do host pode bloquear a rede das VMs. Com UFW ativo, execute:
  sudo ufw allow in on incusbr-1000 to any port 67 proto udp
  sudo ufw allow in on incusbr-1000 to any port 53
  sudo ufw route allow in on incusbr-1000 out on eth0 from 10.64.12.0/24
O Docker de sistema põe FORWARD em DROP. Com ele no host, execute também:
  sudo iptables -I DOCKER-USER -i incusbr-1000 -o eth0 -j ACCEPT
  sudo iptables -I DOCKER-USER -i eth0 -o incusbr-1000 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
```

As duas primeiras liberam DHCP e DNS no host. As demais limitam o encaminhamento à interface de saída. Os exemplos do [guia do Incus](https://linuxcontainers.org/incus/docs/main/howto/network_bridge_firewalld/) omitem essa interface, o que também abriria para a VM as redes de containers do host.

Se houver mais de uma rota padrão, a CLI imprime `INTERFACE` e lista as opções. Escolha a interface de saída antes de executar. As regras do UFW persistem. As de `iptables` somem ao reiniciar o host e precisam de um mecanismo de persistência.

### Execução direta no host

O modo `native` exige systemd e um operador com `sudo`. Prepare um projeto por vez e revise a origem da CLI antes de autorizar.

```bash
runnerbay doctor --os linux --mode native
runnerbay install dono/projeto --os linux --mode native
runnerbay register dono/projeto --os linux --mode native
```

O `install` cria a conta `rbID` e grava controles do root em `/var/lib/runnerbay/ID`, o serviço em `/etc/systemd/system/runnerbay-ID.service` e a regra em `/etc/sudoers.d/runnerbay-ID`. Também instala com `apt-get` as dependências ausentes do runner. Uma falha no meio desfaz a conta e os arquivos, mas mantém os pacotes. A regra autoriza só o operador que fez a instalação a configurar, consultar e controlar esse serviço. O log fica em `data/service.log`.

## Isolamento e riscos

Use apenas repositórios privados com código revisado. Os três ambientes persistem entre jobs.

- **Container** — Usa o kernel do host. Uma falha do kernel explorada por um job atinge o host. O job roda com UID 1001, sem capacidades, elevação, volumes ou socket Docker.
- **VM** — Tem kernel próprio e é o modo mais isolado. O job controla o Docker da VM e, por ele, a VM inteira. Compartilhe a VM só entre projetos de confiança.
- **Native** — Usa o kernel, a rede e os arquivos legíveis do host. O serviço não vê `/home` e não eleva privilégios. Grava em `/var/lib/runnerbay/ID/data`, em um `/tmp` próprio e no `/dev/shm`, que é compartilhado com o host.

Em todos os modos, o job alcança a internet e a rede local do host pela interface de saída. As regras de firewall acima não bloqueiam a rede local. Na VM, o job alcança também as portas que o próprio host abre na rede, como a do SSH. No modo `native`, alcança ainda os serviços em `localhost`.

## Partida sob demanda

Disponível só em host Linux e no modo `container`. Um serviço systemd do seu usuário liga o container quando há job na fila com alguma das etiquetas dele. A consulta ocorre a cada 15 segundos.

O serviço exige a CLI em `~/.local/bin/runnerbay` e o login salvo por `gh auth login`. Ele não usa `GH_TOKEN` nem `GITHUB_TOKEN` da sua sessão. Depois de atualizar a CLI neste host, repita `runnerbay auto on`, pois o serviço em execução continua na versão anterior. A atualização feita por [`--host`](remote.md#atualização-automática-da-cli) já reinicia o serviço.

| Comando | Efeito |
| --- | --- |
| `runnerbay auto on` | Instala e ativa o serviço |
| `runnerbay auto status` | Mostra o estado e as últimas linhas do log |
| `runnerbay auto off` | Desativa o serviço. Containers parados continuam parados |

O serviço para o container após 10 minutos ocioso, **inclusive um container ligado manualmente**. Ele também religa cada container a cada 7 dias, porque o GitHub [remove o registro](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/remove-runners) de um runner sem conexão por mais de 14 dias. Na primeira ativação, cada container parado liga uma vez. Mantenha o linger ativo para o serviço funcionar sem sessão aberta.

Se uma consulta ou partida falhar, só aquele projeto espera 5 minutos. Um job atribuído na fração de segundo entre a última verificação e a parada pode falhar. Nesse caso, execute-o de novo.

As consultas usam o [limite por hora](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api) da sua conta no GitHub. Com o container parado e um run ativo no repositório, são até 960 por hora, mais 240 por run ativo ou em espera adicional. Respostas sem mudança não contam. Um run à espera de aprovação de ambiente não é consultado.

## Recuperação após reiniciar o host

| Modo | O que religa o runner | Requisito |
| --- | --- | --- |
| `container` | Docker, pela política `unless-stopped` | Linger ativo no modo rootless |
| `vm` | Incus, que restaura o último estado, e o systemd da VM | Regras de `iptables` persistentes, se usadas |
| `native` | systemd, pelo serviço habilitado | Nenhum |

Um runner parado com `runnerbay stop` continua parado, exceto com a [partida sob demanda](#partida-sob-demanda) ativa, que o religa quando há job na fila. Confira o resultado com `runnerbay status` e ligue o que faltar com `runnerbay start linux dono/projeto`, com o `--mode` escolhido.

## Registro removido pelo GitHub

O GitHub remove um runner sem conexão por mais de 14 dias, e a CLI passa a informar `Registro órfão ou divergente`. No modo `vm`, repita `runnerbay register dono/projeto --os linux --mode vm`. A VM é mantida. Se ela for compartilhada, repita o `register` de cada projeto com `--compartilhar`.

Nos outros modos, descarte a instalação local e registre de novo. O mesmo procedimento vale para um registro interrompido antes de salvar o inventário ou para uma entrada que se perdeu. Nesses casos, remova antes o runner em Settings → Actions → Runners, se ele aparecer lá e não for de outra máquina.

1. Tire a entrada do projeto de `~/.config/runnerbay`, se existir: `linux-container-ID.json` ou `linux-native-ID.json`.
2. Remova o que o modo criou. Em `container`, os caches do projeto são perdidos.

   ```bash
   # container, com a imagem local criada para ele
   image=$(docker inspect --format '{{.Image}}' runnerbay-linux-container-x64-ID)
   docker rm -f runnerbay-linux-container-x64-ID
   docker rmi "$image"
   # native
   sudo systemctl disable --now runnerbay-ID.service
   sudo rm -r /var/lib/runnerbay/ID/data/runner
   ```

3. Execute `runnerbay register dono/projeto --os linux` com o mesmo `--mode`.

Em host ARM64, troque `x64` por `arm64`. No Mac, o container se chama `runnerbay-linux-container-ID`, e os comandos começam por `docker --context orbstack`.

## Migração do Mac para o Linux

Os dois runners podem coexistir. Mantenha o antigo até o novo concluir um job.

1. Registre o projeto no host Linux com o modo escolhido. Não copie `~/.config/runnerbay`. O inventário pertence a cada host e aponta para recursos que não existem no outro.
2. Troque a etiqueta no workflow e publique a mudança. A opção `--ajustar` só altera jobs com `ubuntu-latest` ou `ubuntu-24.04`. Nos já ajustados, edite a expressão.

   ```yaml
   # Antes
   runs-on: ${{ vars.USE_GITHUB_RUNNER == 'true' && 'ubuntu-latest' || 'orbstack' }}
   # Depois
   runs-on: ${{ vars.USE_GITHUB_RUNNER == 'true' && 'ubuntu-latest' || 'runnerbay-linux-container-x64' }}
   ```

3. Em host x64, ajuste jobs que verificam `aarch64` ou baixam binários ARM64.
4. Rode um job e confira no GitHub o nome do runner que o executou.
5. Só então desligue o runner antigo no Mac, por exemplo com `runnerbay stop linux dono/projeto --mode vm`. Em máquina compartilhada, a parada afeta os outros projetos. Depois, [remova o registro antigo](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/remove-runners) no GitHub.

**Em host ARM64, o modo `container` usa a mesma etiqueta do Mac**, `runnerbay-linux-container-arm64`. O workflow não muda, mas qualquer um dos dois runners pode receber o job. Para testar só o host Linux, use a etiqueta com o [nome da máquina](remote.md#nome-da-máquina) ou pare o runner do Mac.

Se o runner novo falhar, volte temporariamente ao GitHub com `gh variable set USE_GITHUB_RUNNER --body true`. A variável só afeta jobs com a expressão acima.

## Limitações conhecidas

- `actions/setup-python` [não oferece versões](https://github.com/actions/python-versions/blob/main/versions-manifest.json) para Debian 13 e falha no modo `native`. Use [`uv`](https://docs.astral.sh/uv/guides/integration/github/). Os modos `container` e `vm` usam Ubuntu 24.04.
- A CLI exige 4 GiB de RAM visíveis ao sistema. Uma máquina com exatos 4 GiB é recusada, pois o kernel reserva uma parte.
- No container, os programas enxergam todas as CPUs do host, mas usam no máximo 4, ou o [limite que você definir](container.md#limite-de-cpus). Testes que abrem um processo por CPU ficam lentos. Fixe o paralelismo no job, como `PYTEST_XDIST_AUTO_NUM_WORKERS=4` para o `pytest -n auto`.
- Se o host ficar com menos CPUs que o limite do container, `start`, `restart` e a partida sob demanda falham com `range of CPUs is from 0.01 to N.00`. [Reduza o limite](container.md#limite-de-cpus).
- Raramente, uma VM trava ao desligar. O `stop` desiste após 2 minutos e mostra o comando para forçar a parada.
- A checagem exige 8 GiB livres, mas o disco da VM pode crescer até 64 GiB. Reserve espaço para imagens e builds.

## Validação

Em 23 e 24/12/2026, um servidor Debian 13 x64 executou jobs reais de repositórios privados do GitHub, com o Actions Runner 2.339.

| Modo | Ambiente | Confirmado com jobs reais |
| --- | --- | --- |
| `container` | Docker rootless | Limites de CPU, memória e processos, isolamento do host, Node.js, Python e `uv`, workspace limpo entre jobs, atualização de um container já existente e, em uma VM Debian 13 descartável, volta de um container que estava ligado durante o reinício |
| Partida sob demanda | Docker rootless | Serviço permanente do `auto on`, início do job entre 23 e 47 segundos com o container parado, parada após 10 minutos ocioso e nova partida, inclusive após dois reinícios do servidor |
| `vm` | Incus 6.0 com KVM | Docker, Compose, Buildx, `services:`, `container:`, Node.js, Python, atualização de uma VM já existente, volta após dois reinícios do servidor e recuperação do inventário perdido e do runner removido pelo GitHub |
| `native` | systemd em uma VM Debian 13 descartável | `actions/checkout`, Node.js, `uv`, isolamento do host e volta após reiniciar a VM |

Nos três modos, a parada foi recusada durante um job, um job na fila rodou após o `start` e o registro repetido manteve o mesmo runner. Com a VM parada, o job da fila começou em cerca de 1 minuto. A criação da VM levou cerca de 3 minutos.

O mesmo projeto rodou em duas máquinas ao mesmo tempo. Consulte a [validação do `--host`](remote.md#validação).

Um dos reinícios do servidor ocorreu sem desligamento ordenado. Um host ARM64 real não foi verificado.
