#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 用户可在调试面板中切换的配置键（存储在 NSUserDefaults）。
extern NSString * const LGTConfigEnabledKey;       // BOOL, 默认 YES
extern NSString * const LGTConfigUseClearStyleKey; // BOOL, 默认 NO (regular)
extern NSString * const LGTConfigInteractiveKey;   // BOOL, 默认 YES
extern NSString * const LGTConfigShowBadgeKey;     // BOOL, 默认 YES

/// 当前运行时是否具备 iOS 26+ 原生 UIGlassEffect 能力。
BOOL LGT_IsNativeLiquidGlassAvailable(void);

/// 为 UITabBar 应用原生 iOS 26+ Liquid Glass 悬浮胶囊背景。
void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar);

/// 为 UINavigationBar 应用原生 iOS 26+ Liquid Glass 悬浮背景。
void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar);

/// 立即刷新当前所有窗口中的 UITabBar 与 UINavigationBar 样式。
void LGT_RefreshAllBars(void);

NS_ASSUME_NONNULL_END
