#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装页面容器与控件扫描工具（在活跃 UIWindow 上挂载三指长按 0.8s 手势触发扫描报告）。
void LGT_InstallPageScanner(void);

/// 手动生成当前活跃窗口的完整页面容器扫描报告。
NSString *LGT_BuildPageScanReport(UIWindow * _Nullable window);

NS_ASSUME_NONNULL_END
