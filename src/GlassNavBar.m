#import "GlassNavBar.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString * const LGTConfigEnabledKey       = @"com.lgt.enabled";
NSString * const LGTConfigUseClearStyleKey = @"com.lgt.useClearStyle";
NSString * const LGTConfigInteractiveKey   = @"com.lgt.interactive";
NSString * const LGTConfigShowBadgeKey     = @"com.lgt.showBadge";

static const void *kLGTGlassViewKey = &kLGTGlassViewKey;
static const void *kLGTAppliedStyleKey = &kLGTAppliedStyleKey;

static BOOL LGT_BoolConfig(NSString *key, BOOL defaultValue) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id val = [defaults objectForKey:key];
    return val ? [val boolValue] : defaultValue;
}

BOOL LGT_IsNativeLiquidGlassAvailable(void) {
    if (@available(iOS 26.0, *)) {
        Class cls = NSClassFromString(@"UIGlassEffect");
        return cls != nil && [cls respondsToSelector:@selector(effectWithStyle:)];
    }
    return NO;
}

static UIVisualEffect *LGT_CreateGlassEffect(BOOL useClearStyle, BOOL interactive) {
    if (UIAccessibilityIsReduceTransparencyEnabled()) {
        return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    }

    if (LGT_IsNativeLiquidGlassAvailable()) {
        // 0 = UIGlassEffectStyleRegular, 1 = UIGlassEffectStyleClear
        NSInteger style = useClearStyle ? 1 : 0;
#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
        if (@available(iOS 26.0, *)) {
            UIGlassEffect *effect = [UIGlassEffect effectWithStyle:(UIGlassEffectStyle)style];
            effect.interactive = interactive;
            return effect;
        }
#else
        Class glassCls = NSClassFromString(@"UIGlassEffect");
        SEL factorySel = @selector(effectWithStyle:);
        if (glassCls && [glassCls respondsToSelector:factorySel]) {
            typedef id (*EffectFactoryIMP)(id, SEL, NSInteger);
            EffectFactoryIMP fn = (EffectFactoryIMP)objc_msgSend;
            id effect = fn(glassCls, factorySel, style);

            SEL setInteractiveSel = @selector(setInteractive:);
            if (effect && [effect respondsToSelector:setInteractiveSel]) {
                typedef void (*SetBoolIMP)(id, SEL, BOOL);
                ((SetBoolIMP)objc_msgSend)(effect, setInteractiveSel, interactive);
            }
            if ([effect isKindOfClass:[UIVisualEffect class]]) {
                return (UIVisualEffect *)effect;
            }
        }
#endif
    }

    // 兜底：若运行在旧系统或未检测到 UIGlassEffect，则回退为系统材质模糊
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
}

static void LGT_HideDefaultBarBackgroundSubviews(UIView *bar) {
    Class barBgCls = NSClassFromString(@"_UIBarBackground");
    for (UIView *sub in bar.subviews) {
        if (barBgCls && [sub isKindOfClass:barBgCls]) {
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }
}

static void LGT_EnsureGlassViewOnBar(UIView *bar, UIEdgeInsets insets, CGFloat cornerRadius, BOOL pill) {
    BOOL enabled = LGT_BoolConfig(LGTConfigEnabledKey, YES);
    UIVisualEffectView *glassView = objc_getAssociatedObject(bar, kLGTGlassViewKey);

    if (!enabled) {
        if (glassView) {
            [glassView removeFromSuperview];
            objc_setAssociatedObject(bar, kLGTGlassViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kLGTAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    BOOL useClear = LGT_BoolConfig(LGTConfigUseClearStyleKey, NO);
    BOOL interactive = LGT_BoolConfig(LGTConfigInteractiveKey, YES);
    NSString *styleKey = [NSString stringWithFormat:@"%d-%d-%d",
                          (int)useClear,
                          (int)interactive,
                          (int)UIAccessibilityIsReduceTransparencyEnabled()];

    if (!glassView) {
        glassView = [[UIVisualEffectView alloc] initWithEffect:LGT_CreateGlassEffect(useClear, interactive)];
        glassView.userInteractionEnabled = NO;
        glassView.clipsToBounds = YES;
        glassView.layer.cornerCurve = kCACornerCurveContinuous;
        glassView.autoresizingMask = UIViewAutoresizingNone;
        objc_setAssociatedObject(bar, kLGTGlassViewKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTAppliedStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar insertSubview:glassView atIndex:0];
    } else {
        NSString *lastStyleKey = objc_getAssociatedObject(bar, kLGTAppliedStyleKey);
        if (![styleKey isEqualToString:lastStyleKey]) {
            glassView.effect = LGT_CreateGlassEffect(useClear, interactive);
            objc_setAssociatedObject(bar, kLGTAppliedStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (bar.subviews.firstObject != glassView) {
            [bar sendSubviewToBack:glassView];
        }
    }

    CGRect targetFrame = UIEdgeInsetsInsetRect(bar.bounds, insets);
    if (CGRectIsEmpty(targetFrame) || targetFrame.size.width <= 0 || targetFrame.size.height <= 0) {
        return;
    }

    glassView.frame = targetFrame;
    glassView.layer.cornerRadius = pill ? (targetFrame.size.height * 0.5) : cornerRadius;
}

void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar) {
    if (!tabBar) return;

    if (!LGT_BoolConfig(LGTConfigEnabledKey, YES)) {
        LGT_EnsureGlassViewOnBar(tabBar, UIEdgeInsetsZero, 0, NO);
        return;
    }

    // 清理旧的实色/毛玻璃外观，避免遮挡 Liquid Glass 折射
    tabBar.backgroundColor = [UIColor clearColor];
    tabBar.backgroundImage = [[UIImage alloc] init];
    tabBar.shadowImage = [[UIImage alloc] init];
    tabBar.clipsToBounds = NO;

    UITabBarAppearance *appearance = [[UITabBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    tabBar.standardAppearance = appearance;
    tabBar.scrollEdgeAppearance = appearance;

    LGT_HideDefaultBarBackgroundSubviews(tabBar);

    CGFloat bottomInset = MAX(tabBar.safeAreaInsets.bottom, 6.0);
    UIEdgeInsets insets = UIEdgeInsetsMake(2.0, 14.0, bottomInset, 14.0);
    LGT_EnsureGlassViewOnBar(tabBar, insets, 26.0, YES);
}

void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar) {
    if (!navBar) return;

    if (!LGT_BoolConfig(LGTConfigEnabledKey, YES)) {
        LGT_EnsureGlassViewOnBar(navBar, UIEdgeInsetsZero, 0, NO);
        return;
    }

    navBar.backgroundColor = [UIColor clearColor];
    [navBar setBackgroundImage:[[UIImage alloc] init] forBarMetrics:UIBarMetricsDefault];
    navBar.shadowImage = [[UIImage alloc] init];
    navBar.clipsToBounds = NO;

    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    navBar.standardAppearance = appearance;
    navBar.compactAppearance = appearance;
    navBar.scrollEdgeAppearance = appearance;
    navBar.compactScrollEdgeAppearance = appearance;

    LGT_HideDefaultBarBackgroundSubviews(navBar);

    UIEdgeInsets insets = UIEdgeInsetsMake(2.0, 12.0, 4.0, 12.0);
    LGT_EnsureGlassViewOnBar(navBar, insets, 22.0, YES);
}

static void LGT_RefreshBarsInView(UIView *view) {
    if ([view isKindOfClass:[UITabBar class]]) {
        LGT_ApplyLiquidGlassToTabBar((UITabBar *)view);
        [view setNeedsLayout];
    } else if ([view isKindOfClass:[UINavigationBar class]]) {
        LGT_ApplyLiquidGlassToNavigationBar((UINavigationBar *)view);
        [view setNeedsLayout];
    }
    for (UIView *sub in view.subviews) {
        LGT_RefreshBarsInView(sub);
    }
}

void LGT_RefreshAllBars(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *window in ws.windows) {
                LGT_RefreshBarsInView(window);
            }
        }
    });
}
