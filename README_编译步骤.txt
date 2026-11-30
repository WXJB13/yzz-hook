YZZHook 云编译 —— 完整操作步骤
================================

目标：把 YZZHook.xm 编译成 .deb，装进 iPad 的 Sileo，
实现和鹰爪原插件一样的「进程内读商品详情响应」。

【前置】需要一个 GitHub 账号（免费）。没有就去 github.com 注册。


第 1 步：建仓库
----------------
浏览器打开 https://github.com/new
  Repository name 填：yzz-hook   （任意英文名）
  Public / Private 选 Public（私有仓库 Actions 额度少，公开免费）
  不要勾 "Add a README file"
  点 Create repository


第 2 步：上传文件
----------------
把这 4 个文件拖进网页上传区：
  YZZHook.xm
  Makefile
  control
  .github/workflows/build.yml   （注意是隐藏目录，整个 .github 文件夹一起拖）

上传后仓库根目录应该是：
  .github/workflows/build.yml
  YZZHook.xm
  Makefile
  control

点 Commit changes。


第 3 步：等编译
----------------
仓库页面顶部点「Actions」标签
左侧选「Build YZZHook (.deb)」
右侧点「Run workflow」→ 绿按钮「Run workflow」
等 3-8 分钟，进度条跑完显示绿色对勾。

如果红色叉：
  点进去看日志，把最后 20 行发我。


第 4 步：下载 .deb
------------------
编译成功后，在本次运行页面往下拉，
「Artifacts」区域有 YZZHook-deb，点它下载（是个 zip）。
解压得到 com.local.yzzhook_1.0_iphoneos-arm64.deb 之类的文件。


第 5 步：装到 iPad
------------------
方式 A：AirDrop / 邮件把 .deb 发到 iPad → 用 Filza 打开 → 安装
方式 B：Sileo → 右上角设置 → Install Local Package → 选 .deb
装完重启越狱（Dopamine → Jailbreak）。


第 6 步：验证
--------------
1. iPad 打开拼多多，人工点一个商品详情
2. iPad 上用 Filza 看 /var/mobile/Documents/yz_queue/
   有没有出现 <goods_id>.json 文件
3. 有文件 = Tweak 成功，采集端通了

然后把 yz_upload.sh 的 CACHE_DIR 指向这个目录，
电脑起 yz_own_server.py，脚本会把 json 推到 :8080。


【常见问题】

Q：Actions 报 "THEOS not found"
A：workflow 里已经设置，检查 build.yml 第 13 行是否完整上传。

Q：编译报 SDK 相关错误
A：把日志发我，可能需要指定 SDK 版本。

Q：装完 .deb 拼多多没反应
A：确认 Dopamine 越狱状态正常、Tweak 开关打开（设置里找 YZZHook）。

Q：队列目录没文件
A：用 Filza 确认目录权限；或把 kQueue 改成
   /var/jb/var/mobile/Documents/yz_queue 再重编译。
