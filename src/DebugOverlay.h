#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装调试辅助入口：
/// 1. 首次启动在屏幕顶部弹出简短提示条（确认 dylib 已加载 & UIGlassEffect 状态）；
/// 2. 给主窗口绑定“三指长按”手势，随时打开插件开关面板或打印当前视图层级。
void LGT_InstallDebugOverlay(void);

NS_ASSUME_NONNULL_END
