#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp PATH="$PWD/tests/mocks:$PATH" MOCK=$tmp
export HOST_OS=Darwin HOST_ARCH=arm64
unset GH_TOKEN GITHUB_TOKEN
cli=$PWD/runnerbay.sh
reject() { if "$@" >"$tmp/out" 2>&1; then echo "Sucesso inesperado: $*"; exit 1; fi; }
export LABEL=runnerbay-linux-container-arm64 NAME=runnerbay-linux-container-22
reject "$cli" register --ajustar --os linux,linux --mode container
reject "$cli" register --ajustar --os macos,macos --mode native
reject "$cli" install --os windows --mode container
reject "$cli" register a/b --mode container --compartilhar
for args in 'doctor --mode container' 'register a/b --mode container' 'install --mode container'; do
  HOST_OS=Linux HOST_ARCH=x86_64 reject "$cli" $args
  grep -q 'ainda não está disponível em host Linux' "$tmp/out"
done
[ ! -e "$tmp/calls" ]
touch "$tmp/removed"
"$cli" doctor --os linux --mode container
BUILD_ERROR=1 reject "$cli" register a/b --mode container
[ ! -f "$tmp/state" ]
"$cli" register a/b --mode container
"$cli" register a/b --mode container
[ "$(grep -c '^create ' "$tmp/calls")" = 1 ]
grep -Eq '^FROM ghcr.io/actions/actions-runner@sha256:[a-f0-9]{64}$' "$tmp/Dockerfile"
grep -q '^USER 1001:1001' "$tmp/Dockerfile"
[ "$(grep -c '^build ' "$tmp/calls")" = 2 ]
IMAGE_ID=wrong reject "$cli" stop linux --mode container
printf '%s\n' '{"repo":"a/b","id":"22","owner":"1","runner":"8","machine":"gha-repo-22","os":"linux","shared":"0"}' > "$tmp/.config/runnerbay/linux-22.json"
reject "$cli" stop linux a/b
grep -q 'ambígua' "$tmp/out"
PRIV=true reject "$cli" stop linux --mode container
MOUNTS='[{}]' reject "$cli" stop linux --mode container
INSTANCE=$(printf '%064d' 124) reject "$cli" stop linux --mode container
LABEL="$LABEL,self-hosted" reject "$cli" stop linux --mode container
BUSY=true reject "$cli" stop linux --mode container
[ "$(cat "$tmp/state")" = running ]
PRIVATE=false reject "$cli" restart linux --mode container
[ "$(cat "$tmp/state")" = running ]
PRIVATE=false "$cli" stop linux --mode container
PRIVATE=false reject "$cli" start linux --mode container
PROJECT_OWNER=5 reject "$cli" start linux --mode container
PROJECT_ID=5 reject "$cli" start linux --mode container
ARCHIVED=true reject "$cli" start linux --mode container
[ "$(cat "$tmp/state")" = exited ]
"$cli" start linux --mode container
"$cli" logs linux --mode container
entry=$tmp/.config/runnerbay/linux-container-22.json
jq -e --arg image "$(cat "$tmp/image")" '.image==$image' "$entry" >/dev/null
jq 'del(.image)' "$entry" > "$tmp/old-entry"
cp "$tmp/old-entry" "$entry"
reject "$cli" status linux --mode container
sed -n 's/^FROM //p' "$tmp/Dockerfile" > "$tmp/image"
"$cli" status linux --mode container 2>"$tmp/warning"
grep -q 'imagem original' "$tmp/warning"
cmp "$entry" "$tmp/old-entry"
if grep -r 'fake-secret' "$tmp/calls" "$tmp/.config"; then exit 1; fi
echo 'modos OK'
