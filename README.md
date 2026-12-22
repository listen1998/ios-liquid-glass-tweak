# iOS Liquid Glass Tweak（iOS 26+）

面向非越狱（Jailed）自签场景的 **零外部依赖 `.dylib` 动态注入库**，使用纯 Objective-C Runtime Method Swizzling + iOS 26+ 原生 `UIGlassEffect` / `UITabBar` API，不依赖 CydiaSubstrate / ElleKit，也不需要 JIT。

## 核心功能

- **原生 `UITabBar` / `UINavigationBar`**：自动应用 iOS 26+ `UIGlassEffect` 悬浮胶囊背景（低版本系统回退为系统材质模糊）。
- **`QKCloudHomeBottomBar` 适配**：
  - 彻底隐藏宿主原底栏并保留点击事件转发与角标同步；
  - 替换为系统原生 iOS 26 `UITabBar`（具备液态玻璃悬浮胶囊与水滴滑动透镜）；
  - 自动延伸内容区容器与内部滚动视图底部 `contentInset` 实现穿透效果；
  - 仅对 `QKCloudFlutterTabViewController` 下的 `FlutterView` 消除底部 `safeAreaInsets`（避免 `sab=34` 传入 Dart `MediaQuery.padding.bottom` 产生 34pt 底部留白）并触发 `updateViewportMetricsIfNeeded` 同步；
  - 从宿主视图树提取真实图标，并合成「我的」Tab 的圆形头像 + 外框 + 底部角标（启动与切换后自动延迟同步）。

## 目录结构

```text
.
├── Makefile                         # macOS 本地一键构建 / 检查入口
├── scripts/
│   ├── build.sh                     # clang 编译 arm64 .dylib + strip + 零依赖校验
│   └── inspect_ipa.sh               # 拆包检查 cryptid / SDK / Info.plist
├── src/
│   ├── SwizzleHelper.{h,m}          # 安全的纯 ObjC Method Swizzling 封装
│   ├── GlassNavBar.{h,m}            # UIGlassEffect 封装与 QKCloudHomeBottomBar 原生 UITabBar 适配
│   ├── AppBarHooks.{h,m}            # QKCloudHomeBottomBar.layoutSubviews Hook
│   └── Tweak.m                      # __attribute__((constructor)) 入口
└── .github/workflows/
    ├── build-dylib.yml              # 云端自动编译出 .dylib（推代码即构建）
    └── inject-ipa.yml               # 可选手动 Workflow：拉取直链脱壳 IPA 并用 cyan 自动注入
```

## 编译与使用

### 1. 编译 `.dylib`

- **macOS + Xcode**：
  ```bash
  make build
  # 产物位于 dist/LiquidGlassTweak.dylib
  ```
- **GitHub Actions（Windows / Linux）**：
  推送到 `main` 后，**Build dylib** workflow 会自动在 `macos-latest` 编译并上传 `LiquidGlassTweak-dylib` Artifact。

### 2. 注入并自签安装

将已脱壳 `.ipa` 和 `dist/LiquidGlassTweak.dylib` 导入签名工具（仅注入主二进制，**不要**注入 `.appex` 插件扩展），重新签名安装即可使用。

## 注意事项

- 若运行在 iOS 26 以下系统或无 `UIGlassEffect` 的环境，自动回退为 `UIBlurEffectStyleSystemUltraThinMaterial`。
- 仅链接系统框架：`Foundation`、`UIKit`、`CoreGraphics`、`QuartzCore`。
