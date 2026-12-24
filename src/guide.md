# RunnerBay para agentes de IA

Use este guia offline com a CLI instalada no Mac ou em host Linux (Debian 13),
sem sudo. Os comandos de operação podem acessar o GitHub. Substitua
dono/projeto pelo nome completo do repositório privado e ativo. Use somente
código e workflows confiáveis.
Antes de alterar recursos, confira o escopo autorizado e os projetos afetados.
Nunca coloque tokens em argumentos, arquivos de inventário ou relatórios.

## Diagnóstico

- Comece com `runnerbay --help` e `runnerbay status`. Sem argumentos,
  `runnerbay` tenta registrar o origin do clone ou solicita um projeto.
- Confira a conta com `gh auth status` e a permissão para administrar runners.
  Use `runnerbay doctor --os linux --mode vm`, substituindo sistema e modo
  pelos escolhidos. Leia os avisos de ferramentas, arquitetura, RAM e disco.
- Confira o origin e a visibilidade antes do registro. Um inventário vazio
  não garante que a máquina ou o registro remoto esteja ausente.

## Escolha do ambiente e etiqueta do job

Confira o host com `uname -sm`. As etiquetas mudam conforme o host.

Em um Mac:

| Sistema | Modo | Quando usar | runs-on |
| --- | --- | --- | --- |
| linux | vm | Ubuntu no OrbStack, Docker, Compose ou serviços | orbstack |
| linux | container | Linux ARM64 sem Docker interno, na VM do OrbStack | runnerbay-linux-container-arm64 |
| macos | native | Mac ARM64 físico, conta padrão dedicada por projeto | runnerbay-macos-native-arm64 |
| macos | vm | Tart ARM64 experimental, sem Xcode completo na base | runnerbay-macos-arm64 |
| windows | vm | UTM ARM64 experimental, requer ISO compatível | runnerbay-windows-arm64 |

Em host Linux, troque x64 por arm64 se `uname -m` indicar aarch64:

| Sistema | Modo | Quando usar | runs-on |
| --- | --- | --- | --- |
| linux | container | Primeira escolha, sem Docker interno nem root | runnerbay-linux-container-x64 |
| linux | vm | VM do Incus com KVM, para Docker, Compose ou serviços | runnerbay-linux-x64 |
| linux | native | Direto no Debian, conta dedicada por projeto | runnerbay-linux-native-x64 |

Runner macOS exige um Mac como host. Windows ainda não é suportado em host
Linux. A CLI recusa os dois. No host Linux, o usuário do runner não tem sudo
em nenhum modo.

O padrão é Linux em VM nos dois hosts. Tart e UTM exigem Apple Silicon e só
uma dessas VMs RunnerBay pode ficar ativa por vez. Os ambientes persistem
entre jobs.
Para container e native, use somente a etiqueta indicada, sem self-hosted.

Em host Linux, um runner registrado a partir da v0.3.0 recebe também a etiqueta
da tabela seguida do nome da máquina, como runnerbay-linux-container-x64-dev.
A da tabela divide a fila entre as máquinas com o mesmo projeto, modo e
arquitetura. A segunda fixa o job em uma delas. O nome vem de `uname -n` ou de
~/.config/runnerbay/machine e só vale para registros novos. A saída do
`register` lista as etiquetas do runner.

## Preparação e registro

`runnerbay install --os linux --mode vm` prepara o ambiente e pode abrir o
navegador para autenticação. No Mac, também pode instalar dependências. Troque
o par de opções conforme a tabela. O exemplo registra e consulta um runner
Linux em VM.

```bash
runnerbay register dono/projeto --os linux --mode vm
runnerbay status linux dono/projeto --mode vm
```

Para macOS nativo, obtenha o ID com `gh api repos/dono/projeto --jq .id`.
O operador deve reservar a conta padrão rbID sem credenciais pessoais.
Somente com autorização específica para a preparação administrativa, use
`runnerbay install dono/projeto --os macos --mode native`. Depois execute
`runnerbay register dono/projeto --os macos --mode native` se autorizado.

Em host Linux, a CLI não instala Docker nem Incus. Se faltar algo, ela imprime
os comandos com sudo. Não os execute sem autorização específica, inclusive os
de firewall mostrados por `runnerbay doctor --os linux --mode vm`. Prefira o
Docker rootless, pois o grupo docker equivale a root no host. O rootless
precisa de linger. Sem ele, o runner para quando a sessão termina e não volta
após o boot. Em sessão SSH, a CLI recusa o registro e o `auto on` até alguém
autorizado executar o comando com sudo que ela imprime.

O modo native do host Linux também exige autorização específica, pois o
install usa sudo para criar a conta rbID e o serviço runnerbay-ID.service. Não
crie a conta antes. Execute
`runnerbay install dono/projeto --os linux --mode native` e depois
`runnerbay register dono/projeto --os linux --mode native`.

O registro aceita vários projetos e, no Mac, uma lista como
`--os linux,macos` em VM. Confira a contagem final. Uma falha parcial preserva
sucessos anteriores. Repita apenas as operações necessárias, mantendo o modo e
o compartilhamento.

## Compartilhamento

`runnerbay register dono/api dono/web --os linux --mode vm --compartilhar`
cria serviços separados na mesma máquina. Compartilhe apenas entre projetos
do mesmo proprietário e de confiança mútua. Docker dá controle sobre a VM.
Mesmo com filtro de projeto, parar ou reiniciar afeta toda a máquina.
Use `--todos` somente se o pedido abranger todos os projetos pessoais
privados ativos. Essa opção substitui a lista e não vale para native.

## Gerenciamento

Use o sistema logo depois do comando e especifique o modo para evitar
ambiguidade. Sem filtro de projeto a operação pode atingir várias máquinas.
Escolha somente a ação solicitada.

```bash
runnerbay status linux dono/projeto --mode vm
runnerbay logs linux dono/projeto --mode vm
runnerbay start linux dono/projeto --mode vm
runnerbay stop linux dono/projeto --mode vm
runnerbay restart linux dono/projeto --mode vm
```

Em host Linux com o modo container, `runnerbay auto on` instala um serviço que
liga o container quando há job na fila e o para após 10 minutos ocioso, mesmo
que tenha sido ligado manualmente. Consulte com `runnerbay auto status` e
desative com `runnerbay auto off`. Só altere se o pedido incluir isso. Depois
de atualizar a CLI pelo instalador, o serviço ativo só usa a versão nova ao
repetir `runnerbay auto on`.

Confira os outros projetos da máquina. Não force parada ou reinício com job
ativo, serviço inacessível ou estado incerto. Revise dados privados nos logs.

## Outras máquinas

`runnerbay --host NOME COMANDO` executa o comando em outra máquina por SSH.
NOME vem de ~/.ssh/config ou é usuario@maquina. Separe várias por vírgula.

```bash
runnerbay --host dev status
runnerbay --host dev,servidor2 status linux dono/projeto --mode container
```

- Use --host só nas máquinas que o pedido citar. Qualquer comando, inclusive
  `status`, instala ou troca a CLI de lá se ela for diferente da local, e
  reinicia a partida sob demanda ativa. Antes do primeiro uso em uma máquina,
  confira a versão com `ssh NOME .local/bin/runnerbay --version`, que não
  altera nada, e a local com `runnerbay --version`. Se a CLI de lá faltar ou a
  versão divergir, peça autorização para atualizar.
- Inventário, login do GitHub e runners são os da outra máquina. Sem projeto,
  o `register` usa o origin do clone local. `skill` e `--version` não aceitam
  --host.
- Um comando sugerido abaixo de `== NOME ==` vale naquela máquina. Acrescente
  --host NOME para repeti-lo daqui. Não execute os que usam sudo sem
  autorização específica.
- Se o `register` mostrar um código do GitHub, informe ao usuário o código e o
  endereço https://github.com/login/device. O código vale 15 minutos.
- Sem terminal, o ssh não pede senha nem confirma uma máquina nova. Peça ao
  usuário para fazer a primeira conexão e para executar em um terminal o
  install do modo native, que usa sudo.
- A saída é 1 se alguma máquina falhar. Após queda da conexão, a operação pode
  ter ficado pela metade ou continuar lá. Confira com `status` antes de repetir.
- `--ajustar` aceita uma máquina por vez, registra lá e edita o clone local.

## Workflows

O registro comum preserva os workflows. Para registrar e ajustar o clone
atual, confira o origin, `git status --short` e a autorização para ambos.
Use `runnerbay register --os linux --mode vm --ajustar` sem listar projetos,
com Python 3.8+ e o mesmo modo e compartilhamento do registro original.
O ajuste só ocorre após o registro bem-sucedido. Preserva arquivos com
edições locais e ignora seleções complexas, como matrizes e expressões.
Revise `git diff -- .github/workflows`, dependências indiretas, arquitetura
e jobs ignorados. Não publique sem autorização. Nos jobs já ajustados e
publicados, a variável de repositório USE_GITHUB_RUNNER=true volta ao GitHub
para novas execuções. Use false para voltar ao runner local.

## Troca do Mac pelo host Linux

1. Registre o projeto no host Linux. Não copie ~/.config/runnerbay entre hosts.
2. Troque a etiqueta no workflow e ajuste jobs que verificam aarch64 em x64.
   A opção --ajustar mantém jobs que já têm a expressão USE_GITHUB_RUNNER.
3. Rode um job autorizado e confira o runner que o executou.
4. Só então pare o runner antigo no Mac e remova o registro dele no GitHub.

Em ARM64, o modo container usa a mesma etiqueta nos dois hosts. Os dois runners
podem receber o job. O nome no GitHub distingue um do outro. Para usar só o
host Linux, escolha a etiqueta com o nome da máquina.

## Recuperação e verificação

- Em 403 ou 404, confira conta, acesso e proprietário. Diante de mudança de
  visibilidade ou identidade, suspenda novas partidas. Preserve inventário,
  serviços e configurações para investigar. Não force uma substituição.
- No Ubuntu com serviço inativo, confira logs, identidade e ausência de jobs
  antes de repetir o registro original. Para container ou serviço nativo sem
  inventário, investigue a divergência antes de registrar novamente.
- Se a CLI informar que o runner já existe no GitHub, mas não neste host, ele
  pode pertencer a outra máquina. Não o remova sem confirmar com o usuário.
- Repita o status com os mesmos filtros. Confira máquina, serviço, GitHub,
  job e eventuais avisos de ID. Depois de iniciar, espere máquina em execução,
  serviço ativo e runner online. Após parar, confirme a máquina parada.
- Para job em fila, confira host ligado e acordado, disponibilidade, etiqueta
  exata, variável de retorno e versão publicada do workflow. Só dispare um job
  se autorizado. Verifique no GitHub o runner selecionado e o resultado.
  Relate separadamente diagnóstico, registro online e execução real.
