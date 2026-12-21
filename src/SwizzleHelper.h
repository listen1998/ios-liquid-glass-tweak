#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 纯 ObjC Runtime Method Swizzling（零外部依赖，兼容非越狱无 JIT 自签环境）。
/// - Returns: YES 表示替换成功，NO 表示目标方法不存在。
/// - Note: 若原类自身未实现该 selector（继承自父类），会安全地通过 class_addMethod
///         仅在目标类上添加覆盖实现，避免污染父类方法表。
BOOL LGT_SwizzleInstanceMethod(Class cls, SEL sel, IMP newIMP, IMP _Nullable * _Nullable outOrigIMP);

/// 对类方法执行安全的 Method Swizzling。
BOOL LGT_SwizzleClassMethod(Class cls, SEL sel, IMP newIMP, IMP _Nullable * _Nullable outOrigIMP);

NS_ASSUME_NONNULL_END
