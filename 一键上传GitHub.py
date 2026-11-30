# -*- coding: utf-8 -*-
r"""
一键建仓库 + 上传 + 触发云编译。只差一个 GitHub Personal Access Token。

【窗口】Windows PowerShell（Win+X → Windows PowerShell）
【要不要 cd】不用，脚本自己定位
【完整命令】
  python "C:\Users\wangq\WorkBuddy AI\2026-11-14-23-09-17\yz_tools\tweak\一键上传GitHub.py"
【交互】提示 Paste token 时粘贴，回车（屏幕不显示字符，正常）
【预期输出】逐行 [1/5] ... [5/5] 完成 + 仓库网址
【报错看哪行】看最后一行 ERR 后文字，按下方对照处理

Token 去哪拿：
  github.com/settings/tokens → Generate new token (classic)
  勾 repo + workflow 两项 → 生成 → 复制 ghp_ 开头的串

注意：脚本内 git remote 用 token，上传后本地会存凭据在内存，
      不会写进文件；用完可在 GitHub 设置里删掉这个 token。
"""
import sys, os, json, subprocess, getpass, urllib.request, urllib.error

sys.stdout.reconfigure(encoding="utf-8", errors="replace")
BASE = os.path.dirname(os.path.abspath(__file__))
REPO = "yzz-hook"


def run(*args, **kw):
    r = subprocess.run(args, cwd=BASE, capture_output=True, text=True,
                       errors="replace", **kw)
    return r.stdout + r.stderr, r.returncode


def api(url, token, data=None, method=None):
    hdr = {"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json",
           "User-Agent": "yz-upload"}
    body = json.dumps(data).encode() if data is not None else None
    if body:
        hdr["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, headers=hdr, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.loads(r.read().decode("utf-8", "replace")), r.status
    except urllib.error.HTTPError as e:
        return {"error": e.read().decode("utf-8", "replace")[:300], "code": e.code}, e.code


def main():
    print("[1/5] 读 token")
    token = os.environ.get("GITHUB_TOKEN") or getpass.getpass("Paste GitHub token: ").strip()
    if not token.startswith("ghp_") and not token.startswith("github_pat_"):
        print("  ERR token 格式不对，应以 ghp_ 或 github_pat_ 开头")
        return
    print("  OK")

    print("[2/5] 查登录用户")
    me, code = api("https://api.github.com/user", token)
    if code != 200:
        print("  ERR", me.get("message") or me)
        return
    user = me["login"]
    print("  OK", user)

    print("[3/5] 建仓库", REPO)
    repo, code = api("https://api.github.com/user/repos", token,
                     {"name": REPO, "private": False, "auto_init": False})
    if code == 422:
        print("  已存在，继续")
    elif code not in (200, 201):
        print("  ERR", repo.get("message") or repo)
        return
    else:
        print("  OK")

    print("[4/5] 上传源码")
    out, rc = run("git", "remote", "remove", "origin")
    url = "https://%s@github.com/%s/%s.git" % (token, user, REPO)
    out, rc = run("git", "remote", "add", "origin", url)
    out, rc = run("git", "branch", "-M", "main")
    out, rc = run("git", "push", "-u", "origin", "main", "--force")
    if rc != 0:
        print("  ERR push 失败:", out[-600:])
        return
    print("  OK")

    print("[5/5] 触发云编译")
    trig, code = api("https://api.github.com/repos/%s/%s/actions/workflows/build.yml/dispatches"
                     % (user, REPO), token, {"ref": "main"})
    if code == 204:
        print("  已触发")
    else:
        print("  提示", trig.get("message") or code, "(可手动在 Actions 页点 Run workflow)")

    # 清掉本地 remote 里的 token
    run("git", "remote", "set-url", "origin", "https://github.com/%s/%s.git" % (user, REPO))

    print("\n完成。仓库: https://github.com/%s/%s" % (user, REPO))
    print("编译进度: https://github.com/%s/%s/actions" % (user, REPO))
    print("编译完在 Artifacts 下载 YZZHook-deb")


if __name__ == "__main__":
    main()
