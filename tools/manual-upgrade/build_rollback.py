#!/usr/bin/env python3
"""검증한 rc1과 원본 DEB 두 개로부터 대상별 수동 복구 DEB를 만든다."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile


RC = "1.0.0.15~rc1"
BASE = "1.0.0.14"
WDT = "1.0.0.14+wdt4"
DIGESTS = {
    RC: "bdca54860f463ac385c8f68b5bc2bcb4372916d582fdd17addfab2d006797fe8",
    BASE: "ffa5dc60860cf600a6e05507a95da1a2dc6abcb10599ef9102c7c0ecff57b44c",
    WDT: "ba19f6b0b2404b5a7215b6ae7c64902e73ac06a7e5276dfaaeb419da8d47e996",
}
FILES = ("usr/local/bin/vsd", "opt/cis/bin/fwdriver", "opt/cis/bin/cis.sh",
         "opt/cis/bin/auto_fwupgrade.py", "opt/pim/bin/pim_update.sh")

# wdt4의 부팅 시 자동 업데이트가 복구 직후 다시 설치를 시작하지 않게 한다.
# ZIP 설치기(upgrade_file/setup.sh)가 남기는 일반 파일 version.txt는 업데이트가 아니므로 통과시킨다.
INBOX_CHECK = """for entry in /root/fwupgrade/*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    [[ "$entry" == /root/fwupgrade/_backup_* ]] && continue
    [[ "$entry" == /root/fwupgrade/version.txt && -f "$entry" && ! -L "$entry" ]] && continue
    echo "Check pending firmware before restoring wdt4" >&2
    exit 1
done

"""


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"설치기 형식 불일치 {old!r}")
    return text.replace(old, new)


def protect_boot(root):
    # .14의 수동 호출은 유지하고 시작 함수의 초기화와 WLAN 실패 시 재부팅만 제외한다.
    for name in ("cis.sh", "fwdriver"):
        path = root / "opt/cis/bin" / name
        start, rest = path.read_text().split("\n}", 1)
        for program in ("auto_fwupgrade.py", "init.py", "update_network.py"):
            prefix = "python3 /opt/cis/bin/" + program
            line, = [line for line in start.splitlines() if line.strip().startswith(prefix)]
            start = replace_once(start, line + "\n", "")
        if name == "cis.sh":
            start = replace_once(start, "\n        reboot\n", "\n        return 1\n")
        path.write_text(start + "\n}" + rest)


def build(candidate, source, origin, output):
    # 고정된 SHA-256을 확인한 사본에서만 설치 스크립트를 가져온다.
    with tempfile.TemporaryDirectory(dir=output) as temp:
        work = Path(temp)
        for version, path in ((RC, candidate), (origin, source)):
            copy = work / (version + ".deb")
            copy.write_bytes(path.read_bytes())
            if digest(copy) != DIGESTS[version]:
                raise ValueError(f"{version} 원본 SHA-256 불일치")
        root = work / "pim"
        scripts = work / "rc"
        subprocess.run(["dpkg-deb", "-e", work / (RC + ".deb"), scripts], check=True)
        subprocess.run(["dpkg-deb", "-R", work / (origin + ".deb"), root], check=True)
        control = root / "DEBIAN"
        if origin == BASE:
            protect_boot(root)
        version = origin + ("+" if origin == BASE else ".") + "rollback.rc1"
        meta = control / "control"
        meta.write_text(replace_once(meta.read_text(), f"Version: {origin}\n", f"Version: {version}\n"))
        (control / "conffiles").write_bytes((scripts / "conffiles").read_bytes())
        old = f"{BASE}|{WDT})"
        pre = replace_once((scripts / "preinst").read_text(), old, RC + ")")
        if origin == WDT:
            pre = replace_once(pre, "inactive() {", INBOX_CHECK + "inactive() {")
        (control / "preinst").write_text(pre)
        # configure의 $2는 마지막으로 설정을 마친 버전이다. rc1 설정 실패도 복구한다.
        post = replace_once((scripts / "postinst").read_text(), old, f"{RC}|{origin})")
        checks = "".join(f"{digest(root / path)}  {path}\n" for path in FILES)
        post = replace_once(post, "sha256sum -c /opt/pim/etc/manual-upgrade.sha256",
                            "sha256sum -c - <<'PAYLOAD'\n" + checks + "PAYLOAD")
        (control / "postinst").write_text(post)
        for name in ("preinst", "postinst"):
            subprocess.run(["bash", "-n", control / name], check=True)
        target = output / f"pim-mp-{version}.deb"
        subprocess.run(["dpkg-deb", "--root-owner-group", "-Zxz", "-z3", "-b",
                        root, work / "recovery.deb"], check=True)
        os.link(work / "recovery.deb", target)
        print(digest(target), target.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("original", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    targets = {DIGESTS[v]: v for v in (BASE, WDT)}
    selected = targets.get(digest(args.original))
    if selected is None:
        parser.error("검증된 .14 또는 wdt4 원본 DEB를 지정해야 합니다")
    build(args.candidate, args.original, selected, args.output)
