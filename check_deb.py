#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI 用：检查打出来的 deb 能不能装进 Dopamine（rootless）

检查项：
  1) data.tar / control.tar 必须是 gzip（iOS 的 dpkg 不认 lzma/xz）
  2) dylib 与 plist 必须落在 /var/jb 下
  3) dylib 的 LC_LOAD_DYLIB 不能指向 rootful 的 /Library/Frameworks/CydiaSubstrate
     —— 这条是「装了但完全不生效」的真凶：rootless 下该路径不存在，dyld 加载失败
用法：python3 check_deb.py packages/xxx.deb
"""
import sys, io, struct, tarfile


def ar_members(blob):
    assert blob[:8] == b"!<arch>\n", "不是 ar 包"
    off, out = 8, {}
    while off + 60 <= len(blob):
        hdr = blob[off:off + 60]
        name = hdr[0:16].decode("ascii", "replace").strip().rstrip("/")
        size = int(hdr[48:58].decode("ascii", "replace").strip() or 0)
        out[name] = blob[off + 60:off + 60 + size]
        off += 60 + size + (size % 2)
    return out


def tar_text(blob, suffix):
    t = tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz")
    for m in t.getmembers():
        if m.isfile() and m.name.endswith(suffix):
            return t.extractfile(m).read().decode("utf-8", "replace")
    return ""


def dylib_deps(dylib):
    """列出 Mach-O（含 fat）里所有 LC_LOAD_DYLIB 路径"""
    deps = []
    magic = struct.unpack(">I", dylib[:4])[0]
    slices = []
    if magic in (0xcafebabe, 0xcafebabf):
        n = struct.unpack(">I", dylib[4:8])[0]
        for i in range(n):
            _, _, off, size, _ = struct.unpack(">iiIII", dylib[8 + i * 20: 8 + i * 20 + 20])
            slices.append(dylib[off:off + size])
    else:
        slices.append(dylib)
    for sl in slices:
        if struct.unpack("<I", sl[:4])[0] != 0xfeedfacf:
            continue
        ncmds = struct.unpack("<I", sl[16:20])[0]
        p = 32
        for _ in range(ncmds):
            cmd, cmdsize = struct.unpack("<II", sl[p:p + 8])
            if cmd == 0xC:  # LC_LOAD_DYLIB
                noff = struct.unpack("<I", sl[p + 8:p + 12])[0]
                s = sl[p + noff:p + cmdsize].split(b"\x00")[0].decode("utf-8", "replace")
                if s and s not in deps:
                    deps.append(s)
            p += cmdsize
    return deps


def main(path):
    blob = open(path, "rb").read()
    m = ar_members(blob)
    print("ar 成员:", list(m))
    assert "debian-binary" in m, "缺 debian-binary"
    assert "data.tar.gz" in m, "data.tar 不是 gzip —— iOS 上装不了！成员是 %s" % list(m)
    assert "control.tar.gz" in m, "control.tar 不是 gzip"

    t = tarfile.open(fileobj=io.BytesIO(m["data.tar.gz"]), mode="r:gz")
    names = [x.name for x in t.getmembers()]
    print("安装内容:")
    for n in names:
        print("   ", n)

    dylib = None
    for x in t.getmembers():
        if x.isfile() and x.name.endswith(".dylib"):
            dylib = t.extractfile(x).read()
    assert dylib is not None, "缺 dylib"
    assert any(n.endswith("YZZHook.plist") for n in names), "缺过滤 plist"
    bad = [n for n in names if "DynamicLibraries" in n and not n.startswith("./var/jb")]
    assert not bad, "有文件落在 rootful 路径（缺 /var/jb 前缀）: %s" % bad

    deps = dylib_deps(dylib)
    print("dylib 依赖:")
    for d in deps:
        print("   ", d)
    rootful = [d for d in deps if d.startswith("/Library/Frameworks/CydiaSubstrate")]
    assert not rootful, ("dylib 链接了 rootful 的 substrate 路径 %s —— rootless 下加载必失败，"
                         "需要在 Makefile 里设 THEOS_PACKAGE_SCHEME=rootless 重新编译" % rootful)
    if any(d.startswith("/var/jb/") for d in deps):
        print("✓ substrate 依赖指向 /var/jb，rootless 正确")

    ctl = tar_text(m["control.tar.gz"], "control")
    for line in ctl.splitlines():
        if line.startswith(("Package:", "Version:", "Architecture:", "Depends:")):
            print("  ", line)
    assert "Architecture: iphoneos-arm64" in ctl, "架构字段必须是 iphoneos-arm64"
    print("CHECK OK：rootless + gzip + substrate 路径正确，可以装")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "packages/YZZHook.deb"))
