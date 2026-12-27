# Histórico de versões

## v0.3.3

- No modo `container`, a CLI aceita um limite de CPUs alterado com `docker update --cpus`. Antes, exigia o padrão do host e recusava o container com `configuração insegura`, até quando a mudança era no número de CPUs do host. Nesse caso, não é mais preciso recriar o container. Containers existentes e novos mantêm o limite padrão até você mudá-lo. Um container sem limite continua recusado. Consulte o [limite de CPUs](https://github.com/gtkpad/runnerbay/blob/v0.3.3/docs/container.md#limite-de-cpus).
- **Se você alterar o limite**, restaure o padrão com o mesmo comando antes de voltar a uma versão anterior, que recusaria o container.
- **Se você usa a partida sob demanda**, repita `runnerbay auto on` depois de atualizar a CLI no próprio host. A atualização por `--host` já reinicia o serviço.
- **Se você usa `--host`**, atualize primeiro a máquina de onde controla as outras. Uma CLI mais antiga recusa controlar uma mais nova.

## v0.3.2

- A partida sob demanda passa a ligar o container também para a execução que esperava a vez em um grupo de [`concurrency`](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency). O GitHub pode mantê-la como `pending` com o job já na fila. Antes, com o container parado, ela ficava esperando até alguém ligá-lo.
- Essa correção faz uma consulta a mais ao GitHub por ciclo em cada projeto com o container parado. Para compensar, cada consulta do serviço gasta menos CPU. Em um servidor com três projetos, o gasto total ficou praticamente igual ao da v0.3.1. Os novos limites estão no [guia do host Linux](https://github.com/gtkpad/runnerbay/blob/v0.3.2/docs/linux.md#partida-sob-demanda).
- **Se você usa a partida sob demanda**, repita `runnerbay auto on` depois de atualizar a CLI no próprio host. A atualização por `--host` já reinicia o serviço.
- **Se você usa `--host`**, atualize primeiro a máquina de onde controla as outras. Uma CLI mais antiga recusa controlar uma mais nova.

## v0.3.1

- No Mac, uma tecla digitada enquanto a CLI rodava em um terminal podia causar `Propriedade inválida` em projetos no modo `vm` com OrbStack. O comando recusava sem alterar nada, e repetir sem digitar resolvia. Agora as teclas não interferem.
- No modo `container`, `register` não mostra mais o log interno do runner, com mais de 200 linhas. `runnerbay logs` continua igual.
- O controle entre um Mac e um servidor Debian 13 foi validado com máquinas reais. Consulte [o que foi provado e o que falta](https://github.com/gtkpad/runnerbay/blob/v0.3.1/docs/remote.md#validação).
- **Se você usa `--host`**, atualize primeiro a máquina de onde controla as outras. A CLI das outras é atualizada no próximo comando. Uma CLI mais antiga recusa controlar uma mais nova.

## v0.3.0

- `runnerbay --host NOME COMANDO` executa a CLI em outras máquinas por SSH, uma ou várias por vez. Cada uma tem o próprio inventário e login do GitHub. Qualquer comando com `--host`, inclusive `status`, pode instalar ou atualizar a CLI na outra máquina. Consulte o [guia de outras máquinas](https://github.com/gtkpad/runnerbay/blob/v0.3.0/docs/remote.md), com o preparo, a segurança e o que ainda não foi validado.
- O mesmo projeto pode ficar em várias máquinas Linux. A etiqueta de sempre divide a fila entre elas. Uma segunda, com o nome da máquina, fixa um job em uma delas. Consulte as [etiquetas](https://github.com/gtkpad/runnerbay/blob/v0.3.0/docs/linux.md#etiquetas-e-nomes).
- `register` aceita um `origin` com credencial na URL e usa só `dono/projeto`.
- A partida sob demanda grava um aviso no log quando há job na fila e o container ligado está ocioso há 10 minutos. Consulte com `runnerbay auto status`.
- O primeiro login do GitHub pela CLI passa a funcionar no Debian 13. Antes, ela usava uma opção que o `gh` desse sistema não conhece. Enquanto o login espera, os outros comandos não ficam mais bloqueados.
- Uma falha passageira do GitHub não abre mais um novo login. O login salvo é mantido.
- Em uma sessão SSH sem linger, a CLI recusa registrar no Docker rootless e ativar a partida sob demanda. Antes, informava sucesso, e o runner parava pouco depois do fim da sessão.
- `runnerbay status` mostra todos os projetos quando um deles falha e sai com 1. Antes, parava no primeiro erro.
- No Mac, `start`, `stop` e `restart` saem com 1 e param no primeiro projeto recusado, como no Linux. Antes, com mais de um projeto na seleção, seguiam para os outros e podiam sair com 0.
- No modo `vm`, `register` recupera uma VM ligada cujo runner foi removido pelo GitHub. Antes, terminava sem mensagem.
- Quando o runner já existe no GitHub, mas não neste host, a mensagem não manda mais remover o que pode ser de outra máquina. Com o inventário perdido, a CLI não sugere mais remover um container em uso. Um container que reinicia sem parar passa a mostrar o estado e o comando do log.
- **Registros criados na v0.3.0 em host Linux não são operados pela v0.2.0**, que os recusa sem alterá-los. Quem voltar à v0.2.0 terá de registrar esses projetos do zero.
- **Registros anteriores** mantêm nome, etiqueta e inventário, e dividem a fila normalmente. Só ganham a etiqueta da máquina se forem [registrados do zero](https://github.com/gtkpad/runnerbay/blob/v0.3.0/docs/linux.md#registros-anteriores-à-v030).
- **Ao atualizar a CLI no próprio host**, repita `runnerbay auto on` se a partida sob demanda estiver ativa. A atualização por `--host` já reinicia o serviço.
- A cópia instalada da skill aparece como `desatualizada` em `runnerbay skill --status`. Para atualizá-la, repita `runnerbay skill --install` com o mesmo escopo e destino.

## v0.2.0

- A CLI passa a rodar também em host Linux, em Debian 13 x64 e ARM64. Os runners Linux podem usar container no Docker do host, VM do Incus ou o próprio Debian com systemd. Consulte o [guia do host Linux](https://github.com/gtkpad/runnerbay/blob/v0.2.0/docs/linux.md), com a preparação, os riscos e a migração a partir do Mac.
- Em host Linux, `runnerbay auto on` liga o container quando há job na fila e o desliga após 10 minutos ocioso.
- O host Linux executou jobs reais nos três modos em um servidor x64. Um host ARM64 ainda não foi testado. Consulte a [validação por modo](https://github.com/gtkpad/runnerbay/blob/v0.2.0/docs/linux.md#validação).
- Uma pasta somente leitura deixada por um job, como o cache de módulos do Go, não derruba mais os jobs seguintes nos modos `container` e `native`. Containers já existentes recebem a correção ao repetir `runnerbay register dono/projeto --mode container`. Instalações `native` existentes no Mac mantêm a limpeza antiga. Consulte o [diagnóstico](https://github.com/gtkpad/runnerbay/blob/v0.2.0/docs/troubleshooting.md#mais-de-um-modo).
- No modo `vm`, arquivos do root deixados por um job com `container:` ou Docker não travam mais o checkout seguinte. VMs já existentes recebem a correção ao repetir `runnerbay register` e depois `runnerbay restart`.
- `--ajustar` não altera mais jobs Linux ou do modo `native` que usam `sudo`, pois o usuário do runner não tem esse acesso.
- Containers novos recebem todas as atualizações do Ubuntu e têm rotação de log.
- **Para quem já usa no Mac**, nada muda nos runners, nas etiquetas, no inventário e nos workflows existentes. Não é preciso registrar de novo. A cópia instalada da skill aparece como `desatualizada` em `runnerbay skill --status`. Para atualizá-la, repita `runnerbay skill --install` com o mesmo escopo e destino.

## v0.1.0

- Primeira distribuição versionada da CLI RunnerBay para macOS. O instalador verifica o SHA-256 da CLI e instala em `~/.local/bin`. Consulte a versão instalada com `runnerbay --version`.
- Gerencia o registro e o ciclo de vida de runners de repositórios privados no GitHub Actions. A CLI ajusta workflows compatíveis e oferece um guia offline e instalação opcional da skill para agentes.
- Ubuntu ARM64 em VM no OrbStack, Linux ARM64 em container e macOS ARM64 nativo já executaram jobs reais nas validações documentadas. Tart e Windows com UTM são experimentais. Consulte os [resultados por provedor](https://github.com/gtkpad/runnerbay/blob/v0.1.0/docs/architecture.md#validação-dos-provedores).
