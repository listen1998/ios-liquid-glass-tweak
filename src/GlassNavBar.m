#import "GlassNavBar.h"
#import "AppBarHooks.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString * const LGTConfigEnabledKey            = @"com.lgt.enabled";
NSString * const LGTConfigQKBottomBarEnabledKey = @"com.lgt.qkBottomBarEnabled";
NSString * const LGTConfigUseNativeTabBarKey    = @"com.lgt.useNativeTabBar";
NSString * const LGTConfigExtendContentKey      = @"com.lgt.extendContent";
NSString * const LGTConfigCustomBarsEnabledKey  = @"com.lgt.customBarsEnabled";
NSString * const LGTConfigHighlightBarsKey      = @"com.lgt.highlightBars";
NSString * const LGTConfigUseClearStyleKey      = @"com.lgt.useClearStyle";
NSString * const LGTConfigInteractiveKey        = @"com.lgt.interactive";
NSString * const LGTConfigShowBadgeKey          = @"com.lgt.showBadge";

static const void *kLGTGlassViewKey = &kLGTGlassViewKey;
static const void *kLGTAppliedStyleKey = &kLGTAppliedStyleKey;
static const void *kLGTSavedViewsKey = &kLGTSavedViewsKey;
static const void *kLGTNativeTabBarKey = &kLGTNativeTabBarKey;
static const void *kLGTNativeDelegateKey = &kLGTNativeDelegateKey;
static const void *kLGTSavedSibFrameKey = &kLGTSavedSibFrameKey;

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

    NSMutableDictionary *entry = [@{
        @"bg": target.backgroundColor ?: (id)[NSNull null],
        @"layerBg": target.layer.backgroundColor ? (id)[UIColor colorWithCGColor:target.layer.backgroundColor] : (id)[NSNull null],
        @"opaque": @(target.opaque),
        @"clips": @(target.clipsToBounds),
        @"alpha": @(target.alpha),
        @"hidden": @(target.hidden),
    } mutableCopy];

    if ([target isKindOfClass:[UIStackView class]]) {
        UIStackView *sv = (UIStackView *)target;
        entry[@"margins"] = [NSValue valueWithUIEdgeInsets:sv.layoutMargins];
        entry[@"marginsRel"] = @(sv.layoutMarginsRelativeArrangement);
    }
    [saved setObject:entry forKey:target];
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
        id layerBg = entry[@"layerBg"];
        v.layer.backgroundColor = (layerBg == [NSNull null]) ? NULL : ((UIColor *)layerBg).CGColor;
        v.opaque = [entry[@"opaque"] boolValue];
        v.clipsToBounds = [entry[@"clips"] boolValue];
        v.alpha = [entry[@"alpha"] doubleValue];
        v.hidden = [entry[@"hidden"] boolValue];
        if ([v isKindOfClass:[UIStackView class]] && entry[@"margins"]) {
            UIStackView *sv = (UIStackView *)v;
            sv.layoutMargins = [entry[@"margins"] UIEdgeInsetsValue];
            sv.layoutMarginsRelativeArrangement = [entry[@"marginsRel"] boolValue];
        }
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
    target.layer.backgroundColor = NULL;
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

/// 递归查找视图中是否包含尺寸可观的 UIScrollView（真正的可滚动内容）。
static UIScrollView * _Nullable LGT_FindScrollView(UIView *view, NSUInteger depth) {
    if (!view || depth > 8) return nil;
    if ([view isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)view;
        if (sv.bounds.size.width > 100.0 && sv.bounds.size.height > 100.0) {
            return sv;
        }
    }
    for (UIView *sub in view.subviews) {
        UIScrollView *found = LGT_FindScrollView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

/// 把包住滚动视图的整条容器链（不含滚动视图本身的内部内容）拉到屏幕底部，
/// 并让沿途不透明背景透明化，使滚动内容真正能滚到底栏玻璃下面。
/// 同时记录原始状态以便关闭内容穿透时还原。
static void LGT_ExtendContentChainForBar(UIView *bar, BOOL extend) {
    UIView *parent = bar.superview;
    if (!parent) return;

    // 在 bar 的同级视图中找包含 UIScrollView 的那一块（真正的内容页）
    UIView *contentRoot = nil;
    UIScrollView *scroll = nil;
    for (UIView *sib in parent.subviews) {
        if (sib == bar) continue;
        UIScrollView *sv = LGT_FindScrollView(sib, 0);
        if (sv) {
            contentRoot = sib;
            scroll = sv;
            break;
        }
    }
    if (!contentRoot) {
        // 没找到滚动视图，退回原来的启发式：找覆盖全屏的兄弟视图
        for (UIView *sib in parent.subviews) {
            if (sib == bar) continue;
            if (sib.frame.origin.y <= 2.0 &&
                sib.frame.size.width >= parent.bounds.size.width * 0.9 &&
                sib.frame.size.height >= bar.frame.origin.y - 4.0) {
                contentRoot = sib;
                break;
            }
        }
    }
    if (!contentRoot) return;

    // 从 contentRoot 往上去到 parent 的整条链（含 contentRoot 自身）都要拉到底
    NSMutableArray<UIView *> *chain = [NSMutableArray array];
    UIView *cur = contentRoot;
    while (cur && cur != parent) {
        [chain addObject:cur];
        cur = cur.superview;
    }

    if (extend) {
        // 首次记录每条链的原始 frame 与不透明背景
        NSMutableArray<NSDictionary *> *savedList = objc_getAssociatedObject(bar, kLGTSavedSibFrameKey);
        if (!savedList) {
            savedList = [NSMutableArray array];
            for (UIView *v in chain) {
                NSMutableDictionary *e = [@{
                    @"view": [NSValue valueWithPointer:(__bridge void *)v],
                    @"frame": [NSValue valueWithCGRect:v.frame],
                } mutableCopy];
                if (v.backgroundColor) {
                    e[@"bg"] = v.backgroundColor;
                }
                [savedList addObject:e];
            }
            objc_setAssociatedObject(bar, kLGTSavedSibFrameKey, savedList, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        // 拉高每一层容器，并放开裁剪，让内容能滚到底栏下面
        for (UIView *v in chain) {
            v.clipsToBounds = NO;
            if (fabs(v.frame.size.height - parent.bounds.size.height) > 1.0) {
                CGRect f = v.frame;
                f.size.height = parent.bounds.size.height;
                v.frame = f;
            }
        }

        // 透明化外层容器的死背景（#F5F6F7 之类），让玻璃透出的是滚动内容
        if ([contentRoot isKindOfClass:[UIScrollView class]]) {
            UIScrollView *rv = (UIScrollView *)contentRoot;
            if (LGT_IsNonClearColor(rv.backgroundColor)) {
                rv.backgroundColor = [UIColor clearColor];
            }
        }
        // 若 contentRoot 是不透明容器，同样透明化其背景
        if (LGT_IsNonClearColor(contentRoot.backgroundColor)) {
            contentRoot.backgroundColor = [UIColor clearColor];
            contentRoot.opaque = NO;
        }
    } else {
        NSArray<NSDictionary *> *savedList = objc_getAssociatedObject(bar, kLGTSavedSibFrameKey);
        if (savedList.count > 0) {
            for (NSDictionary *e in savedList) {
                UIView *v = (__bridge UIView *)((NSValue *)e[@"view"]).pointerValue;
                if (!v) continue;
                v.frame = [(NSValue *)e[@"frame"] CGRectValue];
                v.clipsToBounds = YES;
                if (e[@"bg"]) {
                    v.backgroundColor = (UIColor *)e[@"bg"];
                }
            }
            objc_setAssociatedObject(bar, kLGTSavedSibFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void LGT_UpdateContentExtensionForBar(UIView *bar, BOOL extend) {
    LGT_ExtendContentChainForBar(bar, extend);
}

static void LGT_TriggerTapOnView(UIView *targetView) {
    if (!targetView) return;
    if ([targetView isKindOfClass:[UIControl class]]) {
        [(UIControl *)targetView sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }

    for (UIGestureRecognizer *gr in targetView.gestureRecognizers) {
        @try {
            Ivar targetsIvar = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
            if (!targetsIvar) continue;
            id targets = object_getIvar(gr, targetsIvar);
            if (![targets isKindOfClass:[NSArray class]]) continue;
            for (id container in (NSArray *)targets) {
                Ivar tIvar = class_getInstanceVariable([container class], "_target");
                Ivar aIvar = class_getInstanceVariable([container class], "_action");
                if (!tIvar || !aIvar) continue;
                id target = object_getIvar(container, tIvar);
                ptrdiff_t offset = ivar_getOffset(aIvar);
                SEL action = *(SEL *)((const char *)(__bridge const void *)container + offset);
                if (target && action && [target respondsToSelector:action]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }
}

@interface LGTNativeTabBarDelegate : NSObject <UITabBarDelegate>
@property (nonatomic, weak) UIView *hostBar;
@property (nonatomic, weak) UIStackView *sourceStack;
@end

@implementation LGTNativeTabBarDelegate
- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    (void)tabBar;
    UIStackView *stack = self.sourceStack;
    if (!stack) return;
    NSInteger idx = item.tag;
    NSArray<UIView *> *items = stack.arrangedSubviews;
    if (idx >= 0 && idx < (NSInteger)items.count) {
        LGT_TriggerTapOnView(items[idx]);
    }
}
@end

static NSString *LGT_FindFirstLabelText(UIView *view) {
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)view).text;
        if (t.length > 0) return t;
    }
    for (UIView *sub in view.subviews) {
        NSString *t = LGT_FindFirstLabelText(sub);
        if (t.length > 0) return t;
    }
    return nil;
}

static BOOL LGT_HasVisibleTipsBadge(UIView *view) {
    Class tipsCls = NSClassFromString(@"QKCloudHomeBottomItemTipsView");
    if (tipsCls && [view isKindOfClass:tipsCls]) {
        return !view.hidden && view.alpha > 0.05;
    }
    for (UIView *sub in view.subviews) {
        if (LGT_HasVisibleTipsBadge(sub)) return YES;
    }
    return NO;
}

static UIImage *LGT_FindFirstImageViewImage(UIView *view) {
    if (!view) return nil;
    if ([view isKindOfClass:[UIImageView class]]) {
        UIImageView *iv = (UIImageView *)view;
        if (iv.image && !iv.hidden && iv.alpha > 0.01) return iv.image;
    }
    for (UIView *sub in view.subviews) {
        UIImage *img = LGT_FindFirstImageViewImage(sub);
        if (img) return img;
    }
    return nil;
}

static UIImage *LGT_SymbolForTabTitle(NSString *title, NSUInteger index, BOOL selected) {
    NSString *name = @"circle";
    if ([title containsString:@"首页"] || index == 0) {
        name = selected ? @"house.fill" : @"house";
    } else if ([title containsString:@"文件"] || index == 1) {
        name = selected ? @"folder.fill" : @"folder";
    } else if ([title containsString:@"传输"] || index == 2) {
        name = selected ? @"arrow.up.arrow.down.circle.fill" : @"arrow.up.arrow.down.circle";
    } else if ([title containsString:@"我的"] || index == 3) {
        name = selected ? @"person.fill" : @"person";
    }
    return [UIImage systemImageNamed:name];
}

void LGT_RemoveLiquidGlassFromView(UIView *view) {
    if (!view) return;
    UIVisualEffectView *glassView = objc_getAssociatedObject(view, kLGTGlassViewKey);
    if (glassView) {
        [glassView removeFromSuperview];
        objc_setAssociatedObject(view, kLGTGlassViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGTAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UITabBar *nativeTabBar = objc_getAssociatedObject(view, kLGTNativeTabBarKey);
    if (nativeTabBar) {
        [nativeTabBar removeFromSuperview];
        objc_setAssociatedObject(view, kLGTNativeTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGTNativeDelegateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    LGT_UpdateContentExtensionForBar(view, NO);
    LGT_RestoreOriginalStates(view);
}

static void LGT_EnsureGlassViewWithFrame(UIView *bar,
                                         CGRect targetFrame,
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

    // 每次布局强制置空，防止宿主主题/UIAppearance把 UIVisualEffectView 染成 #000000(1.00)
    glassView.opaque = NO;
    glassView.backgroundColor = nil;
    glassView.layer.backgroundColor = NULL;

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

static void LGT_EnsureGlassViewOnBar(UIView *bar,
                                     UIEdgeInsets insets,
                                     CGFloat cornerRadius,
                                     LGTGlassBarStyle style) {
    CGRect targetFrame = UIEdgeInsetsInsetRect(bar.bounds, insets);
    LGT_EnsureGlassViewWithFrame(bar, targetFrame, cornerRadius, style);
}

void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar) {
    if (!tabBar || tabBar.tag == LGTNativeTabBarTag) return;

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

static void LGT_ApplyNativeTabBarToQKBottomBar(UIView *bar, UIStackView *tabStack) {
    // 清理可能残留的旧模式 UIGlassEffect 视图
    UIVisualEffectView *oldGlass = objc_getAssociatedObject(bar, kLGTGlassViewKey);
    if (oldGlass) {
        [oldGlass removeFromSuperview];
        objc_setAssociatedObject(bar, kLGTGlassViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 隐藏原白底与原 UIStackView（保留在视图树中用于转发点击与读取角标状态）
    for (UIView *sub in bar.subviews) {
        if (sub.tag == LGTNativeTabBarTag) continue;
        LGT_MakeTransparent(bar, sub);
        sub.alpha = 0.0;
        sub.userInteractionEnabled = NO;
    }

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    LGTNativeTabBarDelegate *delegate = objc_getAssociatedObject(bar, kLGTNativeDelegateKey);

    if (!nativeBar) {
        nativeBar = [[UITabBar alloc] initWithFrame:bar.bounds];
        nativeBar.tag = LGTNativeTabBarTag;
        nativeBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        nativeBar.opaque = NO;
        nativeBar.backgroundColor = nil;

        delegate = [[LGTNativeTabBarDelegate alloc] init];
        delegate.hostBar = bar;
        delegate.sourceStack = tabStack;
        nativeBar.delegate = delegate;

        objc_setAssociatedObject(bar, kLGTNativeTabBarKey, nativeBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTNativeDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:nativeBar];
    } else {
        delegate.sourceStack = tabStack;
        if (bar.subviews.lastObject != nativeBar) {
            [bar bringSubviewToFront:nativeBar];
        }
    }

    nativeBar.frame = bar.bounds;

    if (tabStack && tabStack.arrangedSubviews.count > 0) {
        NSArray<UIView *> *arranged = tabStack.arrangedSubviews;
        if (nativeBar.items.count != arranged.count) {
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:arranged.count];
            for (NSUInteger i = 0; i < arranged.count; i++) {
                NSString *title = LGT_FindFirstLabelText(arranged[i]) ?: [NSString stringWithFormat:@"Tab %lu", (unsigned long)(i + 1)];
                // 优先使用原按钮上的真实图标，抓不到才回退到 SF Symbol
                UIImage *realImg = LGT_FindFirstImageViewImage(arranged[i]);
                UIImage *img = realImg ?: LGT_SymbolForTabTitle(title, i, NO);
                UIImage *selImg = realImg ?: LGT_SymbolForTabTitle(title, i, YES);
                UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:title image:img selectedImage:selImg];
                item.tag = (NSInteger)i;
                [items addObject:item];
            }
            [nativeBar setItems:items animated:NO];
            if (items.count > 0 && !nativeBar.selectedItem) {
                nativeBar.selectedItem = items.firstObject;
            }
        } else {
            // 同步红点/数字角标
            for (NSUInteger i = 0; i < arranged.count && i < nativeBar.items.count; i++) {
                BOOL hasTip = LGT_HasVisibleTipsBadge(arranged[i]);
                nativeBar.items[i].badgeValue = hasTip ? @" " : nil;
            }
        }
    }
}

void LGT_ApplyLiquidGlassToQKBottomBar(UIView *bar) {
    if (!bar) return;

    BOOL active = LGT_BoolConfig(LGTConfigEnabledKey, YES) &&
                  LGT_BoolConfig(LGTConfigQKBottomBarEnabledKey, YES);
    if (!active) {
        LGT_RemoveLiquidGlassFromView(bar);
        return;
    }

    if (bar.bounds.size.width <= 40.0 || bar.bounds.size.height <= 20.0) {
        return;
    }

    // 1. 宿主 bar 本身透明化，防止出现黑色实底
    LGT_MakeTransparent(bar, bar);
    bar.clipsToBounds = NO;

    // 2. 按需把同级内容视图延伸到屏幕底部，让列表内容真正穿过玻璃底栏
    LGT_UpdateContentExtensionForBar(bar, LGT_BoolConfig(LGTConfigExtendContentKey, YES));

    UIStackView *tabStack = nil;
    for (UIView *sub in bar.subviews) {
        if ([sub isKindOfClass:[UIStackView class]]) {
            tabStack = (UIStackView *)sub;
            break;
        }
    }

    // 模式 A（默认）：用系统原生 UITabBar 完整替换旧底栏（自带 iOS 26 水滴透镜 + 滑动切换 + 弹性）
    if (LGT_BoolConfig(LGTConfigUseNativeTabBarKey, YES)) {
        LGT_ApplyNativeTabBarToQKBottomBar(bar, tabStack);
        return;
    }

    // 模式 B：保留原按钮，原地替换为 UIGlassEffect 悬浮胶囊（需先移除可能存在的原生 TabBar）
    UITabBar *oldNative = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    if (oldNative) {
        [oldNative removeFromSuperview];
        objc_setAssociatedObject(bar, kLGTNativeTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTNativeDelegateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LGT_RestoreOriginalStates(bar);
        LGT_MakeTransparent(bar, bar);
        bar.clipsToBounds = NO;
    }

    for (UIView *sub in bar.subviews) {
        if (sub.tag == LGTGlassViewTag) continue;

        if ([sub isKindOfClass:[UIStackView class]]) {
            UIStackView *sv = (UIStackView *)sub;
            LGT_MakeTransparent(bar, sv);
            sv.alpha = 1.0;
            sv.userInteractionEnabled = YES;
            sv.layoutMargins = UIEdgeInsetsMake(0.0, 12.0, 0.0, 12.0);
            sv.layoutMarginsRelativeArrangement = YES;

            for (UIView *itemContainer in sv.arrangedSubviews) {
                if (itemContainer.opaque && !LGT_IsNonClearColor(itemContainer.backgroundColor)) {
                    LGT_SaveOriginalState(bar, itemContainer);
                    itemContainer.opaque = NO;
                }
            }
            continue;
        }

        if ([sub isMemberOfClass:[UIView class]] && sub.subviews.count == 0) {
            CGFloat barW = bar.bounds.size.width;
            CGFloat barH = bar.bounds.size.height;
            if (sub.bounds.size.width >= barW * 0.8 && sub.bounds.size.height >= barH * 0.7) {
                LGT_MakeTransparent(bar, sub);
                sub.hidden = YES;
                sub.alpha = 0.0;
            }
        }
    }

    CGRect targetFrame;
    if (tabStack && tabStack.bounds.size.height >= 40.0) {
        CGRect svFrame = tabStack.frame;
        CGFloat pillHeight = MAX(MIN(svFrame.size.height - 4.0, 62.0), 54.0);
        CGFloat pillY = CGRectGetMidY(svFrame) + 2.0 - pillHeight * 0.5;
        targetFrame = CGRectMake(14.0, pillY, bar.bounds.size.width - 28.0, pillHeight);
    } else {
        CGFloat safeBottom = bar.safeAreaInsets.bottom;
        if (safeBottom <= 0 && bar.window) safeBottom = bar.window.safeAreaInsets.bottom;
        CGFloat bottomInset = MAX(safeBottom - 2.0, 28.0);
        targetFrame = UIEdgeInsetsInsetRect(bar.bounds, UIEdgeInsetsMake(4.0, 14.0, bottomInset, 14.0));
    }

    LGT_EnsureGlassViewWithFrame(bar, targetFrame, targetFrame.size.height * 0.5, LGTGlassBarStylePill);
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
    if (view.tag == LGTGlassViewTag || view.tag == LGTNativeTabBarTag) return;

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
