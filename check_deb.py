#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI 用：检查打出来的 deb 能不能装进 Dopamine（rootless）
  - data.tar 必须是 gzip（iOS dpkg 不认 lzma/xz）
  - 文件必须落在 /var/jb 下
  - 必须带 YZZHook.plist 过滤表
用法：python3 check_deb.py packages/YZZHook.deb
"""
import sys, io, tarfile, gzip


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
    assert any(n.endswith("YZZHook.dylib") for n in names), "缺 dylib"
    assert any(n.endswith("YZZHook.plist") for n in names), "缺过滤 plist"
    bad = [n for n in names if "DynamicLibraries" in n and not n.startswith("./var/jb")]
    assert not bad, "有文件落在 rootful 路径（缺 /var/jb 前缀）: %s" % bad

    c = tarfile.open(fileobj=io.BytesIO(m["control.tar.gz"]), mode="r:gz")
    ctl = c.extractfile(c.getmembers()[0]).read().decode("utf-8", "replace")
    for line in ctl.splitlines():
        if line.startswith(("Package:", "Version:", "Architecture:", "Depends:")):
            print("  ", line)
    assert "Architecture: iphoneos-arm64" in ctl, "架构字段必须是 iphoneos-arm64"
    print("CHECK OK：rootless + gzip，可以装")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "packages/YZZHook.deb"))
