---
name: runnerbay
description: Gerencia runners privados do GitHub Actions com RunnerBay em host Mac ou Linux, local ou em outra máquina por SSH. Use para registrar, diagnosticar ou controlar runners e ajustar runs-on. Use for RunnerBay self-hosted runner setup, troubleshooting and workflow routing on macOS, Linux or Windows, on this machine or on other machines over SSH.
---

Confira se `runnerbay --help` lista o subcomando `skill`. Se a CLI ou o
subcomando estiver indisponível, pare e informe o problema. Versões antigas
podem interpretar `skill` como um pedido de registro.
Depois execute `runnerbay skill` e consulte o guia antes de agir. Se falhar,
pare. Não improvise comandos nem execute `runnerbay` sem argumentos, pois
isso pode registrar um runner.

Confirme o projeto privado, o sistema, o modo e o alcance da operação autorizada.
Execute sem sudo. A preparação administrativa nativa exige autorização específica.
Use `--host` só nas máquinas citadas no pedido, pois qualquer comando com essa
opção, inclusive `status`, pode atualizar a CLI de lá.
Preserve tokens, alterações locais e jobs em execução. Confira o resultado com
`runnerbay status` e diferencie registro online de job concluído.
