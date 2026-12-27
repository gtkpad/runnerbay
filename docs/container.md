# Linux em container

Para jobs simples de linha de comando. Os comandos são iguais nos dois hosts.

| | Mac Apple Silicon | Host Linux x64 ou ARM64 |
| --- | --- | --- |
| Docker | OrbStack, já iniciado, na VM Linux compartilhada | [Docker do host](linux.md#docker-rootless-para-o-modo-container), de preferência rootless |
| Limites | 2 CPUs ([ajustável](#limite-de-cpus)), 4 GiB e 512 processos | Até 4 CPUs ([ajustável](#limite-de-cpus)), 8 GiB e 512 processos |
| Etiqueta | `runnerbay-linux-container-arm64` | `runnerbay-linux-container-x64` ou `-arm64` |
| Jobs reais | [Validados](#validação-em-apple-silicon) | [Validados em x64](linux.md#validação) |

O RunnerBay escolhe o socket local, independentemente do contexto Docker ativo.

```bash
runnerbay install --os linux --mode container
runnerbay doctor --os linux --mode container
runnerbay register dono/projeto --os linux --mode container
runnerbay status linux dono/projeto --mode container
runnerbay logs linux dono/projeto --mode container
runnerbay stop linux dono/projeto --mode container
runnerbay start linux dono/projeto --mode container
```

A [imagem oficial do runner](https://github.com/actions/runner/pkgs/container/actions-runner) é mínima. Instale ferramentas do projeto sem depender de root. Encaminhe Docker Actions, Compose, builds de imagens, `services:` e `container:` ao runner do modo `vm`.

Os manifestos ARM64 e x64 da versão 2.339.0 estão fixados por digest no provedor. Cada projeto recebe um container persistente com UID/GID 1001, sem capacidades adicionais, com elevação bloqueada, sem volumes ou socket Docker. A rede bridge permite tráfego de saída e pode alcançar serviços da rede local.

O container aguarda a confirmação do registro antes de executar o listener. A política `unless-stopped` respeita a parada manual. Antes de cada job o hook limpa o workspace padrão do projeto, inclusive pastas somente leitura. Outros diretórios, caches e as credenciais do runner persistem na camada gravável. A imagem inicial fixada não congela as atualizações automáticas do agente.

O limite de memória não inclui swap. Se o host tiver swap, o container pode usar uma quantidade adicional igual ao limite. O log do container tem rotação e guarda até 100 MB. Containers criados antes da v0.2.0 mantêm o log sem rotação até serem recriados.

Não remova nem recrie o container para atualizar a CLI. Se o ID, digest ou configuração divergir, confira o inventário e o registro remoto. Em caso de falha antes de salvar o inventário, a CLI recusa adotar automaticamente um container de mesmo nome e mostra o comando para removê-lo.

## Limite de CPUs

Para mudar o limite de um projeto, use o nome do container mostrado por `runnerbay status`. O comando vale na hora, inclusive com job em andamento, e mantém o registro e os caches.

```bash
docker update --cpus 8 runnerbay-linux-container-x64-ID
```

No Mac, o container se chama `runnerbay-linux-container-ID`, e o comando começa por `docker --context orbstack`.

O Docker recusa um valor acima do total de CPUs do host. No Mac, o total é o da VM do OrbStack. Um container recriado volta ao padrão. Memória e processos continuam fixos. A CLI recusa o container se eles mudarem ou se não houver limite de CPUs.

Se o job fixa o número de processos, aumente-o também. Para que ele acompanhe o limite, leia o valor no mesmo passo (`run`) dos testes:

```bash
if read -r quota period 2>/dev/null < /sys/fs/cgroup/cpu.max && [ "$quota" != max ]; then
  export PYTEST_XDIST_AUTO_NUM_WORKERS=$((quota / period))
fi
```

Fora do container, como no `ubuntu-latest`, o trecho não muda nada.

Os projetos dividem as CPUs do host. Um limite maior em um deles pode deixar os outros mais lentos.

## Validação em Apple Silicon

Em 15/12/2026, a revisão `3671680` executou três jobs manuais em um repositório privado com macOS 27.0.1 ARM64, OrbStack 2.2.5 e Actions Runner 2.339.0. O workflow usou `permissions: {}`, uma única etiqueta e comandos Bash sem actions externas.

| Execução | Operação | Resultado |
| --- | --- | --- |
| 1 | Registro inicial e tentativa de parada com job ocupado | Parada recusada. Job concluído com sucesso. |
| 2 | Novo registro e `restart` | Mesmo ID, sem duplicação. Job concluído com sucesso. |
| 3 | `stop`, confirmação offline e `start` | Mesmo ID. Job concluído com sucesso. |

Cada job exigiu que o marcador do job anterior estivesse ausente e criou um novo marcador no checkout. O primeiro marcador foi confirmado no disco entre execuções. O runner operou como UID e GID 1001, com capacidades efetivas zeradas, `NoNewPrivs=1`, sem socket Docker e sem elevação via sudo. Os limites observados nos cgroups coincidiram com os configurados.

O registro inicial levou 18,5 s com a imagem já disponível. Uma amostra em repouso indicou 58,62 MiB no `docker stats`. Esses valores excluem o custo total da VM compartilhada. Um quarto job foi concluído em paralelo com o runner macOS nativo. Uma [rodada posterior](architecture.md#recuperação-após-a-atualização) verificou a recuperação do Docker durante o reinício do OrbStack.

## Imagem local e migração

Em novos registros, a CLI envia apenas o Dockerfile ao Docker. A construção usa o manifesto oficial fixado, baixa as atualizações assinadas de todos os pacotes do Ubuntu e exige `libc6` e `libc-bin` em `2.39-0ubuntu8.13` ou mais recente. A imagem final mantém o Node interno para as actions e remove o npm interno e ferramentas Docker sem uso. Para usar npm no projeto, configure Node com `actions/setup-node`. O build requer acesso aos repositórios do Ubuntu. Um erro impede criar o container.

A CLI grava o ID da imagem produzida e o ID do container no inventário. Ao repetir o registro, reutiliza a instância verificada. A imagem inicial pode mudar entre builds por causa das atualizações do Ubuntu. As atualizações automáticas do runner também podem modificar o conteúdo do container.

Registros anteriores sem ID de imagem continuam reconhecidos pelo digest original e exibem aviso. Atualizar a CLI não modifica o ambiente existente. Para migrar, suspenda disparos, confirme que não há jobs, pare o runner e preserve os dados necessários. Remova o registro antigo no GitHub, arquive o inventário correspondente fora do diretório ativo e retire o container antigo de circulação antes de registrar novamente. Só faça isso após conferir os IDs. Trate qualquer cópia do container como material sensível. O novo registro recebe outro ID.

## Auditoria da imagem

Em 23/12/2026, o Trivy 0.77.0, com a base do mesmo dia, examinou nove alvos da imagem x64 construída pela CLI em um servidor Debian 13. A primeira versão tinha duas ocorrências altas da mesma falha, CVE-2026-150246, em `login` e `passwd`. A construção passou a atualizar todos os pacotes do Ubuntu, e a nova varredura não encontrou ocorrência alta ou crítica. Containers já criados mantêm a imagem antiga até serem recriados.

As auditorias abaixo cobrem a imagem ARM64, construída antes dessa mudança.

Em 15/12/2026, o Trivy 0.76.2 verificou o manifesto Linux ARM64 fixado no provedor. A base de vulnerabilidades de 13/12 apontou 40 ocorrências altas, correspondentes a 32 identificadores distintos, e nenhuma crítica. Foram 22 em componentes Node.js, 16 em binários Go de ferramentas de container e duas no Ubuntu. Duas ocorrências não tinham versão corrigida indicada.

O resultado identifica componentes presentes. A análise não determinou quais falhas podem ser acionadas por um job. O bloqueio do socket Docker e da elevação de privilégios limita o acesso ao hospedeiro. A imagem continua exigindo código confiável. Na atualização do runner, confira novamente o manifesto ARM64, repita a varredura e valide o novo digest em um projeto de teste antes da adoção. Não substitua o digest de uma instalação existente sem planejar a transição do registro.

A imagem local construída pela CLI em 15/12/2026, ID `sha256:d6173930702bd4bef8c11deff092e89db88100f18e5eac2bb449ec73b592c0d8`, foi analisada separadamente pelo Trivy. Com a base de 15/12, foram nove alvos examinados, sem ocorrência alta ou crítica nesse recorte. O resultado vale para essa imagem e base de dados. A imagem original continua com os achados acima. O job real verificou a ausência das ferramentas removidas e executou Python, TypeScript e .NET. O mesmo workflow passou após o reinício do OrbStack e o registro repetido preservou o ID da instância.

Para verificar uma instalação no Mac, substitua `ID` pelo ID numérico do repositório e confira se a imagem corresponde ao registro local.

```bash
image=$(docker --context orbstack inspect runnerbay-linux-container-ID --format '{{.Image}}')
DOCKER_HOST="unix://$HOME/.orbstack/run/docker.sock" trivy image --image-src docker --scanners vuln --severity HIGH,CRITICAL --exit-code 1 "$image"
```

No host Linux com Docker rootless, use o socket do usuário. Troque `x64` por `arm64` em host ARM64.

```bash
export DOCKER_HOST="unix://$XDG_RUNTIME_DIR/docker.sock"
image=$(docker inspect runnerbay-linux-container-x64-ID --format '{{.Image}}')
trivy image --image-src docker --scanners vuln --severity HIGH,CRITICAL --exit-code 1 "$image"
```
