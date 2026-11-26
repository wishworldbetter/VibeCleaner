# VibeCleaner

**Reclaim your disk from vibe coding.** A native macOS cleaner for developer caches — Xcode DerivedData, AI coding session logs, git worktrees, browser caches, and more.

为 vibe coding 时代打造的 macOS 磁盘清理工具:Xcode 缓存、AI 编程会话记录、git worktrees、浏览器缓存等,按安全等级分类,一目了然,安全清理。纯 Swift + SwiftUI 实现。

## Download 下载

- 官网 / Website: **[vibecleaner.app](https://vibecleaner.app)**
- 直接下载 / Direct: **[vibecleaner.app/download](https://vibecleaner.app/download)**
- 或从本仓库 [Releases](../../releases) 页面下载

Signed & notarized with Developer ID. 已签名并通过 Apple 公证。

## 从源码运行

需要 macOS 15+ 与 Swift 6 工具链(Xcode 16 或更新)。

```sh
swift run VibeCleaner
```

## 测试

```sh
swift test
```

## 打包分发

`scripts/package.sh` 把 SwiftPM 产物组成 `.app`,用 Developer ID 签名,可选公证 + 打 DMG。

```sh
scripts/package.sh                     # 通用二进制 + 组包 + 签名 → dist/VibeCleaner.app
scripts/package.sh --notarize          # 追加公证 + 装订票据
scripts/package.sh --notarize --dmg    # 再打一个签名 + 公证过的 DMG
scripts/package.sh --arch arm64        # 只出 Apple Silicon
```

首次公证前存一次凭据(进钥匙串,之后不用再输),再用 `NOTARY_PROFILE` 指向它:

```sh
xcrun notarytool store-credentials <凭据名> \
  --apple-id <Apple ID> --team-id <Team ID> --password <App 专用密码>
NOTARY_PROFILE=<凭据名> VERSION=x.y.z scripts/package.sh --notarize --dmg
```

App 专用密码在 [account.apple.com](https://account.apple.com) 「登录与安全 → App 专用密码」生成。

`CFBundleVersion` 取自 `git rev-list --count HEAD`,Sparkle 靠它比较新旧版本,
所以**不要改写或压缩 main 的历史**,否则 build 号倒退,已安装的用户收不到更新。

### 自行分发(fork)

`scripts/package.sh` 里有几项是官方发布专用的,自己出包分发前要换掉:

- `BUNDLE_ID`:环境变量覆盖,换成你自己的
- Info.plist 里的 `SUFeedURL`、`SUPublicEDKey`,以及 `generate_appcast` 的 `--download-url-prefix`:
  不换的话,你打出的包会去 vibecleaner.app 检查更新、并接受官方签名的更新包。
  用 Sparkle 自带的 `generate_keys`(在 `.build/artifacts/sparkle/Sparkle/bin/`)生成自己的密钥对
- `SIGN_IDENTITY`:默认自动取钥匙串里第一张 Developer ID Application 证书

### 图标

`assets/AppIcon.png` 是打包脚本的输入(1024×1024,带 alpha),打包时自动转 icns。
换图标时用 `scripts/make-appicon.py` 把原图规整成规范尺寸,别直接丢原图进去:

```sh
python3 scripts/make-appicon.py 原图.png                 # 自动探测边框
python3 scripts/make-appicon.py 原图.png --box l,t,r,b   # 原图有装饰性外框线时手动指定
```

脚本做三件事:裁掉圆角方以外的一切并补上 alpha(否则 Dock 里是个黑方块)、
把形状换成苹果规范的 squircle、按 824/1024 的比例居中留白。

要点:

- 签名带 `--options runtime`(Hardened Runtime)和 `--timestamp`,这两条是公证的硬性前提
- 不开沙盒 —— 沙盒里读不到 `~/Library/Caches` 之外的路径,也调不了 `docker` / `git`
- 嵌套的 `VibeCleaner_VibeCleanerApp.bundle`(`Bundle.module` 的落点)必须先单独签,再签外层 `.app`
- 用户首次清理其他 App 的容器目录时,需在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」里放行

## 架构

```
Sources/
├── CleanerCore/          # 核心库(无 UI 依赖)
│   ├── CleanRule.swift       # 规则模型:路径模式 + 安全等级 + 说明
│   ├── BuiltinRules.swift    # 内置规则:Xcode / 包管理器 / 容器工具
│   ├── PathExpander.swift    # ~ 与通配符展开
│   ├── DirectorySizer.swift  # 递归统计磁盘占用(分配大小)
│   ├── CacheScanner.swift    # 并发扫描,AsyncStream 渐进产出
│   └── Cleaner.swift         # 清理执行:废纸篓 / 直接删除,支持 dry-run
└── VibeCleanerApp/       # SwiftUI 界面
```

## 安全等级

- **安全**:删除后对应工具自动重建(DerivedData、npm 缓存等),扫描完默认勾选
- **谨慎**:可删但有代价(Archives 含发布版 dSYM、Gradle 重建慢等),需手动勾选
- **仅报告**:只统计大小不删除(Docker 虚拟磁盘、模拟器设备、Ollama 模型),提示用官方命令清理

## 后续计划

- [x] 打包成 .app(Developer ID 签名 + 公证),沙盒外分发
- [ ] node_modules / 本地 DerivedData 深度扫描(npkill 式)
- [ ] 自定义规则(用户可增删路径)
- [ ] 定期扫描提醒(菜单栏常驻)

## 商标说明 / Trademarks

界面中的第三方 logo(`Sources/VibeCleanerApp/Resources/BrandIcons/`,由 `scripts/fetch-brand-icons.py` 从 [Iconify](https://iconify.design) 拉取)归各自所有者,仅用于标识对应工具,不代表任何背书或关联。

Third-party logos are trademarks of their respective owners, used for identification only. No endorsement or affiliation is implied.

## License

[GNU General Public License v3.0](LICENSE)
