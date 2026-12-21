#import "GlassNavBar.h"
#import "AppBarHooks.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString * const LGTConfigEnabledKey           = @"com.lgt.enabled";
NSString * const LGTConfigCustomBarsEnabledKey = @"com.lgt.customBarsEnabled";
NSString * const LGTConfigHighlightBarsKey     = @"com.lgt.highlightBars";
NSString * const LGTConfigUseClearStyleKey     = @"com.lgt.useClearStyle";
NSString * const LGTConfigInteractiveKey       = @"com.lgt.interactive";
NSString * const LGTConfigShowBadgeKey         = @"com.lgt.showBadge";

static const void *kLGTGlassViewKey = &kLGTGlassViewKey;
static const void *kLGTAppliedStyleKey = &kLGTAppliedStyleKey;
static const void *kLGTSavedViewsKey = &kLGTSavedViewsKey;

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

static void LGT_SaveOriginalState(UIView *hostBar, UIView *target) {
    if (!hostBar || !target) return;
    NSMapTable<UIView *, NSDictionary *> *saved = objc_getAssociatedObject(hostBar, kLGTSavedViewsKey);
    if (!saved) {
        saved = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(hostBar, kLGTSavedViewsKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([saved objectForKey:target]) return;
    [saved setObject:@{
        @"bg": target.backgroundColor ?: (id)[NSNull null],
        @"opaque": @(target.opaque),
        @"clips": @(target.clipsToBounds),
        @"alpha": @(target.alpha),
        @"hidden": @(target.hidden),
    } forKey:target];
}

static void LGT_RestoreOriginalStates(UIView *hostBar) {
    if (!hostBar) return;
    NSMapTable<UIView *, NSDictionary *> *saved = objc_getAssociatedObject(hostBar, kLGTSavedViewsKey);
    if (!saved) return;
    for (UIView *v in saved) {
        NSDictionary *entry = [saved objectForKey:v];
        if (!entry) continue;
        id bg = entry[@"bg"];
        v.backgroundColor = (bg == [NSNull null]) ? nil : (UIColor *)bg;
        v.opaque = [entry[@"opaque"] boolValue];
        v.clipsToBounds = [entry[@"clips"] boolValue];
        v.alpha = [entry[@"alpha"] doubleValue];
        v.hidden = [entry[@"hidden"] boolValue];
    }
    objc_setAssociatedObject(hostBar, kLGTSavedViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL LGT_IsNonClearColor(UIColor *color) {
    if (!color) return NO;
    CGFloat a = 0;
    if ([color getWhite:NULL alpha:&a]) {
        return a > 0.01;
    }
    return CGColorGetAlpha(color.CGColor) > 0.01;
}

static void LGT_MakeTransparent(UIView *hostBar, UIView *target) {
    LGT_SaveOriginalState(hostBar, target);
    target.opaque = NO;
    target.backgroundColor = [UIColor clearColor];
}

static BOOL LGT_HasInteractiveDescendant(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:[UIControl class]] ||
            [sub isKindOfClass:[UILabel class]] ||
            [sub isKindOfClass:[UITextField class]] ||
            [sub isKindOfClass:[UITextView class]] ||
            [sub isKindOfClass:[UIScrollView class]]) {
            return YES;
        }
        if (LGT_HasInteractiveDescendant(sub)) return YES;
    }
    return NO;
}

static void LGT_NeutralizeBackgroundSubviews(UIView *bar, UIView *container, NSUInteger depth) {
    if (!bar || !container || depth > 1) return;
    CGFloat barW = bar.bounds.size.width;
    CGFloat barH = bar.bounds.size.height;
    if (barW <= 1.0 || barH <= 1.0) return;

    for (UIView *sub in container.subviews) {
        if (sub.tag == LGTGlassViewTag) continue;
        if ([sub isKindOfClass:[UIControl class]] ||
            [sub isKindOfClass:[UILabel class]] ||
            [sub isKindOfClass:[UITextField class]] ||
            [sub isKindOfClass:[UITextView class]] ||
            [sub isKindOfClass:[UIScrollView class]] ||
            [sub isKindOfClass:[UIStackView class]]) {
            continue;
        }

        CGRect f = [sub convertRect:sub.bounds toView:bar];
        BOOL coversWidth = f.size.width >= barW * 0.82;
        BOOL coversHeight = f.size.height >= barH * 0.65;
        BOOL isHairline = coversWidth && f.size.height > 0.0 && f.size.height <= 1.5;

        // 1. 隐藏原生的细分割线
        if (isHairline) {
            if (sub.alpha > 0.01) {
                LGT_SaveOriginalState(bar, sub);
                sub.alpha = 0.0;
            }
            continue;
        }

        if (!coversWidth || !coversHeight) continue;

        // 2. 透明化已有的大面积毛玻璃背景视图
        if ([sub isKindOfClass:[UIVisualEffectView class]]) {
            if (sub.alpha > 0.01) {
                LGT_SaveOriginalState(bar, sub);
                sub.alpha = 0.0;
            }
            continue;
        }

        // 3. 透明化不含交互控件的大面积背景图片
        if ([sub isKindOfClass:[UIImageView class]]) {
            if (!LGT_HasInteractiveDescendant(sub) && sub.alpha > 0.01) {
                LGT_SaveOriginalState(bar, sub);
                sub.alpha = 0.0;
            }
            continue;
        }

        // 4. 清空大面积容器自身的实色背景（必须同时设 opaque=NO，否则 Core Animation 会渲染成死黑）
        if (LGT_IsNonClearColor(sub.backgroundColor) || sub.opaque) {
            LGT_MakeTransparent(bar, sub);
        }
        if (sub.subviews.count > 0 && sub.subviews.count <= 4 && !LGT_HasInteractiveDescendant(sub)) {
            LGT_NeutralizeBackgroundSubviews(bar, sub, depth + 1);
        }
    }
}

static void LGT_HideDefaultBarBackgroundSubviews(UIView *bar) {
    Class barBgCls = NSClassFromString(@"_UIBarBackground");
    for (UIView *sub in bar.subviews) {
        if (barBgCls && [sub isKindOfClass:barBgCls]) {
            LGT_SaveOriginalState(bar, sub);
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }
}

void LGT_RemoveLiquidGlassFromView(UIView *view) {
    if (!view) return;
    UIVisualEffectView *glassView = objc_getAssociatedObject(view, kLGTGlassViewKey);
    if (glassView) {
        [glassView removeFromSuperview];
        objc_setAssociatedObject(view, kLGTGlassViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGTAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    LGT_RestoreOriginalStates(view);
}

static void LGT_EnsureGlassViewOnBar(UIView *bar,
                                     UIEdgeInsets insets,
                                     CGFloat cornerRadius,
                                     LGTGlassBarStyle style) {
    BOOL enabled = LGT_BoolConfig(LGTConfigEnabledKey, YES);
    if (!enabled) {
        LGT_RemoveLiquidGlassFromView(bar);
        return;
    }

    UIVisualEffectView *glassView = objc_getAssociatedObject(bar, kLGTGlassViewKey);
    BOOL useClear = LGT_BoolConfig(LGTConfigUseClearStyleKey, NO);
    BOOL interactive = LGT_BoolConfig(LGTConfigInteractiveKey, YES);
    NSString *styleKey = [NSString stringWithFormat:@"%d-%d-%d-%ld",
                          (int)useClear,
                          (int)interactive,
                          (int)UIAccessibilityIsReduceTransparencyEnabled(),
                          (long)style];

    if (!glassView) {
        glassView = [[UIVisualEffectView alloc] initWithEffect:LGT_CreateGlassEffect(useClear, interactive)];
        glassView.tag = LGTGlassViewTag;
        glassView.opaque = NO;
        glassView.backgroundColor = [UIColor clearColor];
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
    if (style == LGTGlassBarStylePill) {
        glassView.layer.cornerRadius = targetFrame.size.height * 0.5;
        glassView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                          kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    } else if (style == LGTGlassBarStyleTopSheet) {
        glassView.layer.cornerRadius = cornerRadius;
        glassView.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    } else {
        glassView.layer.cornerRadius = MIN(cornerRadius, targetFrame.size.height * 0.5);
        glassView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                          kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    }
}

void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar) {
    if (!tabBar) return;

    if (!LGT_BoolConfig(LGTConfigEnabledKey, YES)) {
        LGT_RemoveLiquidGlassFromView(tabBar);
        return;
    }

    LGT_MakeTransparent(tabBar, tabBar);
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
    LGT_EnsureGlassViewOnBar(tabBar, insets, 26.0, LGTGlassBarStylePill);
}

void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar) {
    if (!navBar) return;

    if (!LGT_BoolConfig(LGTConfigEnabledKey, YES)) {
        LGT_RemoveLiquidGlassFromView(navBar);
        return;
    }

    LGT_MakeTransparent(navBar, navBar);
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
    LGT_EnsureGlassViewOnBar(navBar, insets, 22.0, LGTGlassBarStylePill);
}

void LGT_ApplyLiquidGlassToCustomBar(UIView *bar,
                                     UIEdgeInsets insets,
                                     CGFloat cornerRadius,
                                     LGTGlassBarStyle style) {
    if (!bar) return;

    BOOL customEnabled = LGT_BoolConfig(LGTConfigEnabledKey, YES) &&
                         LGT_BoolConfig(LGTConfigCustomBarsEnabledKey, NO);
    if (!customEnabled) {
        LGT_RemoveLiquidGlassFromView(bar);
        return;
    }

    if (LGT_IsNonClearColor(bar.backgroundColor) || bar.opaque) {
        LGT_MakeTransparent(bar, bar);
    }
    LGT_SaveOriginalState(bar, bar);
    bar.clipsToBounds = NO;

    LGT_NeutralizeBackgroundSubviews(bar, bar, 0);
    LGT_EnsureGlassViewOnBar(bar, insets, cornerRadius, style);
}

static void LGT_RefreshBarsInView(UIView *view) {
    if ([view isKindOfClass:[UITabBar class]]) {
        LGT_ApplyLiquidGlassToTabBar((UITabBar *)view);
        [view setNeedsLayout];
    } else if ([view isKindOfClass:[UINavigationBar class]]) {
        LGT_ApplyLiquidGlassToNavigationBar((UINavigationBar *)view);
        [view setNeedsLayout];
    } else if (LGT_ApplyAppBarIfMatched(view)) {
        [view setNeedsLayout];
    }
    for (UIView *sub in view.subviews) {
        if (sub.tag == LGTGlassViewTag) continue;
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
