#!/usr/bin/env python3
"""把 Termux 构建的 ELF 的 DT_RUNPATH 原位改写为 `$ORIGIN/../lib`。

Termux 二进制 RUNPATH 硬编码 `/data/data/com.termux/files/usr/lib`（35 字符），
运行时装进我们 APK 的私有目录后 linker 找不到库；而 `LD_LIBRARY_PATH` 在
ARM 转译下不可用（转译器是宿主架构进程，读环境变量会撞库）。
`$ORIGIN/../lib`（15 字符）更短，可原位覆盖，且不依赖包名/安装路径。

规则：只改 64 位 ELF；新串 ≤ 旧串长度才原位覆盖，否则报 no-room（不动文件）。
用法：python patch_runpath.py <file-or-dir>      # 目录递归
"""
import struct
import sys
from pathlib import Path

DT_RUNPATH = 29
DT_RPATH = 15
SHT_DYNAMIC = 6
NEW = "$ORIGIN/../lib"


def _parse(d: bytes):
    if d[:4] != b"\x7fELF" or d[4] != 2:
        return None
    E = "<" if d[5] == 1 else ">"
    e_shoff = struct.unpack(E + "Q", d[0x28:0x30])[0]
    e_shentsize, e_shnum, _ = struct.unpack(E + "HHH", d[0x3A:0x40])
    shs = [struct.unpack(E + "IIQQQQIIQQ", d[e_shoff + i * e_shentsize : e_shoff + i * e_shentsize + 64]) for i in range(e_shnum)]
    return E, shs


def patch_file(path: Path) -> str:
    d = bytearray(path.read_bytes())
    parsed = _parse(d)
    if parsed is None:
        return "skip"
    E, shs = parsed
    dyn = next((s for s in shs if s[1] == SHT_DYNAMIC), None)
    if dyn is None:
        return "skip"
    dyn_off, dyn_size, dyn_link = dyn[4], dyn[5], dyn[6]
    st = shs[dyn_link]
    strtab_off = st[4]
    for o in range(dyn_off, dyn_off + dyn_size, 16):
        tag, val = struct.unpack(E + "qQ", d[o : o + 16])
        if tag == 0:
            break
        if tag in (DT_RUNPATH, DT_RPATH):
            s0 = strtab_off + val
            s1 = d.index(b"\0", s0)
            old = d[s0:s1].decode()
            if old == NEW:
                return "unchanged"
            if len(NEW) > len(old):
                return f"no-room({len(old)})"
            d[s0 : s1 + 1] = NEW.encode() + b"\0" * (len(old) - len(NEW) + 1)
            path.write_bytes(d)
            return "patched"
    return "no-runpath"


def main(argv):
    if len(argv) != 2:
        print(__doc__)
        return 2
    target = Path(argv[1])
    files = [target] if target.is_file() else sorted(p for p in target.rglob("*") if p.is_file() and not p.is_symlink())
    stat = {}
    for f in files:
        try:
            r = patch_file(f).split("(")[0]
        except Exception as e:  # noqa: BLE001
            r = "error"
            print(f"{f}: {e}")
        stat[r] = stat.get(r, 0) + 1
    print("summary:", stat)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
