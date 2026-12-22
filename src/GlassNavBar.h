#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 用户可在调试面板中切换的配置键（存储在 NSUserDefaults）。
extern NSString * const LGTConfigEnabledKey;            // BOOL, 默认 YES（总开关 / 原生栏）
extern NSString * const LGTConfigQKBottomBarEnabledKey; // BOOL, 默认 YES（已精准适配的 QKCloudHomeBottomBar）
extern NSString * const LGTConfigTabBarModeKey;         // NSInteger, 默认 0（0=原生 UITabBar 真图标+滑动, 1=自绘悬浮滑块玻璃栏, 2=原地 UIGlassEffect 胶囊）
extern NSString * const LGTConfigExtendContentKey;      // BOOL, 默认 YES（把内容区延伸到底部实现玻璃穿透）
extern NSString * const LGTConfigCustomBarsEnabledKey;  // BOOL, 默认 NO（其他未精调自定义栏）
extern NSString * const LGTConfigHighlightBarsKey;      // BOOL, 默认 NO（给目标自定义栏加彩色定位框）
extern NSString * const LGTConfigUseClearStyleKey;      // BOOL, 默认 NO (regular)
extern NSString * const LGTConfigInteractiveKey;        // BOOL, 默认 YES
extern NSString * const LGTConfigShowBadgeKey;          // BOOL, 默认 YES

typedef NS_ENUM(NSInteger, LGTTabBarMode) {
    LGTTabBarModeNativeUITabBar = 0, // 系统原生 UITabBar（真实 iOS 26 水滴透镜滑动 + 原图标）
    LGTTabBarModeFloatingPill   = 1, // 自绘悬浮液态玻璃胶囊（弹簧跟手滑块 + 原图标）
    LGTTabBarModeInPlaceGlass   = 2, // 保留原按钮，原地 UIGlassEffect 胶囊（无滑块）
};

/// 标记本插件插入的玻璃视图 / 原生 TabBar / 自绘悬浮底栏 tag，避免调试导出或去背景逻辑误伤。
static const NSInteger LGTGlassViewTag = 2026026;
static const NSInteger LGTNativeTabBarTag = 2026027;
static const NSInteger LGTFloatingTabBarTag = 2026028;

typedef NS_ENUM(NSInteger, LGTGlassBarStyle) {
    LGTGlassBarStylePill = 0,     // 全圆角胶囊（height * 0.5）
    LGTGlassBarStyleRoundedRect,  // 连续圆角矩形（使用 cornerRadius）
    LGTGlassBarStyleTopSheet,     // 贴顶面板（仅底部两角圆角）
};

/// 当前运行时是否具备 iOS 26+ 原生 UIGlassEffect 能力。
BOOL LGT_IsNativeLiquidGlassAvailable(void);

/// 为 UITabBar 应用原生 iOS 26+ Liquid Glass 悬浮胶囊背景。
void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar);

/// 为 UINavigationBar 应用原生 iOS 26+ Liquid Glass 悬浮背景。
void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar);

/// 为已完成子视图分析的 QKCloudHomeBottomBar 应用精准的原生 Liquid Glass 悬浮胶囊底栏。
void LGT_ApplyLiquidGlassToQKBottomBar(UIView *bar);

/// 为任意自定义导航栏/底栏 UIView 应用原生 Liquid Glass 背景，并保守地透明化明显背景层。
void LGT_ApplyLiquidGlassToCustomBar(UIView *bar,
                                     UIEdgeInsets insets,
                                     CGFloat cornerRadius,
                                     LGTGlassBarStyle style);

/// 移除视图上由本插件添加的液态玻璃层，并恢复被修改的原始背景状态。
void LGT_RemoveLiquidGlassFromView(UIView *view);

/// 立即刷新当前所有窗口中的 UITabBar、UINavigationBar 以及已命中自定义栏样式。
void LGT_RefreshAllBars(void);

NS_ASSUME_NONNULL_END
