#!/usr/bin/env python3
"""打 Pi-Flash 本地引擎的 runtime.bin（Termux aarch64 node + 工具 + pi）。

流程（全程在内存/tar 层操作，不落 Windows 文件系统——Termux rootfs 里
.so 大量是 symlink，Windows 没有创建 symlink 的权限，一旦落盘就丢链接）：

  1. 下载 Termux .deb（钉版本，见 runtime.lock）→ 解 ar 归档取 data.tar.xz
  2. 在 tar 层合并到一棵树 usr/（保留 symlink、硬链接、权限）
  3. 对每个 ELF 成员原位改写 DT_RUNPATH → `$ORIGIN/../lib`
     （.so 在 lib/ 下等价于 lib/ 本身；node 在 bin/ 下指到 ../lib）
  4. 加 bash/coreutils/git/ripgrep 等工具包
  5. 追加 vendored pi（vendor/pi 的 package.json + node_modules）→ engine/
  6. 输出 runtime.bin（gzip tar，aapt 对 .bin 资产不压缩）+ payload.sha256

用法：
  python pack-runtime.py [--out <app/assets/runtime.bin>] [--skip-pi] [--force]

产物不入库（>100MB）；runtime.lock + payload.sha256 入库。
"""
import argparse
import hashlib
import io
import json
import os
import struct
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent            # pi-flash-app/
LOCK = HERE / "runtime.lock"
CACHE = REPO / "tmp" / "termux-cache"
PF_REPO = Path(r"D:\ai_workspace\pi-flash")
VENDOR_PI = PF_REPO / "vendor" / "pi"

TERMUX_REPO = "https://packages.termux.dev/apt/termux-main"
PREFIX = ""     # tar 内直接用包内相对路径（usr/bin/node…）；安装时展开到 files/runtime/

DT_RUNPATH = 29
DT_RPATH = 15
SHT_DYNAMIC = 6
NEW_RUNPATH = b"$ORIGIN/../lib"


# ---------- ELF RUNPATH 原位改写 ----------

def runpath_for(path: str) -> bytes:
    """按文件所在层算到 usr/lib 的相对 RUNPATH（库都在 usr/lib）。
    usr/bin/git → $ORIGIN/../lib；usr/libexec/git-core/git-remote-http → $ORIGIN/../../lib；
    usr/lib/x.so → $ORIGIN（旧版统一写 ../lib，libexec 下会指到不存在的 usr/libexec/lib）。"""
    parts = path.rsplit("/", 1)[0].split("/")
    if parts[0] == "usr" and len(parts) >= 2:
        if parts[1] == "lib":
            return b"$ORIGIN" if len(parts) == 2 else b"$ORIGIN/" + b"../" * (len(parts) - 1) + b"lib"
        return b"$ORIGIN/" + b"../" * (len(parts) - 1) + b"lib"
    return b"$ORIGIN/../lib"


def patch_runpath_bytes(d: bytes, new_runpath: bytes = b"$ORIGIN/../lib") -> bytes | None:
    """返回改写后的字节；非 ELF64/无 RUNPATH/已改/放不下 → None。"""
    if len(d) < 64 or d[:4] != b"\x7fELF" or d[4] != 2:
        return None
    E = "<" if d[5] == 1 else ">"
    e_shoff = struct.unpack(E + "Q", d[0x28:0x30])[0]
    e_shentsize, e_shnum, _ = struct.unpack(E + "HHH", d[0x3A:0x40])
    if e_shoff == 0 or e_shnum == 0:
        return None
    shs = []
    for i in range(e_shnum):
        o = e_shoff + i * e_shentsize
        if o + 64 > len(d):
            return None
        shs.append(struct.unpack(E + "IIQQQQIIQQ", d[o : o + 64]))
    dyn = next((s for s in shs if s[1] == SHT_DYNAMIC), None)
    if dyn is None:
        return None
    dyn_off, dyn_size, dyn_link = dyn[4], dyn[5], dyn[6]
    if dyn_link >= len(shs):
        return None
    strtab_off = shs[dyn_link][4]
    d = bytearray(d)
    for o in range(dyn_off, dyn_off + dyn_size - 15, 16):
        tag, val = struct.unpack(E + "qQ", d[o : o + 16])
        if tag == 0:
            break
        if tag in (DT_RUNPATH, DT_RPATH):
            s0 = strtab_off + val
            s1 = d.index(b"\0", s0)
            old = bytes(d[s0:s1])
            if old == new_runpath:
                return None
            if len(new_runpath) > len(old):
                return None
            d[s0 : s1 + 1] = new_runpath + b"\0" * (len(old) - len(new_runpath) + 1)
            return bytes(d)
    return None


# ---------- Termux 包 ----------

def load_lock() -> dict:
    return json.loads(LOCK.read_text(encoding="utf-8"))


def fetch_packages_index() -> dict[str, dict]:
    url = f"{TERMUX_REPO}/dists/stable/main/binary-aarch64/Packages"
    CACHE.mkdir(parents=True, exist_ok=True)
    idx_path = CACHE / "Packages"
    if not idx_path.exists() or idx_path.stat().st_mtime < __import__("time").time() - 6 * 3600:
        urllib.request.urlretrieve(url, idx_path)
    idx = {}
    for block in idx_path.read_text(encoding="utf-8", errors="replace").split("\n\n"):
        m = {}
        for line in block.splitlines():
            if ": " in line:
                k, v = line.split(": ", 1)
                m[k] = v
        if "Package" in m:
            idx[m["Package"]] = m
    return idx


def download_deb(pkg: dict) -> bytes:
    """文件名含 ':'（epoch）在 Windows 落不了盘 → 缓存名用 sha。"""
    CACHE.mkdir(parents=True, exist_ok=True)
    fn = pkg["Filename"]
    key = hashlib.sha1(fn.encode()).hexdigest()[:16]
    cache = CACHE / f"{pkg['Package']}_{pkg['Version'].replace(':', '%3a')}_{key}.deb"
    if cache.exists() and cache.stat().st_size == int(pkg.get("Size", "0")):
        return cache.read_bytes()
    data = urllib.request.urlopen(f"{TERMUX_REPO}/{fn}", timeout=120).read()
    cache.write_bytes(data)
    return data


def deb_data_tar(deb: bytes) -> bytes:
    """ar 归档 → data.tar.* 成员字节。"""
    assert deb[:8] == b"!<arch>\n"
    pos = 8
    while pos < len(deb):
        hdr = deb[pos : pos + 60]
        name = hdr[:16].decode().strip().rstrip("/")
        size = int(hdr[48:58].decode().strip())
        body = deb[pos + 60 : pos + 60 + size]
        if name.startswith("data.tar"):
            return body
        pos += 60 + size + (size % 2)
    raise RuntimeError("no data.tar in deb")


def closure(pkgs: list[str], idx: dict, skip: set[str] = frozenset()) -> list[str]:
    seen, order = set(), []
    stack = list(pkgs)
    while stack:
        p = stack.pop(0)
        if p in seen or p not in idx or p in skip:
            continue
        seen.add(p)
        order.append(p)
        for dep in idx[p].get("Depends", "").split(","):
            dep = dep.strip().split("(")[0].split("|")[0].strip()
            if dep:
                stack.append(dep)
    return order


# ---------- 合并树 ----------

class Tree:
    """tar 层的虚拟文件树：path -> (mode, type, data/target)。"""

    def __init__(self):
        self.entries: dict[str, tuple] = {}

    def add_tar(self, body: bytes, strip: str, patch_elf: bool = True):
        tf = tarfile.open(fileobj=io.BytesIO(body), mode="r:*")
        n_patch = 0
        for m in tf:
            name = m.name
            if name.startswith("./"):
                name = name[2:]
            if not name.startswith(strip):
                continue
            rel = name[len(strip):].lstrip("/")
            if not rel or rel == ".":
                continue
            path = f"{PREFIX}{rel}"
            if m.isdir():
                self.entries.setdefault(path, ("dir", 0o755, None, None))
            elif m.issym():
                self.entries[path] = ("sym", 0o777, None, m.linkname)
            elif m.islnk():
                lnk = m.linkname
                if lnk.startswith("./"):
                    lnk = lnk[2:]
                self.entries[path] = ("lnk", m.mode & 0o7777, None, f"{PREFIX}{lnk[len(strip):].lstrip('/')}")
            elif m.isfile():
                data = tf.extractfile(m).read()
                kind = "file"
                if patch_elf and data[:4] == b"\x7fELF" and b"\0" in data[:4096]:
                    patched = patch_runpath_bytes(data, runpath_for(path))
                    if patched is not None:
                        data = patched
                        n_patch += 1
                self.entries[path] = (kind, m.mode & 0o7777, data, None)
            # 其它类型（dev/fifo）忽略
        return n_patch

    def add_bytes(self, path: str, data: bytes, mode=0o644):
        self.entries[path] = ("file", mode, data, None)

    def add_dir_tree(self, src_dir: Path, mount: str, skip_names: set[str] = frozenset()):
        """把本地目录原样加进树（Windows 上没有 symlink，这里只会遇到普通文件/目录）。"""
        for p in sorted(src_dir.rglob("*")):
            if any(part in skip_names for part in p.parts[len(src_dir.parts):]):
                continue
            rel = p.relative_to(src_dir).as_posix()
            path = f"{mount}/{rel}"
            if p.is_dir():
                self.entries.setdefault(path, ("dir", 0o755, None, None))
            elif p.is_file():
                self.entries[path] = ("file", 0o755 if p.suffix in (".js", ".mjs", ".cjs") and os.access(p, os.X_OK) else 0o644, p.read_bytes(), None)

    def write(self, out: Path):
        out.parent.mkdir(parents=True, exist_ok=True)
        with tarfile.open(out, "w:gz", compresslevel=6) as tf:
            for path in sorted(self.entries):
                kind, mode, data, target = self.entries[path]
                ti = tarfile.TarInfo(path)
                ti.mode = mode
                ti.uid = ti.gid = 0
                ti.uname = ti.gname = ""
                if kind == "dir":
                    ti.type = tarfile.DIRTYPE
                    tf.addfile(ti)
                elif kind == "sym":
                    ti.type = tarfile.SYMTYPE
                    ti.linkname = target
                    tf.addfile(ti)
                elif kind == "lnk":
                    ti.type = tarfile.LNKTYPE
                    ti.linkname = target
                    tf.addfile(ti)
                else:
                    ti.type = tarfile.REGTYPE
                    ti.size = len(data)
                    tf.addfile(ti, io.BytesIO(data))


# ---------- 主流程 ----------

def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(REPO / "app" / "android" / "app" / "src" / "main" / "assets" / "runtime.bin"),
                    help="放原生 assets 目录（非 pubspec assets）：aapt 对 .bin 不压缩，首启直接流式解 tar")
    ap.add_argument("--skip-pi", action="store_true")
    ap.add_argument("--extra", nargs="*", default=[], help="额外 Termux 包名")
    args = ap.parse_args()

    lock = load_lock()
    idx = fetch_packages_index()
    skip = set(lock.get("skip_packages", []))
    pkgs = lock["termux_packages"] + args.extra
    order = closure(pkgs, idx, skip)
    print(f"[pack] {len(order)} packages: {' '.join(order)}")

    tree = Tree()
    # 写回时保留手写的键（skip_packages / exclude_prefixes / _comment），只更新版本表
    lock_out = {k: v for k, v in lock.items() if k not in ("termux_versions", "pi_version")}
    lock_out["termux_versions"] = {}
    n_patch = 0
    for p in order:
        data = download_deb(idx[p])
        lock_out["termux_versions"][p] = idx[p]["Version"]
        n_patch += tree.add_tar(deb_data_tar(data), "data/data/com.termux/files")
    print(f"[pack] ELF RUNPATH patched: {n_patch}")

    # 过滤用不上的东西（文档/头文件/Termux APP 专用脚本）
    excludes = lock.get("exclude_prefixes", [])
    for path in list(tree.entries):
        if any(path.startswith(f"{PREFIX}{x}") for x in excludes):
            del tree.entries[path]

    if not args.skip_pi:
        pkg = (VENDOR_PI / "package.json").read_bytes()
        tree.add_bytes(f"{PREFIX}usr/engine/package.json", pkg)
        pi_ver = json.loads(pkg)["dependencies"]["@earendil-works/pi-coding-agent"]
        lock_out["pi_version"] = pi_ver
        # 整包 vendor/pi 的 node_modules（Windows 上只有普通文件，无 symlink 问题）
        tree.add_bytes(f"{PREFIX}usr/engine/package.json", pkg)
        tree.add_dir_tree(VENDOR_PI / "node_modules", f"{PREFIX}usr/engine/node_modules", skip_names={".cache", ".package-lock.json"})
        print(f"[pack] pi {pi_ver} from {VENDOR_PI}")

    # 桥接脚本（契约 v0 服务端），与 node_modules 同级 → PI_CLI 相对路径成立
    bridge = (HERE.parent / "pf-bridge.mjs").read_bytes()
    tree.entries[f"{PREFIX}usr/engine/pf-bridge.mjs"] = ("file", 0o755, bridge, None)
    print(f"[pack] pf-bridge.mjs {len(bridge)} bytes")

    out = Path(args.out)
    tree.write(out)
    sha = hashlib.sha256(out.read_bytes()).hexdigest()
    (HERE / "payload.sha256").write_text(f"{sha}  {out.name}\n", encoding="utf-8")
    LOCK.write_text(json.dumps(lock_out, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"[pack] wrote {out} ({out.stat().st_size/1e6:.1f} MB) sha256={sha[:16]}…")
    return 0


if __name__ == "__main__":
    sys.exit(main())
