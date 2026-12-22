#import "AppBarHooks.h"
#import "GlassNavBar.h"
#import "SwizzleHelper.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static void (*gOrigQKBottomBarLayout)(UIView *, SEL) = NULL;
static UIEdgeInsets (*gOrigFlutterViewSafeAreaInsets)(UIView *, SEL) = NULL;
static void (*gOrigTabVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigTabVCViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;

static Class gTabVCClass = Nil;
static BOOL gInSafeAreaSync = NO;

static BOOL LGT_IsQuarkCloudFlutterTabChild(UIView *view) {
    if (!view || !gTabVCClass) return NO;
    UIResponder *r = view.nextResponder;
    NSUInteger depth = 0;
    while (r && depth < 16) {
        if ([r isKindOfClass:gTabVCClass]) return YES;
        if ([r isKindOfClass:[UIWindow class]]) break;
        r = r.nextResponder;
        depth++;
    }
    return NO;
}

static CGFloat LGT_WindowSafeBottomForVC(UIViewController *vc) {
    if (vc.isViewLoaded && vc.view.window) {
        return vc.view.window.safeAreaInsets.bottom;
    }
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow) return w.safeAreaInsets.bottom;
            if (!fallback && !w.hidden) fallback = w;
        }
    }
    return fallback ? fallback.safeAreaInsets.bottom : 0.0;
}

static void LGT_SyncFlutterTabSafeArea(UIViewController *tabVC) {
    if (!tabVC || !tabVC.isViewLoaded || gInSafeAreaSync) return;
    if (!gTabVCClass || ![tabVC isKindOfClass:gTabVCClass]) return;

    gInSafeAreaSync = YES;
    @try {
        CGFloat winBottom = LGT_WindowSafeBottomForVC(tabVC);
        // 抵消穿透到底部后传入 Flutter 的 34pt 底部安全区，保持与原布局 sab == 0 一致
        UIEdgeInsets target = UIEdgeInsetsMake(0.0, 0.0, (winBottom > 0.0 ? -winBottom : 0.0), 0.0);
        if (fabs(tabVC.additionalSafeAreaInsets.bottom - target.bottom) > 0.5) {
            tabVC.additionalSafeAreaInsets = target;
        }

        SEL flutterVCSel = NSSelectorFromString(@"flutterVC");
        if ([tabVC respondsToSelector:flutterVCSel]) {
            id flutterObj = ((id (*)(id, SEL))objc_msgSend)(tabVC, flutterVCSel);
            if ([flutterObj isKindOfClass:[UIViewController class]]) {
                UIViewController *fvc = (UIViewController *)flutterObj;
                if (fvc.isViewLoaded) {
                    if (!CGRectEqualToRect(fvc.view.frame, tabVC.view.bounds)) {
                        fvc.view.frame = tabVC.view.bounds;
                    }
                    [fvc.view setNeedsLayout];
                    [fvc.view layoutIfNeeded];
                    SEL updateSel = NSSelectorFromString(@"updateViewportMetricsIfNeeded");
                    if ([fvc respondsToSelector:updateSel]) {
                        ((void (*)(id, SEL))objc_msgSend)(fvc, updateSel);
                    }
                }
            }
        }
    } @finally {
        gInSafeAreaSync = NO;
    }
}

void LGT_SyncFlutterTabSafeAreaInView(UIView *container) {
    if (!container || !gTabVCClass) return;
    UIResponder *resp = container.nextResponder;
    if ([resp isKindOfClass:gTabVCClass]) {
        LGT_SyncFlutterTabSafeArea((UIViewController *)resp);
        return;
    }
    for (UIView *sub in container.subviews) {
        UIResponder *subResp = sub.nextResponder;
        if ([subResp isKindOfClass:gTabVCClass]) {
            LGT_SyncFlutterTabSafeArea((UIViewController *)subResp);
        } else if ([subResp isKindOfClass:[UIViewController class]]) {
            UIViewController *parentVC = ((UIViewController *)subResp).parentViewController;
            if (parentVC && [parentVC isKindOfClass:gTabVCClass]) {
                LGT_SyncFlutterTabSafeArea(parentVC);
            }
        }
    }
}

static void hook_qkBottomBar_layoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigQKBottomBarLayout) {
        gOrigQKBottomBarLayout(self, _cmd);
    }
    LGT_ApplyLiquidGlassToQKBottomBar(self);
}

static UIEdgeInsets hook_flutterView_safeAreaInsets(UIView *self, SEL _cmd) {
    UIEdgeInsets insets = gOrigFlutterViewSafeAreaInsets
        ? gOrigFlutterViewSafeAreaInsets(self, _cmd)
        : UIEdgeInsetsZero;
    if (LGT_IsQuarkCloudFlutterTabChild(self)) {
        insets.bottom = 0.0;
    }
    return insets;
}

static void hook_tabVC_viewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (gOrigTabVCViewDidLayoutSubviews) {
        gOrigTabVCViewDidLayoutSubviews(self, _cmd);
    }
    LGT_SyncFlutterTabSafeArea(self);
}

static void hook_tabVC_viewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gOrigTabVCViewDidAppear) {
        gOrigTabVCViewDidAppear(self, _cmd, animated);
    }
    LGT_SyncFlutterTabSafeArea(self);
}

void LGT_InstallAppBarHooks(void) {
    Class barCls = NSClassFromString(@"QKCloudHomeBottomBar");
    if (barCls) {
        IMP orig = NULL;
        if (LGT_SwizzleInstanceMethod(barCls,
                                      @selector(layoutSubviews),
                                      (IMP)hook_qkBottomBar_layoutSubviews,
                                      &orig)) {
            gOrigQKBottomBarLayout = (void (*)(UIView *, SEL))orig;
        }
    }

    gTabVCClass = NSClassFromString(@"QKCloudFlutterTabViewController");
    if (gTabVCClass) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(gTabVCClass,
                                      @selector(viewDidLayoutSubviews),
                                      (IMP)hook_tabVC_viewDidLayoutSubviews,
                                      &origLayout)) {
            gOrigTabVCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origLayout;
        }

        IMP origAppear = NULL;
        if (LGT_SwizzleInstanceMethod(gTabVCClass,
                                      @selector(viewDidAppear:),
                                      (IMP)hook_tabVC_viewDidAppear,
                                      &origAppear)) {
            gOrigTabVCViewDidAppear = (void (*)(UIViewController *, SEL, BOOL))origAppear;
        }
    }

    Class flutterViewCls = NSClassFromString(@"FlutterView");
    if (flutterViewCls) {
        SEL saSel = @selector(safeAreaInsets);
        Method m = class_getInstanceMethod(flutterViewCls, saSel);
        if (m) {
            char *retType = method_copyReturnType(m);
            if (retType && strstr(retType, "UIEdgeInsets") != NULL) {
                IMP origSA = NULL;
                if (LGT_SwizzleInstanceMethod(flutterViewCls,
                                              saSel,
                                              (IMP)hook_flutterView_safeAreaInsets,
                                              &origSA)) {
                    gOrigFlutterViewSafeAreaInsets = (UIEdgeInsets (*)(UIView *, SEL))origSA;
                }
            }
            if (retType) free(retType);
        }
    }
}
