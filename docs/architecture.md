# Arquitetura do RunnerBay

O build valida `VERSION` e incorpora o valor exibido por `runnerbay --version`. O [workflow de publicação](releases.md) testa e distribui os artefatos do mesmo commit.

`bash build.sh` concatena os módulos Bash na ordem definida pelo build, incorpora `src/workflows.py` em um heredoc e atualiza o SHA-256 de `install.sh`. Distribua o instalador e `runnerbay.sh` da mesma revisão. O build prepara os arquivos em um diretório temporário, verifica a sintaxe e substitui cada arquivo por rename. Uma sessão já iniciada continua lendo a versão anterior. Uma interrupção entre as duas trocas pode deixar versões diferentes. O hash detecta truncamento e mistura de versões. A confiança no instalador depende da origem escolhida. `bash tests/smoke.sh` recompila em um diretório temporário e compara os dois arquivos byte a byte.

- `cli.sh` interpreta a sintaxe antiga e nova e separa consultas de comandos com efeitos.
- `remote.sh` trata `--host`. Confere a sintaxe nesta máquina e executa a CLI inteira na outra, pelo `ssh` do sistema. Só um conjunto fechado de caracteres chega ao shell de lá, e a URL de um projeto é reduzida a `dono/nome` antes. Uma única conexão compara o SHA-256 da CLI remota e executa o comando. Se a CLI faltar ou for diferente, outra conexão envia a cópia local, confere o SHA-256 e a sintaxe, faz a troca por rename, e o comando é repetido. Só `--ajustar` age também no clone local, depois do registro. O [guia de outras máquinas](remote.md) descreve o uso.
- `github.sh` resolve URLs, exige projeto privado ativo, lista runners com paginação e confere nome, etiquetas, ID, estado e ocupação. A CLI usa `gh`. Só o token temporário segue por stdin para o configurador. Cada serviço mantém as credenciais próprias do runner no ambiente de execução.
- `inventory.sh` calcula identidades e grava um JSON por sistema, modo e ID em `~/.config/runnerbay`. Diretório 0700, entradas 0600, substituição por rename e exclusão mútua com `shlock` no Mac e `flock` no Linux. O bloqueio do `flock` termina com o processo e o arquivo `lock` permanece. O inventário contém projeto, IDs, máquina, sistema, modo, compartilhamento e, nos registros novos em host Linux, o nome do runner. Não contém tokens.
- `auto.sh` mantém a partida sob demanda do modo `container` em host Linux. Usa os mesmos `start` e `stop` da CLI.
- `runners.sh` coordena capacidade, registro, consulta e operações por máquina. `src/providers` encapsula OrbStack, Incus, Docker, launchd, systemd, Tart e UTM. Uma falha por projeto ou plataforma produz saída não zero e preserva sucessos anteriores.
- `workflows.py` só roda com `--ajustar` após sucesso de todos os registros. Usa um subconjunto conservador de YAML, exige arquivo limpo igual ao HEAD, evita links e preserva comentários e quebras. Revise o diff.

## Host e provedores

`detect_host` em `cli.sh` identifica o sistema e a arquitetura do host. `resolve_provider` em `inventory.sh` escolhe o provedor pela combinação de host, modo e sistema do runner. As demais combinações são recusadas.

| Host | Modo | Sistema | Provedor |
| --- | --- | --- | --- |
| macOS | `vm` | Linux | `linux.sh` sobre `orbstack.sh` |
| macOS | `vm` | macOS, Windows | `tart.sh`, `utm.sh` |
| macOS | `container` | Linux | `docker.sh`, no Docker do OrbStack |
| macOS | `native` | macOS | `native.sh`, com launchd |
| Linux | `vm` | Linux | `linux.sh` sobre `incus.sh` |
| Linux | `container` | Linux | `docker.sh`, no Docker do host |
| Linux | `native` | Linux | `systemd.sh` |

`linux.sh` prepara o Ubuntu, registra o runner e controla o serviço da mesma forma nos dois hosts. `orbstack.sh` e `incus.sh` são o transporte. Cada um implementa `install`, `check`, `list`, `exec`, `create`, `owner`, `ready`, `start` e `stop`. `list` devolve nome, estado e compatibilidade no mesmo formato. O dono da VM fica em `/etc/orb-actions-owner` no OrbStack e em `user.runnerbay-owner` no Incus.

O [guia do host Linux](linux.md) descreve preparação, etiquetas, isolamento e limites.

## Skill para agentes

`src/skill.sh` trata `skill` antes de autenticar, bloquear o inventário ou selecionar provedores. O build incorpora `src/guide.md` e `src/SKILL.md` em heredocs literais. O primeiro sai em `runnerbay skill`. O segundo orienta o agente a consultar a CLI disponível e interromper a tarefa se ela faltar. A cópia instalada inclui um comentário final com o SHA-256 do conteúdo original.

O escopo global usa `HOME`. O local usa `git rev-parse --show-toplevel`. A CLI confere todos os destinos selecionados antes de escrever. Compara cada arquivo com a versão embarcada e, se diferir, verifica o marcador e o hash para distinguir uma versão anterior intacta de um conflito. O hash detecta edições acidentais e não autentica a origem. Links simbólicos e conflitos impedem a operação.

A instalação grava um temporário no mesmo diretório e revalida o destino antes da troca por rename. A remoção alcança apenas o arquivo gerenciado e a pasta `runnerbay` se ficar vazia. A atomicidade é por arquivo. Se houver interrupção entre destinos, consulte `runnerbay skill --status` e repita a operação no mesmo escopo.

## Seleção e identidade

A CLI valida o par sistema/modo e rejeita sistemas repetidos antes de autenticar. A resolução usa uma lista fechada de provedores. O ciclo comum consulta identidade e ocupação no GitHub antes de parar, verifica o serviço e aguarda confirmação online após registro ou inicialização.

Entradas antigas `SISTEMA-ID.json` sem `mode` representam `vm`. A leitura preserva o arquivo. Os modos novos usam `linux-container-ID.json`, `macos-native-ID.json` e `linux-native-ID.json`. O de container guarda o ID completo da instância Docker e, nas instalações novas, o ID da imagem local. O provedor confere os dois antes de operar. Os nativos dependem do vínculo entre o proprietário, o projeto e os UIDs do operador e do serviço em arquivo administrado pelo root.

Antes de ligar ou reiniciar, a CLI consulta o GitHub e compara o nome e os IDs do repositório e do proprietário. O projeto precisa continuar privado e ativo. Em uma máquina compartilhada, a validação cobre todos os projetos inventariados, inclusive quando o registro de um projeto aciona a partida da máquina. O comando de parada permanece disponível se a visibilidade mudar, sujeito à confirmação de identidade, conexão e ausência de job.

Essa verificação cobre as partidas pela CLI. Serviços em execução e recuperações automáticas pelo sistema operacional podem receber jobs sem passar pelo RunnerBay. Suspenda os workflows e desative os runners antes de alterar a titularidade ou visibilidade.

No Mac, o nome remoto dos novos modos é `runnerbay-SISTEMA-MODO-ID`. No host Linux, o nome inclui a arquitetura e o nome da máquina, conforme a [tabela de etiquetas](linux.md#etiquetas-e-nomes). O nome da máquina é lido só no primeiro registro e fica gravado no inventário. Se o inventário se perder, a CLI adota o nome que a VM já usa. Um serviço `native` instalado antes da v0.3.0 continua registrando sem o nome da máquina. Um inventário copiado de outro sistema ou arquitetura é recusado porque os nomes divergem. Os registros em `container` e `native` usam `--no-default-labels` e uma etiqueta específica por sistema, modo e arquitetura. No host Linux, há uma segunda, com o nome da máquina. Qualquer outra etiqueta bloqueia a reconciliação. Quem pode alterar workflows pode selecionar a etiqueta. Revise permissões, eventos e código de terceiros.

## Validação dos provedores

| Host | Sistema e modo | Ambiente | Evidência disponível |
| --- | --- | --- | --- |
| macOS | Linux `vm` | Ubuntu no OrbStack | Builds ARM64 e recuperação automática após SIGTERM e reinício do OrbStack. |
| macOS | Linux `container` | Docker do OrbStack | [Jobs ARM64](container.md#validação-em-apple-silicon), repetição de registro, recusa de parada durante job e retomada. |
| macOS | macOS `native` | Conta padrão e LaunchDaemon | [Jobs ARM64 em conta dedicada](macos.md#macos-nativo), isolamento de arquivo privado, bloqueio de parada durante o job e reinício do serviço. |
| macOS | macOS `vm` | Tart | Operações simuladas. Falta executar o ciclo completo em VM. |
| macOS | Windows `vm` | UTM | Operações simuladas e XML validado. Falta qualificar instalação e job na VM. |
| Linux | Linux `container` | Docker rootless em Debian 13 x64 | [Jobs x64](linux.md#validação), limites aplicados, recusa de parada durante job e partida sob demanda, inclusive após dois reinícios do servidor. Falta confirmar a volta de um container ligado durante o reinício. |
| Linux | Linux `vm` | Incus em Debian 13 x64 | [Jobs x64](linux.md#validação) com Docker, Compose, Buildx, `services:` e `container:` e volta após dois reinícios do servidor. |
| Linux | Linux `native` | systemd em VM Debian 13 x64 descartável | [Jobs x64](linux.md#validação) em conta dedicada e volta após reiniciar a VM. |

Em 15/12/2026, no Mac, os modos nativo e container concluíram quatro jobs cada no mesmo repositório privado. Na última rodada, os dois apareceram ocupados simultaneamente e concluíram os jobs com suas respectivas etiquetas. O teste incluiu espera controlada para observar a ocupação. A duração não mede desempenho de build.

## Builds e recuperação

Em 15/12/2026, no Mac14,9 com 16 GiB, macOS 27.0.1 e OrbStack 2.2.5, duas rodadas executaram o mesmo commit de teste em paralelo nos três ambientes ARM64. Os seis jobs passaram. A aplicação de exemplo calcula o total de uma cesta em centavos e testa uma cesta vazia e outra com vários itens. Cada job compilou o Python e rodou unittest, instalou o TypeScript 5.8.3 com `npm ci` e compilou e executou os programas TypeScript e .NET 10. O macOS também compilou e executou Swift.

| Ambiente | Primeiro job | Segundo job | Mediana de TypeScript |
| --- | ---: | ---: | ---: |
| Ubuntu tradicional | 94 s | 66 s | 1,723 s |
| Container Linux | 91 s | 81 s | 1,632 s |
| macOS nativo | 168 s | 120 s | 0,822 s |

O tempo do job inclui checkout, downloads e configuração. A segunda rodada reutilizou caches disponíveis, sem controle completo de cache frio ou quente. A última coluna mede seis repetições locais de `tsc` seguido da execução do JavaScript já com as dependências instaladas. A concorrência, a carga do Mac e o tamanho reduzido da aplicação limitam a comparação.

Na segunda rodada, as medições antes dos jobs e os maiores valores observados durante a amostragem foram as seguintes.

| Métrica | Antes | Maior amostra |
| --- | ---: | ---: |
| Ubuntu, memória do cgroup do serviço | 55,6 MiB | 759,7 MiB |
| Container, memória em `docker stats` | 40,7 MiB | 295,1 MiB |
| macOS, soma do RSS da conta | 40,2 MiB | 368,6 MiB |

Os métodos contabilizam caches e páginas compartilhadas de formas diferentes. As leituras ocorreram aproximadamente a cada nove segundos e podem omitir picos. O serviço Ubuntu consumiu cerca de 58 segundos de CPU no intervalo. O Docker indicou até 187% de CPU e a soma dos processos da conta macOS chegou a 91%. O host reportou 15 GiB em uso já antes da rodada, com outras máquinas ativas. Após o primeiro build, o diretório do runner Ubuntu ocupou 1,2 GiB e a camada gravável do container, cerca de 867 MiB. Esses números excluem a infraestrutura compartilhada.

Com os runners ociosos, o teste enviou SIGTERM aos processos de validação. Docker e launchd recuperaram os serviços automaticamente. O Ubuntu precisou de novo `register` e manteve o ID. Os três executaram a segunda rodada após a recuperação. O teste preservou as outras máquinas e não reiniciou o Mac, o daemon Docker ou o OrbStack.

## Recuperação após a atualização

O registro no Ubuntu instala o complemento systemd `runnerbay-recovery.conf` da unidade validada. Ele aplica `Restart=always`, `RestartSec=5` e `KillMode=control-group`, com limite de cinco partidas em 120 segundos. A parada explícita da unidade ou da máquina continua sendo respeitada. Repita o registro original para atualizar instalações anteriores, mantendo a opção de compartilhamento.

Em 15/12/2026, o contador de reinícios passou de zero para um após SIGTERM no Ubuntu de teste. O serviço mudou de PID, preservou o ID remoto e executou um job sem intervenção. Em outro teste, o OrbStack chegou ao estado parado e voltou em 17,3 s. O Ubuntu e o novo container retomaram a operação. O container que estava parado permaneceu parado. As demais máquinas e os serviços previamente ativos foram conferidos depois da partida. O Mac permaneceu ligado.

## Compatibilidade e limites

O Ubuntu tradicional no Mac conserva `gha-repo-ID` ou `gha-user-OWNER`, `/etc/orb-actions-owner`, `/var/lib/orb-actions-ready-v1`, `ghaID`, `/home/ghaID/actions-runner`, `orb-ID`, etiqueta `orbstack` e unidades do systemd. Uma lista vazia confirmada difere de falha de consulta. Com registro remoto ausente e identidade local comprovada, ou já apagada pelo próprio runner, a CLI para a unidade, guarda a configuração anterior em `.previous.*` no convidado e registra sem `--replace`. Um ID conflitante bloqueia a operação.

A v0.3.0 opera os registros anteriores sem alterar nome, etiqueta ou inventário. A v0.2.0 recusa os registros que a v0.3.0 cria em host Linux, porque não reconhece o nome do runner.

A parada exige confirmação de todos os runners inventariados da máquina. Em modo compartilhado, uma unidade extra bloqueia a operação. A API não reserva o runner entre a consulta e a parada. Suspenda novos disparos se precisar de uma janela sem concorrência. A exclusão entre Tart e UTM cobre VMs RunnerBay visíveis aos provedores. Não gerencia máquinas externas.

Os limites locais de RAM total e disco livre são orçamentos conservadores de provisionamento, não mínimos publicados pelos fornecedores. Linux e os modos nativos exigem 4/8 GiB, Tart 12/80 e UTM 12/96. Reserve espaço adicional para SDKs e builds. No Mac, o disco é verificado no destino e em TMPDIR. No host Linux, a CLI confere a pasta pessoal no modo `container` e `/var/lib` nos demais, sem contar `/tmp`, que no Debian 13 fica na RAM. A checagem não reserva recursos nem mede a pressão instantânea de RAM. Nenhuma imagem é excluída para abrir espaço.
