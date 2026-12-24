# Repository Guidelines

## Estrutura

O RunnerBay gerencia runners privados do GitHub Actions em hosts macOS e Linux. Comece por `src/cli.sh` para argumentos, despacho e detecção do host. Mantenha a resolução de sistema e modo em `src/inventory.sh`, o ciclo de vida em `src/runners.sh` e a autenticação e reconciliação remota em `src/github.sh`. O `--host`, que executa a CLI em outras máquinas por SSH, fica em `src/remote.sh`.

Em `src/providers/`, o modo padrão `vm` usa OrbStack, Tart ou UTM no Mac e Incus no Linux. `linux.sh` prepara o Ubuntu nos dois hosts e usa `orbstack.sh` ou `incus.sh` como transporte. O modo `container` usa `docker.sh`. O modo `native` usa `native.sh` no Mac e `systemd.sh` no Linux. Altere `src/workflows.py` para ajustar YAML. Consulte [arquitetura](docs/architecture.md), os guias de cada plataforma e o de [outras máquinas](docs/remote.md).

## Desenvolvimento

Execute na raiz do repositório.

- `bash build.sh` gera `runnerbay.sh`, verifica a sintaxe e atualiza o SHA-256 em `install.sh`. Após editar fontes, inclua os dois artefatos no mesmo commit.
- `VERSION` define a versão exibida por `runnerbay --version`. Para lançar uma versão, atualize o [changelog](CHANGELOG.md) e siga o [procedimento de publicação](docs/releases.md).
- `bash runnerbay.sh --help` apresenta a CLI. Sem argumentos ela pode registrar um runner.
- `bash runnerbay.sh skill` exibe o guia offline. Mantenha a ativação em `src/SKILL.md`, o guia em `src/guide.md` e as operações de instalação em `src/skill.sh`. Preserve o despacho antes da autenticação e do acesso ao inventário.
- `bash install.sh` instala a CLI em `~/.local/bin` e configura o PATH.

Mantenha compatibilidade com Bash 3.2 e Python 3.8+ e com as ferramentas do macOS e do Debian 13. Use dois espaços no Bash, quatro no Python e funções em `snake_case`. Coloque expansões entre aspas, reutilize `fail` e `log` e escreva diagnósticos e documentação em português.

## Testes

Após o build, execute as suítes com um usuário comum. O CI repete no macOS e no Debian 13. A smoke já chama a de workflows e a remote.

- `bash tests/smoke.sh` cobre reprodução do build, instalação, CLI, identidade por host, Incus simulado, proteção das skills e compatibilidade do inventário. Teste a descoberta pelos agentes com HOME e repositório temporários, sem enviar prompts a modelos.
- `bash tests/workflows.sh` verifica edições e preservação de YAML em Git temporário.
- `bash tests/remote.sh` simula o SSH do `--host`: envio e troca da CLI, recusas, várias máquinas, Ctrl-C e `--ajustar`.
- `bash tests/modes.sh` simula Docker nos dois hosts, coexistência, rejeição de configurações inseguras e, por `tests/auto.sh`, a partida sob demanda.
- `bash tests/native.sh` testa controles simulados, plist, unidade do systemd, regras de sudo e limpeza do workspace.

No Debian 13, o CI também executa `tests/admin.sh`, que roda a etapa de root do modo `native` com contas e sudo reais. Use apenas em container descartável.

Estenda as suítes relevantes com casos positivos e negativos. Para workflows, inclua arquivos com edições locais. Preserve a compatibilidade dos registros antigos. Ao mudar a base do container, valide a imagem final local com Trivy e rode um job com as ferramentas do projeto. Cubra mudança de visibilidade, todos os projetos inventariados da máquina compartilhada e falhas de carga do serviço. Bloqueie operações ambíguas antes de alterar recursos.

## Segurança e entrega

Execute a CLI sem sudo. Mantenha tokens fora de argumentos, inventário e logs. Use um repositório privado autorizado para jobs reais. A preparação administrativa nativa exige autorização específica. Consulte [diagnóstico](docs/troubleshooting.md) antes de testar em máquinas reais.

Use commits atômicos em português, como `fix(cli): validar modo antes do registro`. No PR, explique a mudança, vincule issues relevantes e identifique sistema, arquitetura, testes simulados e jobs reais separadamente.
