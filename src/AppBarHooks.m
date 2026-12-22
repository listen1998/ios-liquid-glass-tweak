#import "AppBarHooks.h"
#import "GlassNavBar.h"
#import "SwizzleHelper.h"
#import <objc/runtime.h>

static void (*gOrigQKBottomBarLayout)(UIView *, SEL) = NULL;

static void hook_qkBottomBar_layoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigQKBottomBarLayout) {
        gOrigQKBottomBarLayout(self, _cmd);
    }
    LGT_ApplyLiquidGlassToQKBottomBar(self);
}

void LGT_InstallAppBarHooks(void) {
    Class cls = NSClassFromString(@"QKCloudHomeBottomBar");
    if (!cls) return;

    IMP orig = NULL;
    if (LGT_SwizzleInstanceMethod(cls,
                                  @selector(layoutSubviews),
                                  (IMP)hook_qkBottomBar_layoutSubviews,
                                  &orig)) {
        gOrigQKBottomBarLayout = (void (*)(UIView *, SEL))orig;
    }
}
