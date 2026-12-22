#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 基于系统内置 JavaScriptCore 的轻量级热调试脚本引擎（零第三方依赖、无需 JIT）。
/// 用于免重签实时调节视图属性、应用 JSON 配置以及探测 Flutter / ObjC 类结构。
@interface LGTHotScriptEngine : NSObject

+ (instancetype)shared;

/// 在主线程执行一段 JS 脚本，返回执行结果与 lgt.log() 输出。
- (void)executeScript:(NSString *)script
           completion:(void (^)(BOOL ok, NSString *output))completion;

/// 从远程或局域网 URL 拉取 JS 脚本并立即执行（禁止缓存）。
- (void)fetchAndExecuteFromURLString:(NSString *)urlString
                          completion:(void (^)(BOOL ok, NSString *output))completion;

/// 一键探测当前窗口中的 FlutterView / FlutterViewControllerEx 及其关键属性与方法。
- (NSString *)inspectFlutterReport;

/// 可复制直接试跑的示例 JS 脚本。
+ (NSString *)sampleScript;

@end

NS_ASSUME_NONNULL_END
