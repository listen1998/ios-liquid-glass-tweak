#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装针对目标 App 自定义导航栏/底栏的 ObjC Swizzling Hooks（防御式匹配，类不存在时自动跳过）。
void LGT_InstallAppBarHooks(void);

/// 判断 view 是否为目标自定义栏之一，若是则立即应用/更新液态玻璃（或开关关闭时还原）。
BOOL LGT_ApplyAppBarIfMatched(UIView *view);

/// 返回目标栏的展示标题与类名列表（每项包含 @"title" 和 @"className"，带与定位框一致的颜色标记）。
NSArray<NSDictionary<NSString *, NSString *> *> *LGT_TargetBarMenuEntries(void);

/// 导出指定类名的目标栏详细子视图树（depth 更深，用于单独排查某一颜色的框）。
NSString *LGT_DumpSingleTargetBarTree(UIView *root, NSString *targetClassName);

/// 导出当前窗口中所有已命中目标栏（及 UITabBar / UINavigationBar）的父子层级与背景信息，方便精调。
NSString *LGT_DumpTargetBarTrees(UIView *root);

/// 获取运行时记录的 Flutter 参数 / bottomBarHeight 探测日志。
NSString *LGT_GetFlutterProbeLog(void);

/// 读取首页控制器 QKCloudHomePageViewController 及其三个 Flutter Tab 的参数、路由、背景色与 bottomBarHeight。
NSString *LGT_InspectHomeFlutterParams(UIView *root);

NS_ASSUME_NONNULL_END
