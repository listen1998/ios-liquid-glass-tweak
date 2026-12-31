#import "AppBarHooks.h"
#import "GlassNavBar.h"
#import "SwizzleHelper.h"
#import <objc/runtime.h>

static Class gQKBottomBarClass = Nil;

static void (*gOrigQKBottomBarLayout)(UIView *, SEL) = NULL;
static void (*gOrigQKBottomBarDidAddSubview)(UIView *, SEL, UIView *) = NULL;
static void (*gOrigHomeVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigTabVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigTabVCViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigFlutterVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigFlutterVCViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;

static UIView *LGT_FindQKBottomBarShallow(UIView *root, NSUInteger depth) {
    if (!root || !gQKBottomBarClass || depth > 2) return nil;
    if ([root isKindOfClass:gQKBottomBarClass]) return root;
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:gQKBottomBarClass]) return sub;
    }
    if (depth < 2) {
        for (UIView *sub in root.subviews) {
            UIView *found = LGT_FindQKBottomBarShallow(sub, depth + 1);
            if (found) return found;
        }
    }
    return nil;
}

static void LGT_SyncBottomBarFromVC(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded || !gQKBottomBarClass) return;

    UIView *shallow = LGT_FindQKBottomBarShallow(vc.view, 0);
    if (shallow) {
        LGT_ApplyLiquidGlassToQKBottomBar(shallow);
        return;
    }

    UIView *cur = vc.view.superview;
    NSUInteger hops = 0;
    while (cur && hops < 6) {
        for (UIView *sub in cur.subviews) {
            if ([sub isKindOfClass:gQKBottomBarClass]) {
                LGT_ApplyLiquidGlassToQKBottomBar(sub);
                return;
            }
        }
        cur = cur.superview;
        hops++;
    }
}

static void hook_qkBottomBar_layoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigQKBottomBarLayout) {
        gOrigQKBottomBarLayout(self, _cmd);
    }
    LGT_ApplyLiquidGlassToQKBottomBar(self);
}

static void hook_qkBottomBar_didAddSubview(UIView *self, SEL _cmd, UIView *subview) {
    if (gOrigQKBottomBarDidAddSubview) {
        gOrigQKBottomBarDidAddSubview(self, _cmd, subview);
    }
    if (subview && subview.tag != LGTNativeTabBarTag) {
        LGT_ApplyLiquidGlassToQKBottomBar(self);
    }
}

static void hook_homeVC_viewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (gOrigHomeVCViewDidLayoutSubviews) {
        gOrigHomeVCViewDidLayoutSubviews(self, _cmd);
    }
    LGT_SyncBottomBarFromVC(self);
}

static void hook_tabVC_viewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (gOrigTabVCViewDidLayoutSubviews) {
        gOrigTabVCViewDidLayoutSubviews(self, _cmd);
    }
    LGT_SyncBottomBarFromVC(self);
}

static void hook_tabVC_viewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gOrigTabVCViewDidAppear) {
        gOrigTabVCViewDidAppear(self, _cmd, animated);
    }
    LGT_SyncBottomBarFromVC(self);
}

static void hook_flutterVC_viewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (gOrigFlutterVCViewDidLayoutSubviews) {
        gOrigFlutterVCViewDidLayoutSubviews(self, _cmd);
    }
    LGT_SyncBottomBarFromVC(self);
}

static void hook_flutterVC_viewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gOrigFlutterVCViewDidAppear) {
        gOrigFlutterVCViewDidAppear(self, _cmd, animated);
    }
    LGT_SyncBottomBarFromVC(self);
}

void LGT_InstallAppBarHooks(void) {
    gQKBottomBarClass = NSClassFromString(@"QKCloudHomeBottomBar");
    if (gQKBottomBarClass) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(gQKBottomBarClass,
                                      @selector(layoutSubviews),
                                      (IMP)hook_qkBottomBar_layoutSubviews,
                                      &origLayout)) {
            gOrigQKBottomBarLayout = (void (*)(UIView *, SEL))origLayout;
        }

        IMP origAdd = NULL;
        if (LGT_SwizzleInstanceMethod(gQKBottomBarClass,
                                      @selector(didAddSubview:),
                                      (IMP)hook_qkBottomBar_didAddSubview,
                                      &origAdd)) {
            gOrigQKBottomBarDidAddSubview = (void (*)(UIView *, SEL, UIView *))origAdd;
        }
    }

    Class homeVCCls = NSClassFromString(@"QKCloudHomePageViewController");
    if (homeVCCls) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(homeVCCls,
                                      @selector(viewDidLayoutSubviews),
                                      (IMP)hook_homeVC_viewDidLayoutSubviews,
                                      &origLayout)) {
            gOrigHomeVCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origLayout;
        }
    }

    // 先 Hook 子类再 Hook 父类，防止继承同一方法实现时产生重复包装
    Class tabVCCls = NSClassFromString(@"QKCloudFlutterTabViewController");
    if (tabVCCls) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(tabVCCls,
                                      @selector(viewDidLayoutSubviews),
                                      (IMP)hook_tabVC_viewDidLayoutSubviews,
                                      &origLayout)) {
            gOrigTabVCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origLayout;
        }

        IMP origAppear = NULL;
        if (LGT_SwizzleInstanceMethod(tabVCCls,
                                      @selector(viewDidAppear:),
                                      (IMP)hook_tabVC_viewDidAppear,
                                      &origAppear)) {
            gOrigTabVCViewDidAppear = (void (*)(UIViewController *, SEL, BOOL))origAppear;
        }
    }

    Class flutterVCCls = NSClassFromString(@"QKFlutterViewController");
    if (flutterVCCls) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(flutterVCCls,
                                      @selector(viewDidLayoutSubviews),
                                      (IMP)hook_flutterVC_viewDidLayoutSubviews,
                                      &origLayout)) {
            gOrigFlutterVCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origLayout;
        }

        IMP origAppear = NULL;
        if (LGT_SwizzleInstanceMethod(flutterVCCls,
                                      @selector(viewDidAppear:),
                                      (IMP)hook_flutterVC_viewDidAppear,
                                      &origAppear)) {
            gOrigFlutterVCViewDidAppear = (void (*)(UIViewController *, SEL, BOOL))origAppear;
        }
    }
}
