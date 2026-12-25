#!/bin/bash
# Controle remoto com ssh simulado: esta máquina é um Mac, e as outras são hosts Linux em $tmp/hosts.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
tmp=$(cd -P "$(mktemp -d)" && pwd)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp MOCK=$tmp PATH="$PWD/tests/mocks:$PATH" GIT_CONFIG_NOSYSTEM=1
export HOST_OS=Darwin HOST_ARCH=arm64 XDG_RUNTIME_DIR=$tmp/run
unset GH_TOKEN GITHUB_TOKEN SSH_CONNECTION DBUS_SESSION_BUS_ADDRESS
cli=$PWD/runnerbay.sh
: > "$tmp/ssh"
reject() { if "$@" >"$tmp/out" 2>&1; then echo "Sucesso inesperado: $*"; exit 1; fi; }
accept() { : > "$tmp/ssh"; "$@" >"$tmp/out" 2>&1; }
connections() { [ "$(wc -l < "$tmp/ssh")" -eq "$1" ]; }
trap 'echo "Falha: $BASH_COMMAND (linhas $LINENO ${BASH_LINENO[*]})"; cat "$tmp/out" "$tmp/ssh"' ERR
# Uso: machine NOME [CLI]
machine() {
  mkdir -p "$tmp/hosts/$1/.local/bin" "$tmp/hosts/$1/bin"
  if [ "$#" = 2 ]; then cp "$2" "$tmp/hosts/$1/.local/bin/runnerbay"; fi
}
installed() { cmp "$1" "$tmp/hosts/$2/.local/bin/runnerbay" && [ -z "$(find "$tmp/hosts/$2/.local/bin" -name '.runnerbay.*')" ]; }
restarted() { grep -qx 'systemctl --user try-restart runnerbay-auto.service' "$tmp/hosts/$1/calls"; }
# Uso: release VERSÃO ARQUIVO
release() { sed "s/^readonly RUNNERBAY_VERSION=.*/readonly RUNNERBAY_VERSION=$1/" "$cli" > "$tmp/$2"; }

"$cli" --help | grep -q -- '--host MÁQUINA'

# O que não é nome de máquina, projeto ou opção é recusado antes de qualquer conexão.
machine dev
(
  source src/cli.sh
  source src/github.sh
  source src/remote.sh
  for value in '' , dev, ,dev dev,,outra dev,dev -oProxyCommand=id dev,-oProxyCommand=id a@-dev @dev a@b@c 'dev;id' '$(id)' 'dev outra' $'dev\nid' 'dev*' dév; do
    if (remote_prepare "$value" status) 2>"$tmp/out"; then echo "Máquina aceita: $value"; exit 1; fi
    grep -Eq 'Use --host MÁQUINA|Máquina repetida: dev' "$tmp/out"
  done
  for value in '' ';id' '$(id)' '`id`' "'" 'a b' $'linux\nid' 'a/b;id' 'https://exemplo.com/a/b' \
    'https://exemplo.com/x@github.com/a/b.git' 'https://exemplo.com?@github.com/a/b' 'https://exemplo.com#@github.com/a/b' '../x' '~' 'ação'; do
    if (remote_prepare dev status "$value") 2>"$tmp/out"; then echo "Argumento aceito: $value"; exit 1; fi
    grep -Eq 'caractere inválido|Use dono/repositório' "$tmp/out"
  done
  for value in --version skill 'skill --status'; do
    if (remote_prepare dev $value) 2>"$tmp/out"; then echo "Comando aceito: $value"; exit 1; fi
    grep -q 'não vale para' "$tmp/out"
  done
  remote_prepare dev,dev@servidor-2.exemplo.com register https://conta:segredo@github.com/a/b.git --os linux,macos
  [ "$remote_hosts" = dev,dev@servidor-2.exemplo.com ]
  [ "$remote_args" = ' register a/b --os linux,macos' ]
)
reject "$cli" --host -oProxyCommand=id status
reject "$cli" --host dev status '$(id)'
reject "$cli" --host
reject "$cli" status --host dev
grep -q 'Use --host antes do comando' "$tmp/out"
for value in auto 'auto run'; do
  reject "$cli" --host dev $value
  grep -q 'Use runnerbay auto on|off|status' "$tmp/out"
done
reject "$cli" --host dev --opcao
reject "$cli" --host dev status --mode outro
reject "$cli" --host dev start
reject "$cli" --host dev --ajustar a/b
reject "$cli" --host dev,outra --ajustar
grep -q 'uma máquina por vez' "$tmp/out"
(
  cd "$tmp"
  reject "$cli" --host dev register
  grep -q 'Informe dono/projeto ou execute no clone, com um origin do GitHub' "$tmp/out"
  reject "$cli" --host dev --ajustar
  grep -q 'Execute --ajustar na pasta do projeto com um origin do GitHub' "$tmp/out"
  # Sem arquivo não há o que enviar. O Bash chama a entrada padrão de main, e o clone pode ter um arquivo com esse nome.
  cp "$cli" main
  reject bash -s -- --host dev status < "$cli"
  grep -q 'Instale com: bash install.sh' "$tmp/out"
  # Aqui $0 e BASH_SOURCE são iguais, mas o conteúdo já foi lido, e a outra máquina receberia um arquivo vazio.
  reject bash <(cat "$cli") --host dev status
  grep -q 'Instale com: bash install.sh' "$tmp/out"
)
connections 0

# A máquina sem a CLI recebe a local uma vez, e a chamada seguinte usa uma só conexão.
accept "$cli" --host dev status
connections 3
grep -qx '== dev ==' "$tmp/out"
grep -q '^Instalando a CLI' "$tmp/out"
grep -q '^Nenhum registro' "$tmp/out"
installed "$cli" dev
[ -x "$tmp/hosts/dev/.local/bin/runnerbay" ]
restarted dev
rm "$tmp/hosts/dev/calls"
accept "$cli" --host dev status linux a/b --mode container
connections 1
options='-a -x -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o RemoteCommand=none -o ClearAllForwardings=yes'
grep -Fq -- "$options -o BatchMode=yes -T -- dev exec /bin/bash " "$tmp/ssh"
[ ! -e "$tmp/hosts/dev/calls" ]
# O Bash acha o nome sem caminho pelo PATH.
cp "$cli" "$tmp/runnerbay"
PATH=$tmp:$PATH accept bash runnerbay --host dev status
connections 1
# O sistema desta máquina só importa quando a CLI age nela.
for value in status doctor; do
  HOST_OS=FreeBSD accept "$cli" --host dev "$value"
  connections 1
done
grep -qx 'Linux x86_64' "$tmp/out"
for value in status '--host dev --ajustar'; do
  HOST_OS=FreeBSD reject "$cli" $value
  grep -q 'Execute no Mac ou no Linux' "$tmp/out"
done

# No terminal, o ssh pode pedir a senha e o comando recebe um terminal. O envio da CLI nunca recebe.
terminal() {
  python3 -I -c 'import os, pty, signal, sys
pid, fd = pty.fork()
if pid == 0:
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    os.execv(sys.argv[1], sys.argv[1:])
try:
    while True:
        data = os.read(fd, 4096)
        if not data:
            break
        os.write(1, data)
except OSError:
    pass
status = os.waitpid(pid, 0)[1]
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 255)' "$@" || return # Aqui, o trap ERR escreveria na saída desviada por accept.
}
machine nova
accept terminal "$cli" --host nova status
[ "$(sed 's/ -- .*//; s/.*yes //' "$tmp/ssh" | tr '\n' ' ')" = '-t -T -t ' ]
if grep -q BatchMode "$tmp/ssh"; then exit 1; fi
installed "$cli" nova

# Versões: 0.9.0 é anterior a 0.10.0, e uma CLI mais nova nunca é trocada.
release 0.9.0 0.9.0
release 0.10.0 0.10.0
machine versao "$tmp/0.9.0"
accept bash "$tmp/0.10.0" --host versao status
grep -q '^Atualizando a CLI de 0.9.0 para 0.10.0' "$tmp/out"
installed "$tmp/0.10.0" versao
restarted versao
reject bash "$tmp/0.9.0" --host versao status
grep -q 'mais nova (0.10.0) que a local (0.9.0). Atualize a local' "$tmp/out"
installed "$tmp/0.10.0" versao
sed '$i\
# outro build' "$cli" > "$tmp/outro"
machine versao "$tmp/outro"
accept "$cli" --host versao status
grep -Eq "^Substituindo o build [0-9a-f]{8} pelo local [0-9a-f]{8} \(mesma versão" "$tmp/out"
installed "$cli" versao
for value in '' 9 0.9.0-rc.1 '0.9.0;id' $'0.1.0\\\nreadonly RUNNERBAY_VERSION=0.1.0'; do
  release "$value" ilegivel
  machine versao "$tmp/ilegivel"
  reject "$cli" --host versao status
  grep -q 'não informa uma versão válida. Nada foi alterado' "$tmp/out"
  installed "$tmp/ilegivel" versao
done

# O macOS pode não ter sha256sum. O erro 127 é o de um comando ausente.
machine mac "$cli"
printf '#!/bin/bash\nexit 127\n' > "$tmp/hosts/mac/bin/sha256sum"
chmod 755 "$tmp/hosts/mac/bin/sha256sum"
accept "$cli" --host mac status
connections 1

# Um arquivo que não é do RunnerBay ou um link fica como está.
echo alheio > "$tmp/alheio"
machine alheia "$tmp/alheio"
reject "$cli" --host alheia status
grep -q 'não é do RunnerBay' "$tmp/out"
installed "$tmp/alheio" alheia
cp "$tmp/outro" "$tmp/clone.sh"
ln -sf "$tmp/clone.sh" "$tmp/hosts/alheia/.local/bin/runnerbay"
reject "$cli" --host alheia status
grep -q 'não é do RunnerBay' "$tmp/out"
[ -L "$tmp/hosts/alheia/.local/bin/runnerbay" ]
cmp "$tmp/outro" "$tmp/clone.sh"

# A CLI não é instalada para o root nem em um sistema que ela não atende.
machine root
printf '#!/bin/bash\necho 0\n' > "$tmp/hosts/root/bin/id"
chmod 755 "$tmp/hosts/root/bin/id"
machine bsd
echo HOST_OS=FreeBSD > "$tmp/hosts/bsd/env"
for name in root bsd; do
  reject "$cli" --host "$name" status
  grep -Eq '^Erro: Execute (sem sudo|no Mac ou no Linux)' "$tmp/out"
  [ -z "$(ls "$tmp/hosts/$name/.local/bin")" ]
done

# Um envio cortado mantém a CLI anterior.
machine cortada "$tmp/0.9.0"
touch "$tmp/hosts/cortada/corrupt"
reject bash "$tmp/0.10.0" --host cortada status
grep -q 'chegou incompleta' "$tmp/out"
installed "$tmp/0.9.0" cortada
[ ! -e "$tmp/hosts/cortada/calls" ]

# A máquina que continua diferente depois do envio não entra em laço.
machine teimosa
echo 90 > "$tmp/hosts/teimosa/exit"
: > "$tmp/ssh"
reject "$cli" --host teimosa status
connections 3
grep -q 'mudou durante a operação' "$tmp/out"

# O shell que termina antes do comando sai com 0, mas nada foi executado.
machine muda "$cli"
echo 'exit 0' > "$tmp/hosts/muda/.bashrc"
reject "$cli" --host muda status
grep -q 'não confirmou a execução' "$tmp/out"
grep -qx 'Falha em muda.' "$tmp/out"

# Uma falha não impede as máquinas seguintes, mas aparece no código de saída.
: > "$tmp/ssh"
reject "$cli" --host dev,fora,alheia,nova status
grep -q '^Erro: Sem conexão com fora, .*pela metade. Confira com: runnerbay --host fora status$' "$tmp/out"
grep -qx 'Falha em alheia.' "$tmp/out"
[ "$(grep -c '^Nenhum registro' "$tmp/out")" = 2 ]

# O Ctrl-C encerra a lista toda, venha do terminal da outra máquina ou desta.
machine parada
echo 130 > "$tmp/hosts/parada/exit"
machine cancelada
touch "$tmp/hosts/cancelada/interrupt"
for name in parada cancelada; do
  code=0
  accept terminal "$cli" --host "$name,dev" status || code=$?
  [ "$code" = 130 ]
  connections 1
done
# Na outra máquina, o comando sai com 130 em vez de morrer pelo sinal, que o ssh informaria como 255.
machine dev
printf '#!/bin/bash\nkill -INT 0\n' > "$tmp/hosts/dev/bin/uname"
chmod 755 "$tmp/hosts/dev/bin/uname"
accept "$cli" --host nova status
HOME=$tmp/hosts/dev PATH=$tmp/hosts/dev/bin:$PATH python3 -I -c 'import signal, subprocess, sys
signal.signal(signal.SIGINT, signal.SIG_DFL)
sys.exit(subprocess.run(["sh", "-c", sys.argv[1]], start_new_session=True).returncode != 130)' "$(sed 's/.* -- nova //' "$tmp/ssh")"
rm "$tmp/hosts/dev/bin/uname"

# O registro usa o origin do clone local, sem a credencial que a URL pode ter.
general=runnerbay-linux-container-x64
machine dev
mkdir "$tmp/hosts/dev/run"
(cd "$tmp/hosts/dev/run"; python3 -I -c 'import socket; socket.socket(socket.AF_UNIX).bind("docker.sock")')
printf '%s\n' "LABEL=$general,$general-servidor" "NAME=$general-22" "RUNNER=$general-22-servidor" "SOCKET=$tmp/hosts/dev/run/docker.sock" > "$tmp/hosts/dev/env"
touch "$tmp/hosts/dev/removed"
# O .bashrc que imprime sem quebra de linha não atrapalha a leitura do sistema. O cat mostra a entrada recebida.
echo 'printf "Bem-vindo, Darwin arm64 "; cat > "$HOME/stdin"' > "$tmp/hosts/dev/.bashrc"
file=.github/workflows/modes.yml
mkdir -p "$tmp/clone/.github/workflows"
cp tests/fixtures/modes.yml "$tmp/clone/$file"
cd "$tmp/clone"
git init -q
git add .
git -c user.name=test -c user.email=test@example.com commit -qm init
git remote add origin https://conta:segredo@exemplo.com/a/b.git
: > "$tmp/ssh"
reject "$cli" --host dev --ajustar --mode container
grep -q 'URL do github.com' "$tmp/out"
connections 0
# Em um locale como o pt_BR, o intervalo a-z aceita acentos.
git remote set-url origin https://github.com/ação/b.git
LC_ALL=pt_BR.UTF-8 reject "$cli" --host dev --mode container
connections 0
git remote set-url origin https://conta:segredo@github.com/a/b.git
accept "$cli" --host dev --mode container <<<'entrada de outro comando'
[ ! -s "$tmp/hosts/dev/stdin" ]
grep -q " --mode container a/b$" "$tmp/ssh"
grep -q '1 de 1 runner(s) confirmado(s) online' "$tmp/out"
[ "$(grep -o Bem-vindo "$tmp/out" | wc -l)" -eq 1 ]
git diff --quiet
accept "$cli" --host dev register --ajustar --mode container
grep -q " register --mode container a/b$" "$tmp/ssh"
grep -q "|| '$general' }}" "$file"
git checkout -q "$file"
echo 1 > "$tmp/hosts/dev/exit"
reject "$cli" --host dev --ajustar --mode container
rm "$tmp/hosts/dev/exit"
git diff --quiet
# Sem saber o sistema da outra máquina, o clone fica como está.
touch "$tmp/hosts/dev/mute"
reject "$cli" --host dev --ajustar --mode container
grep -q 'foi registrado, mas dev não informou o sistema' "$tmp/out"
rm "$tmp/hosts/dev/mute"
git diff --quiet
accept "$cli" --host dev stop linux https://conta:segredo@github.com/a/b.git --mode container
grep -q ' stop linux a/b --mode container$' "$tmp/ssh"
[ "$(cat "$tmp/hosts/dev/state")" = exited ]
if grep -rq segredo "$tmp/out" "$tmp/ssh" "$tmp/hosts"; then exit 1; fi

# A partida sob demanda é ligada na outra máquina, mesmo com um Mac deste lado.
printf '#!/bin/bash\n' > "$tmp/hosts/dev/bin/sleep"
chmod 755 "$tmp/hosts/dev/bin/sleep"
accept "$cli" --host dev auto on
connections 1
[ -f "$tmp/hosts/dev/.config/systemd/user/runnerbay-auto.service" ]
grep -q '^Partida sob demanda ativa' "$tmp/out"

[ ! -e "$HOME/.config" ] && [ ! -e "$HOME/calls" ] || exit 1

# Teclas digitadas durante o comando não podem chegar à saída da VM, que a CLI confere.
echo running > "$tmp/power"
accept "$cli" register a/b
accept terminal "$cli" status
grep -q 'serviço=active' "$tmp/out"
echo 'controle remoto OK'
