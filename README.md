# iOS Liquid Glass Tweak 工程骨架（iOS 26+）

面向非越狱（Jailed）自签场景的 **零外部依赖 `.dylib` 动态注入库** 工程骨架，使用纯 Objective-C Runtime Method Swizzling + iOS 26+ 原生 `UIGlassEffect` API，不依赖 CydiaSubstrate / ElleKit，也不需要 JIT。

## 目录结构

```text
.
├── Makefile                         # macOS 本地一键构建 / 检查入口
├── scripts/
│   ├── build.sh                     # clang 编译 arm64 .dylib + strip + 零依赖校验
│   └── inspect_ipa.sh               # 拆包检查 cryptid / SDK / Info.plist
├── src/
│   ├── SwizzleHelper.{h,m}          # 安全的纯 ObjC Method Swizzling 封装
│   ├── GlassNavBar.{h,m}            # iOS 26+ UIGlassEffect 悬浮胶囊导航栏封装
│   ├── DebugOverlay.{h,m}           # 启动提示条 + 三指长按设置面板 + 视图类名扫描
│   └── Tweak.m                      # __attribute__((constructor)) 入口
└── .github/workflows/
    ├── build-dylib.yml              # 云端自动编译出 .dylib（推代码即构建）
    └── inject-ipa.yml               # 可选手动 Workflow：拉取直链脱壳 IPA 并用 cyan 自动注入
```

## 快速上手

### 1. 检查手里的 IPA（可选，macOS）

```bash
make inspect IPA=/path/to/your.ipa
```

确认输出中的 `cryptid` 为 `0`（已脱壳），并查看 `LC_BUILD_VERSION` 的 `sdk` 版本及 `Info.plist` 里是否存在 `UIDesignRequiresCompatibility`。

### 2. 编译 `.dylib`

- **有 macOS + Xcode**：
  ```bash
  make build
  # 产物位于 dist/LiquidGlassTweak.dylib
  ```
- **无 macOS（Windows / Linux）**：
  每次 `git push` 到 `main` 分支后，GitHub Actions 的 **Build dylib** 会自动在 `macos-latest` 上编译，直接在 Actions 页面下载 Artifact 即可得到 `LiquidGlassTweak.dylib`。

### 3. 注入并自签安装

- **方式 A（推荐，最省事）**：把原脱壳 `.ipa` 和 `dist/LiquidGlassTweak.dylib` 导入 Feather / ESign / Sideloadly / LiveContainer，在“注入动态库 / Tweaks”中选择该 `.dylib`，签名安装到手机。
- **方式 B（命令行 `cyan`）**：
  ```bash
  pipx install --force https://github.com/asdfzxcvbn/pyzule-rw/archive/main.zip
  cyan -h
  ```
  或直接使用仓库内置的 **Build & Inject IPA (optional)** 手动 Workflow（注意只用于你自己的已脱壳测试包，不要把 IPA 提交进仓库）。

### 4. 真机验证与调试

打开 App 后：
- **启动 1.5 秒后**：顶部会短暂弹出绿色提示条 `LiquidGlassTweak 已加载 · UIGlassEffect 就绪`。
- **任意界面三指长按 0.8 秒**：弹出设置面板，可以：
  - 实时开启 / 关闭液态玻璃效果
  - 切换 `regular` / `clear` 高透玻璃风格
  - 开关 `interactive` 交互弹性
  - 一键扫描并复制当前页面疑似导航栏/底栏的真实类名

如果目标 App 使用的是 **自定义底栏 / SwiftUI / Flutter / RN**（默认 Hook 的 `UITabBar` / `UINavigationBar` 未生效），可以用上面的扫描功能或注入 FLEX 拿到真实类名，然后在 `src/Tweak.m` 中扩展对应的 Swizzling，复用 `src/GlassNavBar.m` 里的 `UIGlassEffect` 封装即可。

## 注意事项

- 只注入主二进制，**不要**注入到 `.appex` 插件扩展中。
- `inject-ipa.yml` 里调用的 `cyan` 参数如果随上游版本变化，请以 `cyan -h` 输出为准调整。
- 若运行在 iOS 26 以下系统或无 `UIGlassEffect` 的环境，代码会自动回退为 `UIBlurEffectStyleSystemUltraThinMaterial` 并保持零崩溃。
- 若当前 GitHub Actions `macos-latest` 尚未默认安装 iOS 26 SDK，`scripts/build.sh` 会发出 warning 并临时以 Runner 最高 SDK 版本编译验证；运行时在 iOS 26+ 真机上仍会通过 `NSClassFromString(@"UIGlassEffect")` 启用真正的原生液态玻璃。
