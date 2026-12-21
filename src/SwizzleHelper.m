#import "SwizzleHelper.h"
#import <objc/runtime.h>

static BOOL LGT_SwizzleMethod(Class cls, SEL sel, IMP newIMP, IMP *outOrigIMP, BOOL isClassMethod) {
    if (!cls || !sel || !newIMP) {
        return NO;
    }

    Class targetClass = isClassMethod ? object_getClass((id)cls) : cls;
    if (!targetClass) {
        return NO;
    }

    Method method = isClassMethod
        ? class_getClassMethod(cls, sel)
        : class_getInstanceMethod(cls, sel);
    if (!method) {
        return NO;
    }

    IMP origIMP = method_getImplementation(method);
    const char *typeEncoding = method_getTypeEncoding(method);

    if (outOrigIMP) {
        *outOrigIMP = origIMP;
    }

    // 先尝试向目标类本身添加方法：
    // - 若目标类未直接实现，class_addMethod 成功，不会修改父类
    // - 若目标类已实现，class_addMethod 返回 NO，再用 class_replaceMethod 替换
    BOOL added = class_addMethod(targetClass, sel, newIMP, typeEncoding);
    if (!added) {
        class_replaceMethod(targetClass, sel, newIMP, typeEncoding);
    }
    return YES;
}

BOOL LGT_SwizzleInstanceMethod(Class cls, SEL sel, IMP newIMP, IMP *outOrigIMP) {
    return LGT_SwizzleMethod(cls, sel, newIMP, outOrigIMP, NO);
}

BOOL LGT_SwizzleClassMethod(Class cls, SEL sel, IMP newIMP, IMP *outOrigIMP) {
    return LGT_SwizzleMethod(cls, sel, newIMP, outOrigIMP, YES);
}
