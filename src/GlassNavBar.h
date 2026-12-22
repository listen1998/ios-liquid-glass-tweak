#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 标记本插件插入的玻璃视图 / 原生 TabBar tag，避免重复处理。
static const NSInteger LGTGlassViewTag = 2026026;
static const NSInteger LGTNativeTabBarTag = 2026027;

/// 当前运行时是否具备 iOS 26+ 原生 UIGlassEffect 能力。
BOOL LGT_IsNativeLiquidGlassAvailable(void);

/// 为原生 UITabBar 应用 iOS 26+ Liquid Glass 悬浮胶囊背景。
void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar);

/// 为原生 UINavigationBar 应用 iOS 26+ Liquid Glass 悬浮背景。
void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar);

/// 为自定义底栏 QKCloudHomeBottomBar 替换为系统原生 iOS 26+ Liquid Glass UITabBar。
void LGT_ApplyLiquidGlassToQKBottomBar(UIView *bar);

NS_ASSUME_NONNULL_END
