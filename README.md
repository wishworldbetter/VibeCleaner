# VibeCleaner

macOS 开发者缓存清理工具:扫描 Xcode、包管理器、容器工具等产生的缓存垃圾,按安全等级分类,一键清理。纯 Swift + SwiftUI 实现。

## 运行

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

首次公证前存一次凭据(进钥匙串,之后不用再输):

```sh
xcrun notarytool store-credentials vibecleaner-notary \
  --apple-id <Apple ID> --team-id DM5Z8Y9C3V --password <App 专用密码>
```

App 专用密码在 [account.apple.com](https://account.apple.com) 「登录与安全 → App 专用密码」生成。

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
