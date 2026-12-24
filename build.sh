#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1
}
version=$(<VERSION)
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || {
  printf '%s\n' 'Erro: VERSION deve usar MAJOR.MINOR.PATCH sem zeros à esquerda.' >&2
  exit 1
}
# Trocar por rename mantém íntegro o script que outra sessão já abriu.
tmp=$(mktemp -d .runnerbay-build.XXXXXXXX)
trap 'rm -f "$tmp/runnerbay.sh" "$tmp/install.sh"; rmdir "$tmp"' EXIT
{
  cat src/{cli,skill,github,inventory,runners,auto,remote}.sh src/providers/{linux,orbstack,incus,utm,tart,docker,native,systemd}.sh
  echo "skill_guide() { cat <<'GUIDE'"
  cat src/guide.md
  printf 'GUIDE\n}\n'
  echo "skill_content() { cat <<'SKILL'"
  cat src/SKILL.md
  skill_digest=$(sha256 < src/SKILL.md)
  printf '<!-- runnerbay:sha256=%s -->\nSKILL\n}\n' "$skill_digest"
  echo 'adjust_workflows() {'
  echo '  cd "$(git rev-parse --show-toplevel)"'
  echo "  python3 -I - \"\$systems\" \"\$mode\" \"\$host\" \"\$host_arch\" <<'PY'"
  cat src/workflows.py
  printf 'PY\n}\nreadonly RUNNERBAY_VERSION=%s\nmain "$@"\n' "$version"
} > "$tmp/runnerbay.sh"
bash -n "$tmp/runnerbay.sh"
digest=$(sha256 < "$tmp/runnerbay.sh")
sed "s/^  local digest=.*/  local digest=$digest/" install.sh > "$tmp/install.sh"
bash -n "$tmp/install.sh"
chmod 755 "$tmp/runnerbay.sh" "$tmp/install.sh"
mv -f "$tmp/runnerbay.sh" runnerbay.sh
mv -f "$tmp/install.sh" install.sh
