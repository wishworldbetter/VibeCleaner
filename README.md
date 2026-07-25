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

- [ ] 打包成 .app(Developer ID 签名 + 公证),沙盒外分发
- [ ] node_modules / 本地 DerivedData 深度扫描(npkill 式)
- [ ] 自定义规则(用户可增删路径)
- [ ] 定期扫描提醒(菜单栏常驻)
