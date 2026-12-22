#import "GlassNavBar.h"
#import "AppBarHooks.h"
#import "FloatingGlassTabBar.h"
#import "HotConfig.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString * const LGTConfigEnabledKey            = @"com.lgt.enabled";
NSString * const LGTConfigQKBottomBarEnabledKey = @"com.lgt.qkBottomBarEnabled";
NSString * const LGTConfigTabBarModeKey         = @"com.lgt.tabBarMode";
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
static const void *kLGTFloatingTabBarKey = &kLGTFloatingTabBarKey;
static const void *kLGTIconCacheKey = &kLGTIconCacheKey;
static const void *kLGTInitialSyncDoneKey = &kLGTInitialSyncDoneKey;
static const void *kLGTSavedSibStatesKey = &kLGTSavedSibStatesKey;
static const void *kLGTSavedConstraintsKey = &kLGTSavedConstraintsKey;
static const void *kLGTSavedScrollInsetsKey = &kLGTSavedScrollInsetsKey;

static BOOL LGT_BoolConfig(NSString *key, BOOL defaultValue) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id val = [defaults objectForKey:key];
    return val ? [val boolValue] : defaultValue;
}

static LGTTabBarMode LGT_CurrentTabBarMode(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id val = [defaults objectForKey:LGTConfigTabBarModeKey];
    if (!val) return LGTTabBarModeNativeUITabBar;
    NSInteger mode = [val integerValue];
    if (mode < LGTTabBarModeNativeUITabBar || mode > LGTTabBarModeInPlaceGlass) {
        return LGTTabBarModeNativeUITabBar;
    }
    return (LGTTabBarMode)mode;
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
        @"userInteraction": @(target.userInteractionEnabled),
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
        if (entry[@"userInteraction"]) {
            v.userInteractionEnabled = [entry[@"userInteraction"] boolValue];
        }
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

static BOOL LGT_ConstraintTargetsBottomOfView(NSLayoutConstraint *c, UIView *view) {
    if (c.firstItem == view && c.firstAttribute == NSLayoutAttributeBottom) return YES;
    if (c.secondItem == view && c.secondAttribute == NSLayoutAttributeBottom) return YES;
    return NO;
}

static BOOL LGT_ConstraintIsRelevantBottomLimit(NSLayoutConstraint *c,
                                                UIView *contentSib,
                                                UIView *bar,
                                                UIView *parent) {
    if (!c.active || !LGT_ConstraintTargetsBottomOfView(c, contentSib)) return NO;
    id other = (c.firstItem == contentSib) ? c.secondItem : c.firstItem;
    NSLayoutAttribute otherAttr = (c.firstItem == contentSib) ? c.secondAttribute : c.firstAttribute;

    if (other == bar && otherAttr == NSLayoutAttributeTop) return YES;
    if (other == parent && otherAttr == NSLayoutAttributeBottom && fabs(c.constant) >= 20.0) return YES;
    if (other == parent.safeAreaLayoutGuide && otherAttr == NSLayoutAttributeBottom) return YES;
    return NO;
}

static void LGT_AdjustScrollViewsInside(UIView *bar, UIView *root, CGFloat deltaH, NSUInteger depth) {
    if (!bar || !root || depth > 3 || deltaH < 20.0) return;
    NSMapTable<UIScrollView *, NSDictionary *> *saved = objc_getAssociatedObject(bar, kLGTSavedScrollInsetsKey);
    if (!saved) {
        saved = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(bar, kLGTSavedScrollInsetsKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if ([root isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)root;
        if (![saved objectForKey:sv] && sv.contentInset.bottom < deltaH * 0.5) {
            UIEdgeInsets origInset = sv.contentInset;
            UIEdgeInsets origInd = sv.verticalScrollIndicatorInsets;
            [saved setObject:@{
                @"inset": [NSValue valueWithUIEdgeInsets:origInset],
                @"ind": [NSValue valueWithUIEdgeInsets:origInd],
            } forKey:sv];

            CGFloat targetBottom = MAX(origInset.bottom, deltaH);
            UIEdgeInsets newInset = origInset;
            newInset.bottom = targetBottom;
            sv.contentInset = newInset;

            UIEdgeInsets newInd = origInd;
            newInd.bottom = MAX(origInd.bottom, deltaH);
            sv.verticalScrollIndicatorInsets = newInd;
        }
        return;
    }

    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if (sub.bounds.size.width >= root.bounds.size.width * 0.85 &&
            CGRectGetMaxY(sub.frame) >= root.bounds.size.height - 8.0) {
            LGT_AdjustScrollViewsInside(bar, sub, deltaH, depth + 1);
        }
    }
}

static void LGT_RestoreContentExtensionForBar(UIView *bar) {
    NSMutableArray<NSDictionary *> *savedConstraints = objc_getAssociatedObject(bar, kLGTSavedConstraintsKey);
    if (savedConstraints) {
        for (NSDictionary *info in savedConstraints) {
            NSLayoutConstraint *added = info[@"added"];
            if (added) added.active = NO;
            NSLayoutConstraint *orig = info[@"orig"];
            if (orig) {
                orig.constant = [info[@"constant"] doubleValue];
                orig.active = [info[@"active"] boolValue];
            }
        }
        objc_setAssociatedObject(bar, kLGTSavedConstraintsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSMapTable<UIView *, NSValue *> *savedSibs = objc_getAssociatedObject(bar, kLGTSavedSibStatesKey);
    if (savedSibs) {
        for (UIView *sib in savedSibs) {
            NSValue *frameVal = [savedSibs objectForKey:sib];
            if (frameVal) sib.frame = [frameVal CGRectValue];
        }
        objc_setAssociatedObject(bar, kLGTSavedSibStatesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSMapTable<UIScrollView *, NSDictionary *> *savedScrolls = objc_getAssociatedObject(bar, kLGTSavedScrollInsetsKey);
    if (savedScrolls) {
        for (UIScrollView *sv in savedScrolls) {
            NSDictionary *info = [savedScrolls objectForKey:sv];
            if (info[@"inset"]) sv.contentInset = [info[@"inset"] UIEdgeInsetsValue];
            if (info[@"ind"]) sv.verticalScrollIndicatorInsets = [info[@"ind"] UIEdgeInsetsValue];
        }
        objc_setAssociatedObject(bar, kLGTSavedScrollInsetsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void LGT_UpdateContentExtensionForBar(UIView *bar, BOOL extend) {
    UIView *parent = bar.superview;
    if (!parent) return;

    if (!extend) {
        LGT_RestoreContentExtensionForBar(bar);
        return;
    }

    CGFloat parentW = parent.bounds.size.width;
    CGFloat parentH = parent.bounds.size.height;
    CGFloat barY = bar.frame.origin.y;
    CGFloat barH = bar.bounds.size.height;
    if (parentW <= 40.0 || parentH <= 80.0 || barY <= 40.0) return;

    NSMutableArray<UIView *> *contentSibs = [NSMutableArray array];
    for (UIView *sib in parent.subviews) {
        if (sib == bar || sib.hidden || sib.alpha <= 0.01) continue;
        if (sib.frame.origin.y <= 2.0 &&
            sib.frame.size.width >= parentW * 0.9 &&
            sib.frame.size.height >= barY - 6.0) {
            [contentSibs addObject:sib];
        }
    }
    if (contentSibs.count == 0) return;

    NSMapTable<UIView *, NSValue *> *savedSibs = objc_getAssociatedObject(bar, kLGTSavedSibStatesKey);
    if (!savedSibs) {
        savedSibs = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(bar, kLGTSavedSibStatesKey, savedSibs, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<NSDictionary *> *savedConstraints = objc_getAssociatedObject(bar, kLGTSavedConstraintsKey);
    if (!savedConstraints) {
        savedConstraints = [NSMutableArray array];
        objc_setAssociatedObject(bar, kLGTSavedConstraintsKey, savedConstraints, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    BOOL changedLayout = NO;
    for (UIView *contentSib in contentSibs) {
        if (![savedSibs objectForKey:contentSib]) {
            [savedSibs setObject:[NSValue valueWithCGRect:contentSib.frame] forKey:contentSib];
        }

        // 1. 若同级内容视图通过 Auto Layout 约束底边到 bar.top / parent.safeArea / parent.bottom-98，先改写约束
        if (!contentSib.translatesAutoresizingMaskIntoConstraints) {
            NSArray<NSLayoutConstraint *> *parentConstraints = [parent.constraints copy];
            for (NSLayoutConstraint *c in parentConstraints) {
                if (!LGT_ConstraintIsRelevantBottomLimit(c, contentSib, bar, parent)) continue;
                id other = (c.firstItem == contentSib) ? c.secondItem : c.firstItem;
                NSLayoutAttribute otherAttr = (c.firstItem == contentSib) ? c.secondAttribute : c.firstAttribute;

                if (other == parent && otherAttr == NSLayoutAttributeBottom) {
                    [savedConstraints addObject:@{
                        @"orig": c,
                        @"active": @(c.active),
                        @"constant": @(c.constant),
                    }];
                    c.constant = 0.0;
                    changedLayout = YES;
                } else {
                    NSLayoutConstraint *replacement = [contentSib.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor];
                    replacement.priority = c.priority;
                    [savedConstraints addObject:@{
                        @"orig": c,
                        @"active": @(c.active),
                        @"constant": @(c.constant),
                        @"added": replacement,
                    }];
                    c.active = NO;
                    replacement.active = YES;
                    changedLayout = YES;
                }
            }

            // 检查固定高度约束（例如 contentSib.height == 776）
            NSArray<NSLayoutConstraint *> *selfConstraints = [contentSib.constraints copy];
            for (NSLayoutConstraint *c in selfConstraints) {
                if (!c.active || c.firstItem != contentSib || c.firstAttribute != NSLayoutAttributeHeight || c.secondItem != nil) {
                    continue;
                }
                if (fabs(c.constant - barY) <= 6.0) {
                    NSLayoutConstraint *replacement = [contentSib.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor];
                    [savedConstraints addObject:@{
                        @"orig": c,
                        @"active": @(c.active),
                        @"constant": @(c.constant),
                        @"added": replacement,
                    }];
                    c.active = NO;
                    replacement.active = YES;
                    changedLayout = YES;
                }
            }
        }

        // 2. Frame 布局或即时高度延伸，让内容真正铺到 y = parentH
        if (fabs(contentSib.frame.size.height - parentH) > 1.0) {
            CGRect f = contentSib.frame;
            f.size.height = parentH;
            contentSib.frame = f;
        }

        // 2b. 若 contentSib 本身已是全屏（例如切换 tab 后的容器），继续检查内部 1~2 层贴顶铺满宽但停在 barY 的原生子视图
        NSMutableArray<UIView *> *nestedQueue = [NSMutableArray array];
        for (UIView *sub in contentSib.subviews) {
            if (!sub.hidden && sub.alpha > 0.01) [nestedQueue addObject:sub];
        }
        NSUInteger inspected = 0;
        while (nestedQueue.count > 0 && inspected < 12) {
            UIView *nv = nestedQueue.firstObject;
            [nestedQueue removeObjectAtIndex:0];
            inspected++;

            CGRect nfInParent = [nv convertRect:nv.bounds toView:parent];
            if (nfInParent.size.width < parentW * 0.9 || nfInParent.origin.y > 4.0) continue;
            CGFloat maxY = CGRectGetMaxY(nfInParent);
            if (maxY >= barY - 8.0 && maxY < parentH - 8.0) {
                UIView *nvSuper = nv.superview;
                if (nvSuper) {
                    if (![savedSibs objectForKey:nv]) {
                        [savedSibs setObject:[NSValue valueWithCGRect:nv.frame] forKey:nv];
                    }
                    if (!nv.translatesAutoresizingMaskIntoConstraints) {
                        for (NSLayoutConstraint *c in [nvSuper.constraints copy]) {
                            if (!LGT_ConstraintIsRelevantBottomLimit(c, nv, bar, nvSuper)) continue;
                            id other = (c.firstItem == nv) ? c.secondItem : c.firstItem;
                            NSLayoutAttribute otherAttr = (c.firstItem == nv) ? c.secondAttribute : c.firstAttribute;
                            if (other == nvSuper && otherAttr == NSLayoutAttributeBottom) {
                                [savedConstraints addObject:@{
                                    @"orig": c,
                                    @"active": @(c.active),
                                    @"constant": @(c.constant),
                                }];
                                c.constant = 0.0;
                                changedLayout = YES;
                            } else {
                                NSLayoutConstraint *replacement = [nv.bottomAnchor constraintEqualToAnchor:nvSuper.bottomAnchor];
                                replacement.priority = c.priority;
                                [savedConstraints addObject:@{
                                    @"orig": c,
                                    @"active": @(c.active),
                                    @"constant": @(c.constant),
                                    @"added": replacement,
                                }];
                                c.active = NO;
                                replacement.active = YES;
                                changedLayout = YES;
                            }
                        }
                    }
                    CGFloat targetH = nvSuper.bounds.size.height - nv.frame.origin.y;
                    if (targetH > nv.frame.size.height + 1.0) {
                        CGRect nf = nv.frame;
                        nf.size.height = targetH;
                        nv.frame = nf;
                    }
                }
            }
            if (maxY >= barY - 8.0) {
                for (UIView *sub2 in nv.subviews) {
                    if (!sub2.hidden && sub2.alpha > 0.01) [nestedQueue addObject:sub2];
                }
            }
        }

        // 3. 适度补足滚动视图底部 inset，防止最底行被悬浮胶囊遮住
        LGT_AdjustScrollViewsInside(bar, contentSib, barH, 0);
    }

    if (changedLayout) {
        [parent setNeedsLayout];
    }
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

static void LGT_HideOriginalBarSubviews(UIView *bar, NSInteger keepTag) {
    if (!bar) return;
    bar.opaque = NO;
    bar.backgroundColor = nil;
    bar.layer.backgroundColor = NULL;
    bar.userInteractionEnabled = YES;
    bar.clipsToBounds = NO;

    for (UIView *sub in bar.subviews) {
        if (sub.tag == keepTag) continue;
        LGT_MakeTransparent(bar, sub);
        sub.hidden = YES;
        sub.alpha = 0.0;
        sub.userInteractionEnabled = NO;
    }
}

static NSString *LGT_FindFirstLabelText(UIView *view) {
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        if (label.text.length > 0) return label.text;
        if (label.attributedText.string.length > 0) return label.attributedText.string;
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

static void LGT_CollectVisibleIconImageViews(UIView *view,
                                             UIView *root,
                                             Class tipsCls,
                                             NSMutableArray<UIImageView *> *outViews) {
    if (!view) return;
    if (tipsCls && [view isKindOfClass:tipsCls]) return;
    if (view != root && view.hidden) return;
    if (view != root && view.alpha <= 0.05) return;

    if (view != root && [view isKindOfClass:[UIImageView class]]) {
        UIImageView *iv = (UIImageView *)view;
        if (iv.image != nil) {
            CGFloat maxDim = MAX(iv.bounds.size.width, iv.bounds.size.height);
            if (maxDim < 1.0) maxDim = MAX(iv.image.size.width, iv.image.size.height);
            if (maxDim >= 6.0 && maxDim <= 56.0) {
                [outViews addObject:iv];
            }
        }
        return;
    }

    for (UIView *sub in view.subviews) {
        LGT_CollectVisibleIconImageViews(sub, root, tipsCls, outViews);
    }
}

static BOOL LGT_IsImageMostlyMonochrome(UIImage *image) {
    CGImageRef cgImg = image.CGImage;
    if (!cgImg) return YES;

    enum { kLGTMonoSampleDim = 12 };
    uint8_t pixels[kLGTMonoSampleDim * kLGTMonoSampleDim * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, kLGTMonoSampleDim, kLGTMonoSampleDim, 8,
                                             kLGTMonoSampleDim * 4, colorSpace,
                                             (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big));
    CGColorSpaceRelease(colorSpace);
    if (!ctx) return NO;

    CGContextDrawImage(ctx, CGRectMake(0, 0, kLGTMonoSampleDim, kLGTMonoSampleDim), cgImg);
    CGContextRelease(ctx);

    NSUInteger visible = 0;
    NSUInteger colorful = 0;
    for (size_t i = 0; i < kLGTMonoSampleDim * kLGTMonoSampleDim; i++) {
        uint8_t r = pixels[i * 4 + 0];
        uint8_t g = pixels[i * 4 + 1];
        uint8_t b = pixels[i * 4 + 2];
        uint8_t a = pixels[i * 4 + 3];
        if (a < 32) continue;
        visible++;
        uint8_t mx = MAX(r, MAX(g, b));
        uint8_t mn = MIN(r, MIN(g, b));
        if ((mx - mn) > 42) colorful++;
    }
    if (visible == 0) return YES;
    return ((CGFloat)colorful / (CGFloat)visible) < 0.18;
}

static BOOL LGT_ImageViewLooksLikeClippedAvatar(UIImageView *iv) {
    if (!iv || !iv.image) return NO;
    BOOL clips = (iv.clipsToBounds || iv.layer.masksToBounds);
    if (!clips) return NO;
    if (iv.layer.cornerRadius >= 4.0) return YES;
    CGFloat w = iv.bounds.size.width;
    CGFloat h = iv.bounds.size.height;
    BOOL squareish = (w > 10.0 && h > 10.0 && fabs(w - h) <= 2.0);
    BOOL photoSized = (iv.image.size.width >= 36.0 || iv.image.size.height >= 36.0);
    return squareish && photoSized;
}

static CGRect LGT_RectForImageContentMode(CGSize srcSize, CGRect destRect, UIViewContentMode mode) {
    if (srcSize.width <= 0.1 || srcSize.height <= 0.1) return destRect;
    if (mode == UIViewContentModeScaleAspectFill) {
        CGFloat scale = MAX(destRect.size.width / srcSize.width, destRect.size.height / srcSize.height);
        CGSize drawSize = CGSizeMake(srcSize.width * scale, srcSize.height * scale);
        return CGRectMake(CGRectGetMidX(destRect) - drawSize.width * 0.5,
                          CGRectGetMidY(destRect) - drawSize.height * 0.5,
                          drawSize.width,
                          drawSize.height);
    }
    CGFloat scale = MIN(destRect.size.width / srcSize.width, destRect.size.height / srcSize.height);
    CGSize drawSize = CGSizeMake(srcSize.width * scale, srcSize.height * scale);
    return CGRectMake(CGRectGetMidX(destRect) - drawSize.width * 0.5,
                      CGRectGetMidY(destRect) - drawSize.height * 0.5,
                      drawSize.width,
                      drawSize.height);
}

static UIImage *LGT_RenderCompositeTabIcon(UIView *itemView, NSArray<UIImageView *> *iconViews) {
    if (iconViews.count == 0) return nil;

    CGRect unionRect = CGRectNull;
    NSMutableArray<NSValue *> *frames = [NSMutableArray arrayWithCapacity:iconViews.count];
    for (UIImageView *iv in iconViews) {
        CGRect r = [iv convertRect:iv.bounds toView:itemView];
        if (r.size.width < 1.0 || r.size.height < 1.0) {
            r = CGRectMake(0, 0, iv.image.size.width, iv.image.size.height);
        }
        [frames addObject:[NSValue valueWithCGRect:r]];
        unionRect = CGRectIsNull(unionRect) ? r : CGRectUnion(unionRect, r);
    }

    CGFloat maxSide = MAX(unionRect.size.width, unionRect.size.height);
    if (maxSide <= 0.1) return nil;

    const CGFloat canvasSide = [LGTHotConfig shared].avatarCanvasSize;
    const CGFloat drawSpan = MAX(canvasSide - 1.0, 12.0);
    CGFloat scale = drawSpan / maxSide;
    CGFloat centerX = CGRectGetMidX(unionRect);
    CGFloat centerY = CGRectGetMidY(unionRect);

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 0.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(canvasSide, canvasSide)
                                                                               format:fmt];
    UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        CGContextRef cgCtx = ctx.CGContext;
        for (NSUInteger i = 0; i < iconViews.count; i++) {
            UIImageView *iv = iconViews[i];
            CGRect srcRect = [frames[i] CGRectValue];
            CGRect dstRect = CGRectMake(canvasSide * 0.5 + (srcRect.origin.x - centerX) * scale,
                                        canvasSide * 0.5 + (srcRect.origin.y - centerY) * scale,
                                        srcRect.size.width * scale,
                                        srcRect.size.height * scale);

            CGContextSaveGState(cgCtx);
            BOOL clips = (iv.clipsToBounds || iv.layer.masksToBounds);
            if (clips) {
                CGFloat r = iv.layer.cornerRadius * scale;
                CGFloat maxR = MIN(dstRect.size.width, dstRect.size.height) * 0.5;
                if (r <= 0.5 && LGT_ImageViewLooksLikeClippedAvatar(iv)) {
                    r = maxR;
                }
                if (r > 0.5) {
                    [[UIBezierPath bezierPathWithRoundedRect:dstRect cornerRadius:MIN(r, maxR)] addClip];
                } else {
                    CGContextClipToRect(cgCtx, dstRect);
                }
            } else if (iv.contentMode == UIViewContentModeScaleAspectFill) {
                CGContextClipToRect(cgCtx, dstRect);
            }

            CGRect imgDrawRect = LGT_RectForImageContentMode(iv.image.size, dstRect, iv.contentMode);
            [iv.image drawInRect:imgDrawRect];
            CGContextRestoreGState(cgCtx);
        }
    }];

    return [rendered imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *LGT_NormalizeTabIcon(UIImage *source, BOOL forceTemplate) {
    if (!source) return nil;
    CGFloat iconSide = [LGTHotConfig shared].iconSize;
    CGSize target = CGSizeMake(iconSide, iconSide);
    CGSize srcSize = source.size;
    if (srcSize.width <= 0.1 || srcSize.height <= 0.1) return nil;

    CGRect drawRect = LGT_RectForImageContentMode(srcSize, CGRectMake(0, 0, target.width, target.height),
                                                  UIViewContentModeScaleAspectFit);

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 0.0; // 自动跟随当前屏幕倍图
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target format:fmt];
    UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull __unused ctx) {
        [source drawInRect:drawRect];
    }];

    BOOL useTemplate = forceTemplate ||
                       source.renderingMode == UIImageRenderingModeAlwaysTemplate ||
                       LGT_IsImageMostlyMonochrome(source);
    return [rendered imageWithRenderingMode:(useTemplate ? UIImageRenderingModeAlwaysTemplate : UIImageRenderingModeAlwaysOriginal)];
}

static NSString *LGT_SignatureForIconViews(NSArray<UIImageView *> *iconViews) {
    NSMutableString *sig = [NSMutableString stringWithFormat:@"cfg=%.1f|", [LGTHotConfig shared].avatarCanvasSize];
    for (UIImageView *iv in iconViews) {
        [sig appendFormat:@"%p|%.1f|%.1f|%d|%.1f;",
         (__bridge const void *)iv.image,
         iv.bounds.size.width,
         iv.bounds.size.height,
         (iv.clipsToBounds || iv.layer.masksToBounds) ? 1 : 0,
         iv.layer.cornerRadius];
    }
    return sig;
}

static void LGT_UpdateCachedIconsForTab(UIView *hostBar,
                                       UIView *itemView,
                                       NSUInteger index,
                                       BOOL isSelected,
                                       UIImage **outNormal,
                                       UIImage **outSelected) {
    NSMutableDictionary<NSNumber *, NSMutableDictionary *> *cache = objc_getAssociatedObject(hostBar, kLGTIconCacheKey);
    if (!cache) {
        cache = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(hostBar, kLGTIconCacheKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableDictionary *entry = cache[@(index)];
    if (!entry) {
        entry = [NSMutableDictionary dictionary];
        cache[@(index)] = entry;
    }

    Class tipsCls = NSClassFromString(@"QKCloudHomeBottomItemTipsView");
    NSMutableArray<UIImageView *> *iconViews = [NSMutableArray array];
    LGT_CollectVisibleIconImageViews(itemView, itemView, tipsCls, iconViews);

    if (iconViews.count > 0) {
        BOOL hasAvatar = NO;
        for (UIImageView *iv in iconViews) {
            if (LGT_ImageViewLooksLikeClippedAvatar(iv)) {
                hasAvatar = YES;
                break;
            }
        }
        BOOL useComposite = (iconViews.count > 1) || hasAvatar;

        if (useComposite) {
            NSString *sig = LGT_SignatureForIconViews(iconViews);
            NSString *sigKey = isSelected ? @"compSigSelected" : @"compSigNormal";
            if (![entry[sigKey] isEqualToString:sig]) {
                UIImage *comp = LGT_RenderCompositeTabIcon(itemView, iconViews);
                if (comp) {
                    entry[sigKey] = sig;
                    entry[@"normNormal"] = comp;
                    entry[@"normSelected"] = comp;
                }
            }
        } else {
            UIImageView *iv = iconViews.firstObject;
            BOOL templateHint = (iv.image.renderingMode == UIImageRenderingModeAlwaysTemplate);
            UIImage *raw = iv.image;
            CGFloat iconSide = [LGTHotConfig shared].iconSize;
            NSString *rawKey = isSelected ? @"rawSelected" : @"rawNormal";
            NSString *sizeKey = isSelected ? @"iconSizeSelected" : @"iconSizeNormal";
            NSString *normKey = isSelected ? @"normSelected" : @"normNormal";
            if (entry[rawKey] != raw || fabs([entry[sizeKey] doubleValue] - iconSide) > 0.1) {
                UIImage *norm = LGT_NormalizeTabIcon(raw, templateHint);
                if (norm) {
                    entry[rawKey] = raw;
                    entry[sizeKey] = @(iconSide);
                    entry[normKey] = norm;
                }
            }
        }
    }

    UIImage *normal = entry[@"normNormal"] ?: entry[@"normSelected"];
    UIImage *selected = entry[@"normSelected"] ?: entry[@"normNormal"];
    if (outNormal) *outNormal = normal;
    if (outSelected) *outSelected = selected;
}

static UIImage *LGT_SymbolForTabTitle(NSString *title, NSUInteger index, BOOL selected) {
    NSString *name = @"circle";
    if ([title containsString:@"首页"] || (title.length == 0 && index == 0)) {
        name = selected ? @"house.fill" : @"house";
    } else if ([title containsString:@"文件"] || (title.length == 0 && index == 1)) {
        name = selected ? @"folder.fill" : @"folder";
    } else if ([title containsString:@"传输"] || (title.length == 0 && index == 2)) {
        name = selected ? @"arrow.up.arrow.down.circle.fill" : @"arrow.up.arrow.down.circle";
    } else if ([title containsString:@"我的"] || (title.length == 0 && index == 3)) {
        name = selected ? @"person.fill" : @"person";
    }
    return [UIImage systemImageNamed:name];
}

static void LGT_SchedulePostTapSync(UIView *hostBar) {
    if (!hostBar) return;
    __weak UIView *weakBar = hostBar;
    const double delays[2] = { 0.15, 0.45 };
    for (int i = 0; i < 2; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIView *b = weakBar;
            if (b) {
                LGT_ApplyLiquidGlassToQKBottomBar(b);
            }
        });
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
        LGT_SchedulePostTapSync(self.hostBar);
    }
}
@end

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
    LGTFloatingGlassTabBar *floatingBar = objc_getAssociatedObject(view, kLGTFloatingTabBarKey);
    if (floatingBar) {
        [floatingBar removeFromSuperview];
        objc_setAssociatedObject(view, kLGTFloatingTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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

static void LGT_RemoveModeViews(UIView *bar, BOOL removeGlass, BOOL removeNative, BOOL removeFloating, BOOL restoreOrig) {
    if (removeGlass) {
        UIVisualEffectView *oldGlass = objc_getAssociatedObject(bar, kLGTGlassViewKey);
        if (oldGlass) {
            [oldGlass removeFromSuperview];
            objc_setAssociatedObject(bar, kLGTGlassViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kLGTAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (removeNative) {
        UITabBar *oldNative = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
        if (oldNative) {
            [oldNative removeFromSuperview];
            objc_setAssociatedObject(bar, kLGTNativeTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kLGTNativeDelegateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (removeFloating) {
        LGTFloatingGlassTabBar *oldFloating = objc_getAssociatedObject(bar, kLGTFloatingTabBarKey);
        if (oldFloating) {
            [oldFloating removeFromSuperview];
            objc_setAssociatedObject(bar, kLGTFloatingTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (restoreOrig) {
        LGT_RestoreOriginalStates(bar);
        LGT_MakeTransparent(bar, bar);
        bar.clipsToBounds = NO;
    }
}

static void LGT_ApplyNativeTabBarToQKBottomBar(UIView *bar, UIStackView *tabStack) {
    BOOL hadOther = (objc_getAssociatedObject(bar, kLGTGlassViewKey) != nil ||
                     objc_getAssociatedObject(bar, kLGTFloatingTabBarKey) != nil);
    LGT_RemoveModeViews(bar, YES, NO, YES, hadOther);

    // 完全隐藏原白底与原 UIStackView（hidden=YES + alpha=0 + 禁交互），仅保留视图树用于转发点击与提取图标/角标
    LGT_HideOriginalBarSubviews(bar, LGTNativeTabBarTag);

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    LGTNativeTabBarDelegate *delegate = objc_getAssociatedObject(bar, kLGTNativeDelegateKey);

    if (!nativeBar) {
        nativeBar = [[UITabBar alloc] initWithFrame:bar.bounds];
        nativeBar.tag = LGTNativeTabBarTag;
        nativeBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        nativeBar.opaque = NO;
        nativeBar.backgroundColor = nil;
        nativeBar.layer.backgroundColor = NULL;
        nativeBar.barTintColor = nil;
        nativeBar.translucent = YES;
        nativeBar.clipsToBounds = NO;
        nativeBar.userInteractionEnabled = YES;
        nativeBar.tintColor = [LGTHotConfig shared].accentColor;
        nativeBar.unselectedItemTintColor = [LGTHotConfig shared].unselectedTintColor;

        delegate = [[LGTNativeTabBarDelegate alloc] init];
        delegate.hostBar = bar;
        delegate.sourceStack = tabStack;
        nativeBar.delegate = delegate;

        objc_setAssociatedObject(bar, kLGTNativeTabBarKey, nativeBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTNativeDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:nativeBar];
    } else {
        delegate.hostBar = bar;
        delegate.sourceStack = tabStack;
        nativeBar.opaque = NO;
        nativeBar.backgroundColor = nil;
        nativeBar.layer.backgroundColor = NULL;
        nativeBar.userInteractionEnabled = YES;
        nativeBar.tintColor = [LGTHotConfig shared].accentColor;
        nativeBar.unselectedItemTintColor = [LGTHotConfig shared].unselectedTintColor;
        if (bar.subviews.lastObject != nativeBar) {
            [bar bringSubviewToFront:nativeBar];
        }
    }

    LGTHotConfig *cfg = [LGTHotConfig shared];
    CGRect nbFrame = bar.bounds;
    nbFrame.origin.y += cfg.barOffsetY;
    nbFrame.size.height = MAX(nbFrame.size.height + cfg.barHeightDelta, 44.0);
    nativeBar.frame = nbFrame;

    if (!objc_getAssociatedObject(bar, kLGTInitialSyncDoneKey)) {
        objc_setAssociatedObject(bar, kLGTInitialSyncDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakBar = bar;
        const double startupDelays[4] = { 0.30, 0.90, 1.80, 3.20 };
        for (int s = 0; s < 4; s++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(startupDelays[s] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *b = weakBar;
                if (b) {
                    LGT_ApplyLiquidGlassToQKBottomBar(b);
                }
            });
        }
    }

    if (tabStack && tabStack.arrangedSubviews.count > 0) {
        NSArray<UIView *> *arranged = tabStack.arrangedSubviews;
        NSInteger activeIdx = nativeBar.selectedItem ? nativeBar.selectedItem.tag : 0;

        if (nativeBar.items.count != arranged.count) {
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:arranged.count];
            for (NSUInteger i = 0; i < arranged.count; i++) {
                NSString *title = LGT_FindFirstLabelText(arranged[i]) ?: [NSString stringWithFormat:@"Tab %lu", (unsigned long)(i + 1)];
                UIImage *realNormal = nil;
                UIImage *realSelected = nil;
                LGT_UpdateCachedIconsForTab(bar, arranged[i], i, ((NSInteger)i == activeIdx), &realNormal, &realSelected);

                UIImage *img = realNormal ?: LGT_SymbolForTabTitle(title, i, NO);
                UIImage *selImg = realSelected ?: LGT_SymbolForTabTitle(title, i, YES);
                UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:title image:img selectedImage:selImg];
                item.tag = (NSInteger)i;
                [items addObject:item];
            }
            [nativeBar setItems:items animated:NO];
            if (items.count > 0 && !nativeBar.selectedItem) {
                nativeBar.selectedItem = items.firstObject;
            }
        } else {
            // 同步真实图标（含异步加载完成后的自动升级）与角标状态
            BOOL iconUpdated = NO;
            BOOL sizeOrModeChanged = NO;
            for (NSUInteger i = 0; i < arranged.count && i < nativeBar.items.count; i++) {
                UITabBarItem *item = nativeBar.items[i];
                UIImage *realNormal = nil;
                UIImage *realSelected = nil;
                LGT_UpdateCachedIconsForTab(bar, arranged[i], i, ((NSInteger)i == activeIdx), &realNormal, &realSelected);
                if (realNormal && item.image != realNormal) {
                    UIImage *prev = item.image;
                    if (!prev ||
                        !CGSizeEqualToSize(prev.size, realNormal.size) ||
                        prev.renderingMode != realNormal.renderingMode) {
                        sizeOrModeChanged = YES;
                    }
                    item.image = realNormal;
                    iconUpdated = YES;
                }
                if (realSelected && item.selectedImage != realSelected) {
                    UIImage *prev = item.selectedImage;
                    if (!prev ||
                        !CGSizeEqualToSize(prev.size, realSelected.size) ||
                        prev.renderingMode != realSelected.renderingMode) {
                        sizeOrModeChanged = YES;
                    }
                    item.selectedImage = realSelected;
                    iconUpdated = YES;
                }
                NSString *title = LGT_FindFirstLabelText(arranged[i]);
                if (title.length > 0 && ![item.title isEqualToString:title]) {
                    item.title = title;
                    iconUpdated = YES;
                }
                BOOL hasTip = LGT_HasVisibleTipsBadge(arranged[i]);
                NSString *badge = hasTip ? @" " : nil;
                if ((item.badgeValue != badge) && ![item.badgeValue isEqualToString:badge]) {
                    item.badgeValue = badge;
                }
            }
            if (sizeOrModeChanged) {
                // iOS 26 UITabBar 有两层 _UITabButton（选中/未选中），当图标从模板符号升级为 AlwaysOriginal 合成头像时刷新一次 items
                UITabBarItem *cur = nativeBar.selectedItem;
                [nativeBar setItems:[nativeBar.items copy] animated:NO];
                if (cur) nativeBar.selectedItem = cur;
            } else if (iconUpdated) {
                [nativeBar setNeedsLayout];
            }
        }
    }
}

static void LGT_ApplyFloatingTabBarToQKBottomBar(UIView *bar, UIStackView *tabStack) {
    BOOL hadOther = (objc_getAssociatedObject(bar, kLGTGlassViewKey) != nil ||
                     objc_getAssociatedObject(bar, kLGTNativeTabBarKey) != nil);
    LGT_RemoveModeViews(bar, YES, YES, NO, hadOther);

    // 完全隐藏原白底与原 UIStackView
    LGT_HideOriginalBarSubviews(bar, LGTFloatingTabBarTag);

    LGTFloatingGlassTabBar *floatingBar = objc_getAssociatedObject(bar, kLGTFloatingTabBarKey);
    if (!floatingBar) {
        floatingBar = [[LGTFloatingGlassTabBar alloc] initWithFrame:bar.bounds];
        floatingBar.tag = LGTFloatingTabBarTag;
        floatingBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(bar, kLGTFloatingTabBarKey, floatingBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:floatingBar];
    } else if (bar.subviews.lastObject != floatingBar) {
        [bar bringSubviewToFront:floatingBar];
    }

    __weak UIView *weakBar = bar;
    __weak UIStackView *weakStack = tabStack;
    floatingBar.onSelectTab = ^(NSInteger index) {
        UIStackView *stack = weakStack;
        if (!stack) return;
        NSArray<UIView *> *items = stack.arrangedSubviews;
        if (index >= 0 && index < (NSInteger)items.count) {
            LGT_TriggerTapOnView(items[index]);
            LGT_SchedulePostTapSync(weakBar);
        }
    };

    LGTHotConfig *cfg = [LGTHotConfig shared];
    CGRect fbFrame = bar.bounds;
    fbFrame.origin.y += cfg.barOffsetY;
    fbFrame.size.height = MAX(fbFrame.size.height + cfg.barHeightDelta, 44.0);
    floatingBar.frame = fbFrame;
    [floatingBar applyGlassStyleClear:LGT_BoolConfig(LGTConfigUseClearStyleKey, NO)
                          interactive:LGT_BoolConfig(LGTConfigInteractiveKey, YES)];
    [floatingBar applyPillHeight:cfg.floatingPillHeight
                      sideMargin:cfg.floatingSideMargin
                 bottomGapOffset:cfg.floatingBottomGapOffset
                     accentColor:cfg.accentColor];

    if (tabStack && tabStack.arrangedSubviews.count > 0) {
        NSArray<UIView *> *arranged = tabStack.arrangedSubviews;
        NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:arranged.count];
        for (NSUInteger i = 0; i < arranged.count; i++) {
            NSString *title = LGT_FindFirstLabelText(arranged[i]) ?: [NSString stringWithFormat:@"Tab %lu", (unsigned long)(i + 1)];
            [titles addObject:title];
        }
        [floatingBar configureWithTitles:titles];

        NSInteger activeIdx = floatingBar.selectedIndex;
        for (NSUInteger i = 0; i < arranged.count; i++) {
            UIImage *realNormal = nil;
            UIImage *realSelected = nil;
            LGT_UpdateCachedIconsForTab(bar, arranged[i], i, ((NSInteger)i == activeIdx), &realNormal, &realSelected);
            [floatingBar setCustomNormalImage:realNormal selectedImage:realSelected atIndex:(NSInteger)i];
            [floatingBar setBadgeVisible:LGT_HasVisibleTipsBadge(arranged[i]) atIndex:(NSInteger)i];
        }
    } else {
        [floatingBar configureWithTitles:@[@"首页", @"文件", @"传输", @"我的"]];
    }
}

static void LGT_ApplyHotHideClassNames(UIView *bar) {
    NSArray<NSString *> *names = [LGTHotConfig shared].hideClassNames;
    if (names.count == 0 || !bar.superview) return;
    for (UIView *sib in bar.superview.subviews) {
        if (sib == bar ||
            sib.tag == LGTGlassViewTag ||
            sib.tag == LGTNativeTabBarTag ||
            sib.tag == LGTFloatingTabBarTag) {
            continue;
        }
        NSString *clsName = NSStringFromClass([sib class]);
        if ([names containsObject:clsName]) {
            LGT_SaveOriginalState(bar, sib);
            sib.hidden = YES;
            sib.alpha = 0.0;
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

    // 1b. 若 JSON 热配置指定了需要隐藏的同级视图类名，安全隐藏（可还原）
    LGT_ApplyHotHideClassNames(bar);

    // 2. 按需把同级内容视图（含 Auto Layout 约束与 Frame）延伸到屏幕底部，让内容真正穿过玻璃底栏
    LGT_UpdateContentExtensionForBar(bar, LGT_BoolConfig(LGTConfigExtendContentKey, YES));

    UIStackView *tabStack = nil;
    for (UIView *sub in bar.subviews) {
        if ([sub isKindOfClass:[UIStackView class]]) {
            tabStack = (UIStackView *)sub;
            break;
        }
    }

    LGTTabBarMode mode = LGT_CurrentTabBarMode();
    if (mode == LGTTabBarModeNativeUITabBar) {
        LGT_ApplyNativeTabBarToQKBottomBar(bar, tabStack);
        return;
    }
    if (mode == LGTTabBarModeFloatingPill) {
        LGT_ApplyFloatingTabBarToQKBottomBar(bar, tabStack);
        return;
    }

    // 模式 2：保留原按钮，原地替换为 UIGlassEffect 悬浮胶囊（无滑块）
    BOOL hadOther = (objc_getAssociatedObject(bar, kLGTNativeTabBarKey) != nil ||
                     objc_getAssociatedObject(bar, kLGTFloatingTabBarKey) != nil);
    LGT_RemoveModeViews(bar, NO, YES, YES, hadOther);

    for (UIView *sub in bar.subviews) {
        if (sub.tag == LGTGlassViewTag) continue;

        if ([sub isKindOfClass:[UIStackView class]]) {
            UIStackView *sv = (UIStackView *)sub;
            LGT_MakeTransparent(bar, sv);
            sv.hidden = NO;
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
    if (view.tag == LGTGlassViewTag ||
        view.tag == LGTNativeTabBarTag ||
        view.tag == LGTFloatingTabBarTag) {
        return;
    }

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
