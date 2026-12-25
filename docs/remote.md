# Outras máquinas

Com `--host`, os comandos do RunnerBay rodam em outra máquina, por SSH. Você controla todas de um só terminal e pode dividir a fila de um projeto entre elas. Exige a v0.3.0 ou mais recente.

```bash
runnerbay --host dev status
runnerbay --host dev,servidor2 register dono/projeto --os linux --mode container
```

Neste guia, **esta máquina** é aquela em que você digita os comandos. **A outra máquina** é a que executa os jobs.

| Onde | O que fica |
| --- | --- |
| Esta máquina | A CLI e a chave SSH |
| A outra máquina | Os runners, o inventário, o login do GitHub e uma cópia da CLI |

Leia a [segurança](#segurança) e o que [ainda não foi validado](#validação) antes de adotar.

## Prepare esta máquina

1. [Instale a CLI](../README.md#instalação) em um Mac ou em qualquer Linux com Bash e `ssh`. O GitHub CLI não é usado aqui. O instalador não roda no Git Bash do Windows, e o uso pelo WSL não foi testado.
2. Crie uma chave SSH, se ainda não tiver uma.

   ```bash
   ssh-keygen -t ed25519
   ```

3. Dê um nome à outra máquina em `~/.ssh/config`. Troque o endereço e o usuário.

   ```text
   Host dev
     HostName 192.0.2.10
     User maria
   ```

O `--host` aceita esse nome ou `usuario@maquina`. Para usar outra porta ou um endereço IPv6, crie um nome nesse arquivo.

## Prepare a outra máquina

Use um usuário comum. A CLI recusa o root e não instala nada para ele.

O preparo no Debian precisa de `sudo`. Se o sistema foi instalado com senha de root, [libere-o antes](linux.md#preparação-no-debian-13) para seu usuário.

1. Ative o acesso por SSH. No Debian, execute `sudo apt install openssh-server` na própria máquina. No Mac, consulte a [seção abaixo](#se-a-outra-máquina-for-um-mac).
2. Nesta máquina, autorize sua chave e faça a primeira conexão à mão. O `ssh-copy-id` pede a senha da outra máquina. Se ela não aceitar senha, inclua a linha de `~/.ssh/id_ed25519.pub` no `~/.ssh/authorized_keys` de lá.

   ```bash
   ssh-copy-id dev
   ssh dev
   ```

   O `ssh` pergunta se você confia na máquina e mostra a impressão digital dela. Compare com a saída de `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`, executado direto na outra máquina.

3. Na sessão aberta, siga a [preparação no Debian 13](linux.md#preparação-no-debian-13): os pacotes e, conforme o modo, o [Docker rootless com linger](linux.md#docker-rootless-para-o-modo-container) ou o [Incus](linux.md#incus-para-o-modo-vm). Pare antes dos comandos `runnerbay` de cada seção, que são executados [desta máquina](#registre-o-primeiro-projeto). Não é preciso instalar a CLI nem clonar o projeto, e o `gh auth login` pode ficar para o registro.
4. Confira o [nome da máquina](#nome-da-máquina) antes do primeiro registro.

### Nome da máquina

Em host Linux, o nome da máquina entra no nome do runner e em uma das etiquetas, como `runnerbay-linux-container-x64-dev`. Ele vem da própria máquina, e não do nome usado no `--host`. Confira com `ssh dev uname -n`. Para usar outro, grave-o lá.

```bash
ssh dev 'mkdir -p ~/.config/runnerbay && echo dev > ~/.config/runnerbay/machine'
```

A CLI usa a parte antes do primeiro ponto, em minúsculas e com até 20 caracteres. Acentos e símbolos viram hífen. Duas máquinas com o mesmo projeto precisam de nomes diferentes. Uma mudança posterior só vale para registros novos.

### Se a outra máquina for um Mac

**Só as consultas foram testadas**, com `status` e com `doctor` nos modos `container` e `native`. Registro e jobs por este caminho [ainda não têm prova real](#validação).

- Em Ajustes do Sistema → Geral → Compartilhamento, ative [Acesso Remoto](https://support.apple.com/pt-br/guide/mac-help/mchlp1066/mac) e permita só o seu usuário.
- Prepare o Mac pelo guia do [ambiente escolhido](../README.md#escolha-do-ambiente). Os modos e as etiquetas são os mesmos.
- No Terminal do próprio Mac, confira onde está o login com `gh auth status`. Em arquivo (`hosts.yml`), ele funciona por SSH. No chaveiro do macOS (`keyring`), o acesso pode ser negado a uma sessão SSH, o que não foi testado. A CLI agiria como se não houvesse login. Nesse caso, execute `gh auth login --insecure-storage` na sessão SSH. O login fica em um arquivo sem criptografia.
- No Mac não há etiqueta com o nome da máquina nem partida sob demanda. O mesmo projeto não pode ficar em dois Macs no mesmo modo.

## Registre o primeiro projeto

```bash
runnerbay --host dev doctor --os linux --mode container
runnerbay --host dev register dono/projeto --os linux --mode container
runnerbay --host dev status
```

O exemplo usa `container`. Consulte a [escolha do modo](linux.md#escolha-do-modo) para os outros. O primeiro comando [instala a CLI](#atualização-automática-da-cli) na outra máquina. Escreva `--host` sempre antes do comando. Só `skill` e `--version` não funcionam com ele.

No modo `container`, o `doctor` deu certo se terminar com o sistema, como `Linux x86_64`, sem erro. Ele não confere linger, `gh`, `jq` nem login, que ficam para o `register`.

Sem `dono/projeto`, o `register` usa o `origin` do clone aberto nesta máquina. Sem comando, `runnerbay --host dev` também registra esse projeto.

### Login do GitHub

Cada máquina tem o próprio login, com uma conta que possa administrar os runners do projeto. Se a outra ainda não tiver um, o `register` faz uma pergunta e mostra um código.

```text
? Authenticate Git with your GitHub credentials? (Y/n)
! First copy your one-time code: ABCD-1234
Press Enter to open github.com in your browser...
```

1. Responda `n` à pergunta. O RunnerBay não usa o Git da outra máquina, e o login fica com menos permissões.
2. Pressione Enter. Se a outra máquina não tiver navegador, aparece uma falha ao abri-lo. Isso é esperado.
3. Abra `https://github.com/login/device` em qualquer navegador e digite o código. Ele vale 15 minutos.
4. Volte ao terminal. O registro continua sozinho.

Se o código vencer, repita o comando. Para entrar sem registrar, execute `ssh -t dev gh auth login`.

### Ajuste dos workflows

No clone, nesta máquina, `--ajustar` registra o runner na outra e depois troca o `runs-on` aqui.

```bash
runnerbay --host dev register --ajustar --os linux --mode container
```

Funciona com uma máquina por vez e exige Mac ou Linux, Git e Python 3.8+ nesta máquina. A frase `Workflows não alterados nesta máquina.` vem da outra máquina e aparece antes do ajuste. Revise o diff e faça commit e push. Consulte [quais jobs são ajustados](../README.md#direcionar-os-jobs-ao-seu-runner).

## Divida a fila entre duas máquinas

Antes, [prepare a segunda máquina](#prepare-a-outra-máquina) da mesma forma, com outro nome no `~/.ssh/config`, aqui `servidor2`. Registre o mesmo projeto nas duas, com o mesmo modo. Elas precisam ter a mesma arquitetura, que faz parte da etiqueta.

```bash
runnerbay --host dev,servidor2 register dono/projeto --os linux --mode container
```

Em host Linux, cada runner novo recebe duas etiquetas. A geral divide a fila. A que termina com o nome da máquina fixa o job nela. Copie-a da saída do `register`, depois de `Etiquetas:`. O exemplo supõe que o [nome da máquina](#nome-da-máquina) é `dev`.

```yaml
jobs:
  testes:
    # Qualquer uma das duas máquinas
    runs-on: runnerbay-linux-container-x64
  publicar:
    # Só a máquina dev
    runs-on: runnerbay-linux-container-x64-dev
```

O `--ajustar` grava a etiqueta geral. Um job fixado espera a máquina dele, mesmo com a outra livre. Os caches não são compartilhados entre as máquinas. Registros feitos até a v0.2.0 dividem a fila, mas [não têm a segunda etiqueta](linux.md#registros-anteriores-à-v030).

Para ligar os containers só quando houver job, ative a [partida sob demanda](linux.md#partida-sob-demanda) nas duas.

```bash
runnerbay --host dev,servidor2 auto on
```

As duas ligam para o mesmo job, e a que não o receber para após 10 minutos. Se usarem a mesma conta do GitHub, as consultas das duas somam no limite dela.

## Uso no dia a dia

### Várias máquinas e códigos de saída

Os comandos rodam em uma máquina por vez, na ordem da lista. A saída de cada uma começa com `== NOME ==`. Uma falha não impede as seguintes.

| Saída | Significado |
| --- | --- |
| 0 | O comando deu certo em todas |
| 1 | Falhou em alguma, ou foi recusado antes de conectar |
| 130 | Você cancelou com Ctrl-C. As máquinas seguintes não são chamadas |

**Um comando sugerido abaixo de `== dev ==` vale na máquina `dev`.** Para executá-lo daqui, acrescente `--host dev`. Por exemplo, `runnerbay start linux --mode container` vira `runnerbay --host dev start linux --mode container`. Para um comando com `sudo`, abra antes `ssh dev`.

### Senhas e uso em scripts

Com a chave carregada no `ssh-agent`, ou sem frase secreta, o `ssh` não pergunta nada. Nos outros casos, ele pede a senha ou a frase em cada conexão. É uma por comando, até três quando a CLI é atualizada e mais uma com `--ajustar`.

Em scripts, no cron ou com a saída desviada, como em `| grep`, muda o seguinte:

- O `ssh` falha em vez de perguntar. Use uma chave como as acima e faça antes a primeira conexão à mão.
- O `sudo` da outra máquina não consegue pedir a senha. Execute em um terminal o `install` do modo `native`.
- O Ctrl-C encerra só a conexão. O comando pode continuar na outra máquina.

### Atualização automática da CLI

**Qualquer comando com `--host`, inclusive `status`, pode instalar ou trocar a CLI da outra máquina.** As duas precisam ser idênticas, e a desta máquina serve de referência.

| CLI da outra máquina | O que acontece |
| --- | --- |
| Igual | Só executa o comando |
| Ausente, mais antiga ou de mesma versão com outro conteúdo | Avisa, envia a cópia desta máquina e executa |
| Mais nova | Recusa. Atualize a CLI desta máquina |
| Arquivo que não é do RunnerBay ou sem versão legível | Recusa e preserva o arquivo |

A troca também reinicia a partida sob demanda, se estiver ativa, e não exige repetir `auto on`. O reinício pode interromper uma partida ou parada automática em andamento.

A cópia fica em `~/.local/bin/runnerbay`. O `PATH` da outra máquina e a skill para agentes não mudam.

## Diagnóstico

Comece por `ssh dev`. Se ele falhar, corrija a conexão antes de usar o `--host`. Para falhas do runner, consulte o [diagnóstico geral](troubleshooting.md).

| Mensagem | O que fazer |
| --- | --- |
| `Sem conexão com dev, ou a conexão caiu` | A operação pode ter ficado pela metade. Quando a conexão voltar, confira com `runnerbay --host dev status` |
| `Outra operação em execução.` | Pode ser um comando que continuou lá após a queda. Espere e repita |
| `Host key verification failed` ou `Permission denied`, do `ssh` | Repita a primeira conexão à mão. Em scripts, confira também a [chave](#senhas-e-uso-em-scripts) |
| `A outra máquina não confirmou a execução do comando.` | Um `.bashrc` com `exit`, ou que troca de shell sem conferir se a sessão é interativa, impede o comando. Com `ForkAfterAuthentication` no `~/.ssh/config`, ele pode ter rodado. Confira com `status` |
| `A opção --host exige a CLI em arquivo.` | A CLI veio direto de um `curl` ou pipe. [Instale-a](../README.md#instalação) |
| `Sem linger, o runner para quando a sessão termina` | Execute na outra máquina o comando `sudo loginctl enable-linger` indicado e repita |
| `já existe no GitHub (…), mas não neste host.` | Se as duas máquinas têm o mesmo nome, [defina outro](#nome-da-máquina) para a nova e registre de novo. Não remova o runner da outra |

Se o comando ficar parado sem saída, procure `SessionType none` no `~/.ssh/config`. Essa opção impede a execução de comandos.

## Segurança

- **Controle só máquinas suas ou de confiança.** Quem entra na outra máquina com o seu usuário pode usar o login do GitHub salvo nela, que alcança os repositórios da sua conta.
- **Proteja esta máquina.** A chave SSH dá acesso à outra com o seu usuário, e não só ao RunnerBay.
- Nenhum login do GitHub passa de uma máquina para a outra. Uma credencial na URL do `origin` também não é enviada.
- O `--host` não repassa à outra máquina o `ssh-agent`, as portas nem a tela (X11), mesmo que o `~/.ssh/config` peça.

### Revogar o acesso

1. Desative a partida sob demanda e pare os runners, repetindo o `stop` para cada modo usado.

   ```bash
   runnerbay --host dev auto off
   runnerbay --host dev stop linux --mode container
   ```

2. Em cada repositório, remova o runner em Settings → Actions → Runners.
3. Execute `ssh -t dev gh auth logout`. O `gh` do Debian 13 só apaga o login da máquina, sem invalidá-lo no GitHub.
4. Para invalidá-lo, [revogue o GitHub CLI](https://docs.github.com/en/apps/oauth-apps/using-oauth-apps/reviewing-your-authorized-oauth-apps) em Settings → Applications → Authorized OAuth Apps. Isso encerra o login do `gh` em todas as suas máquinas.
5. Na outra máquina, apague a linha da sua chave em `~/.ssh/authorized_keys`.

Se a máquina foi perdida ou invadida, faça já os passos 2 e 4, que não dependem dela.

## Validação

Em 24/12/2026, um servidor controlou uma VM por SSH real, ambos Debian 13 x64. Os jobs eram de um repositório privado. Foram confirmados:

- Instalação e troca automática da CLI, com recusa do root.
- Login do GitHub pelo código, em um comando sem terminal.
- Registro e jobs nos modos `container` e `native`. No `native`, a senha do `sudo` foi pedida no terminal desta máquina.
- Dois jobs ao mesmo tempo, um em cada máquina, e jobs fixados pela segunda etiqueta.
- Partida sob demanda nas duas máquinas, com os containers parados.
- `--ajustar` em um clone local.
- Ctrl-C e queda da rede durante uma instalação. A queda foi percebida em cerca de 75 segundos, e repetir o comando concluiu a operação.

Em 25/12/2026, com um Mac de Apple Silicon (macOS 27) e o servidor Debian 13 x64:

- O Mac consultou o servidor com `status`, com e sem terminal, `doctor` e `auto status`, e registrou nele um projeto em `container`. Dois jobs fixados pela segunda etiqueta rodaram em seguida.
- O servidor consultou o Mac com `status`, com e sem terminal, e com `doctor` nos modos `container` e `native`. O login do `gh` do Mac estava em arquivo.

Ainda sem prova real:

- Login em um terminal, com a pergunta do `gh`.
- Modo `vm` por `--host`. Ele foi validado com o comando executado no próprio host.
- Registro, controle e jobs com um Mac como a outra máquina, e o login do `gh` no chaveiro do macOS.
- Um host Linux ARM64.
