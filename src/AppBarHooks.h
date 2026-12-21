#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装针对目标 App 自定义导航栏/底栏的 ObjC Swizzling Hooks（防御式匹配，类不存在时自动跳过）。
void LGT_InstallAppBarHooks(void);

/// 判断 view 是否为目标自定义栏之一，若是则立即应用/更新液态玻璃（或开关关闭时还原）。
BOOL LGT_ApplyAppBarIfMatched(UIView *view);

/// 导出当前窗口中所有已命中目标栏（及 UITabBar / UINavigationBar）的父子层级与背景信息，方便精调。
NSString *LGT_DumpTargetBarTrees(UIView *root);

NS_ASSUME_NONNULL_END
