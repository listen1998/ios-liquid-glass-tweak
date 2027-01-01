#import "AppBarHooks.h"
#import "GlassNavBar.h"
#import "SwizzleHelper.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static Class gQKBottomBarClass = Nil;
static Class gHMContainerClass = Nil;
static Class gQKHomeVCClass = Nil;
static Class gQKFlutterTabVCClass = Nil;

static void (*gOrigQKBottomBarLayout)(UIView *, SEL) = NULL;
static void (*gOrigQKBottomBarDidAddSubview)(UIView *, SEL, UIView *) = NULL;
static UIView * (*gOrigQKBottomBarHitTest)(UIView *, SEL, CGPoint, UIEvent *) = NULL;

static double (*gOrigHomeVCBottomBarHeight)(UIViewController *, SEL) = NULL;
static void (*gOrigHomeVCSetupConstraintsObj)(UIViewController *, SEL, id) = NULL;
static void (*gOrigHomeVCSetupConstraintsScalar)(UIViewController *, SEL, long long) = NULL;
static void (*gOrigFlutterVCSetViewportMetricsPaddings)(UIViewController *, SEL) = NULL;
static UIEdgeInsets (*gOrigFlutterViewSafeAreaInsets)(UIView *, SEL) = NULL;
static NSInteger gInHomeVCBarLayoutDepth = 0;
static NSInteger gInTabFlutterViewportPaddingsDepth = 0;

static void (*gOrigFloatingBallLayout)(UIButton *, SEL) = NULL;
static void (*gOrigFloatingBallDidMoveToWindow)(UIButton *, SEL) = NULL;
static void (*gOrigFloatingBallSetImage)(UIButton *, SEL, UIImage *, UIControlState) = NULL;
static void (*gOrigFloatingBallSetHighlighted)(UIButton *, SEL, BOOL) = NULL;
static void (*gOrigFloatingBallSetFrame)(UIButton *, SEL, CGRect) = NULL;
static void (*gOrigFloatingBallSetCenter)(UIButton *, SEL, CGPoint) = NULL;
static void (*gOrigFloatingBallSetTransform)(UIButton *, SEL, CGAffineTransform) = NULL;
static void (*gOrigFloatingBallSetAlpha)(UIButton *, SEL, CGFloat) = NULL;
static void (*gOrigFloatingBallSetHidden)(UIButton *, SEL, BOOL) = NULL;
static NSInteger gFloatingBallGeomDepth = 0;

static void (*gOrigTableViewLayout)(UITableView *, SEL) = NULL;
static void (*gOrigFlutterViewTouchesBegan)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *) = NULL;
static void (*gOrigFlutterViewTouchesMoved)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *) = NULL;
static void (*gOrigFlutterViewTouchesEnded)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *) = NULL;
static void (*gOrigFlutterViewTouchesCancelled)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *) = NULL;

static void (*gOrigHomeVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigTabVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigTabVCViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigFlutterVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigFlutterVCViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigFlutterExVCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigFlutterExVCViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;

static BOOL LGT_CheckMethodArgCountAndChar(Class cls, SEL sel, unsigned int expectedArgs, int argIndex, const char *allowedChars) {
    if (!cls || !sel) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != expectedArgs) return NO;
    char *t = (argIndex < 0) ? method_copyReturnType(m) : method_copyArgumentType(m, (unsigned int)argIndex);
    BOOL ok = (t != NULL && strchr(allowedChars, t[0]) != NULL);
    if (t) free(t);
    return ok;
}

static NSInteger LGT_SafeHomeVCTabIndex(UIViewController *homeVC) {
    if (!homeVC) return 0;
    SEL sel = NSSelectorFromString(@"tabIndex");
    if (![homeVC respondsToSelector:sel]) return 0;
    Method m = class_getInstanceMethod([homeVC class], sel);
    if (!m || method_getNumberOfArguments(m) != 2) return 0;
    char *rt = method_copyReturnType(m);
    if (!rt) return 0;
    NSInteger idx = 0;
    if (rt[0] == 'q' || rt[0] == 'i' || rt[0] == 'l') {
        idx = (NSInteger)((long long (*)(id, SEL))objc_msgSend)(homeVC, sel);
    } else if (rt[0] == 'Q' || rt[0] == 'I' || rt[0] == 'L') {
        idx = (NSInteger)((unsigned long long (*)(id, SEL))objc_msgSend)(homeVC, sel);
    }
    free(rt);
    return idx;
}

static BOOL LGT_IsHomeTabFlutterContainerVC(UIViewController *vc) {
    if (!vc || !gQKFlutterTabVCClass) return NO;

    UIViewController *tabVC = nil;
    if ([vc isKindOfClass:gQKFlutterTabVCClass]) {
        tabVC = vc;
    } else if (vc.parentViewController && [vc.parentViewController isKindOfClass:gQKFlutterTabVCClass]) {
        tabVC = vc.parentViewController;
    }
    if (!tabVC) return NO;

    UIViewController *homeParent = tabVC.parentViewController;
    if (homeParent && gQKHomeVCClass) {
        if (![homeParent isKindOfClass:gQKHomeVCClass]) {
            return NO;
        }
        SEL transSel = NSSelectorFromString(@"transparentFlutterVC");
        if (LGT_CheckMethodArgCountAndChar([homeParent class], transSel, 2, -1, "@")) {
            id transVC = ((id (*)(id, SEL))objc_msgSend)(homeParent, transSel);
            if (transVC == tabVC || transVC == vc) {
                return NO;
            }
        }
    }
    return YES;
}

static void LGT_ScheduleTabFlutterViewportUpdate(UIViewController *vc) {
    if (!vc || !LGT_IsHomeTabFlutterContainerVC(vc)) return;
    SEL updateSel = NSSelectorFromString(@"updateViewportMetricsIfNeeded");
    UIViewController *target = nil;
    if (LGT_CheckMethodArgCountAndChar([vc class], updateSel, 2, -1, "v")) {
        target = vc;
    } else {
        for (UIViewController *child in vc.childViewControllers) {
            if (LGT_CheckMethodArgCountAndChar([child class], updateSel, 2, -1, "v")) {
                target = child;
                break;
            }
        }
    }
    if (!target) return;

    __weak UIViewController *weakTarget = target;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *strongTarget = weakTarget;
        if (strongTarget && [strongTarget respondsToSelector:updateSel]) {
            ((void (*)(id, SEL))objc_msgSend)(strongTarget, updateSel);
        }
    });
}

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

static UIView *LGT_FindAncestorQKBottomBar(UIView *view) {
    if (!view || !gQKBottomBarClass) return nil;
    UIView *cur = view.superview;
    NSUInteger hops = 0;
    while (cur && hops < 6) {
        for (UIView *sub in cur.subviews) {
            if ([sub isKindOfClass:gQKBottomBarClass]) {
                return sub;
            }
        }
        cur = cur.superview;
        hops++;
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

    UIView *bar = LGT_FindAncestorQKBottomBar(vc.view);
    if (bar) {
        LGT_ApplyLiquidGlassToQKBottomBar(bar);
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
    if (subview &&
        subview.tag != LGTNativeTabBarTag &&
        subview.tag != LGTCollapsedPillTag &&
        subview.tag != LGTCollapsedPlusTag) {
        LGT_ApplyLiquidGlassToQKBottomBar(self);
    }
}

static UIView *hook_qkBottomBar_hitTest(UIView *self, SEL _cmd, CGPoint point, UIEvent *event) {
    if (LGT_IsQKBottomBarCollapsed(self)) {
        if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) {
            return nil;
        }
        UIButton *plusBtn = LGT_CollapsedPlusButtonForQKBottomBar(self);
        if (plusBtn && !plusBtn.hidden && plusBtn.alpha > 0.05 && plusBtn.userInteractionEnabled &&
            CGRectContainsPoint(plusBtn.frame, point)) {
            UIView *hit = [plusBtn hitTest:[self convertPoint:point toView:plusBtn] withEvent:event];
            return hit ?: plusBtn;
        }
        UIView *pill = LGT_CollapsedPillViewForQKBottomBar(self);
        if (pill && !pill.hidden && pill.alpha > 0.05 && pill.userInteractionEnabled &&
            CGRectContainsPoint(pill.frame, point)) {
            return pill;
        }
        return nil;
    }
    return gOrigQKBottomBarHitTest ? gOrigQKBottomBarHitTest(self, _cmd, point, event) : nil;
}

static void hook_floatingBall_layoutSubviews(UIButton *self, SEL _cmd) {
    if (gOrigFloatingBallLayout) {
        gOrigFloatingBallLayout(self, _cmd);
    }
    LGT_HandleFloatingPlusDidLayoutOrMove(self, LGT_FindAncestorQKBottomBar(self));
}

static void hook_floatingBall_didMoveToWindow(UIButton *self, SEL _cmd) {
    if (gOrigFloatingBallDidMoveToWindow) {
        gOrigFloatingBallDidMoveToWindow(self, _cmd);
    }
    LGT_HandleFloatingPlusDidLayoutOrMove(self, LGT_FindAncestorQKBottomBar(self));
}

static void hook_floatingBall_setImage(UIButton *self, SEL _cmd, UIImage *image, UIControlState state) {
    if (gOrigFloatingBallSetImage) {
        gOrigFloatingBallSetImage(self, _cmd, image, state);
    }
    LGT_HandleFloatingPlusImageUpdated(self, LGT_FindAncestorQKBottomBar(self));
}

static void hook_floatingBall_setHighlighted(UIButton *self, SEL _cmd, BOOL highlighted) {
    if (gOrigFloatingBallSetHighlighted) {
        gOrigFloatingBallSetHighlighted(self, _cmd, highlighted);
    }
    LGT_UpdateFloatingPlusHighlight(self, highlighted);
}

static void hook_floatingBall_setFrame(UIButton *self, SEL _cmd, CGRect frame) {
    gFloatingBallGeomDepth++;
    if (gOrigFloatingBallSetFrame) {
        gOrigFloatingBallSetFrame(self, _cmd, frame);
    }
    gFloatingBallGeomDepth--;
    if (gFloatingBallGeomDepth == 0) {
        LGT_HandleFloatingPlusGeometryChanged(self, LGT_FindAncestorQKBottomBar(self));
    }
}

static void hook_floatingBall_setCenter(UIButton *self, SEL _cmd, CGPoint center) {
    gFloatingBallGeomDepth++;
    if (gOrigFloatingBallSetCenter) {
        gOrigFloatingBallSetCenter(self, _cmd, center);
    }
    gFloatingBallGeomDepth--;
    if (gFloatingBallGeomDepth == 0) {
        LGT_HandleFloatingPlusGeometryChanged(self, LGT_FindAncestorQKBottomBar(self));
    }
}

static void hook_floatingBall_setTransform(UIButton *self, SEL _cmd, CGAffineTransform transform) {
    gFloatingBallGeomDepth++;
    if (gOrigFloatingBallSetTransform) {
        gOrigFloatingBallSetTransform(self, _cmd, transform);
    }
    gFloatingBallGeomDepth--;
    if (gFloatingBallGeomDepth == 0) {
        LGT_HandleFloatingPlusGeometryChanged(self, LGT_FindAncestorQKBottomBar(self));
    }
}

static void hook_floatingBall_setAlpha(UIButton *self, SEL _cmd, CGFloat alpha) {
    CGFloat effectiveAlpha = alpha;
    if (LGT_ShouldOverrideFloatingPlusAlpha(self, alpha, &effectiveAlpha)) {
        if (gOrigFloatingBallSetAlpha) {
            [UIView performWithoutAnimation:^{
                gOrigFloatingBallSetAlpha(self, _cmd, effectiveAlpha);
                [self.layer removeAnimationForKey:@"opacity"];
            }];
        }
    } else if (gOrigFloatingBallSetAlpha) {
        gOrigFloatingBallSetAlpha(self, _cmd, effectiveAlpha);
    }
    LGT_HandleFloatingPlusAlphaChanged(self, LGT_FindAncestorQKBottomBar(self), alpha);
}

static void hook_floatingBall_setHidden(UIButton *self, SEL _cmd, BOOL hidden) {
    if (gOrigFloatingBallSetHidden) {
        gOrigFloatingBallSetHidden(self, _cmd, hidden);
    }
    LGT_HandleFloatingPlusVisibilityChanged(self, LGT_FindAncestorQKBottomBar(self));
}

static void hook_flutterView_touchesBegan(UIView *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    if (gOrigFlutterViewTouchesBegan) {
        gOrigFlutterViewTouchesBegan(self, _cmd, touches, event);
    }
    LGT_HandleFlutterViewTouches(self, LGT_FindAncestorQKBottomBar(self), touches, 0);
}

static void hook_flutterView_touchesMoved(UIView *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    if (gOrigFlutterViewTouchesMoved) {
        gOrigFlutterViewTouchesMoved(self, _cmd, touches, event);
    }
    LGT_HandleFlutterViewTouches(self, LGT_FindAncestorQKBottomBar(self), touches, 1);
}

static void hook_flutterView_touchesEnded(UIView *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    if (gOrigFlutterViewTouchesEnded) {
        gOrigFlutterViewTouchesEnded(self, _cmd, touches, event);
    }
    LGT_HandleFlutterViewTouches(self, LGT_FindAncestorQKBottomBar(self), touches, 2);
}

static void hook_flutterView_touchesCancelled(UIView *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    if (gOrigFlutterViewTouchesCancelled) {
        gOrigFlutterViewTouchesCancelled(self, _cmd, touches, event);
    }
    LGT_HandleFlutterViewTouches(self, LGT_FindAncestorQKBottomBar(self), touches, 2);
}

static void hook_tableView_layoutSubviews(UITableView *self, SEL _cmd) {
    if (gOrigTableViewLayout) {
        gOrigTableViewLayout(self, _cmd);
    }
    if (!self.window || !gHMContainerClass || !gQKBottomBarClass) return;
    id del = self.delegate;
    if (!del || ![del isKindOfClass:gHMContainerClass]) return;

    UIView *bar = LGT_FindAncestorQKBottomBar(self);
    if (bar) {
        LGT_HandleHomeScrollViewDidScroll(bar, self);
    }
}

static double hook_homeVC_bottomBarHeight(UIViewController *self, SEL _cmd) {
    double orig = gOrigHomeVCBottomBarHeight ? gOrigHomeVCBottomBarHeight(self, _cmd) : 0.0;
    if (gInHomeVCBarLayoutDepth == 0 && LGT_SafeHomeVCTabIndex(self) != 0) {
        return 0.0;
    }
    return orig;
}

static void hook_homeVC_setupConstraintsObj(UIViewController *self, SEL _cmd, id arg) {
    gInHomeVCBarLayoutDepth++;
    @try {
        if (gOrigHomeVCSetupConstraintsObj) {
            gOrigHomeVCSetupConstraintsObj(self, _cmd, arg);
        }
    } @finally {
        gInHomeVCBarLayoutDepth--;
    }
}

static void hook_homeVC_setupConstraintsScalar(UIViewController *self, SEL _cmd, long long arg) {
    gInHomeVCBarLayoutDepth++;
    @try {
        if (gOrigHomeVCSetupConstraintsScalar) {
            gOrigHomeVCSetupConstraintsScalar(self, _cmd, arg);
        }
    } @finally {
        gInHomeVCBarLayoutDepth--;
    }
}

static void hook_flutterVC_setViewportMetricsPaddings(UIViewController *self, SEL _cmd) {
    BOOL stripBottom = LGT_IsHomeTabFlutterContainerVC(self);
    if (stripBottom) {
        gInTabFlutterViewportPaddingsDepth++;
    }
    @try {
        if (gOrigFlutterVCSetViewportMetricsPaddings) {
            gOrigFlutterVCSetViewportMetricsPaddings(self, _cmd);
        }
    } @finally {
        if (stripBottom) {
            gInTabFlutterViewportPaddingsDepth--;
        }
    }
}

static UIEdgeInsets hook_flutterView_safeAreaInsets(UIView *self, SEL _cmd) {
    UIEdgeInsets insets = gOrigFlutterViewSafeAreaInsets
        ? gOrigFlutterViewSafeAreaInsets(self, _cmd)
        : UIEdgeInsetsZero;
    if (gInTabFlutterViewportPaddingsDepth > 0) {
        UIResponder *resp = self.nextResponder;
        if ([resp isKindOfClass:[UIViewController class]] &&
            LGT_IsHomeTabFlutterContainerVC((UIViewController *)resp)) {
            insets.bottom = 0.0;
        }
    }
    return insets;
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
    LGT_ScheduleTabFlutterViewportUpdate(self);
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

static void hook_flutterExVC_viewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (gOrigFlutterExVCViewDidLayoutSubviews) {
        gOrigFlutterExVCViewDidLayoutSubviews(self, _cmd);
    }
    LGT_SyncBottomBarFromVC(self);
}

static void hook_flutterExVC_viewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gOrigFlutterExVCViewDidAppear) {
        gOrigFlutterExVCViewDidAppear(self, _cmd, animated);
    }
    LGT_SyncBottomBarFromVC(self);
    LGT_ScheduleTabFlutterViewportUpdate(self);
}

void LGT_InstallAppBarHooks(void) {
    gQKBottomBarClass = NSClassFromString(@"QKCloudHomeBottomBar");
    gHMContainerClass = NSClassFromString(@"QKCloudHMContainerView");
    gQKHomeVCClass = NSClassFromString(@"QKCloudHomePageViewController");
    gQKFlutterTabVCClass = NSClassFromString(@"QKCloudFlutterTabViewController");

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

        IMP origHit = NULL;
        if (LGT_SwizzleInstanceMethod(gQKBottomBarClass,
                                      @selector(hitTest:withEvent:),
                                      (IMP)hook_qkBottomBar_hitTest,
                                      &origHit)) {
            gOrigQKBottomBarHitTest = (UIView * (*)(UIView *, SEL, CGPoint, UIEvent *))origHit;
        }
    }

    Class plusBtnCls = NSClassFromString(@"QKFloatingBallButton");
    if (plusBtnCls) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(layoutSubviews),
                                      (IMP)hook_floatingBall_layoutSubviews,
                                      &origLayout)) {
            gOrigFloatingBallLayout = (void (*)(UIButton *, SEL))origLayout;
        }

        IMP origMove = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(didMoveToWindow),
                                      (IMP)hook_floatingBall_didMoveToWindow,
                                      &origMove)) {
            gOrigFloatingBallDidMoveToWindow = (void (*)(UIButton *, SEL))origMove;
        }

        IMP origImg = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setImage:forState:),
                                      (IMP)hook_floatingBall_setImage,
                                      &origImg)) {
            gOrigFloatingBallSetImage = (void (*)(UIButton *, SEL, UIImage *, UIControlState))origImg;
        }

        IMP origHi = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setHighlighted:),
                                      (IMP)hook_floatingBall_setHighlighted,
                                      &origHi)) {
            gOrigFloatingBallSetHighlighted = (void (*)(UIButton *, SEL, BOOL))origHi;
        }

        IMP origFrame = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setFrame:),
                                      (IMP)hook_floatingBall_setFrame,
                                      &origFrame)) {
            gOrigFloatingBallSetFrame = (void (*)(UIButton *, SEL, CGRect))origFrame;
        }

        IMP origCenter = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setCenter:),
                                      (IMP)hook_floatingBall_setCenter,
                                      &origCenter)) {
            gOrigFloatingBallSetCenter = (void (*)(UIButton *, SEL, CGPoint))origCenter;
        }

        IMP origTx = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setTransform:),
                                      (IMP)hook_floatingBall_setTransform,
                                      &origTx)) {
            gOrigFloatingBallSetTransform = (void (*)(UIButton *, SEL, CGAffineTransform))origTx;
        }

        IMP origAlpha = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setAlpha:),
                                      (IMP)hook_floatingBall_setAlpha,
                                      &origAlpha)) {
            gOrigFloatingBallSetAlpha = (void (*)(UIButton *, SEL, CGFloat))origAlpha;
        }

        IMP origHid = NULL;
        if (LGT_SwizzleInstanceMethod(plusBtnCls,
                                      @selector(setHidden:),
                                      (IMP)hook_floatingBall_setHidden,
                                      &origHid)) {
            gOrigFloatingBallSetHidden = (void (*)(UIButton *, SEL, BOOL))origHid;
        }
    }

    if (gHMContainerClass) {
        IMP origTbl = NULL;
        if (LGT_SwizzleInstanceMethod([UITableView class],
                                      @selector(layoutSubviews),
                                      (IMP)hook_tableView_layoutSubviews,
                                      &origTbl)) {
            gOrigTableViewLayout = (void (*)(UITableView *, SEL))origTbl;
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

        SEL scSel = NSSelectorFromString(@"setupConstraintsWithBringFrontBottomBar:");
        if (LGT_CheckMethodArgCountAndChar(homeVCCls, scSel, 3, 2, "@")) {
            IMP origSC = NULL;
            if (LGT_SwizzleInstanceMethod(homeVCCls,
                                          scSel,
                                          (IMP)hook_homeVC_setupConstraintsObj,
                                          &origSC)) {
                gOrigHomeVCSetupConstraintsObj = (void (*)(UIViewController *, SEL, id))origSC;
            }
        } else if (LGT_CheckMethodArgCountAndChar(homeVCCls, scSel, 3, 2, "BciqlCILQ")) {
            IMP origSC = NULL;
            if (LGT_SwizzleInstanceMethod(homeVCCls,
                                          scSel,
                                          (IMP)hook_homeVC_setupConstraintsScalar,
                                          &origSC)) {
                gOrigHomeVCSetupConstraintsScalar = (void (*)(UIViewController *, SEL, long long))origSC;
            }
        }

        SEL bhSel = NSSelectorFromString(@"bottomBarHeight");
        if (LGT_CheckMethodArgCountAndChar(homeVCCls, bhSel, 2, -1, "d")) {
            IMP origBH = NULL;
            if (LGT_SwizzleInstanceMethod(homeVCCls,
                                          bhSel,
                                          (IMP)hook_homeVC_bottomBarHeight,
                                          &origBH)) {
                gOrigHomeVCBottomBarHeight = (double (*)(UIViewController *, SEL))origBH;
            }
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

    Class flutterExVCCls = NSClassFromString(@"FlutterViewControllerEx");
    if (flutterExVCCls && flutterExVCCls != flutterVCCls) {
        IMP origLayout = NULL;
        if (LGT_SwizzleInstanceMethod(flutterExVCCls,
                                      @selector(viewDidLayoutSubviews),
                                      (IMP)hook_flutterExVC_viewDidLayoutSubviews,
                                      &origLayout)) {
            gOrigFlutterExVCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origLayout;
        }

        IMP origAppear = NULL;
        if (LGT_SwizzleInstanceMethod(flutterExVCCls,
                                      @selector(viewDidAppear:),
                                      (IMP)hook_flutterExVC_viewDidAppear,
                                      &origAppear)) {
            gOrigFlutterExVCViewDidAppear = (void (*)(UIViewController *, SEL, BOOL))origAppear;
        }
    }

    Class rawFlutterVCCls = NSClassFromString(@"FlutterViewController");
    SEL vmpSel = NSSelectorFromString(@"setViewportMetricsPaddings");
    Class targetVmpCls = Nil;
    if (flutterExVCCls && LGT_CheckMethodArgCountAndChar(flutterExVCCls, vmpSel, 2, -1, "v")) {
        if (!rawFlutterVCCls ||
            [flutterExVCCls instanceMethodForSelector:vmpSel] != [rawFlutterVCCls instanceMethodForSelector:vmpSel]) {
            targetVmpCls = flutterExVCCls;
        } else {
            targetVmpCls = rawFlutterVCCls;
        }
    } else if (rawFlutterVCCls && LGT_CheckMethodArgCountAndChar(rawFlutterVCCls, vmpSel, 2, -1, "v")) {
        targetVmpCls = rawFlutterVCCls;
    }
    if (targetVmpCls) {
        IMP origVmp = NULL;
        if (LGT_SwizzleInstanceMethod(targetVmpCls,
                                      vmpSel,
                                      (IMP)hook_flutterVC_setViewportMetricsPaddings,
                                      &origVmp)) {
            gOrigFlutterVCSetViewportMetricsPaddings = (void (*)(UIViewController *, SEL))origVmp;
        }
    }

    Class flutterViewCls = NSClassFromString(@"FlutterView");
    if (flutterViewCls) {
        SEL safeSel = @selector(safeAreaInsets);
        if (LGT_CheckMethodArgCountAndChar(flutterViewCls, safeSel, 2, -1, "{")) {
            IMP origSafe = NULL;
            if (LGT_SwizzleInstanceMethod(flutterViewCls,
                                          safeSel,
                                          (IMP)hook_flutterView_safeAreaInsets,
                                          &origSafe)) {
                gOrigFlutterViewSafeAreaInsets = (UIEdgeInsets (*)(UIView *, SEL))origSafe;
            }
        }

        IMP origBegan = NULL;
        if (LGT_SwizzleInstanceMethod(flutterViewCls,
                                      @selector(touchesBegan:withEvent:),
                                      (IMP)hook_flutterView_touchesBegan,
                                      &origBegan)) {
            gOrigFlutterViewTouchesBegan = (void (*)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *))origBegan;
        }

        IMP origMoved = NULL;
        if (LGT_SwizzleInstanceMethod(flutterViewCls,
                                      @selector(touchesMoved:withEvent:),
                                      (IMP)hook_flutterView_touchesMoved,
                                      &origMoved)) {
            gOrigFlutterViewTouchesMoved = (void (*)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *))origMoved;
        }

        IMP origEnded = NULL;
        if (LGT_SwizzleInstanceMethod(flutterViewCls,
                                      @selector(touchesEnded:withEvent:),
                                      (IMP)hook_flutterView_touchesEnded,
                                      &origEnded)) {
            gOrigFlutterViewTouchesEnded = (void (*)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *))origEnded;
        }

        IMP origCancelled = NULL;
        if (LGT_SwizzleInstanceMethod(flutterViewCls,
                                      @selector(touchesCancelled:withEvent:),
                                      (IMP)hook_flutterView_touchesCancelled,
                                      &origCancelled)) {
            gOrigFlutterViewTouchesCancelled = (void (*)(UIView *, SEL, NSSet<UITouch *> *, UIEvent *))origCancelled;
        }
    }
}
