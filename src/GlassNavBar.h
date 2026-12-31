#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 标记本插件插入的玻璃视图 / 原生 TabBar / 收起胶囊 / 加号玻璃视图 tag，避免重复处理。
static const NSInteger LGTGlassViewTag = 2026026;
static const NSInteger LGTNativeTabBarTag = 2026027;
static const NSInteger LGTCollapsedPillTag = 2026028;
static const NSInteger LGTPlusGlassViewTag = 2026029;
static const NSInteger LGTCollapsedPlusTag = 2026030;

/// 当前运行时是否具备 iOS 26+ 原生 UIGlassEffect 能力。
BOOL LGT_IsNativeLiquidGlassAvailable(void);

/// 为原生 UITabBar 应用 iOS 26+ Liquid Glass 悬浮胶囊背景。
void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar);

/// 为原生 UINavigationBar 应用 iOS 26+ Liquid Glass 悬浮背景。
void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar);

/// 为自定义底栏 QKCloudHomeBottomBar 替换为系统原生 iOS 26+ Liquid Glass UITabBar。
void LGT_ApplyLiquidGlassToQKBottomBar(UIView *bar);

/// 将首页悬浮「+」号按钮（QKFloatingBallButton）改造为液态玻璃圆形按钮。
void LGT_ApplyLiquidGlassToFloatingPlusButton(UIButton *button);

/// 更新液态玻璃「+」号按钮按压态缩放反馈。
void LGT_UpdateFloatingPlusHighlight(UIButton *button, BOOL highlighted);

/// 当前自定义底栏是否处于「滑动收起（左首页、右加号）」状态。
BOOL LGT_IsQKBottomBarCollapsed(UIView *bar);

/// 返回收起态左侧「首页」液态玻璃胶囊视图（用于 hitTest 透传右侧点击）。
UIView * _Nullable LGT_CollapsedPillViewForQKBottomBar(UIView *bar);

/// 返回收起态右侧同步下滑的液态玻璃「+」号按钮（位于底栏内部，避免跨视图移动原生悬浮球）。
UIButton * _Nullable LGT_CollapsedPlusButtonForQKBottomBar(UIView *bar);

/// 根据首页主滚动视图滑动方向与偏移量，联动收起/展开液态玻璃底栏与「+」号按钮。
void LGT_HandleHomeScrollViewDidScroll(UIView *bar, UIScrollView *scrollView);

NS_ASSUME_NONNULL_END
