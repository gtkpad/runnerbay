<p align="center">
  <img src="brand/banner.svg" alt="runnerbay. Runners privados do GitHub Actions no seu Mac ou Linux" width="1280">
</p>

# RunnerBay

<p>
  <img src="brand/badges/macos.svg" alt="macOS: Intel e Apple Silicon">
  <img src="brand/badges/linux.svg" alt="Linux: Debian 13">
  <img src="brand/badges/bash.svg" alt="Bash: 3.2+">
  <img src="brand/badges/github-actions.svg" alt="GitHub Actions: repositórios privados">
</p>

Gerencie runners privados do GitHub Actions pelo terminal do Mac ou de um [host Linux](docs/linux.md). No Mac, use máquinas Ubuntu do OrbStack, containers Linux, o próprio macOS ou VMs macOS e Windows. No Linux, use containers, VMs do Incus ou o próprio Debian. Com `--host`, os mesmos comandos controlam [outras máquinas por SSH](docs/remote.md), e duas máquinas Linux podem dividir a fila de um projeto.

Em contas pessoais, cada repositório recebe seu próprio runner. Você pode usar uma máquina por projeto ou compartilhar uma entre projetos de confiança do mesmo proprietário.

**Estado da validação** — Ubuntu ARM64 tradicional e [Linux em container](docs/container.md#validação-em-apple-silicon) executaram jobs reais. O Ubuntu e o container voltaram a receber jobs após reiniciar o OrbStack. Novos containers usam uma [imagem ajustada localmente](docs/container.md#imagem-local-e-migração). O [macOS nativo](docs/macos.md#macos-nativo) executou jobs reais em conta dedicada e confirmou o acesso ao Xcode pela linha de comando. Os três ambientes executaram [builds simultâneos de validação](docs/architecture.md#builds-e-recuperação) de Python, TypeScript e .NET. O Mac também compilou SwiftUI para macOS e para o SDK do simulador iOS, com assinatura ad hoc. Tart e [Windows com UTM](docs/windows.md) são experimentais. O [host Linux](docs/linux.md#validação) executou jobs reais nos três modos em Debian 13 x64. Um host ARM64 ainda não foi testado, e o `--host` tem [validação parcial](docs/remote.md#validação). Consulte [arquitetura](docs/architecture.md) e [diagnóstico](docs/troubleshooting.md).

## Instalação

Use um Mac Intel ou Apple Silicon, ou Debian 13 x64 ou ARM64, com Bash e curl. Para só controlar [outras máquinas](docs/remote.md), qualquer Linux serve. Escolha uma tag na [página de releases](https://github.com/gtkpad/runnerbay/releases/latest). Antes de executar código remoto, confira o repositório de origem. O suporte a host Linux começa na `v0.2.0` e o `--host`, na `v0.3.0`.

```bash
TAG=v0.3.3
curl -fsSL "https://raw.githubusercontent.com/gtkpad/runnerbay/$TAG/install.sh" | bash -s -- gtkpad/runnerbay "$TAG"
```

O instalador copia a ferramenta para `~/.local/bin/runnerbay` sem `sudo` e configura o `PATH` para novas sessões do zsh ou Bash. Abra uma nova janela do Terminal para usar `runnerbay`; se quiser usá-lo imediatamente na sessão atual, execute `export PATH="$HOME/.local/bin:$PATH"`. Em outros shells, inclua o diretório no arquivo de inicialização correspondente.

**Instalar a CLI não cria máquinas, não registra runners e não altera workflows.** Confira a versão instalada com `runnerbay --version`. Para instalar uma revisão específica, informe o SHA do commit em `TAG`.

### Instalação a partir de um clone ou ZIP

Abra a pasta que contém `install.sh` e `runnerbay.sh` e execute os comandos abaixo. Você pode baixar os dois arquivos da mesma release ou usar um clone, inclusive privado. Use a instalação local para testar mudanças em desenvolvimento.

```bash
bash install.sh
export PATH="$HOME/.local/bin:$PATH"
runnerbay --version
```

Atualize scripts que chamavam `orb-runner` para usar `runnerbay`. No clone, use `bash runnerbay.sh`. A instalação confere o SHA-256 embutido no instalador e a sintaxe do Bash. Use os dois arquivos da mesma revisão.

Consulte o [histórico de versões](CHANGELOG.md) e o [procedimento de publicação](docs/releases.md).

## Agentes de IA

Confirme que `runnerbay --help` lista `skill` antes de usar o subcomando. Versões anteriores podem tentar iniciar um registro. Use `runnerbay skill` para ler o [guia operacional](src/guide.md) offline. A instalação opcional da [skill](src/SKILL.md) permite que o agente descubra quando consultar esse guia. Instale a CLI no ambiente em que o agente executa comandos e escolha **um** escopo.

| Comando | Efeito |
| --- | --- |
| `runnerbay skill --install --global` | Instala ou atualiza para seu usuário |
| `runnerbay skill --install --local` | Instala ou atualiza na raiz do repositório Git, mesmo a partir de uma subpasta |
| `runnerbay skill --status` | Mostra os caminhos e o estado das cópias globais e locais |
| `runnerbay skill --uninstall --global` | Remove as cópias gerenciadas do usuário |
| `runnerbay skill --uninstall --local` | Remove as cópias gerenciadas no repositório atual |
| `runnerbay skill --help` | Exibe a sintaxe e os destinos |

Por padrão, `--target all` usa os dois destinos abaixo. Para instalar apenas para Claude Code, por exemplo, execute `runnerbay skill --install --global --target claude`. O mesmo filtro funciona na consulta e na remoção.

| Destino | Caminho relativo à pasta pessoal ou à raiz Git | Compatibilidade documentada |
| --- | --- | --- |
| `agents` | `.agents/skills/runnerbay/SKILL.md` | [Codex](https://learn.chatgpt.com/docs/build-skills), [GitHub Copilot CLI](https://docs.github.com/en/copilot/concepts/customizations/agent-skills), [OpenCode](https://opencode.ai/docs/skills/), [Kimi Code](https://moonshotai.github.io/kimi-code/en/customization/skills), [Antigravity](https://antigravity.google/docs/skills/), [Gemini CLI](https://geminicli.com/docs/cli/skills/) e [Cursor](https://cursor.com/docs/context/skills) |
| `claude` | `.claude/skills/runnerbay/SKILL.md` | [Claude Code](https://code.claude.com/docs/en/skills) e [OpenCode](https://opencode.ai/docs/skills/) |

Cada cópia é independente. Os arquivos locais podem ser versionados. Revise `git status` antes de incluí-los no projeto. O comando preserva arquivos editados e não altera `AGENTS.md`, `CLAUDE.md`, `.gitignore` ou configurações dos agentes. A instalação da CLI não instala nem atualiza a skill automaticamente.

Abra uma nova sessão e procure `runnerbay` na lista de skills. A descoberta depende da versão e da confiança no projeto. Veja a [validação por ferramenta](docs/troubleshooting.md#skill-para-agentes).

## Escolha do ambiente

No Mac, escolha entre as opções abaixo.

| Job | Opções de registro | Etiqueta em `runs-on` |
| --- | --- | --- |
| Linux com Docker, Compose ou serviços | `--os linux --mode vm` | `orbstack` |
| Linux simples em [container](docs/container.md) | `--os linux --mode container` | `runnerbay-linux-container-arm64` |
| macOS [na máquina física](docs/macos.md#macos-nativo) | `--os macos --mode native` | `runnerbay-macos-native-arm64` |
| macOS com Tart | `--os macos --mode vm` | `runnerbay-macos-arm64` |
| Windows com UTM | `--os windows --mode vm` | `runnerbay-windows-arm64` |

No host Linux, comece pelo container. O [guia do host Linux](docs/linux.md) traz a preparação, os riscos e a [migração a partir do Mac](docs/linux.md#migração-do-mac-para-o-linux). Em ARM64, troque `x64` por `arm64` na etiqueta.

| Job | Opções de registro | Etiqueta em `runs-on` |
| --- | --- | --- |
| Linux simples em container | `--os linux --mode container` | `runnerbay-linux-container-x64` |
| Linux com Docker, Compose ou serviços, em VM do Incus | `--os linux --mode vm` | `runnerbay-linux-x64` |
| Direto no Debian | `--os linux --mode native` | `runnerbay-linux-native-x64` |

Nesse host, os registros novos recebem também uma etiqueta que termina com o nome da máquina. Use-a para [fixar um job em uma delas](docs/remote.md#divida-a-fila-entre-duas-máquinas).

O registro usa `vm` por padrão. Em um Mac Apple Silicon, escolha uma das sequências abaixo. Substitua `dono/projeto` por um repositório privado ativo. A CLI rejeita repositórios públicos, inclusive o próprio RunnerBay.

```bash
# Linux simples. O install prepara o OrbStack antes do diagnóstico.
runnerbay install --os linux --mode container
runnerbay doctor --os linux --mode container
runnerbay register dono/projeto --os linux --mode container

# macOS físico, após criar a conta padrão indicada no guia
runnerbay doctor --os macos --mode native
runnerbay install dono/projeto --os macos --mode native
runnerbay register dono/projeto --os macos --mode native
```

**Use apenas código confiável.** Todos os ambientes persistem entre jobs. Antes de tornar um projeto público ou transferi-lo, pare seus runners e remova os registros no GitHub. O modo nativo executa código no host com uma conta dedicada. O container compartilha a VM Linux do OrbStack ou, no host Linux, usa o kernel do host. Use a etiqueta exata da tabela sem acrescentar `self-hosted` aos modos `container` e `native`.

Um projeto pode ter vários modos. `runnerbay status` mostra todos. Se a seleção incluir modos diferentes, informe `--mode` em `start`, `stop`, `restart` e `logs`. Por exemplo, `runnerbay stop linux dono/projeto --mode container` preserva o Ubuntu do projeto.

## Interface unificada

```bash
runnerbay doctor
runnerbay install --os linux
runnerbay install --os windows
runnerbay install --os macos
runnerbay register dono/projeto --os linux,windows,macos
runnerbay register --todos --compartilhar
runnerbay status
runnerbay start windows dono/projeto
runnerbay stop windows dono/projeto
runnerbay restart macos dono/projeto
runnerbay logs linux dono/projeto
```

`install` prepara ferramentas e autenticação. `register` provisiona e registra. A lista de sistemas é processada em ordem, com resultado parcial e saída de erro se algum destino falhar. Apenas uma VM RunnerBay Windows ou macOS pode ficar ativa. Pare a primeira antes de registrar a segunda. Linux pode continuar ativo. Sem filtro, os comandos operacionais abrangem as máquinas inventariadas do sistema escolhido. Um filtro de projeto ainda afeta a máquina compartilhada inteira.

Em host Linux com o modo `container`, `runnerbay auto on` ativa a [partida sob demanda](docs/linux.md#partida-sob-demanda).

Para executar um comando em outra máquina, use `runnerbay --host NOME COMANDO`. O guia de [outras máquinas](docs/remote.md) mostra o preparo do zero, o login e os riscos.

`status` e `logs` não instalam dependências nem ligam VMs. Para incluir uma instalação Linux anterior no inventário, repita o comando de registro no modo original. Nenhuma migração automática acontece.

## Primeira execução no Ubuntu tradicional

Esta seção trata do Mac. Em host Linux, siga a [preparação no Debian 13](docs/linux.md#preparação-no-debian-13).

Use o OrbStack atualizado e o [GitHub CLI](https://cli.github.com/). Se algum dos dois estiver ausente, a CLI tenta instalá-lo com [Homebrew](https://brew.sh/). Na primeira execução, o macOS pode solicitar a abertura inicial do OrbStack e o GitHub pode pedir autorização pelo navegador.

Use uma conta que possa administrar os runners dos repositórios privados escolhidos. Confira a conta ativa com `gh auth status` se tiver mais de uma.

Para começar com um único projeto, execute dentro do clone com `origin` apontando para o GitHub.

```bash
runnerbay
```

Ou informe um repositório diretamente, a partir de qualquer pasta.

```bash
runnerbay SEU_USUARIO/minha-api
```

A ferramenta cria uma máquina isolada do OrbStack com Ubuntu 24.04, instala o Docker e as ferramentas básicas, testa um container e baixa o runner oficial para a arquitetura Linux detectada. Ela verifica o SHA-256, solicita um token de registro temporário via `gh`, inicia o serviço com systemd e consulta o GitHub até confirmar o estado `online`.

## Vários repositórios no Ubuntu tradicional

| Comando | Resultado |
| --- | --- |
| `runnerbay --compartilhar SEU_USUARIO/api SEU_USUARIO/web` | Dois serviços em uma máquina do mesmo proprietário |
| `runnerbay --todos --compartilhar` | Um runner por repositório pessoal privado ativo e acessível, na mesma máquina |
| `runnerbay --todos` | Uma máquina por repositório pessoal privado ativo e acessível |
| `runnerbay --compartilhar --ajustar` | Configura o projeto da pasta atual na máquina compartilhada e ajusta os workflows compatíveis |
| `runnerbay --help` | Exibe todas as opções |

Execute novamente o mesmo comando para incluir novos projetos. Mantenha a escolha de `--compartilhar` ao repetir a instalação. Alternar o compartilhamento é bloqueado em caso de conflito. O modo `--todos` não inclui projetos de organizações nem acompanha automaticamente repositórios futuros.

### Dependências e isolamento

O Ubuntu, o Docker Engine, o Compose, o Buildx, o Git, o Python 3 e os compiladores são instalados por máquina. Cada runner tem usuário, serviço e diretório de trabalho próprios. Mantenha no workflow os passos de instalação da aplicação, como `actions/setup-node`, `npm ci` ou `pip install` em um ambiente virtual. A máquina persiste entre jobs e as ferramentas disponíveis podem diferir das imagens do GitHub.

**Compartilhe apenas entre projetos de confiança.** O acesso ao grupo Docker dá aos jobs controle sobre a máquina Linux compartilhada. Eles podem acessar recursos dos outros projetos, disputar portas, memória e CPU. Evite executar código de terceiros sem revisão. O [modo isolado do OrbStack](https://docs.orbstack.dev/machines/isolated) desativa a integração padrão com os arquivos do Mac, mas as máquinas compartilham o kernel Linux.

## Direcionar os jobs ao seu runner

Um job com `runs-on: ubuntu-latest` fixo continua selecionando o ambiente do GitHub. Para usar o runner local, altere o campo no job desejado. O exemplo usa a etiqueta do Ubuntu no Mac.

```yaml
runs-on: [self-hosted, linux, orbstack]
```

Para automatizar a troca no clone atual, rode o comando correspondente ao modo escolhido na instalação do runner.

```bash
# Máquina compartilhada
runnerbay --compartilhar --ajustar
```

```bash
# Ou, para uma máquina exclusiva do projeto
runnerbay --ajustar
```

A opção `--ajustar` requer Python 3.8+ no host. Ela procura campos `runs-on` simples com `ubuntu-latest` ou `ubuntu-24.04` em arquivos versionados e sem alterações locais em `.github/workflows/`. Ela preserva matrizes, outros sistemas e seleções dinâmicas. Revise os jobs que ficaram de fora. Esse recurso funciona em um clone por vez.

Um job que usava `ubuntu-latest` fica assim.

```yaml
runs-on: ${{ vars.USE_GITHUB_RUNNER == 'true' && 'ubuntu-latest' || 'orbstack' }}
```

Confira `git diff -- .github/workflows` e faça commit e push para ativar a mudança. A ferramenta não publica alterações. Depois disso, a variável de repositório `USE_GITHUB_RUNNER` permite alternar os jobs ajustados sem outra edição no YAML.

```bash
# Voltar aos runners do GitHub no repositório atual
gh variable set USE_GITHUB_RUNNER --body true
```

```bash
# Usar o runner local de novo
gh variable set USE_GITHUB_RUNNER --body false
```

Para os outros sistemas, use `runnerbay register --os macos --ajustar` ou `runnerbay register --os windows --ajustar` no clone. As etiquetas são `runnerbay-macos-arm64` e `runnerbay-windows-arm64`. Revise dependências e binários x64 antes da troca para ARM64. O ajuste aceita macos-latest, macos-14, macos-15, windows-latest, windows-2022 e windows-2025. Jobs com `container` ou `services` só são ajustados no Linux tradicional. Seleções com estratégia, chamadas reutilizáveis e expressões ficam para revisão.

Para os novos modos, use `runnerbay register --os linux --mode container --ajustar` ou `runnerbay register --os macos --mode native --ajustar`. Esses comandos também preservam jobs com referências explícitas a Docker, Podman ou `sudo`. No modo `vm`, só os jobs Linux com `sudo` são preservados. Revise scripts, actions externas e a origem do código antes de publicar o diff. A análise textual não inspeciona dependências indiretas. Jobs já ajustados mantêm a expressão existente.

## Operação e diagnóstico

O host precisa estar ligado e acordado e a máquina deve estar em execução para receber jobs. Use o nome e o ID apresentados após o registro para conferir o destino no GitHub.

```bash
runnerbay status linux
runnerbay logs linux dono/projeto
runnerbay stop linux dono/projeto
runnerbay start linux dono/projeto
```

- **Comando não encontrado** — Abra outra janela do Terminal ou execute `export PATH="$HOME/.local/bin:$PATH"`.
- **GitHub retorna 403 ou 404** — Confirme o proprietário, a conta em `gh auth status` e a permissão para administrar runners.
- **Runner online, mas o job não inicia** — Confira se o workflow atualizado chegou ao GitHub, se a variável de retorno está desativada e se as etiquetas do job correspondem às do runner.
- **O Docker falha no teste** — No Mac, atualize o OrbStack. Confira o acesso ao Docker Hub. Verifique também se as imagens do projeto são compatíveis com ARM64 em Macs Apple Silicon.

## Atualização e remoção

Repita a instalação para atualizar a CLI. O instalador baixa ou copia o arquivo para um temporário, verifica sua estrutura e sintaxe e só então substitui o comando existente. Em host Linux com a partida sob demanda ativa, repita `runnerbay auto on` depois de atualizar.

O comando abaixo remove a CLI local.

```bash
rm -f "$HOME/.local/bin/runnerbay"
```

Se desejar, remova o bloco entre `# >>> runnerbay PATH >>>` e `# <<< runnerbay PATH <<<` do perfil do shell. Mantenha-o se outras ferramentas usarem esse diretório.

A remoção da CLI mantém as máquinas e os serviços em execução. Para desativar um runner, abra **Settings → Actions → Runners** no repositório e siga as [instruções de remoção do GitHub](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/remove-runners). Antes de parar ou excluir uma máquina compartilhada, verifique os outros projetos que dependem dela.
