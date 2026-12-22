#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装针对 QKCloudHomeBottomBar 与其 Flutter Tab 安全区的核心 ObjC Swizzling Hooks。
void LGT_InstallAppBarHooks(void);

/// 若 container 内包含 QKCloudFlutterTabViewController，立即抵消其底部 safeAreaInsets 并刷新 ViewportMetrics。
void LGT_SyncFlutterTabSafeAreaInView(UIView *container);

NS_ASSUME_NONNULL_END
