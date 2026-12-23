# Histórico de versões

## v0.2.0

- A CLI passa a rodar também em host Linux, em Debian 13 x64 e ARM64. Os runners Linux podem usar container no Docker do host, VM do Incus ou o próprio Debian com systemd. Consulte o [guia do host Linux](https://github.com/gtkpad/runnerbay/blob/v0.2.0/docs/linux.md), com a preparação, os riscos e a migração a partir do Mac.
- Em host Linux, `runnerbay auto on` liga o container quando há job na fila e o desliga após 10 minutos ocioso.
- O host Linux passou em testes com o GitHub simulado em um servidor x64. Jobs reais e um host ARM64 ainda não foram confirmados. Consulte a [validação por modo](https://github.com/gtkpad/runnerbay/blob/v0.2.0/docs/linux.md#validação).
- Uma pasta somente leitura deixada por um job, como o cache de módulos do Go, não derruba mais os jobs seguintes nos modos `container` e `native`. Containers já existentes recebem a correção ao repetir `runnerbay register dono/projeto --mode container`. Instalações `native` existentes no Mac mantêm a limpeza antiga. Consulte o [diagnóstico](https://github.com/gtkpad/runnerbay/blob/v0.2.0/docs/troubleshooting.md#mais-de-um-modo).
- No modo `vm`, arquivos do root deixados por um job com `container:` ou Docker não travam mais o checkout seguinte. VMs já existentes recebem a correção ao repetir `runnerbay register` e depois `runnerbay restart`.
- `--ajustar` não altera mais jobs Linux ou do modo `native` que usam `sudo`, pois o usuário do runner não tem esse acesso.
- Containers novos recebem todas as atualizações do Ubuntu e têm rotação de log.
- **Para quem já usa no Mac**, nada muda nos runners, nas etiquetas, no inventário e nos workflows existentes. Não é preciso registrar de novo. A cópia instalada da skill aparece como `desatualizada` em `runnerbay skill --status`. Para atualizá-la, repita `runnerbay skill --install` com o mesmo escopo e destino.

## v0.1.0

- Primeira distribuição versionada da CLI RunnerBay para macOS. O instalador verifica o SHA-256 da CLI e instala em `~/.local/bin`. Consulte a versão instalada com `runnerbay --version`.
- Gerencia o registro e o ciclo de vida de runners de repositórios privados no GitHub Actions. A CLI ajusta workflows compatíveis e oferece um guia offline e instalação opcional da skill para agentes.
- Ubuntu ARM64 em VM no OrbStack, Linux ARM64 em container e macOS ARM64 nativo já executaram jobs reais nas validações documentadas. Tart e Windows com UTM são experimentais. Consulte os [resultados por provedor](https://github.com/gtkpad/runnerbay/blob/v0.1.0/docs/architecture.md#validação-dos-provedores).
