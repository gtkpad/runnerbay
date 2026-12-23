import sys, os, re, subprocess, tempfile
from pathlib import Path

def git(*args):
    return subprocess.check_output(["git", *args])

labels = {
    "linux": ("orbstack", {"ubuntu-latest", "ubuntu-24.04"}),
    "macos": ("runnerbay-macos-arm64", {"macos-latest", "macos-15", "macos-14"}),
    "windows": ("runnerbay-windows-arm64", {"windows-latest", "windows-2025", "windows-2022"}),
}
selected = sys.argv[1].split(",")
mode = sys.argv[2] if len(sys.argv) > 2 else "vm"
host, arch = sys.argv[3:5] or ("macos", "arm64")
if host == "linux":
    labels["linux"] = (f"runnerbay-linux-{arch}", labels["linux"][1])
if mode != "vm":
    if (mode, selected) not in (("native", [host]), ("container", ["linux"])):
        raise SystemExit("Sistema incompatível com o modo selecionado.")
    system = selected[0]
    labels[system] = (f"runnerbay-{system}-{mode}-{arch}", labels[system][1])
    print("Revise scripts e actions externas antes de ativar o runner selecionado.")

def compatible(system, fields, body):
    def uses(tools):
        return any(re.search(rf"\b(?:{tools})\b", line, re.I) for _, _, line in body)

    # O usuário do runner não tem sudo no Linux nem no modo native.
    if (system == "linux" or mode != "vm") and uses("sudo"):
        return False
    if mode == "vm" and system == "linux":
        return True
    if {"container", "services"}.intersection(fields):
        return False
    return mode == "vm" or not uses("docker|podman")


def adjust(text):
    lines = text.splitlines(True)
    rows = [(i, len(line)-len(line.lstrip(" ")), line.strip())
            for i, line in enumerate(lines) if line.strip() and not line.lstrip().startswith("#")]
    starts = [pos for pos, (_, n, s) in enumerate(rows)
              if n == 0 and re.fullmatch(r"jobs:\s*(?:#.*)?", s)]
    if len(starts) != 1 or any(s.startswith(("---", "...")) for _, _, s in rows):
        return text, 0, 1
    jobs = []
    for row in rows[starts[0]+1:]:
        if not row[1]:
            break
        jobs.append(row)
    if not jobs:
        return text, 0, 0
    depth = min(n for _, n, _ in jobs)
    boundaries = [i for i, (_, n, _) in enumerate(jobs) if n == depth] + [len(jobs)]
    changed = skipped = 0
    for start, end in zip(boundaries, boundaries[1:]):
        body = jobs[start+1:end]
        if not body or not re.fullmatch(r"[A-Za-z_][\w-]*:\s*(?:#.*)?", jobs[start][2]):
            skipped += 1
            continue
        indent = min(n for _, n, _ in body)
        fields = {}
        for pos, (i, n, s) in enumerate(body):
            if n != indent:
                continue
            key = re.match(r"^([\w-]+)\s*:", s)
            if not key or key[1] in fields:
                break
            fields[key[1]] = (i, pos)
        else:
            if "runs-on" in fields and not {"strategy", "uses"}.intersection(fields):
                i, pos = fields["runs-on"]
                hit = re.fullmatch(r"""( +runs-on\s*:\s*)(['"]?)([\w.-]+)\2([ \t]*(?:#.*)?(?:\r?\n)?)""", lines[i])
                if hit and (pos+1 == len(body) or body[pos+1][1] == indent):
                    system = next((os for os in selected if hit[3] in labels[os][1]), None)
                    if system and compatible(system, fields, body):
                        expr = "${{ vars.USE_GITHUB_RUNNER == 'true' && '" + hit[3] + "' || '" + labels[system][0] + "' }}"
                        lines[i] = hit[1] + expr + hit[4]
                        changed += 1
                        continue
        skipped += 1
    return "".join(lines), changed, skipped

total = 0
for raw in git("ls-files", "-z", "--", ".github/workflows/").split(b"\0"):
    if not raw:
        continue
    p = Path(os.fsdecode(raw))
    if p.parent != Path(".github/workflows") or p.suffix not in (".yml", ".yaml"):
        continue
    if p.is_symlink() or not p.is_file() or any(d.is_symlink() for d in p.parents):
        continue
    if git("status", "--porcelain", "--", str(p)) or git("ls-files", "-v", "--", str(p))[:2] != b"H ":
        print("Preservado (alterações locais):", p)
        continue
    before = p.read_bytes()
    if before != git("show", "HEAD:" + str(p)):
        print("Preservado (diferença no conteúdo local):", p)
        continue
    updated, count, skipped = adjust(before.decode("utf-8"))
    if skipped:
        print(f"{p}: {skipped} seleção(ões) de runner mantida(s). Confira matrizes e outros sistemas.")
    if count:
        with tempfile.NamedTemporaryFile(dir=p.parent, delete=False) as fp:
            temp = Path(fp.name)
            fp.write(updated.encode("utf-8"))
        try:
            temp.chmod(p.stat().st_mode & 0o777)
            if p.read_bytes() != before:
                raise SystemExit(f"Arquivo modificado durante a operação: {p}")
            os.replace(temp, p)
        finally:
            if temp.exists():
                temp.unlink()
        print(f"{p}: {count} job(s) ajustado(s)")
        total += count
if total:
    print("Confira git diff -- .github/workflows, faça commit e push para ativar.")
    print("Para usar o GitHub novamente, defina USE_GITHUB_RUNNER=true nas variáveis do repositório.")
else:
    print("Nenhum job compatível para ajustar. Os arquivos foram preservados.")
