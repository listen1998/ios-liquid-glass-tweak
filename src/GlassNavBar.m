#import "GlassNavBar.h"
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static const void *kLGTGlassViewKey = &kLGTGlassViewKey;
static const void *kLGTAppliedStyleKey = &kLGTAppliedStyleKey;
static const void *kLGTNativeTabBarKey = &kLGTNativeTabBarKey;
static const void *kLGTNativeDelegateKey = &kLGTNativeDelegateKey;
static const void *kLGTIconCacheKey = &kLGTIconCacheKey;
static const void *kLGTInitialSyncDoneKey = &kLGTInitialSyncDoneKey;
static const void *kLGTSavedScrollInsetsKey = &kLGTSavedScrollInsetsKey;
static const void *kLGTPlusGlassViewKey = &kLGTPlusGlassViewKey;
static const void *kLGTPlusIconViewKey = &kLGTPlusIconViewKey;
static const void *kLGTPlusStyleKey = &kLGTPlusStyleKey;
static const void *kLGTCollapsedPillKey = &kLGTCollapsedPillKey;
static const void *kLGTCollapsedPillSelViewKey = &kLGTCollapsedPillSelViewKey;
static const void *kLGTCollapsedPillIconKey = &kLGTCollapsedPillIconKey;
static const void *kLGTCollapsedPillTitleKey = &kLGTCollapsedPillTitleKey;
static const void *kLGTCollapsedPillStyleKey = &kLGTCollapsedPillStyleKey;
static const void *kLGTCollapsedPillHandlerKey = &kLGTCollapsedPillHandlerKey;
static const void *kLGTCollapsedPlusKey = &kLGTCollapsedPlusKey;
static const void *kLGTCollapsedPlusHandlerKey = &kLGTCollapsedPlusHandlerKey;
static const void *kLGTBarCollapsedKey = &kLGTBarCollapsedKey;
static const void *kLGTCachedPlatterRectKey = &kLGTCachedPlatterRectKey;
static const void *kLGTCachedSlotMetricsKey = &kLGTCachedSlotMetricsKey;
static const void *kLGTScrollCollapseStateKey = &kLGTScrollCollapseStateKey;
static const void *kLGTHomeScrollBoxKey = &kLGTHomeScrollBoxKey;
static const void *kLGTInCollapseAnimKey = &kLGTInCollapseAnimKey;
static const void *kLGTInHandoffAnimKey = &kLGTInHandoffAnimKey;
static const void *kLGTAnimGenKey = &kLGTAnimGenKey;
static const void *kLGTDidHideOriginalPlusKey = &kLGTDidHideOriginalPlusKey;
static const void *kLGTRestPlusCenterKey = &kLGTRestPlusCenterKey;
static const void *kLGTPillExpandGraceUntilKey = &kLGTPillExpandGraceUntilKey;
static const void *kLGTFlutterTouchStateKey = &kLGTFlutterTouchStateKey;
static const void *kLGTLastFlutterTouchTimeKey = &kLGTLastFlutterTouchTimeKey;

static NSInteger gLGTInternalPlusUpdateDepth = 0;

BOOL LGT_IsNativeLiquidGlassAvailable(void) {
    if (@available(iOS 26.0, *)) {
        Class cls = NSClassFromString(@"UIGlassEffect");
        return cls != nil && [cls respondsToSelector:@selector(effectWithStyle:)];
    }
    return NO;
}

static UIVisualEffect *LGT_CreateTintedGlassEffect(UIColor * _Nullable tintColor) {
    if (UIAccessibilityIsReduceTransparencyEnabled()) {
        return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    }

    if (LGT_IsNativeLiquidGlassAvailable()) {
#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
        if (@available(iOS 26.0, *)) {
            UIGlassEffect *effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
            effect.interactive = YES;
            if (tintColor) {
                effect.tintColor = tintColor;
            }
            return effect;
        }
#else
        Class glassCls = NSClassFromString(@"UIGlassEffect");
        SEL factorySel = @selector(effectWithStyle:);
        if (glassCls && [glassCls respondsToSelector:factorySel]) {
            typedef id (*EffectFactoryIMP)(id, SEL, NSInteger);
            id effect = ((EffectFactoryIMP)objc_msgSend)(glassCls, factorySel, 0);

            SEL setInteractiveSel = @selector(setInteractive:);
            if (effect && [effect respondsToSelector:setInteractiveSel]) {
                typedef void (*SetBoolIMP)(id, SEL, BOOL);
                ((SetBoolIMP)objc_msgSend)(effect, setInteractiveSel, YES);
            }
            SEL setTintSel = @selector(setTintColor:);
            if (tintColor && effect && [effect respondsToSelector:setTintSel]) {
                typedef void (*SetColorIMP)(id, SEL, id);
                ((SetColorIMP)objc_msgSend)(effect, setTintSel, tintColor);
            }
            if ([effect isKindOfClass:[UIVisualEffect class]]) {
                return (UIVisualEffect *)effect;
            }
        }
#endif
    }

    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
}

static UIVisualEffect *LGT_CreateGlassEffect(void) {
    return LGT_CreateTintedGlassEffect(nil);
}

static void LGT_MakeTransparent(UIView *target) {
    target.opaque = NO;
    target.backgroundColor = [UIColor clearColor];
    target.layer.backgroundColor = NULL;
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

static void LGT_EnsureGlassViewOnBar(UIView *bar, UIEdgeInsets insets) {
    UIVisualEffectView *glassView = objc_getAssociatedObject(bar, kLGTGlassViewKey);
    BOOL reduce = UIAccessibilityIsReduceTransparencyEnabled();
    NSString *styleKey = reduce ? @"reduce" : @"glass";

    if (!glassView) {
        glassView = [[UIVisualEffectView alloc] initWithEffect:LGT_CreateGlassEffect()];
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
            glassView.effect = LGT_CreateGlassEffect();
            objc_setAssociatedObject(bar, kLGTAppliedStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (bar.subviews.firstObject != glassView) {
            [bar sendSubviewToBack:glassView];
        }
    }

    glassView.opaque = NO;
    glassView.backgroundColor = nil;
    glassView.layer.backgroundColor = NULL;

    CGRect targetFrame = UIEdgeInsetsInsetRect(bar.bounds, insets);
    if (CGRectIsEmpty(targetFrame) || targetFrame.size.width <= 0 || targetFrame.size.height <= 0) {
        return;
    }

    glassView.frame = targetFrame;
    glassView.layer.cornerRadius = targetFrame.size.height * 0.5;
}

void LGT_ApplyLiquidGlassToTabBar(UITabBar *tabBar) {
    if (!tabBar || tabBar.tag == LGTNativeTabBarTag) return;

    LGT_MakeTransparent(tabBar);
    tabBar.backgroundImage = [[UIImage alloc] init];
    tabBar.shadowImage = [[UIImage alloc] init];
    tabBar.clipsToBounds = NO;

    UITabBarAppearance *appearance = [[UITabBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    tabBar.standardAppearance = appearance;
    tabBar.scrollEdgeAppearance = appearance;

    LGT_HideDefaultBarBackgroundSubviews(tabBar);

    CGFloat bottomInset = MAX(tabBar.safeAreaInsets.bottom, 6.0);
    LGT_EnsureGlassViewOnBar(tabBar, UIEdgeInsetsMake(2.0, 14.0, bottomInset, 14.0));
}

void LGT_ApplyLiquidGlassToNavigationBar(UINavigationBar *navBar) {
    if (!navBar) return;

    LGT_MakeTransparent(navBar);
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

    LGT_EnsureGlassViewOnBar(navBar, UIEdgeInsetsMake(2.0, 12.0, 4.0, 12.0));
}

#pragma mark - 内容区延伸到底部与底栏背景清理

static BOOL LGT_IsNonClearColor(UIColor *color) {
    if (!color) return NO;
    CGColorRef cg = color.CGColor;
    if (!cg) return NO;
    return CGColorGetAlpha(cg) > 0.01;
}

static BOOL LGT_ClassNameContainsIgnoreCase(Class cls, NSString *needle) {
    if (!cls || needle.length == 0) return NO;
    NSString *name = NSStringFromClass(cls);
    return [name rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL LGT_IsHorizontalPagingContainerScrollView(UIScrollView *sv) {
    if (!sv) return NO;
    if (sv.pagingEnabled) return YES;
    if (sv.contentSize.width > sv.bounds.size.width * 1.2 &&
        sv.contentSize.height <= sv.bounds.size.height + 1.0) {
        return YES;
    }
    CGFloat halfW = sv.bounds.size.width * 0.5;
    for (UIView *sub in sv.subviews) {
        if ([sub.nextResponder isKindOfClass:[UIViewController class]] ||
            (halfW > 1.0 && fabs(sub.frame.origin.x) >= halfW)) {
            return YES;
        }
    }
    return NO;
}

static BOOL LGT_ShouldSkipDescendingForExtension(UIView *view) {
    if (!view) return YES;
    if ([view isKindOfClass:[UIControl class]] ||
        [view isKindOfClass:[UILabel class]] ||
        [view isKindOfClass:[UIImageView class]] ||
        [view isKindOfClass:[UIVisualEffectView class]] ||
        [view isKindOfClass:[UITableView class]] ||
        [view isKindOfClass:[UICollectionView class]] ||
        [view isKindOfClass:[UITableViewCell class]] ||
        [view isKindOfClass:[UICollectionViewCell class]]) {
        return YES;
    }
    if ([view isKindOfClass:[UIScrollView class]]) {
        return !LGT_IsHorizontalPagingContainerScrollView((UIScrollView *)view);
    }
    if (LGT_ClassNameContainsIgnoreCase([view class], @"FlutterView") ||
        LGT_ClassNameContainsIgnoreCase([view class], @"WKWebView")) {
        return YES;
    }
    return NO;
}

static BOOL LGT_IsInjectedViewTag(NSInteger tag) {
    return tag == LGTGlassViewTag ||
           tag == LGTNativeTabBarTag ||
           tag == LGTCollapsedPillTag ||
           tag == LGTPlusGlassViewTag ||
           tag == LGTCollapsedPlusTag;
}

static BOOL LGT_ViewContainsProtectedContent(UIView *view, NSUInteger depth, NSUInteger *visited) {
    if (!view || depth > 5) return NO;
    if (visited) {
        (*visited)++;
        if (*visited > 24) return YES;
    }
    if (LGT_IsInjectedViewTag(view.tag)) return YES;
    if ([view.nextResponder isKindOfClass:[UIViewController class]]) return YES;
    if ([view isKindOfClass:[UIScrollView class]] ||
        [view isKindOfClass:[UIControl class]] ||
        [view isKindOfClass:[UILabel class]] ||
        LGT_ClassNameContainsIgnoreCase([view class], @"QKCloudHomeBottomBar") ||
        LGT_ClassNameContainsIgnoreCase([view class], @"Flutter") ||
        LGT_ClassNameContainsIgnoreCase([view class], @"WKWebView")) {
        return YES;
    }
    if (view.gestureRecognizers.count > 0) return YES;

    for (UIView *sub in view.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if (LGT_ViewContainsProtectedContent(sub, depth + 1, visited)) {
            return YES;
        }
    }
    return NO;
}

static BOOL LGT_ViewHasVisualFill(UIView *view, NSUInteger depth) {
    if (!view || depth > 3) return NO;
    if (view.opaque ||
        LGT_IsNonClearColor(view.backgroundColor) ||
        (view.layer.backgroundColor != NULL && CGColorGetAlpha(view.layer.backgroundColor) > 0.01) ||
        [view isKindOfClass:[UIVisualEffectView class]] ||
        [view isKindOfClass:[UIImageView class]]) {
        return YES;
    }
    for (CALayer *layer in view.layer.sublayers) {
        if (layer.hidden || layer.opacity <= 0.01f) continue;
        if (!(layer.delegate && [layer.delegate isKindOfClass:[UIView class]])) {
            return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if (!sub.hidden && sub.alpha > 0.01 && LGT_ViewHasVisualFill(sub, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static BOOL LGT_ViewLooksLikeBottomFooterBackground(UIView *view, UIView *bar, UIView *parent) {
    if (!view || !bar || !parent || view == bar) return NO;
    if (view.hidden || view.alpha <= 0.01) return NO;
    if (LGT_IsInjectedViewTag(view.tag)) return NO;

    CGFloat parentW = parent.bounds.size.width;
    CGFloat barY = bar.frame.origin.y;
    CGFloat barH = bar.bounds.size.height;
    CGRect f = [view convertRect:view.bounds toView:parent];

    if (f.size.width < parentW * 0.85) return NO;

    BOOL isEdgeHairline = (f.size.height <= 4.0 && f.origin.y >= barY - 4.0 && f.origin.y <= barY + 4.0);
    BOOL overlapsBottomBar = (f.origin.y >= barY - 24.0 && CGRectGetMaxY(f) >= barY + 12.0 && f.size.height <= barH + 36.0);
    if (!isEdgeHairline && !overlapsBottomBar) return NO;

    NSUInteger visited = 0;
    if (LGT_ViewContainsProtectedContent(view, 0, &visited)) return NO;
    return LGT_ViewHasVisualFill(view, 0);
}

static void LGT_HideFooterBackgroundView(UIView *view) {
    if (!view) return;
    LGT_MakeTransparent(view);
    view.hidden = YES;
    view.alpha = 0.0;
    view.userInteractionEnabled = NO;
}

static BOOL LGT_ConstraintTargetsBottomOfView(NSLayoutConstraint *c, UIView *view) {
    if (c.firstItem == view && c.firstAttribute == NSLayoutAttributeBottom) return YES;
    if (c.secondItem == view && c.secondAttribute == NSLayoutAttributeBottom) return YES;
    return NO;
}

static BOOL LGT_ConstraintIsRelevantBottomLimit(NSLayoutConstraint *c,
                                                UIView *contentSib,
                                                UIView *bar,
                                                UIView *container,
                                                UIView *parent) {
    if (!c.active || !LGT_ConstraintTargetsBottomOfView(c, contentSib)) return NO;
    id other = (c.firstItem == contentSib) ? c.secondItem : c.firstItem;
    NSLayoutAttribute otherAttr = (c.firstItem == contentSib) ? c.secondAttribute : c.firstAttribute;

    if (other == bar && otherAttr == NSLayoutAttributeTop) return YES;
    if ((other == container || other == parent) &&
        otherAttr == NSLayoutAttributeBottom &&
        fabs(c.constant) >= 20.0) {
        return YES;
    }
    if ((other == container.safeAreaLayoutGuide || other == parent.safeAreaLayoutGuide) &&
        otherAttr == NSLayoutAttributeBottom) {
        return YES;
    }
    return NO;
}

static void LGT_AdjustScrollViewsInside(UIView *bar, UIView *root, CGFloat deltaH, NSUInteger depth) {
    if (!bar || !root || depth > 4 || deltaH < 20.0) return;
    NSMapTable<UIScrollView *, NSNumber *> *adjusted = objc_getAssociatedObject(bar, kLGTSavedScrollInsetsKey);
    if (!adjusted) {
        adjusted = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(bar, kLGTSavedScrollInsetsKey, adjusted, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if ([root isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)root;
        if (!LGT_IsHorizontalPagingContainerScrollView(sv)) {
            if (![adjusted objectForKey:sv] && sv.contentInset.bottom < deltaH * 0.5) {
                [adjusted setObject:@YES forKey:sv];

                UIEdgeInsets newInset = sv.contentInset;
                newInset.bottom = MAX(newInset.bottom, deltaH);
                sv.contentInset = newInset;

                UIEdgeInsets newInd = sv.verticalScrollIndicatorInsets;
                newInd.bottom = MAX(newInd.bottom, deltaH);
                sv.verticalScrollIndicatorInsets = newInd;
            }
            return;
        }
    }

    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if (sub.bounds.size.width >= root.bounds.size.width * 0.85 &&
            CGRectGetMaxY(sub.frame) >= root.bounds.size.height - 8.0) {
            LGT_AdjustScrollViewsInside(bar, sub, deltaH, depth + 1);
        }
    }
}

static BOOL LGT_RelaxBottomConstraintsForView(UIView *view, UIView *bar, UIView *parent, CGFloat barY) {
    if (!view || view.translatesAutoresizingMaskIntoConstraints) return NO;
    BOOL changed = NO;

    UIView *container = view.superview;
    NSUInteger hops = 0;
    while (container && hops < 6) {
        for (NSLayoutConstraint *c in [container.constraints copy]) {
            if (LGT_ConstraintIsRelevantBottomLimit(c, view, bar, container, parent)) {
                id other = (c.firstItem == view) ? c.secondItem : c.firstItem;
                NSLayoutAttribute otherAttr = (c.firstItem == view) ? c.secondAttribute : c.firstAttribute;

                if (other == container && otherAttr == NSLayoutAttributeBottom) {
                    if (fabs(c.constant) > 0.5) {
                        c.constant = 0.0;
                        changed = YES;
                    }
                } else {
                    NSLayoutConstraint *replacement = [view.bottomAnchor constraintEqualToAnchor:container.bottomAnchor];
                    replacement.priority = c.priority;
                    c.active = NO;
                    replacement.active = YES;
                    changed = YES;
                }
                continue;
            }

            if (c.active &&
                c.firstAttribute == NSLayoutAttributeHeight &&
                c.secondAttribute == NSLayoutAttributeHeight &&
                ((c.firstItem == view && c.secondItem == container) ||
                 (c.firstItem == container && c.secondItem == view)) &&
                fabs(c.constant) >= 20.0) {
                NSLayoutConstraint *replacement = [view.bottomAnchor constraintEqualToAnchor:container.bottomAnchor];
                replacement.priority = c.priority;
                c.active = NO;
                replacement.active = YES;
                changed = YES;
            }
        }

        if (container == parent) break;
        container = container.superview;
        hops++;
    }

    UIView *anchorTarget = view.superview ?: parent;
    if (anchorTarget) {
        CGRect frameInParent = parent ? [view convertRect:view.bounds toView:parent] : view.frame;
        CGFloat expectedClippedH = barY - frameInParent.origin.y;
        for (NSLayoutConstraint *c in [view.constraints copy]) {
            if (!c.active || c.firstItem != view || c.firstAttribute != NSLayoutAttributeHeight || c.secondItem != nil) {
                continue;
            }
            if (expectedClippedH > 20.0 && fabs(c.constant - expectedClippedH) <= 10.0) {
                NSLayoutConstraint *replacement = [view.bottomAnchor constraintEqualToAnchor:anchorTarget.bottomAnchor];
                replacement.priority = c.priority;
                c.active = NO;
                replacement.active = YES;
                changed = YES;
            }
        }
    }

    return changed;
}

static void LGT_ScheduleFlutterViewportMetricsSync(UIView *view) {
    if (!view) return;
    SEL updateSel = NSSelectorFromString(@"updateViewportMetricsIfNeeded");
    UIResponder *resp = view.nextResponder;
    if (!resp || ![resp respondsToSelector:updateSel]) return;

    __weak id weakResp = resp;
    dispatch_async(dispatch_get_main_queue(), ^{
        id strongResp = weakResp;
        if (strongResp && [strongResp respondsToSelector:updateSel]) {
            ((void (*)(id, SEL))objc_msgSend)(strongResp, updateSel);
        }
    });
}

static void LGT_ExtendContentBehindBar(UIView *bar) {
    UIView *parent = bar.superview;
    if (!parent) return;

    CGFloat parentW = parent.bounds.size.width;
    CGFloat parentH = parent.bounds.size.height;
    CGFloat barY = bar.frame.origin.y;
    CGFloat barH = bar.bounds.size.height;
    if (parentW <= 40.0 || parentH <= 80.0 || barY <= 40.0) return;

    BOOL changedLayout = NO;
    for (UIView *sib in [parent.subviews copy]) {
        if (sib == bar || sib.hidden || sib.alpha <= 0.01) continue;

        if (LGT_ViewLooksLikeBottomFooterBackground(sib, bar, parent)) {
            LGT_HideFooterBackgroundView(sib);
            continue;
        }

        CGFloat sibMaxY = CGRectGetMaxY(sib.frame);
        if (sib.frame.size.width < parentW * 0.85 ||
            sib.frame.origin.y >= barY - 30.0 ||
            sibMaxY < barY - 12.0) {
            continue;
        }

        if (LGT_RelaxBottomConstraintsForView(sib, bar, parent, barY)) {
            changedLayout = YES;
        }
        CGFloat sibTargetH = parentH - sib.frame.origin.y;
        if (sibTargetH > sib.frame.size.height + 1.0) {
            CGRect f = sib.frame;
            f.size.height = sibTargetH;
            sib.frame = f;
        }

        // 检查内部嵌套容器（如水平 Tab 容器、QKCloudFlutterTabViewController / FlutterView），避免被首页子树耗尽遍历额度
        NSMutableArray<UIView *> *queue = [NSMutableArray array];
        NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
        for (UIView *sub in sib.subviews) {
            if (!sub.hidden && sub.alpha > 0.01) {
                [queue addObject:sub];
                [depths addObject:@1];
            }
        }

        NSUInteger inspected = 0;
        while (queue.count > 0 && inspected < 96) {
            UIView *nv = queue.firstObject;
            NSUInteger depth = depths.firstObject.unsignedIntegerValue;
            [queue removeObjectAtIndex:0];
            [depths removeObjectAtIndex:0];
            inspected++;

            if (LGT_ViewLooksLikeBottomFooterBackground(nv, bar, parent)) {
                LGT_HideFooterBackgroundView(nv);
                continue;
            }

            CGRect nfInParent = [nv convertRect:nv.bounds toView:parent];
            if (nfInParent.size.width < parentW * 0.85 || nfInParent.origin.y >= barY - 30.0) {
                continue;
            }

            CGFloat maxY = CGRectGetMaxY(nfInParent);
            if (maxY >= barY - 12.0 && maxY < parentH - 2.0 && nv.superview) {
                if (LGT_RelaxBottomConstraintsForView(nv, bar, parent, barY)) {
                    changedLayout = YES;
                }
                CGFloat targetH = nv.superview.bounds.size.height - nv.frame.origin.y;
                if (targetH > nv.frame.size.height + 1.0) {
                    CGRect nf = nv.frame;
                    nf.size.height = targetH;
                    nv.frame = nf;
                    LGT_ScheduleFlutterViewportMetricsSync(nv);
                }
            }

            if (maxY >= barY - 12.0 && depth < 6 && !LGT_ShouldSkipDescendingForExtension(nv)) {
                for (UIView *sub2 in nv.subviews) {
                    if (!sub2.hidden && sub2.alpha > 0.01) {
                        [queue addObject:sub2];
                        [depths addObject:@(depth + 1)];
                    }
                }
            }
        }

        LGT_AdjustScrollViewsInside(bar, sib, barH, 0);
    }

    if (changedLayout) {
        [parent setNeedsLayout];
    }
}

#pragma mark - 隐藏原底栏与事件转发

static void LGT_HideOriginalBarSubviews(UIView *bar, NSInteger keepTag) {
    bar.opaque = NO;
    bar.backgroundColor = nil;
    bar.layer.backgroundColor = NULL;
    bar.layer.shadowOpacity = 0.0f;
    bar.layer.shadowPath = NULL;
    bar.userInteractionEnabled = YES;
    bar.clipsToBounds = NO;

    for (UIView *sub in [bar.subviews copy]) {
        if (sub.tag == keepTag || sub.tag == LGTCollapsedPillTag || sub.tag == LGTCollapsedPlusTag) continue;
        LGT_MakeTransparent(sub);
        sub.hidden = YES;
        sub.alpha = 0.0;
        sub.userInteractionEnabled = NO;
    }

    for (CALayer *layer in [bar.layer.sublayers copy]) {
        if (layer.delegate && [layer.delegate isKindOfClass:[UIView class]]) {
            continue;
        }
        layer.hidden = YES;
        layer.opacity = 0.0f;
        layer.backgroundColor = NULL;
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

#pragma mark - 原版图标 / 多层头像合成与角标读取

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
    if (view != root && (view.hidden || view.alpha <= 0.05)) return;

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
    if (!cgImg) return NO;

    enum { kLGTMonoSampleDim = 24 };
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
    NSUInteger coreOpaque = 0;
    NSUInteger brightCore = 0;
    NSUInteger darkCore = 0;
    CGFloat minCoreLum = 1.0;
    CGFloat maxCoreLum = 0.0;

    for (size_t i = 0; i < kLGTMonoSampleDim * kLGTMonoSampleDim; i++) {
        uint8_t r = pixels[i * 4 + 0];
        uint8_t g = pixels[i * 4 + 1];
        uint8_t b = pixels[i * 4 + 2];
        uint8_t a = pixels[i * 4 + 3];
        if (a < 32) continue;
        visible++;

        CGFloat af = (CGFloat)a / 255.0;
        CGFloat rf = MIN(((CGFloat)r / 255.0) / af, 1.0);
        CGFloat gf = MIN(((CGFloat)g / 255.0) / af, 1.0);
        CGFloat bf = MIN(((CGFloat)b / 255.0) / af, 1.0);
        CGFloat mx = MAX(rf, MAX(gf, bf));
        CGFloat mn = MIN(rf, MIN(gf, bf));
        if ((mx - mn) > (42.0 / 255.0)) {
            colorful++;
        }

        if (a >= 160) {
            coreOpaque++;
            CGFloat lum = 0.2126 * rf + 0.7152 * gf + 0.0722 * bf;
            if (lum < minCoreLum) minCoreLum = lum;
            if (lum > maxCoreLum) maxCoreLum = lum;
            if (lum >= 0.68) brightCore++;
            if (lum <= 0.42) darkCore++;
        }
    }
    if (visible == 0) return YES;
    if (((CGFloat)colorful / (CGFloat)visible) >= 0.18) {
        return NO;
    }

    if (coreOpaque > 0) {
        CGFloat totalPixels = (CGFloat)(kLGTMonoSampleDim * kLGTMonoSampleDim);
        CGFloat opaqueRatio = (CGFloat)coreOpaque / totalPixels;
        CGFloat lumSpan = maxCoreLum - minCoreLum;
        CGFloat brightShare = (CGFloat)brightCore / (CGFloat)coreOpaque;
        CGFloat darkShare = (CGFloat)darkCore / (CGFloat)coreOpaque;

        if (lumSpan >= 0.22 && brightShare >= 0.05 && darkShare >= 0.05) {
            return NO;
        }
        if (opaqueRatio >= 0.48 && lumSpan >= 0.14) {
            return NO;
        }
    }

    return YES;
}

static BOOL LGT_ImageViewLooksLikeClippedAvatar(UIImageView *iv) {
    if (!iv || !iv.image) return NO;
    if (!(iv.clipsToBounds || iv.layer.masksToBounds)) return NO;
    if (iv.layer.cornerRadius >= 4.0) return YES;
    CGFloat w = iv.bounds.size.width;
    CGFloat h = iv.bounds.size.height;
    BOOL squareish = (w > 10.0 && h > 10.0 && fabs(w - h) <= 2.0);
    BOOL photoSized = (iv.image.size.width >= 36.0 || iv.image.size.height >= 36.0);
    return squareish && photoSized;
}

static CGRect LGT_RectForImageContentMode(CGSize srcSize, CGRect destRect, UIViewContentMode mode) {
    if (srcSize.width <= 0.1 || srcSize.height <= 0.1) return destRect;
    CGFloat scale = (mode == UIViewContentModeScaleAspectFill)
        ? MAX(destRect.size.width / srcSize.width, destRect.size.height / srcSize.height)
        : MIN(destRect.size.width / srcSize.width, destRect.size.height / srcSize.height);
    CGSize drawSize = CGSizeMake(srcSize.width * scale, srcSize.height * scale);
    return CGRectMake(CGRectGetMidX(destRect) - drawSize.width * 0.5,
                      CGRectGetMidY(destRect) - drawSize.height * 0.5,
                      drawSize.width,
                      drawSize.height);
}

static UIImage *LGT_RenderCompositeTabIcon(UIView *itemView,
                                           NSArray<UIImageView *> *iconViews,
                                           UITraitCollection * _Nullable traits) {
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

    const CGFloat canvasSide = 26.0;
    const CGFloat drawSpan = 25.0;
    CGFloat scale = drawSpan / maxSide;
    CGFloat centerX = CGRectGetMidX(unionRect);
    CGFloat centerY = CGRectGetMidY(unionRect);

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 0.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(canvasSide, canvasSide)
                                                                               format:fmt];
    UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        void (^drawWork)(void) = ^{
            CGContextRef cgCtx = ctx.CGContext;
            for (NSUInteger i = 0; i < iconViews.count; i++) {
                UIImageView *iv = iconViews[i];
                CGRect srcRect = [frames[i] CGRectValue];
                CGRect dstRect = CGRectMake(canvasSide * 0.5 + (srcRect.origin.x - centerX) * scale,
                                            canvasSide * 0.5 + (srcRect.origin.y - centerY) * scale,
                                            srcRect.size.width * scale,
                                            srcRect.size.height * scale);

                CGContextSaveGState(cgCtx);
                if (iv.clipsToBounds || iv.layer.masksToBounds) {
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

                UIImage *drawImg = iv.image;
                if (drawImg.imageAsset && traits) {
                    UIImage *traitImg = [drawImg.imageAsset imageWithTraitCollection:traits];
                    if (traitImg) drawImg = traitImg;
                }
                [drawImg drawInRect:LGT_RectForImageContentMode(drawImg.size, dstRect, iv.contentMode)];
                CGContextRestoreGState(cgCtx);
            }
        };
        if (traits) {
            [traits performAsCurrentTraitCollection:drawWork];
        } else {
            drawWork();
        }
    }];

    return [rendered imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *LGT_NormalizeTabIcon(UIImage *source,
                                     BOOL forceTemplate,
                                     UITraitCollection * _Nullable traits) {
    if (!source) return nil;
    UIImage *resolvedSource = source;
    if (source.imageAsset && traits) {
        UIImage *traitImg = [source.imageAsset imageWithTraitCollection:traits];
        if (traitImg) {
            resolvedSource = traitImg;
        }
    }

    CGSize target = CGSizeMake(24.0, 24.0);
    if (resolvedSource.size.width <= 0.1 || resolvedSource.size.height <= 0.1) return nil;

    CGRect drawRect = LGT_RectForImageContentMode(resolvedSource.size, CGRectMake(0, 0, target.width, target.height),
                                                  UIViewContentModeScaleAspectFit);

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 0.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target format:fmt];
    UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull __unused ctx) {
        if (traits) {
            [traits performAsCurrentTraitCollection:^{
                [resolvedSource drawInRect:drawRect];
            }];
        } else {
            [resolvedSource drawInRect:drawRect];
        }
    }];

    BOOL useTemplate = forceTemplate ||
                       source.renderingMode == UIImageRenderingModeAlwaysTemplate ||
                       resolvedSource.renderingMode == UIImageRenderingModeAlwaysTemplate ||
                       LGT_IsImageMostlyMonochrome(rendered);
    return [rendered imageWithRenderingMode:(useTemplate ? UIImageRenderingModeAlwaysTemplate : UIImageRenderingModeAlwaysOriginal)];
}

static NSString *LGT_SignatureForIconViews(NSArray<UIImageView *> *iconViews, UIUserInterfaceStyle uiStyle) {
    NSMutableString *sig = [NSMutableString stringWithFormat:@"style=%ld;", (long)uiStyle];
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

    UITraitCollection *traits = hostBar.traitCollection;
    UIUserInterfaceStyle uiStyle = traits ? traits.userInterfaceStyle : UIUserInterfaceStyleUnspecified;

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

        if (iconViews.count > 1 || hasAvatar) {
            NSString *sig = LGT_SignatureForIconViews(iconViews, uiStyle);
            NSString *sigKey = isSelected ? @"compSigSelected" : @"compSigNormal";
            if (![entry[sigKey] isEqualToString:sig]) {
                UIImage *comp = LGT_RenderCompositeTabIcon(itemView, iconViews, traits);
                if (comp) {
                    entry[sigKey] = sig;
                    entry[@"normNormal"] = comp;
                    entry[@"normSelected"] = comp;
                }
            }
        } else {
            UIImageView *iv = iconViews.firstObject;
            UIImage *raw = iv.image;
            UIImage *resolvedRaw = raw;
            if (raw.imageAsset && traits) {
                UIImage *traitImg = [raw.imageAsset imageWithTraitCollection:traits];
                if (traitImg) resolvedRaw = traitImg;
            }
            NSString *token = raw
                ? [NSString stringWithFormat:@"%p_%p_%ld",
                   (__bridge const void *)raw,
                   (const void *)resolvedRaw.CGImage,
                   (long)uiStyle]
                : nil;
            NSString *tokKey = isSelected ? @"tokSelected" : @"tokNormal";
            NSString *normKey = isSelected ? @"normSelected" : @"normNormal";
            if (token && ![entry[tokKey] isEqualToString:token]) {
                BOOL templateHint = (raw.renderingMode == UIImageRenderingModeAlwaysTemplate ||
                                     resolvedRaw.renderingMode == UIImageRenderingModeAlwaysTemplate);
                UIImage *norm = LGT_NormalizeTabIcon(raw, templateHint, traits);
                if (norm) {
                    entry[tokKey] = token;
                    entry[normKey] = norm;
                }
            }
        }
    }

    if (outNormal) *outNormal = entry[@"normNormal"] ?: entry[@"normSelected"];
    if (outSelected) *outSelected = entry[@"normSelected"] ?: entry[@"normNormal"];
}

static UIImage *LGT_FallbackSymbolForTab(NSString *title, NSUInteger index, BOOL selected) {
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

static void LGT_ScheduleDelayedSync(UIView *hostBar, const double *delays, size_t count) {
    if (!hostBar) return;
    __weak UIView *weakBar = hostBar;
    for (size_t i = 0; i < count; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIView *b = weakBar;
            if (b) {
                LGT_ApplyLiquidGlassToQKBottomBar(b);
            }
        });
    }
}

@interface LGTWeakScrollBox : NSObject
@property (nonatomic, weak) UIScrollView *scrollView;
@end

@implementation LGTWeakScrollBox
@end

@interface LGTScrollCollapseState : NSObject
@property (nonatomic, assign) BOOL initialized;
@property (nonatomic, assign) BOOL wasDragging;
@property (nonatomic, assign) CGFloat lastOffsetY;
@property (nonatomic, assign) CGFloat lastDeltaY;
@property (nonatomic, assign) CGFloat accumDelta;
@end

@implementation LGTScrollCollapseState
@end

@interface LGTFlutterTouchState : NSObject
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) CGPoint lastWinPt;
@property (nonatomic, assign) CGFloat accumV;
@property (nonatomic, assign) CGFloat accumH;
@end

@implementation LGTFlutterTouchState
@end

static void LGT_SetHomeBarCollapsed(UIView *bar, BOOL collapsed, BOOL animated);

@interface LGTCollapsedPillTapHandler : NSObject
@property (nonatomic, weak) UIView *hostBar;
@end

@implementation LGTCollapsedPillTapHandler
- (void)handleTap:(UITapGestureRecognizer *)gr {
    (void)gr;
    UIView *bar = self.hostBar;
    if (bar) {
        objc_setAssociatedObject(bar,
                                 kLGTPillExpandGraceUntilKey,
                                 @(CACurrentMediaTime() + 0.65),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LGT_SetHomeBarCollapsed(bar, NO, YES);
    }
}
@end

@interface LGTNativeTabBarDelegate : NSObject <UITabBarDelegate>
@property (nonatomic, weak) UIView *hostBar;
@property (nonatomic, weak) UIStackView *sourceStack;
@end

@implementation LGTNativeTabBarDelegate
- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    (void)tabBar;
    NSInteger idx = item.tag;
    if (self.hostBar && LGT_IsQKBottomBarCollapsed(self.hostBar)) {
        LGT_SetHomeBarCollapsed(self.hostBar, NO, YES);
    }
    UIStackView *stack = self.sourceStack;
    if (!stack) return;
    NSArray<UIView *> *items = stack.arrangedSubviews;
    if (idx >= 0 && idx < (NSInteger)items.count) {
        LGT_TriggerTapOnView(items[idx]);
        static const double postTapDelays[2] = { 0.15, 0.45 };
        LGT_ScheduleDelayedSync(self.hostBar, postTapDelays, 2);
    }
}
@end

#pragma mark - 首页 / 文件页液态玻璃「+」号与胶囊收起联动

static NSInteger LGT_ActiveTabTagForBar(UIView * _Nullable bar, UITabBar * _Nullable nativeBar) {
    if (!nativeBar && bar) {
        nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    }
    if (nativeBar && nativeBar.selectedItem) {
        return nativeBar.selectedItem.tag;
    }
    return 0;
}

static BOOL LGT_IsFloatingPlusButtonInstance(UIView *v, Class _Nullable plusCls) {
    if (![v isKindOfClass:[UIButton class]]) return NO;
    if (plusCls && [v isKindOfClass:plusCls]) return YES;
    return LGT_ClassNameContainsIgnoreCase([v class], @"FloatingBall");
}

static UIButton * _Nullable LGT_FindFloatingPlusButtonNearBar(UIView *bar) {
    UIView *root = bar ? bar.superview : nil;
    if (!root) return nil;
    Class plusCls = NSClassFromString(@"QKFloatingBallButton");
    Class mainVCCls = NSClassFromString(@"QKCloudMainViewController");
    Class flutterTabVCCls = NSClassFromString(@"QKCloudFlutterTabViewController");
    NSInteger activeTag = LGT_ActiveTabTagForBar(bar, nil);

    NSMutableArray<UIView *> *queue = [NSMutableArray array];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    for (UIView *sub in [root.subviews reverseObjectEnumerator]) {
        if (sub == bar || LGT_IsInjectedViewTag(sub.tag)) continue;
        if (sub.hidden) continue;
        if (!LGT_IsFloatingPlusButtonInstance(sub, plusCls) && sub.alpha <= 0.05) continue;

        UIResponder *resp = sub.nextResponder;
        if (activeTag == 0 && flutterTabVCCls && [resp isKindOfClass:flutterTabVCCls]) {
            continue;
        }
        if (activeTag != 0 && mainVCCls && [resp isKindOfClass:mainVCCls]) {
            continue;
        }
        [queue addObject:sub];
        [depths addObject:@1];
    }

    NSUInteger checked = 0;
    while (queue.count > 0 && checked < 64) {
        UIView *v = queue.firstObject;
        NSUInteger d = depths.firstObject.unsignedIntegerValue;
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];
        checked++;

        if (LGT_IsFloatingPlusButtonInstance(v, plusCls)) {
            return (UIButton *)v;
        }
        if (d < 4 && ![v isKindOfClass:[UIScrollView class]] && !v.hidden && v.alpha > 0.05) {
            for (UIView *sub in [v.subviews reverseObjectEnumerator]) {
                if (!LGT_IsInjectedViewTag(sub.tag) && !sub.hidden) {
                    [queue addObject:sub];
                    [depths addObject:@(d + 1)];
                }
            }
        }
    }
    return nil;
}

static CGFloat LGT_FloatingPlusCircleSide(UIButton *button) {
    CGFloat minDim = MIN(button.bounds.size.width, button.bounds.size.height);
    return MIN(MAX(minDim - 10.0, 48.0), 60.0);
}

void LGT_ApplyLiquidGlassToFloatingPlusButton(UIButton *button) {
    if (!button || button.bounds.size.width < 24.0 || button.bounds.size.height < 24.0) return;

    button.opaque = NO;
    button.backgroundColor = nil;
    button.layer.backgroundColor = NULL;
    button.layer.shadowOpacity = 0.0f;
    button.layer.shadowPath = NULL;
    button.clipsToBounds = NO;

    for (UIView *sub in [button.subviews copy]) {
        if (sub.tag == LGTPlusGlassViewTag) continue;
        LGT_MakeTransparent(sub);
        sub.hidden = YES;
        sub.alpha = 0.0;
        sub.userInteractionEnabled = NO;
    }

    for (CALayer *layer in [button.layer.sublayers copy]) {
        if (layer.delegate && [layer.delegate isKindOfClass:[UIView class]]) {
            continue;
        }
        layer.hidden = YES;
        layer.opacity = 0.0f;
        layer.backgroundColor = NULL;
    }

    UIColor *plusBgColor = [UIColor colorWithRed:38.0/255.0 green:81.0/255.0 blue:245.0/255.0 alpha:1.0];
    UIColor *effectTint = [plusBgColor colorWithAlphaComponent:0.68];
    UIColor *fgColor = [UIColor whiteColor];

    BOOL reduce = UIAccessibilityIsReduceTransparencyEnabled();
    UIUserInterfaceStyle styleTrait = button.traitCollection.userInterfaceStyle;
    NSString *styleKey = [NSString stringWithFormat:@"%@_2651F5_glass68_%ld",
                          reduce ? @"reduce" : @"glass",
                          (long)styleTrait];

    UIVisualEffectView *glassView = objc_getAssociatedObject(button, kLGTPlusGlassViewKey);
    UIImageView *plusIcon = objc_getAssociatedObject(button, kLGTPlusIconViewKey);

    if (!glassView) {
        glassView = [[UIVisualEffectView alloc] initWithEffect:LGT_CreateTintedGlassEffect(effectTint)];
        glassView.tag = LGTPlusGlassViewTag;
        glassView.userInteractionEnabled = NO;
        glassView.clipsToBounds = YES;
        glassView.layer.cornerCurve = kCACornerCurveContinuous;
        glassView.autoresizingMask = UIViewAutoresizingNone;

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:21.0
                                                                                          weight:UIImageSymbolWeightMedium];
        UIImage *plusImg = [UIImage systemImageNamed:@"plus" withConfiguration:cfg];
        plusIcon = [[UIImageView alloc] initWithImage:plusImg];
        plusIcon.contentMode = UIViewContentModeCenter;
        plusIcon.tintColor = fgColor;
        plusIcon.userInteractionEnabled = NO;
        plusIcon.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        plusIcon.frame = glassView.contentView.bounds;
        [glassView.contentView addSubview:plusIcon];

        objc_setAssociatedObject(button, kLGTPlusGlassViewKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kLGTPlusIconViewKey, plusIcon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kLGTPlusStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addSubview:glassView];
    } else {
        NSString *lastStyle = objc_getAssociatedObject(button, kLGTPlusStyleKey);
        if (![styleKey isEqualToString:lastStyle]) {
            glassView.effect = LGT_CreateTintedGlassEffect(effectTint);
            objc_setAssociatedObject(button, kLGTPlusStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (button.subviews.lastObject != glassView) {
            [button bringSubviewToFront:glassView];
        }
    }

    glassView.opaque = NO;
    glassView.backgroundColor = nil;
    glassView.layer.backgroundColor = NULL;
    if (reduce || !LGT_IsNativeLiquidGlassAvailable()) {
        glassView.contentView.backgroundColor = [plusBgColor colorWithAlphaComponent:0.92];
    } else {
        glassView.contentView.backgroundColor = nil;
    }

    CGFloat side = LGT_FloatingPlusCircleSide(button);
    glassView.bounds = CGRectMake(0.0, 0.0, side, side);
    glassView.center = CGPointMake(button.bounds.size.width * 0.5, button.bounds.size.height * 0.5);
    glassView.layer.cornerRadius = side * 0.5;
    if (plusIcon) {
        plusIcon.tintColor = fgColor;
        plusIcon.frame = glassView.contentView.bounds;
    }
}

void LGT_UpdateFloatingPlusHighlight(UIButton *button, BOOL highlighted) {
    if (!button) return;
    UIVisualEffectView *glassView = objc_getAssociatedObject(button, kLGTPlusGlassViewKey);
    if (!glassView) return;

    CGAffineTransform target = highlighted ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
    [UIView animateWithDuration:0.18
                          delay:0.0
         usingSpringWithDamping:0.85
          initialSpringVelocity:0.3
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        glassView.transform = target;
    } completion:nil];
}

static CGRect LGT_PlatterRectInHostBar(UITabBar * _Nullable nativeBar, UIView *hostBar) {
    if (nativeBar && hostBar &&
        !nativeBar.hidden &&
        nativeBar.bounds.size.width > 40.0 &&
        CGAffineTransformIsIdentity(nativeBar.transform) &&
        nativeBar.alpha > 0.5) {
        CGFloat nativeW = nativeBar.bounds.size.width;
        NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:nativeBar.subviews];
        NSUInteger inspected = 0;
        BOOL hasPlatter = NO;
        BOOL hasEffect = NO;
        BOOL hasInset = NO;
        CGRect platterRect = CGRectZero;
        CGRect effectRect = CGRectZero;
        CGRect insetRect = CGRectZero;

        while (q.count > 0 && inspected < 48) {
            UIView *sub = q.firstObject;
            [q removeObjectAtIndex:0];
            inspected++;
            if (sub.hidden || sub.alpha <= 0.05) continue;

            NSString *clsName = NSStringFromClass([sub class]);
            CGRect r = [sub convertRect:sub.bounds toView:hostBar];
            BOOL validSize = (r.size.width >= nativeW * 0.55 &&
                              r.size.width <= nativeW - 4.0 &&
                              r.size.height >= 44.0 &&
                              r.size.height <= 78.0);
            BOOL isInsetCapsule = (validSize &&
                                   r.origin.x >= 4.0 &&
                                   r.size.width <= nativeW - 8.0);

            if (validSize && [clsName containsString:@"Platter"]) {
                platterRect = r;
                hasPlatter = YES;
                break;
            }
            if (!hasEffect && isInsetCapsule && [sub isKindOfClass:[UIVisualEffectView class]]) {
                effectRect = r;
                hasEffect = YES;
            }
            if (!hasInset && isInsetCapsule) {
                insetRect = r;
                hasInset = YES;
            }
            if (inspected < 32) {
                [q addObjectsFromArray:sub.subviews];
            }
        }

        if (hasPlatter || hasEffect || hasInset) {
            CGRect resolved = hasPlatter ? platterRect : (hasEffect ? effectRect : insetRect);
            objc_setAssociatedObject(hostBar,
                                     kLGTCachedPlatterRectKey,
                                     [NSValue valueWithCGRect:resolved],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return resolved;
        }
    }

    CGFloat barW = hostBar ? hostBar.bounds.size.width : 402.0;
    NSValue *cached = hostBar ? objc_getAssociatedObject(hostBar, kLGTCachedPlatterRectKey) : nil;
    if (cached) {
        CGRect cr = [cached CGRectValue];
        if (cr.size.width >= barW * 0.55 && cr.size.width <= barW - 4.0 &&
            cr.size.height >= 44.0 && cr.size.height <= 78.0) {
            return cr;
        }
    }

    CGFloat safeB = hostBar ? hostBar.safeAreaInsets.bottom : 0.0;
    CGFloat barH = hostBar ? hostBar.bounds.size.height : 98.0;
    CGFloat bottomPad = (safeB >= 20.0) ? MAX(safeB - 14.0, 14.0) : MAX(safeB, 6.0);
    CGFloat pillH = MIN(MAX(barH - bottomPad - 4.0, 54.0), 62.0);
    CGFloat pillY = MAX(barH - bottomPad - pillH, 4.0);
    return CGRectMake(20.0, pillY, MAX(barW - 40.0, 120.0), pillH);
}

@interface LGTTabSlotMetric : NSObject
@property (nonatomic, assign) CGFloat slotCenterX;
@property (nonatomic, assign) CGFloat slotWidth;
@property (nonatomic, assign) CGPoint iconCenter;
@property (nonatomic, assign) CGSize iconSize;
@property (nonatomic, assign) BOOL hasIcon;
@property (nonatomic, assign) CGPoint labelCenter;
@property (nonatomic, assign) CGSize labelSize;
@property (nonatomic, strong, nullable) UIFont *labelFont;
@property (nonatomic, assign) BOOL hasLabel;
@end

@implementation LGTTabSlotMetric
@end

@interface LGTNativeTabBarMetrics : NSObject
@property (nonatomic, assign) CGSize platterSize;
@property (nonatomic, assign) CGSize selectionSize;
@property (nonatomic, assign) CGFloat selectionMidY;
@property (nonatomic, strong) NSArray<LGTTabSlotMetric *> *slots;
@end

@implementation LGTNativeTabBarMetrics
@end

@interface LGTSlotCandidate : NSObject
@property (nonatomic, strong) UIView *view;
@property (nonatomic, assign) CGRect rect;
@property (nonatomic, assign) BOOL hasButtonClass;
@property (nonatomic, assign) BOOL hasContent;
@property (nonatomic, assign) BOOL fromLens;
- (NSInteger)priorityScore;
@end

@implementation LGTSlotCandidate
- (NSInteger)priorityScore {
    return (self.fromLens ? 0 : 8) + (self.hasButtonClass ? 4 : 0) + (self.hasContent ? 2 : 0);
}
@end

static BOOL LGT_ViewHasDescendantImageAndLabel(UIView *view) {
    BOOL hasImg = NO;
    BOOL hasLbl = NO;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:view];
    NSUInteger n = 0;
    while (q.count > 0 && n < 32) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        n++;
        if (v != view && (v.hidden || v.alpha <= 0.05)) continue;
        if ([v isKindOfClass:[UIImageView class]] && ((UIImageView *)v).image != nil) {
            hasImg = YES;
        } else if ([v isKindOfClass:[UILabel class]] && ((UILabel *)v).text.length > 0) {
            hasLbl = YES;
        }
        if (hasImg && hasLbl) return YES;
        [q addObjectsFromArray:v.subviews];
    }
    return NO;
}

static void LGT_ExtractSlotDetailsFromView(UIView *root,
                                           UIView *hostBar,
                                           CGRect platterRect,
                                           LGTTabSlotMetric *slot) {
    if (!root || !hostBar || !slot) return;

    NSMutableArray<UIView *> *bq = [NSMutableArray arrayWithObject:root];
    NSUInteger bChecked = 0;
    while (bq.count > 0 && bChecked < 48) {
        UIView *sv = bq.firstObject;
        [bq removeObjectAtIndex:0];
        bChecked++;
        if (sv != root && (sv.hidden || sv.alpha <= 0.05)) continue;

        if (!slot.hasIcon && [sv isKindOfClass:[UIImageView class]]) {
            UIImageView *iv = (UIImageView *)sv;
            CGRect ir = [iv convertRect:iv.bounds toView:hostBar];
            if (iv.image != nil && ir.size.width >= 12.0 && ir.size.width <= 44.0 &&
                ir.size.height >= 12.0 && ir.size.height <= 44.0) {
                CGSize drawSize = ir.size;
                CGSize imgSz = iv.image.size;
                if (imgSz.width > 1.0 && imgSz.height > 1.0) {
                    if (iv.contentMode == UIViewContentModeCenter) {
                        drawSize = imgSz;
                    } else if (iv.contentMode == UIViewContentModeScaleAspectFit ||
                               iv.contentMode == UIViewContentModeScaleAspectFill) {
                        drawSize = LGT_RectForImageContentMode(imgSz, ir, iv.contentMode).size;
                    }
                }
                slot.iconCenter = CGPointMake(CGRectGetMidX(ir) - platterRect.origin.x,
                                              CGRectGetMidY(ir) - platterRect.origin.y);
                slot.iconSize = CGSizeMake(MIN(MAX(drawSize.width, 16.0), 36.0),
                                           MIN(MAX(drawSize.height, 16.0), 36.0));
                slot.hasIcon = YES;
            }
        } else if (!slot.hasLabel && [sv isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)sv;
            CGRect lr = [lbl convertRect:lbl.bounds toView:hostBar];
            if (lbl.text.length > 0 && lr.size.width >= 8.0 && lr.size.height >= 8.0) {
                slot.labelCenter = CGPointMake(CGRectGetMidX(lr) - platterRect.origin.x,
                                               CGRectGetMidY(lr) - platterRect.origin.y);
                slot.labelSize = lr.size;
                slot.labelFont = lbl.font;
                slot.hasLabel = YES;
            }
        }

        if (slot.hasIcon && slot.hasLabel) break;
        [bq addObjectsFromArray:sv.subviews];
    }
}

static void LGT_CaptureNativeTabSlotMetrics(UITabBar * _Nullable nativeBar, UIView * _Nullable hostBar, CGRect platterRect) {
    if (!nativeBar || !hostBar ||
        nativeBar.hidden || nativeBar.alpha <= 0.5 ||
        !CGAffineTransformIsIdentity(nativeBar.transform) ||
        nativeBar.bounds.size.width <= 40.0 ||
        nativeBar.items.count == 0 ||
        platterRect.size.width < 120.0 ||
        platterRect.size.height < 40.0) {
        return;
    }

    NSUInteger itemCount = nativeBar.items.count;
    CGFloat approxSlotW = platterRect.size.width / (CGFloat)itemCount;

    NSMutableArray<LGTSlotCandidate *> *candidates = [NSMutableArray array];
    BOOL hasSelRect = NO;
    NSInteger bestSelScore = 0;
    CGRect selRect = CGRectZero;

    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:nativeBar.subviews];
    NSMutableArray<NSNumber *> *qFromLens = [NSMutableArray arrayWithCapacity:nativeBar.subviews.count];
    for (NSUInteger i = 0; i < nativeBar.subviews.count; i++) {
        [qFromLens addObject:@NO];
    }

    NSUInteger inspected = 0;
    while (q.count > 0 && inspected < 256) {
        UIView *sub = q.firstObject;
        BOOL parentFromLens = qFromLens.firstObject.boolValue;
        [q removeObjectAtIndex:0];
        [qFromLens removeObjectAtIndex:0];
        inspected++;
        if (sub.hidden || sub.alpha <= 0.05) continue;

        NSString *clsName = NSStringFromClass([sub class]);
        CGRect r = [sub convertRect:sub.bounds toView:hostBar];
        CGFloat midX = CGRectGetMidX(r);
        CGFloat midY = CGRectGetMidY(r);
        BOOL insidePlatterX = (midX >= platterRect.origin.x - 4.0 &&
                               midX <= CGRectGetMaxX(platterRect) + 4.0);
        BOOL insidePlatterY = (midY >= platterRect.origin.y - 6.0 &&
                               midY <= CGRectGetMaxY(platterRect) + 6.0);
        BOOL slotSized = (insidePlatterX && insidePlatterY &&
                          r.size.width >= approxSlotW * 0.45 &&
                          r.size.width <= approxSlotW * 1.55 &&
                          r.size.height >= 34.0 &&
                          r.size.height <= platterRect.size.height + 10.0);

        BOOL hasButtonClass = ([clsName containsString:@"Button"] ||
                               [clsName containsString:@"ItemView"] ||
                               [sub isKindOfClass:[UIControl class]]);
        BOOL isLensName = ([clsName containsString:@"Lens"] ||
                           [clsName containsString:@"Select"] ||
                           [clsName containsString:@"Highlight"] ||
                           [clsName containsString:@"Indicator"]);
        BOOL subFromLens = parentFromLens || (!hasButtonClass && isLensName);

        if (slotSized) {
            BOOL hasContent = LGT_ViewHasDescendantImageAndLabel(sub);
            BOOL looksLikeBackdrop = (!hasButtonClass &&
                                      (isLensName ||
                                       (!hasContent &&
                                        ([clsName containsString:@"Platter"] ||
                                         [sub isKindOfClass:[UIVisualEffectView class]] ||
                                         sub.layer.cornerRadius >= 14.0 ||
                                         LGT_IsNonClearColor(sub.backgroundColor)))));
            if (looksLikeBackdrop) {
                NSInteger sScore = isLensName ? 2 : 1;
                if (!hasSelRect || sScore > bestSelScore) {
                    selRect = r;
                    hasSelRect = YES;
                    bestSelScore = sScore;
                }
                if (!hasContent) {
                    continue;
                }
            }

            if (hasButtonClass || hasContent) {
                LGTSlotCandidate *cand = [[LGTSlotCandidate alloc] init];
                cand.view = sub;
                cand.rect = r;
                cand.hasButtonClass = hasButtonClass;
                cand.hasContent = hasContent;
                cand.fromLens = subFromLens;
                [candidates addObject:cand];
                continue;
            }
        }

        for (UIView *child in sub.subviews) {
            [q addObject:child];
            [qFromLens addObject:@(subFromLens)];
        }
    }

    if (candidates.count < itemCount) {
        return;
    }

    NSComparator midXComparator = ^NSComparisonResult(id aObj, id bObj) {
        LGTSlotCandidate *a = (LGTSlotCandidate *)aObj;
        LGTSlotCandidate *b = (LGTSlotCandidate *)bObj;
        CGFloat xa = CGRectGetMidX(a.rect);
        CGFloat xb = CGRectGetMidX(b.rect);
        if (xa < xb) return NSOrderedAscending;
        if (xa > xb) return NSOrderedDescending;
        return NSOrderedSame;
    };

    NSMutableArray<LGTSlotCandidate *> *realButtons = [NSMutableArray array];
    for (LGTSlotCandidate *c in candidates) {
        if (!c.fromLens && c.hasButtonClass) {
            [realButtons addObject:c];
        }
    }

    NSMutableArray<LGTSlotCandidate *> *winners = nil;
    if (realButtons.count == itemCount) {
        [realButtons sortUsingComparator:midXComparator];
        BOOL distinct = YES;
        for (NSUInteger i = 1; i < realButtons.count; i++) {
            CGFloat dx = CGRectGetMidX(realButtons[i].rect) - CGRectGetMidX(realButtons[i - 1].rect);
            if (dx < approxSlotW * 0.40) {
                distinct = NO;
                break;
            }
        }
        if (distinct) {
            winners = realButtons;
        }
    }

    if (!winners) {
        [candidates sortUsingComparator:midXComparator];
        NSMutableArray<LGTSlotCandidate *> *clustered = [NSMutableArray array];
        CGFloat clusterTol = approxSlotW * 0.42;
        LGTSlotCandidate *bestInCluster = nil;
        CGFloat clusterAnchorX = 0.0;

        for (LGTSlotCandidate *c in candidates) {
            CGFloat cx = CGRectGetMidX(c.rect);
            if (!bestInCluster) {
                bestInCluster = c;
                clusterAnchorX = cx;
            } else if (fabs(cx - clusterAnchorX) <= clusterTol) {
                if ([c priorityScore] > [bestInCluster priorityScore]) {
                    bestInCluster = c;
                }
            } else {
                [clustered addObject:bestInCluster];
                bestInCluster = c;
                clusterAnchorX = cx;
            }
        }
        if (bestInCluster) {
            [clustered addObject:bestInCluster];
        }
        if (clustered.count == itemCount) {
            winners = clustered;
        }
    }

    if (!winners || winners.count != itemCount) {
        return;
    }

    NSMutableArray<LGTTabSlotMetric *> *slots = [NSMutableArray arrayWithCapacity:itemCount];
    CGFloat overlapTol = approxSlotW * 0.42;
    for (LGTSlotCandidate *win in winners) {
        LGTTabSlotMetric *slot = [[LGTTabSlotMetric alloc] init];
        CGFloat winMidX = CGRectGetMidX(win.rect);
        slot.slotCenterX = winMidX - platterRect.origin.x;
        slot.slotWidth = win.rect.size.width;

        LGT_ExtractSlotDetailsFromView(win.view, hostBar, platterRect, slot);
        if (!slot.hasIcon || !slot.hasLabel) {
            for (LGTSlotCandidate *alt in candidates) {
                if (alt == win) continue;
                if (fabs(CGRectGetMidX(alt.rect) - winMidX) <= overlapTol) {
                    LGT_ExtractSlotDetailsFromView(alt.view, hostBar, platterRect, slot);
                    if (slot.hasIcon && slot.hasLabel) break;
                }
            }
        }
        [slots addObject:slot];
    }

    LGTTabSlotMetric *refIconSlot = nil;
    LGTTabSlotMetric *refLabelSlot = nil;
    for (LGTTabSlotMetric *s in slots) {
        if (!refIconSlot && s.hasIcon) refIconSlot = s;
        if (!refLabelSlot && s.hasLabel) refLabelSlot = s;
    }
    if (refIconSlot || refLabelSlot) {
        for (LGTTabSlotMetric *s in slots) {
            if (!s.hasIcon && refIconSlot) {
                s.iconCenter = CGPointMake(s.slotCenterX, refIconSlot.iconCenter.y);
                s.iconSize = refIconSlot.iconSize;
                s.hasIcon = YES;
            }
            if (!s.hasLabel && refLabelSlot) {
                s.labelCenter = CGPointMake(s.slotCenterX, refLabelSlot.labelCenter.y);
                s.labelSize = refLabelSlot.labelSize;
                s.labelFont = refLabelSlot.labelFont;
                s.hasLabel = YES;
            }
        }
    }

    LGTNativeTabBarMetrics *metrics = [[LGTNativeTabBarMetrics alloc] init];
    metrics.platterSize = platterRect.size;
    if (hasSelRect) {
        metrics.selectionSize = selRect.size;
        metrics.selectionMidY = CGRectGetMidY(selRect) - platterRect.origin.y;
    } else {
        CGFloat avgW = platterRect.size.width / (CGFloat)itemCount;
        metrics.selectionSize = CGSizeMake(MIN(MAX(avgW - 2.0, 66.0), 104.0), MAX(platterRect.size.height - 8.0, 44.0));
        metrics.selectionMidY = platterRect.size.height * 0.5;
    }
    metrics.slots = slots;

    objc_setAssociatedObject(hostBar, kLGTCachedSlotMetricsKey, metrics, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@interface LGTCollapsedPlusTapHandler : NSObject
@property (nonatomic, weak) UIView *hostBar;
@end

@implementation LGTCollapsedPlusTapHandler
- (void)handleTouchDown:(UIButton *)sender {
    LGT_UpdateFloatingPlusHighlight(sender, YES);
}

- (void)handleTouchUpCancel:(UIButton *)sender {
    LGT_UpdateFloatingPlusHighlight(sender, NO);
}

- (void)handleTouchUpInside:(UIButton *)sender {
    LGT_UpdateFloatingPlusHighlight(sender, NO);
    UIView *bar = self.hostBar;
    UIButton *origPlus = bar ? LGT_FindFloatingPlusButtonNearBar(bar) : nil;
    if (origPlus) {
        [origPlus sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}
@end

static UIScrollView * _Nullable LGT_FindHomeScrollViewNearBar(UIView *bar) {
    if (!bar) return nil;
    LGTWeakScrollBox *box = objc_getAssociatedObject(bar, kLGTHomeScrollBoxKey);
    if (box && box.scrollView && box.scrollView.window) {
        return box.scrollView;
    }

    UIView *root = bar.superview;
    Class containerCls = NSClassFromString(@"QKCloudHMContainerView");
    if (!root || !containerCls) return nil;

    NSMutableArray<UIView *> *queue = [NSMutableArray array];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    for (UIView *sub in root.subviews) {
        if (sub == bar || LGT_IsInjectedViewTag(sub.tag)) continue;
        [queue addObject:sub];
        [depths addObject:@1];
    }

    NSUInteger checked = 0;
    while (queue.count > 0 && checked < 64) {
        UIView *v = queue.firstObject;
        NSUInteger d = depths.firstObject.unsignedIntegerValue;
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];
        checked++;

        if ([v isKindOfClass:[UITableView class]]) {
            UITableView *tv = (UITableView *)v;
            if (!tv.hidden && tv.alpha > 0.01 && tv.window &&
                tv.delegate && [tv.delegate isKindOfClass:containerCls]) {
                LGTWeakScrollBox *newBox = [[LGTWeakScrollBox alloc] init];
                newBox.scrollView = tv;
                objc_setAssociatedObject(bar, kLGTHomeScrollBoxKey, newBox, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                return tv;
            }
        }
        if (d < 4 && ![v isKindOfClass:[UITableView class]]) {
            for (UIView *sub in v.subviews) {
                if (!LGT_IsInjectedViewTag(sub.tag)) {
                    [queue addObject:sub];
                    [depths addObject:@(d + 1)];
                }
            }
        }
    }
    return nil;
}

static BOOL LGT_IsHomePageActiveWithKnownPlus(UIView *bar, UITabBar * _Nullable nativeBar, UIButton * _Nullable plusBtn) {
    NSInteger activeTag = LGT_ActiveTabTagForBar(bar, nativeBar);
    if (activeTag != 0 && activeTag != 1) {
        return NO;
    }
    if (!plusBtn || !plusBtn.window || plusBtn.hidden) return NO;

    BOOL fadedByUs = [objc_getAssociatedObject(plusBtn, kLGTDidHideOriginalPlusKey) boolValue];
    if (!fadedByUs && plusBtn.alpha <= 0.05) return NO;

    UIView *pv = plusBtn.superview;
    if (!pv) return NO;
    for (NSUInteger hop = 0; hop < 4 && pv && pv != bar.superview; hop++, pv = pv.superview) {
        if (pv.hidden || pv.alpha <= 0.05) return NO;
    }

    if (activeTag == 0) {
        Class homeVCCls = NSClassFromString(@"QKCloudHomePageViewController");
        SEL tabIdxSel = NSSelectorFromString(@"tabIndex");
        UIView *cur = bar.superview;
        for (NSUInteger hop = 0; hop < 3 && cur; hop++, cur = cur.superview) {
            UIResponder *resp = cur.nextResponder;
            if (homeVCCls && [resp isKindOfClass:homeVCCls]) {
                if ([resp respondsToSelector:tabIdxSel]) {
                    Method m = class_getInstanceMethod([resp class], tabIdxSel);
                    if (m && method_getNumberOfArguments(m) == 2) {
                        char *rt = method_copyReturnType(m);
                        if (rt) {
                            NSInteger tabIdx = 0;
                            if (rt[0] == 'q' || rt[0] == 'i' || rt[0] == 'l') {
                                tabIdx = (NSInteger)((long long (*)(id, SEL))objc_msgSend)(resp, tabIdxSel);
                            } else if (rt[0] == 'Q' || rt[0] == 'I' || rt[0] == 'L') {
                                tabIdx = (NSInteger)((unsigned long long (*)(id, SEL))objc_msgSend)(resp, tabIdxSel);
                            }
                            free(rt);
                            if (tabIdx != 0) return NO;
                        }
                    }
                }
                break;
            }
        }
    }

    return YES;
}

static BOOL LGT_IsHomePageActive(UIView *bar, UITabBar * _Nullable nativeBar, UIButton * _Nullable * _Nullable outPlusBtn) {
    UIButton *plusBtn = LGT_FindFloatingPlusButtonNearBar(bar);
    if (outPlusBtn) *outPlusBtn = plusBtn;
    return LGT_IsHomePageActiveWithKnownPlus(bar, nativeBar, plusBtn);
}

static void LGT_RecordFloatingPlusRestGeometryIfEligible(UIButton * _Nullable button, UIView * _Nullable bar) {
    if (!button || !bar || !button.window || !button.superview || !bar.superview) return;
    if (button.bounds.size.width < 24.0 || button.bounds.size.height < 24.0) return;
    if (bar.bounds.size.width < 40.0 || bar.bounds.size.height < 20.0) return;
    if (button.hidden || button.alpha <= 0.5 || !CGAffineTransformIsIdentity(button.transform)) return;
    if ([objc_getAssociatedObject(bar, kLGTBarCollapsedKey) boolValue]) return;
    if ([objc_getAssociatedObject(bar, kLGTInCollapseAnimKey) boolValue]) return;

    CGPoint centerInBar = [button.superview convertPoint:button.center toView:bar];
    if (centerInBar.y <= -10.0 && centerInBar.y >= -180.0 && centerInBar.x >= bar.bounds.size.width * 0.5) {
        objc_setAssociatedObject(button,
                                 kLGTRestPlusCenterKey,
                                 [NSValue valueWithCGPoint:button.center],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void LGT_HideOriginalPlusWithoutAnimation(UIButton * _Nullable button) {
    if (!button) return;
    objc_setAssociatedObject(button, kLGTDidHideOriginalPlusKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gLGTInternalPlusUpdateDepth++;
    @try {
        [UIView performWithoutAnimation:^{
            button.alpha = 0.0;
            [button.layer removeAnimationForKey:@"opacity"];
        }];
    } @finally {
        gLGTInternalPlusUpdateDepth--;
    }
}

static void LGT_RestoreFloatingPlusToRest(UIButton * _Nullable button) {
    if (!button) return;
    BOOL didHide = [objc_getAssociatedObject(button, kLGTDidHideOriginalPlusKey) boolValue];
    NSValue *restVal = objc_getAssociatedObject(button, kLGTRestPlusCenterKey);
    objc_setAssociatedObject(button, kLGTDidHideOriginalPlusKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    gLGTInternalPlusUpdateDepth++;
    @try {
        [UIView performWithoutAnimation:^{
            if (restVal && button.superview) {
                CGPoint restCenter = [restVal CGPointValue];
                if (!CGAffineTransformIsIdentity(button.transform)) {
                    button.transform = CGAffineTransformIdentity;
                }
                if (fabs(button.center.x - restCenter.x) > 0.5 || fabs(button.center.y - restCenter.y) > 0.5) {
                    button.center = restCenter;
                }
            }
            if (didHide) {
                button.alpha = 1.0;
            }
            [button.layer removeAnimationForKey:@"position"];
            [button.layer removeAnimationForKey:@"bounds"];
            [button.layer removeAnimationForKey:@"transform"];
            [button.layer removeAnimationForKey:@"opacity"];
        }];
    } @finally {
        gLGTInternalPlusUpdateDepth--;
    }
}

static CGPoint LGT_RestPlusCenterInBar(UIButton * _Nullable origPlusBtn,
                                       UIView *bar,
                                       CGPoint collapsedPlusCenter,
                                       BOOL * _Nullable outValid) {
    BOOL valid = NO;
    CGPoint result = CGPointMake(collapsedPlusCenter.x, -40.0);

    if (origPlusBtn && origPlusBtn.superview &&
        origPlusBtn.bounds.size.width >= 24.0 &&
        origPlusBtn.bounds.size.height >= 24.0) {
        NSValue *restVal = objc_getAssociatedObject(origPlusBtn, kLGTRestPlusCenterKey);
        if (restVal) {
            CGPoint pt = [origPlusBtn.superview convertPoint:[restVal CGPointValue] toView:bar];
            if (pt.y <= -6.0 && pt.y >= -220.0) {
                result = pt;
                valid = YES;
            }
        }
        if (!valid) {
            CGPoint cur = [origPlusBtn.superview convertPoint:origPlusBtn.center toView:bar];
            if (cur.y <= -6.0 && cur.y >= -220.0) {
                result = cur;
                valid = YES;
            }
        }
    }

    if (outValid) *outValid = valid;
    return result;
}

static void LGT_ComputeCollapsedLayout(UIView *bar,
                                       CGRect platterRect,
                                       UIButton * _Nullable origPlusBtn,
                                       CGRect * _Nullable outExpPillBounds,
                                       CGPoint * _Nullable outExpPillCenter,
                                       CGRect * _Nullable outColPillBounds,
                                       CGPoint * _Nullable outColPillCenter,
                                       CGRect * _Nullable outPlusBounds,
                                       CGPoint * _Nullable outCollapsedPlusCenter,
                                       CGFloat * _Nullable outCollapsedPlusScale,
                                       CGPoint * _Nullable outRestPlusCenter,
                                       BOOL * _Nullable outHasRestPlusCenter) {
    CGFloat barW = bar.bounds.size.width;
    CGFloat barH = bar.bounds.size.height;

    CGFloat sideMargin = MIN(MAX(platterRect.origin.x, 16.0), 28.0);
    CGFloat expH = MIN(MAX(platterRect.size.height, 44.0), 78.0);
    CGFloat defaultExpW = MAX(barW - sideMargin * 2.0, 200.0);
    CGFloat expW = (platterRect.size.width >= 200.0 && platterRect.size.width <= barW - 4.0)
        ? platterRect.size.width
        : defaultExpW;
    CGFloat expCenterX = (platterRect.size.width >= 200.0 && platterRect.size.width <= barW - 4.0)
        ? CGRectGetMidX(platterRect)
        : (barW * 0.5);

    CGFloat midY = CGRectGetMidY(platterRect);
    CGFloat minMidY = expH * 0.5;
    CGFloat maxMidY = barH - expH * 0.5;
    if (maxMidY >= minMidY) {
        midY = MIN(MAX(midY, minMidY), maxMidY);
    }

    CGFloat collapsedSide = 48.0;

    if (outExpPillBounds) {
        *outExpPillBounds = CGRectMake(0.0, 0.0, expW, expH);
    }
    if (outExpPillCenter) {
        *outExpPillCenter = CGPointMake(expCenterX, midY);
    }
    if (outColPillBounds) {
        *outColPillBounds = CGRectMake(0.0, 0.0, collapsedSide, collapsedSide);
    }
    if (outColPillCenter) {
        *outColPillCenter = CGPointMake(sideMargin + collapsedSide * 0.5, midY);
    }

    CGFloat btnW = origPlusBtn ? MIN(MAX(origPlusBtn.bounds.size.width, 48.0), 76.0) : 68.0;
    CGFloat btnH = origPlusBtn ? MIN(MAX(origPlusBtn.bounds.size.height, 48.0), 76.0) : 68.0;
    CGRect plusBounds = CGRectMake(0.0, 0.0, btnW, btnH);
    CGFloat minDim = MIN(btnW, btnH);
    CGFloat circleSide = MIN(MAX(minDim - 10.0, 48.0), 60.0);
    CGFloat plusScale = MIN(MAX(collapsedSide / circleSide, 0.72), 0.90);

    CGPoint collapsedPlusCenter = CGPointMake(barW - sideMargin - collapsedSide * 0.5, midY);
    if (outPlusBounds) {
        *outPlusBounds = plusBounds;
    }
    if (outCollapsedPlusCenter) {
        *outCollapsedPlusCenter = collapsedPlusCenter;
    }
    if (outCollapsedPlusScale) {
        *outCollapsedPlusScale = plusScale;
    }

    BOOL hasRest = NO;
    CGPoint restCenter = LGT_RestPlusCenterInBar(origPlusBtn, bar, collapsedPlusCenter, &hasRest);
    if (outRestPlusCenter) {
        *outRestPlusCenter = restCenter;
    }
    if (outHasRestPlusCenter) {
        *outHasRestPlusCenter = hasRest;
    }
}

static void LGT_EnsureBarSubviewOrder(UIView *bar, UITabBar * _Nullable nativeBar) {
    if (!bar) return;
    NSArray<UIView *> *subs = bar.subviews;
    NSUInteger maxNonInjectedIdx = NSNotFound;
    for (NSUInteger i = 0; i < subs.count; i++) {
        if (!LGT_IsInjectedViewTag(subs[i].tag)) {
            maxNonInjectedIdx = i;
        }
    }

    if (nativeBar && nativeBar.superview == bar && maxNonInjectedIdx != NSNotFound) {
        NSUInteger nativeIdx = [subs indexOfObjectIdenticalTo:nativeBar];
        if (nativeIdx < maxNonInjectedIdx) {
            [bar bringSubviewToFront:nativeBar];
            subs = bar.subviews;
            maxNonInjectedIdx = NSNotFound;
            for (NSUInteger i = 0; i < subs.count; i++) {
                if (!LGT_IsInjectedViewTag(subs[i].tag)) {
                    maxNonInjectedIdx = i;
                }
            }
        }
    }

    UIView *pill = objc_getAssociatedObject(bar, kLGTCollapsedPillKey);
    UIButton *collapsedPlus = objc_getAssociatedObject(bar, kLGTCollapsedPlusKey);
    NSUInteger minOverlayIdx = 0;
    if (maxNonInjectedIdx != NSNotFound) {
        minOverlayIdx = maxNonInjectedIdx + 1;
    }
    if (nativeBar && nativeBar.superview == bar) {
        NSUInteger nativeIdx = [subs indexOfObjectIdenticalTo:nativeBar];
        if (nativeIdx + 1 > minOverlayIdx) {
            minOverlayIdx = nativeIdx + 1;
        }
    }

    if (pill && pill.superview == bar) {
        NSUInteger pIdx = [subs indexOfObjectIdenticalTo:pill];
        if (pIdx < minOverlayIdx) {
            [bar bringSubviewToFront:pill];
            subs = bar.subviews;
        }
    }
    if (collapsedPlus && collapsedPlus.superview == bar) {
        if (nativeBar && nativeBar.superview == bar) {
            NSUInteger nativeIdx = [subs indexOfObjectIdenticalTo:nativeBar];
            if (nativeIdx + 1 > minOverlayIdx) {
                minOverlayIdx = nativeIdx + 1;
            }
        }
        NSUInteger cIdx = [subs indexOfObjectIdenticalTo:collapsedPlus];
        if (cIdx < minOverlayIdx) {
            [bar bringSubviewToFront:collapsedPlus];
        }
    }
}

static void LGT_LayoutPillSlots(UIView *bar,
                                NSInteger activeIdx,
                                CGSize targetSize,
                                CGSize expandedSize,
                                BOOL forCollapsed) {
    NSArray<UIImageView *> *icons = objc_getAssociatedObject(bar, kLGTCollapsedPillIconKey);
    NSArray<UILabel *> *labels = objc_getAssociatedObject(bar, kLGTCollapsedPillTitleKey);
    UIView *selPill = objc_getAssociatedObject(bar, kLGTCollapsedPillSelViewKey);
    NSUInteger n = icons.count;
    if (n == 0) return;

    NSInteger safeActive = (activeIdx >= 0 && activeIdx < (NSInteger)n) ? activeIdx : 0;

    LGTNativeTabBarMetrics *metrics = objc_getAssociatedObject(bar, kLGTCachedSlotMetricsKey);
    BOOL useCaptured = (metrics &&
                        metrics.slots.count == n &&
                        fabs(metrics.platterSize.width - expandedSize.width) <= 8.0 &&
                        fabs(metrics.platterSize.height - expandedSize.height) <= 8.0);

    CGFloat horizPad = 6.0;
    CGFloat usableW = MAX(expandedSize.width - horizPad * 2.0, 80.0);
    CGFloat fallbackSlotW = usableW / (CGFloat)n;
    CGFloat expMidY = expandedSize.height * 0.5;
    CGFloat fallbackLabelW = MAX(fallbackSlotW - 8.0, 36.0);

    if (!forCollapsed) {
        if (selPill) {
            CGSize selSize = useCaptured
                ? metrics.selectionSize
                : CGSizeMake(MIN(MAX(fallbackSlotW + 6.0, 66.0), 104.0), MAX(expandedSize.height - 8.0, 44.0));
            CGFloat selCx = useCaptured
                ? metrics.slots[(NSUInteger)safeActive].slotCenterX
                : (horizPad + ((CGFloat)safeActive + 0.5) * fallbackSlotW);
            CGFloat selCy = useCaptured ? metrics.selectionMidY : expMidY;
            selPill.bounds = CGRectMake(0.0, 0.0, selSize.width, selSize.height);
            selPill.center = CGPointMake(selCx, selCy);
            selPill.layer.cornerRadius = selSize.height * 0.5;
            selPill.transform = CGAffineTransformIdentity;
            selPill.alpha = 1.0;
        }

        for (NSUInteger i = 0; i < n; i++) {
            LGTTabSlotMetric *slot = useCaptured ? metrics.slots[i] : nil;
            CGFloat cx = slot ? slot.slotCenterX : (horizPad + ((CGFloat)i + 0.5) * fallbackSlotW);

            UIImageView *icon = icons[i];
            CGSize imgSz = icon.image.size;
            CGSize defaultIconSz = (imgSz.width >= 16.0 && imgSz.width <= 32.0 &&
                                    imgSz.height >= 16.0 && imgSz.height <= 32.0)
                ? imgSz
                : CGSizeMake(24.0, 24.0);
            CGSize iconSz = (slot && slot.hasIcon) ? slot.iconSize : defaultIconSz;
            CGRect fixedIconBounds = CGRectMake(0.0, 0.0, iconSz.width, iconSz.height);
            if (!CGRectEqualToRect(icon.bounds, fixedIconBounds)) {
                icon.bounds = fixedIconBounds;
            }
            CGPoint iconCenter = (slot && slot.hasIcon)
                ? slot.iconCenter
                : CGPointMake(cx, expMidY - 7.0);
            icon.center = iconCenter;
            icon.transform = CGAffineTransformIdentity;
            icon.alpha = 1.0;

            if (i < labels.count) {
                UILabel *label = labels[i];
                CGSize labelSz = (slot && slot.hasLabel)
                    ? CGSizeMake(MAX(slot.labelSize.width + 8.0, 36.0), MAX(slot.labelSize.height + 2.0, 13.0))
                    : CGSizeMake(slot ? MAX(slot.slotWidth - 8.0, 36.0) : fallbackLabelW, 13.0);
                CGRect fixedLabelBounds = CGRectMake(0.0, 0.0, labelSz.width, labelSz.height);
                if (!CGRectEqualToRect(label.bounds, fixedLabelBounds)) {
                    label.bounds = fixedLabelBounds;
                }
                CGPoint labelCenter = (slot && slot.hasLabel)
                    ? slot.labelCenter
                    : CGPointMake(cx, expMidY + 13.0);
                label.center = labelCenter;
                label.transform = CGAffineTransformIdentity;
                label.alpha = 1.0;
            }
        }
    } else {
        CGFloat colMidX = targetSize.width * 0.5;
        CGFloat colMidY = targetSize.height * 0.5;
        if (selPill) {
            CGFloat selSide = MAX(MIN(targetSize.width, targetSize.height) - 6.0, 24.0);
            selPill.bounds = CGRectMake(0.0, 0.0, selSide, selSide);
            selPill.center = CGPointMake(colMidX, colMidY);
            selPill.layer.cornerRadius = selSide * 0.5;
            selPill.transform = CGAffineTransformMakeScale(0.82, 0.82);
            selPill.alpha = 0.0;
        }
        for (NSUInteger i = 0; i < n; i++) {
            BOOL isActive = ((NSInteger)i == safeActive);
            LGTTabSlotMetric *slot = useCaptured ? metrics.slots[i] : nil;

            UIImageView *icon = icons[i];
            CGSize imgSz = icon.image.size;
            CGSize defaultIconSz = (imgSz.width >= 16.0 && imgSz.width <= 32.0 &&
                                    imgSz.height >= 16.0 && imgSz.height <= 32.0)
                ? imgSz
                : CGSizeMake(24.0, 24.0);
            CGSize iconSz = (slot && slot.hasIcon) ? slot.iconSize : defaultIconSz;
            CGRect fixedIconBounds = CGRectMake(0.0, 0.0, iconSz.width, iconSz.height);
            if (!CGRectEqualToRect(icon.bounds, fixedIconBounds)) {
                icon.bounds = fixedIconBounds;
            }

            if (isActive) {
                CGFloat maxDim = MAX(iconSz.width, iconSz.height);
                CGFloat colScale = (maxDim > 0.1) ? MIN(MAX(22.0 / maxDim, 0.72), 1.0) : 1.0;
                icon.center = CGPointMake(colMidX, colMidY);
                icon.transform = (fabs(colScale - 1.0) < 0.02)
                    ? CGAffineTransformIdentity
                    : CGAffineTransformMakeScale(colScale, colScale);
                icon.alpha = 1.0;
            } else {
                CGFloat shiftX = colMidX + ((CGFloat)i - (CGFloat)safeActive) * 18.0;
                icon.center = CGPointMake(shiftX, colMidY - 4.0);
                icon.transform = CGAffineTransformMakeScale(0.72, 0.72);
                icon.alpha = 0.0;
            }

            if (i < labels.count) {
                UILabel *label = labels[i];
                CGSize labelSz = (slot && slot.hasLabel)
                    ? CGSizeMake(MAX(slot.labelSize.width + 8.0, 36.0), MAX(slot.labelSize.height + 2.0, 13.0))
                    : CGSizeMake(slot ? MAX(slot.slotWidth - 8.0, 36.0) : fallbackLabelW, 13.0);
                CGRect fixedLabelBounds = CGRectMake(0.0, 0.0, labelSz.width, labelSz.height);
                if (!CGRectEqualToRect(label.bounds, fixedLabelBounds)) {
                    label.bounds = fixedLabelBounds;
                }
                CGFloat shiftX = isActive ? colMidX : (colMidX + ((CGFloat)i - (CGFloat)safeActive) * 18.0);
                label.center = CGPointMake(shiftX, colMidY + 12.0);
                label.transform = CGAffineTransformMakeScale(0.72, 0.72);
                label.alpha = 0.0;
            }
        }
    }
}

static UIVisualEffectView *LGT_EnsureCollapsedPillOnBar(UIView *bar,
                                                        UITabBar * _Nullable nativeBar,
                                                        NSInteger activeIdx) {
    BOOL reduce = UIAccessibilityIsReduceTransparencyEnabled();
    NSString *styleKey = reduce ? @"reduce" : @"glass";

    UIVisualEffectView *pill = objc_getAssociatedObject(bar, kLGTCollapsedPillKey);
    UIView *selPill = objc_getAssociatedObject(bar, kLGTCollapsedPillSelViewKey);
    NSMutableArray<UIImageView *> *icons = objc_getAssociatedObject(bar, kLGTCollapsedPillIconKey);
    NSMutableArray<UILabel *> *labels = objc_getAssociatedObject(bar, kLGTCollapsedPillTitleKey);
    UIColor *accent = [UIColor colorWithRed:13.0/255.0 green:83.0/255.0 blue:1.0 alpha:1.0];
    UIColor *inactive = [[UIColor labelColor] colorWithAlphaComponent:0.65];

    if (!pill) {
        pill = [[UIVisualEffectView alloc] initWithEffect:LGT_CreateGlassEffect()];
        pill.tag = LGTCollapsedPillTag;
        pill.clipsToBounds = YES;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.autoresizingMask = UIViewAutoresizingNone;
        pill.hidden = YES;
        pill.alpha = 0.0;
        pill.userInteractionEnabled = NO;

        icons = [NSMutableArray array];
        labels = [NSMutableArray array];

        LGTCollapsedPillTapHandler *handler = [[LGTCollapsedPillTapHandler alloc] init];
        handler.hostBar = bar;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:handler action:@selector(handleTap:)];
        [pill addGestureRecognizer:tap];

        objc_setAssociatedObject(bar, kLGTCollapsedPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTCollapsedPillIconKey, icons, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTCollapsedPillTitleKey, labels, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTCollapsedPillStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(pill, kLGTCollapsedPillHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:pill];
    } else {
        NSString *lastStyle = objc_getAssociatedObject(bar, kLGTCollapsedPillStyleKey);
        if (![styleKey isEqualToString:lastStyle]) {
            pill.effect = LGT_CreateGlassEffect();
            objc_setAssociatedObject(bar, kLGTCollapsedPillStyleKey, styleKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    if (!selPill) {
        selPill = [[UIView alloc] init];
        selPill.userInteractionEnabled = NO;
        selPill.layer.cornerCurve = kCACornerCurveContinuous;
        selPill.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.14];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.065];
        }];
        objc_setAssociatedObject(bar, kLGTCollapsedPillSelViewKey, selPill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    pill.opaque = NO;
    pill.backgroundColor = nil;
    pill.layer.backgroundColor = NULL;

    NSArray<UITabBarItem *> *items = nativeBar.items;
    NSUInteger targetCount = MAX(items.count, (NSUInteger)1);

    if (icons.count != targetCount) {
        for (UIView *sub in [pill.contentView.subviews copy]) {
            [sub removeFromSuperview];
        }
        [icons removeAllObjects];
        [labels removeAllObjects];

        [pill.contentView addSubview:selPill];
        for (NSUInteger i = 0; i < targetCount; i++) {
            UIImageView *iv = [[UIImageView alloc] init];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.userInteractionEnabled = NO;
            [pill.contentView addSubview:iv];
            [icons addObject:iv];

            UILabel *lbl = [[UILabel alloc] init];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.userInteractionEnabled = NO;
            [pill.contentView addSubview:lbl];
            [labels addObject:lbl];
        }
    } else if (selPill.superview != pill.contentView) {
        [pill.contentView insertSubview:selPill atIndex:0];
    } else if (pill.contentView.subviews.firstObject != selPill) {
        [pill.contentView sendSubviewToBack:selPill];
    }

    LGTNativeTabBarMetrics *metrics = objc_getAssociatedObject(bar, kLGTCachedSlotMetricsKey);
    NSInteger safeActive = (activeIdx >= 0 && activeIdx < (NSInteger)targetCount) ? activeIdx : 0;
    for (NSUInteger i = 0; i < targetCount; i++) {
        UITabBarItem *item = (i < items.count) ? items[i] : nil;
        BOOL isActive = ((NSInteger)i == safeActive);
        NSString *title = item.title.length > 0 ? item.title : (i == 0 ? @"首页" : @"文件");
        UIImage *img = isActive
            ? (item.selectedImage ?: item.image ?: LGT_FallbackSymbolForTab(title, i, YES))
            : (item.image ?: LGT_FallbackSymbolForTab(title, i, NO));

        if (icons[i].image != img) {
            icons[i].image = img;
        }
        UIColor *targetTint = isActive ? accent : inactive;
        if (icons[i].tintColor != targetTint) {
            icons[i].tintColor = targetTint;
        }
        if (![labels[i].text isEqualToString:title]) {
            labels[i].text = title;
        }
        if (labels[i].textColor != targetTint) {
            labels[i].textColor = targetTint;
        }
        LGTTabSlotMetric *slotMetric = (metrics && i < metrics.slots.count) ? metrics.slots[i] : nil;
        UIFont *targetFont = (slotMetric && slotMetric.labelFont)
            ? slotMetric.labelFont
            : [UIFont systemFontOfSize:10.0 weight:isActive ? UIFontWeightSemibold : UIFontWeightMedium];
        if (![labels[i].font isEqual:targetFont]) {
            labels[i].font = targetFont;
        }
    }

    return pill;
}

static UIButton *LGT_EnsureCollapsedPlusButtonOnBar(UIView *bar, CGRect plusBounds) {
    UIButton *btn = objc_getAssociatedObject(bar, kLGTCollapsedPlusKey);
    if (!btn) {
        btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = LGTCollapsedPlusTag;
        btn.bounds = plusBounds;
        btn.autoresizingMask = UIViewAutoresizingNone;
        btn.clipsToBounds = NO;
        btn.hidden = YES;
        btn.alpha = 0.0;
        btn.userInteractionEnabled = NO;

        LGTCollapsedPlusTapHandler *handler = [[LGTCollapsedPlusTapHandler alloc] init];
        handler.hostBar = bar;
        [btn addTarget:handler action:@selector(handleTouchDown:)
      forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [btn addTarget:handler action:@selector(handleTouchUpCancel:)
      forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [btn addTarget:handler action:@selector(handleTouchUpInside:)
      forControlEvents:UIControlEventTouchUpInside];

        objc_setAssociatedObject(bar, kLGTCollapsedPlusKey, btn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(btn, kLGTCollapsedPlusHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:btn];
    } else if (!CGRectEqualToRect(btn.bounds, plusBounds)) {
        btn.bounds = plusBounds;
    }

    LGT_ApplyLiquidGlassToFloatingPlusButton(btn);
    return btn;
}

BOOL LGT_IsQKBottomBarCollapsed(UIView *bar) {
    if (!bar) return NO;
    return [objc_getAssociatedObject(bar, kLGTBarCollapsedKey) boolValue];
}

UIView * _Nullable LGT_CollapsedPillViewForQKBottomBar(UIView *bar) {
    if (!bar) return nil;
    return objc_getAssociatedObject(bar, kLGTCollapsedPillKey);
}

UIButton * _Nullable LGT_CollapsedPlusButtonForQKBottomBar(UIView *bar) {
    if (!bar) return nil;
    return objc_getAssociatedObject(bar, kLGTCollapsedPlusKey);
}

static void LGT_SetHomeBarCollapsed(UIView *bar, BOOL collapsed, BOOL animated) {
    if (!bar) return;

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    UIButton *plusBtn = nil;
    BOOL homeActive = LGT_IsHomePageActive(bar, nativeBar, &plusBtn);
    if (collapsed && !homeActive) {
        collapsed = NO;
    }
    if (plusBtn) {
        LGT_ApplyLiquidGlassToFloatingPlusButton(plusBtn);
        LGT_RecordFloatingPlusRestGeometryIfEligible(plusBtn, bar);
    }

    NSInteger activeTag = LGT_ActiveTabTagForBar(bar, nativeBar);
    BOOL wasCollapsed = LGT_IsQKBottomBarCollapsed(bar);
    BOOL inAnim = [objc_getAssociatedObject(bar, kLGTInCollapseAnimKey) boolValue];
    BOOL inHandoff = [objc_getAssociatedObject(bar, kLGTInHandoffAnimKey) boolValue];
    if ((inAnim || inHandoff) && wasCollapsed == collapsed) {
        return;
    }

    objc_setAssociatedObject(bar, kLGTBarCollapsedKey, @(collapsed), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (inHandoff && collapsed) {
        objc_setAssociatedObject(bar, kLGTInHandoffAnimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGRect platterRect = LGT_PlatterRectInHostBar(nativeBar, bar);
    LGT_CaptureNativeTabSlotMetrics(nativeBar, bar, platterRect);
    CGRect expPillBounds = CGRectZero;
    CGPoint expPillCenter = CGPointZero;
    CGRect colPillBounds = CGRectZero;
    CGPoint colPillCenter = CGPointZero;
    CGRect plusBounds = CGRectZero;
    CGPoint collapsedPlusCenter = CGPointZero;
    CGFloat collapsedPlusScale = 0.83;
    CGPoint restPlusCenter = CGPointZero;
    BOOL hasRestPlusCenter = NO;
    LGT_ComputeCollapsedLayout(bar,
                               platterRect,
                               plusBtn,
                               &expPillBounds,
                               &expPillCenter,
                               &colPillBounds,
                               &colPillCenter,
                               &plusBounds,
                               &collapsedPlusCenter,
                               &collapsedPlusScale,
                               &restPlusCenter,
                               &hasRestPlusCenter);

    UIVisualEffectView *pill = LGT_EnsureCollapsedPillOnBar(bar, nativeBar, activeTag);
    UIButton *collapsedPlusBtn = LGT_EnsureCollapsedPlusButtonOnBar(bar, plusBounds);
    LGT_EnsureBarSubviewOrder(bar, nativeBar);

    if (wasCollapsed == collapsed && !animated) {
        if (collapsed) {
            if (nativeBar) {
                nativeBar.hidden = YES;
                nativeBar.alpha = 0.0;
                nativeBar.transform = CGAffineTransformIdentity;
                nativeBar.userInteractionEnabled = NO;
            }
            if (pill) {
                pill.bounds = colPillBounds;
                pill.center = colPillCenter;
                pill.layer.cornerRadius = colPillBounds.size.height * 0.5;
                pill.transform = CGAffineTransformIdentity;
                pill.alpha = 1.0;
                pill.hidden = NO;
                pill.userInteractionEnabled = YES;
                LGT_LayoutPillSlots(bar, activeTag, colPillBounds.size, expPillBounds.size, YES);
            }
            if (collapsedPlusBtn) {
                collapsedPlusBtn.bounds = plusBounds;
                collapsedPlusBtn.center = collapsedPlusCenter;
                collapsedPlusBtn.transform = CGAffineTransformMakeScale(collapsedPlusScale, collapsedPlusScale);
                collapsedPlusBtn.alpha = 1.0;
                collapsedPlusBtn.hidden = NO;
                collapsedPlusBtn.userInteractionEnabled = YES;
            }
            if (plusBtn) {
                LGT_HideOriginalPlusWithoutAnimation(plusBtn);
            }
        } else {
            if (nativeBar) {
                nativeBar.hidden = NO;
                nativeBar.alpha = 1.0;
                nativeBar.transform = CGAffineTransformIdentity;
                nativeBar.userInteractionEnabled = YES;
            }
            if (pill) {
                pill.hidden = YES;
                pill.alpha = 0.0;
                pill.userInteractionEnabled = NO;
            }
            if (collapsedPlusBtn) {
                collapsedPlusBtn.hidden = YES;
                collapsedPlusBtn.alpha = 0.0;
                collapsedPlusBtn.transform = CGAffineTransformIdentity;
                collapsedPlusBtn.userInteractionEnabled = NO;
            }
            if (plusBtn && [objc_getAssociatedObject(plusBtn, kLGTDidHideOriginalPlusKey) boolValue]) {
                LGT_RestoreFloatingPlusToRest(plusBtn);
            }
        }
        return;
    }

    if (wasCollapsed == collapsed) {
        return;
    }

    NSInteger myGen = [objc_getAssociatedObject(bar, kLGTAnimGenKey) integerValue] + 1;
    objc_setAssociatedObject(bar, kLGTAnimGenKey, @(myGen), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (collapsed) {
        [UIView performWithoutAnimation:^{
            if (nativeBar) {
                [nativeBar.layer removeAllAnimations];
                nativeBar.hidden = YES;
                nativeBar.alpha = 0.0;
                nativeBar.userInteractionEnabled = NO;
            }
            if (pill) {
                if (pill.hidden || !inAnim) {
                    [pill.layer removeAllAnimations];
                    pill.bounds = expPillBounds;
                    pill.center = expPillCenter;
                    pill.layer.cornerRadius = expPillBounds.size.height * 0.5;
                    pill.transform = CGAffineTransformIdentity;
                    pill.alpha = 1.0;
                    pill.hidden = NO;
                    LGT_LayoutPillSlots(bar, activeTag, expPillBounds.size, expPillBounds.size, NO);
                    [pill layoutIfNeeded];
                } else {
                    [pill.layer removeAnimationForKey:@"opacity"];
                    pill.hidden = NO;
                    pill.alpha = 1.0;
                }
                pill.userInteractionEnabled = YES;
            }
            if (collapsedPlusBtn) {
                if (!CGRectEqualToRect(collapsedPlusBtn.bounds, plusBounds)) {
                    collapsedPlusBtn.bounds = plusBounds;
                }
                if (collapsedPlusBtn.hidden) {
                    collapsedPlusBtn.center = hasRestPlusCenter ? restPlusCenter : collapsedPlusCenter;
                    collapsedPlusBtn.transform = hasRestPlusCenter
                        ? CGAffineTransformIdentity
                        : CGAffineTransformMakeScale(collapsedPlusScale, collapsedPlusScale);
                    collapsedPlusBtn.alpha = hasRestPlusCenter ? 1.0 : 0.0;
                    collapsedPlusBtn.hidden = NO;
                }
                collapsedPlusBtn.userInteractionEnabled = YES;
            }
        }];
        if (plusBtn) {
            LGT_HideOriginalPlusWithoutAnimation(plusBtn);
        }
    } else {
        [UIView performWithoutAnimation:^{
            if (nativeBar) {
                [nativeBar.layer removeAllAnimations];
                nativeBar.hidden = YES;
                nativeBar.alpha = 0.0;
                nativeBar.userInteractionEnabled = NO;
            }
            if (pill) {
                if (pill.hidden || !inAnim) {
                    [pill.layer removeAllAnimations];
                    pill.bounds = colPillBounds;
                    pill.center = colPillCenter;
                    pill.layer.cornerRadius = colPillBounds.size.height * 0.5;
                    pill.transform = CGAffineTransformIdentity;
                    pill.alpha = 1.0;
                    pill.hidden = NO;
                    LGT_LayoutPillSlots(bar, activeTag, colPillBounds.size, expPillBounds.size, YES);
                    [pill layoutIfNeeded];
                } else {
                    [pill.layer removeAnimationForKey:@"opacity"];
                    pill.hidden = NO;
                    pill.alpha = 1.0;
                }
                pill.userInteractionEnabled = NO;
            }
            if (collapsedPlusBtn) {
                collapsedPlusBtn.userInteractionEnabled = NO;
                if (!CGRectEqualToRect(collapsedPlusBtn.bounds, plusBounds)) {
                    collapsedPlusBtn.bounds = plusBounds;
                }
                if (collapsedPlusBtn.hidden && homeActive && hasRestPlusCenter) {
                    collapsedPlusBtn.center = collapsedPlusCenter;
                    collapsedPlusBtn.transform = CGAffineTransformMakeScale(collapsedPlusScale, collapsedPlusScale);
                    collapsedPlusBtn.alpha = 1.0;
                    collapsedPlusBtn.hidden = NO;
                }
            }
        }];
    }

    if (animated) {
        objc_setAssociatedObject(bar, kLGTInCollapseAnimKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    __weak UIView *weakBar = bar;
    __weak UITabBar *weakNativeBar = nativeBar;
    __weak UIVisualEffectView *weakPill = pill;
    __weak UIButton *weakCollapsedPlus = collapsedPlusBtn;
    __weak UIButton *weakOrigPlus = plusBtn;

    void (^applyChanges)(void) = ^{
        if (pill) {
            if (collapsed) {
                pill.bounds = colPillBounds;
                pill.center = colPillCenter;
                pill.layer.cornerRadius = colPillBounds.size.height * 0.5;
                pill.transform = CGAffineTransformIdentity;
                pill.alpha = 1.0;
                LGT_LayoutPillSlots(bar, activeTag, colPillBounds.size, expPillBounds.size, YES);
            } else {
                pill.bounds = expPillBounds;
                pill.center = expPillCenter;
                pill.layer.cornerRadius = expPillBounds.size.height * 0.5;
                pill.transform = CGAffineTransformIdentity;
                pill.alpha = 1.0;
                LGT_LayoutPillSlots(bar, activeTag, expPillBounds.size, expPillBounds.size, NO);
            }
        }
        if (collapsedPlusBtn) {
            if (collapsed) {
                collapsedPlusBtn.center = collapsedPlusCenter;
                collapsedPlusBtn.transform = CGAffineTransformMakeScale(collapsedPlusScale, collapsedPlusScale);
                collapsedPlusBtn.alpha = 1.0;
            } else if (homeActive && hasRestPlusCenter) {
                collapsedPlusBtn.center = restPlusCenter;
                collapsedPlusBtn.transform = CGAffineTransformIdentity;
                collapsedPlusBtn.alpha = 1.0;
            } else {
                collapsedPlusBtn.alpha = 0.0;
                collapsedPlusBtn.transform = CGAffineTransformMakeScale(0.75, 0.75);
            }
        }
    };

    void (^finishChanges)(BOOL) = ^(BOOL finished) {
        (void)finished;
        UIView *b = weakBar;
        if (!b) return;
        NSInteger latestGen = [objc_getAssociatedObject(b, kLGTAnimGenKey) integerValue];
        if (latestGen != myGen) {
            return;
        }
        objc_setAssociatedObject(b, kLGTInCollapseAnimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        UITabBar *nb = weakNativeBar;
        UIVisualEffectView *pl = weakPill;
        UIButton *cp = weakCollapsedPlus;
        UIButton *op = LGT_FindFloatingPlusButtonNearBar(b) ?: weakOrigPlus;

        BOOL curCollapsed = LGT_IsQKBottomBarCollapsed(b);
        if (!curCollapsed) {
            [UIView performWithoutAnimation:^{
                if (nb) {
                    nb.hidden = NO;
                    nb.alpha = (animated && pl && !pl.hidden) ? 0.0 : 1.0;
                    nb.transform = CGAffineTransformIdentity;
                    nb.userInteractionEnabled = YES;
                    [nb layoutIfNeeded];
                }
                if (cp) {
                    cp.hidden = YES;
                    cp.alpha = 0.0;
                    cp.transform = CGAffineTransformIdentity;
                    cp.userInteractionEnabled = NO;
                }
            }];
            if (op) {
                LGT_RestoreFloatingPlusToRest(op);
            }

            if (animated && nb && pl && !pl.hidden) {
                NSInteger handoffGen = myGen;
                objc_setAssociatedObject(b, kLGTInHandoffAnimKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [UIView animateWithDuration:0.08
                                      delay:0.0
                                    options:UIViewAnimationOptionCurveEaseOut |
                                            UIViewAnimationOptionAllowUserInteraction |
                                            UIViewAnimationOptionBeginFromCurrentState
                                 animations:^{
                    nb.alpha = 1.0;
                    pl.alpha = 0.0;
                } completion:^(BOOL __unused done) {
                    UIView *b2 = weakBar;
                    if (!b2) return;
                    NSInteger g2 = [objc_getAssociatedObject(b2, kLGTAnimGenKey) integerValue];
                    if (g2 != handoffGen || LGT_IsQKBottomBarCollapsed(b2)) {
                        return;
                    }
                    objc_setAssociatedObject(b2, kLGTInHandoffAnimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    UIVisualEffectView *pl2 = weakPill;
                    UITabBar *nb2 = weakNativeBar;
                    if (pl2) {
                        pl2.hidden = YES;
                        pl2.alpha = 0.0;
                        pl2.userInteractionEnabled = NO;
                    }
                    if (nb2 && !objc_getAssociatedObject(b2, kLGTCachedSlotMetricsKey)) {
                        CGRect pr = LGT_PlatterRectInHostBar(nb2, b2);
                        LGT_CaptureNativeTabSlotMetrics(nb2, b2, pr);
                    }
                }];
            } else {
                objc_setAssociatedObject(b, kLGTInHandoffAnimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [UIView performWithoutAnimation:^{
                    if (pl) {
                        pl.hidden = YES;
                        pl.alpha = 0.0;
                        pl.userInteractionEnabled = NO;
                    }
                }];
                if (nb && !objc_getAssociatedObject(b, kLGTCachedSlotMetricsKey)) {
                    CGRect pr = LGT_PlatterRectInHostBar(nb, b);
                    LGT_CaptureNativeTabSlotMetrics(nb, b, pr);
                }
            }
        } else {
            objc_setAssociatedObject(b, kLGTInHandoffAnimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [UIView performWithoutAnimation:^{
                if (nb) {
                    nb.hidden = YES;
                    nb.alpha = 0.0;
                    nb.userInteractionEnabled = NO;
                }
                if (pl) {
                    pl.hidden = NO;
                    pl.alpha = 1.0;
                    pl.userInteractionEnabled = YES;
                }
                if (cp) {
                    cp.hidden = NO;
                    cp.alpha = 1.0;
                    cp.userInteractionEnabled = YES;
                }
            }];
        }
    };

    if (animated) {
        UIViewAnimationOptions animOpts =
            UIViewAnimationOptionBeginFromCurrentState |
            UIViewAnimationOptionAllowUserInteraction |
            UIViewAnimationOptionOverrideInheritedDuration |
            UIViewAnimationOptionOverrideInheritedCurve;
        [UIView animateWithDuration:0.38
                              delay:0.0
             usingSpringWithDamping:0.92
              initialSpringVelocity:0.10
                            options:animOpts
                         animations:applyChanges
                         completion:finishChanges];
    } else {
        applyChanges();
        finishChanges(YES);
    }
}

void LGT_HandleHomeScrollViewDidScroll(UIView *bar, UIScrollView *scrollView) {
    if (!bar || !scrollView) return;

    LGTWeakScrollBox *box = objc_getAssociatedObject(bar, kLGTHomeScrollBoxKey);
    if (!box || box.scrollView != scrollView) {
        LGTWeakScrollBox *newBox = [[LGTWeakScrollBox alloc] init];
        newBox.scrollView = scrollView;
        objc_setAssociatedObject(bar, kLGTHomeScrollBoxKey, newBox, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (bar.hidden || bar.alpha <= 0.01 ||
        !scrollView.window || scrollView.hidden || scrollView.alpha <= 0.01 ||
        !scrollView.scrollEnabled || scrollView.pagingEnabled) {
        return;
    }

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    if (LGT_ActiveTabTagForBar(bar, nativeBar) != 0) {
        return;
    }

    UIButton *plusBtn = nil;
    BOOL homeActive = LGT_IsHomePageActive(bar, nativeBar, &plusBtn);
    if (!homeActive) {
        if (LGT_IsQKBottomBarCollapsed(bar)) {
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
        return;
    }

    LGTScrollCollapseState *state = objc_getAssociatedObject(scrollView, kLGTScrollCollapseStateKey);
    if (!state) {
        state = [[LGTScrollCollapseState alloc] init];
        objc_setAssociatedObject(scrollView, kLGTScrollCollapseStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat offsetY = scrollView.contentOffset.y;
    BOOL dragging = scrollView.isDragging;
    BOOL activeGesture = dragging || scrollView.isDecelerating;

    if (!state.initialized) {
        state.initialized = YES;
        state.wasDragging = dragging;
        state.lastOffsetY = offsetY;
        state.lastDeltaY = 0.0;
        state.accumDelta = 0.0;
        return;
    }

    CGFloat dy = offsetY - state.lastOffsetY;
    state.lastOffsetY = offsetY;
    if (fabs(dy) < 120.0) {
        state.lastDeltaY = dy;
    }

    if (dragging && !state.wasDragging) {
        state.accumDelta = 0.0;
    }
    if (dragging && dy > 1.5) {
        objc_setAssociatedObject(bar, kLGTPillExpandGraceUntilKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.wasDragging = dragging;

    CGFloat topLimit = -scrollView.adjustedContentInset.top;
    CGFloat contentTotalH = scrollView.contentSize.height + scrollView.adjustedContentInset.top + scrollView.adjustedContentInset.bottom;
    CGFloat viewH = scrollView.bounds.size.height;
    if (contentTotalH <= viewH + 40.0) {
        if (LGT_IsQKBottomBarCollapsed(bar)) {
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
        state.accumDelta = 0.0;
        return;
    }

    CGFloat maxOffsetY = MAX(topLimit, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - viewH);

    if (offsetY <= topLimit + 10.0) {
        state.accumDelta = 0.0;
        if (LGT_IsQKBottomBarCollapsed(bar)) {
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
        return;
    }

    if (!LGT_IsQKBottomBarCollapsed(bar) && plusBtn && !plusBtn.hidden) {
        NSValue *restVal = objc_getAssociatedObject(plusBtn, kLGTRestPlusCenterKey);
        if (restVal) {
            CGFloat dropDelta = (plusBtn.center.y + plusBtn.transform.ty) - [restVal CGPointValue].y;
            double now = CACurrentMediaTime();
            double graceUntil = [objc_getAssociatedObject(bar, kLGTPillExpandGraceUntilKey) doubleValue];
            BOOL inGraceBlock = (now < graceUntil && !(dragging && dy >= -0.5));
            BOOL draggingUp = (dragging && dy < -1.0);
            if (dropDelta >= 10.0 && !draggingUp && !inGraceBlock &&
                (activeGesture || offsetY > topLimit + 2.0)) {
                state.accumDelta = 0.0;
                LGT_SetHomeBarCollapsed(bar, YES, YES);
                return;
            }
        }
    }

    if (!activeGesture) {
        state.accumDelta = 0.0;
        return;
    }

    if (offsetY > maxOffsetY + 1.0) {
        state.accumDelta = 0.0;
        return;
    }

    if (fabs(dy) < 0.25 || fabs(dy) >= 120.0) {
        return;
    }

    if ((dy > 0.0 && state.accumDelta < 0.0) || (dy < 0.0 && state.accumDelta > 0.0)) {
        state.accumDelta = 0.0;
    }
    state.accumDelta += dy;

    if (state.accumDelta > 20.0 && offsetY > topLimit + 24.0) {
        state.accumDelta = 0.0;
        LGT_SetHomeBarCollapsed(bar, YES, YES);
    } else if (state.accumDelta < -24.0 && offsetY < maxOffsetY - 12.0) {
        state.accumDelta = 0.0;
        objc_setAssociatedObject(bar,
                                 kLGTPillExpandGraceUntilKey,
                                 @(CACurrentMediaTime() + 0.65),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LGT_SetHomeBarCollapsed(bar, NO, YES);
    }
}

void LGT_HandleFlutterViewTouches(UIView *flutterView, UIView * _Nullable bar, NSSet<UITouch *> *touches, NSInteger phase) {
    if (!flutterView || !bar || bar.hidden || bar.alpha <= 0.01 || !flutterView.window) return;

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    if (LGT_ActiveTabTagForBar(bar, nativeBar) != 1) {
        return;
    }

    UIButton *plusBtn = nil;
    if (!LGT_IsHomePageActive(bar, nativeBar, &plusBtn)) {
        if (LGT_IsQKBottomBarCollapsed(bar)) {
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
        return;
    }

    LGTFlutterTouchState *state = objc_getAssociatedObject(flutterView, kLGTFlutterTouchStateKey);
    if (!state) {
        state = [[LGTFlutterTouchState alloc] init];
        objc_setAssociatedObject(flutterView, kLGTFlutterTouchStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (phase == 0) {
        if (touches.count == 1) {
            UITouch *touch = touches.anyObject;
            state.active = YES;
            state.lastWinPt = [touch locationInView:nil];
            state.accumV = 0.0;
            state.accumH = 0.0;
        } else {
            state.active = NO;
        }
        return;
    }

    if (phase == 2) {
        state.active = NO;
        state.accumV = 0.0;
        state.accumH = 0.0;
        return;
    }

    if (!state.active || touches.count != 1) {
        return;
    }

    objc_setAssociatedObject(bar, kLGTLastFlutterTouchTimeKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UITouch *touch = touches.anyObject;
    CGPoint cur = [touch locationInView:nil];
    CGFloat dy = state.lastWinPt.y - cur.y;
    CGFloat dx = fabs(cur.x - state.lastWinPt.x);
    state.lastWinPt = cur;

    if (fabs(dy) >= 120.0) {
        return;
    }

    if (dy > 1.5) {
        objc_setAssociatedObject(bar, kLGTPillExpandGraceUntilKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if ((dy > 0.0 && state.accumV < 0.0) || (dy < 0.0 && state.accumV > 0.0)) {
        state.accumV = 0.0;
        state.accumH = 0.0;
    }
    state.accumV += dy;
    state.accumH += dx;

    if (fabs(state.accumV) > state.accumH * 1.15) {
        if (state.accumV > 26.0) {
            state.accumV = 0.0;
            state.accumH = 0.0;
            LGT_SetHomeBarCollapsed(bar, YES, YES);
        } else if (state.accumV < -26.0) {
            state.accumV = 0.0;
            state.accumH = 0.0;
            objc_setAssociatedObject(bar,
                                     kLGTPillExpandGraceUntilKey,
                                     @(CACurrentMediaTime() + 0.65),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
    }
}

void LGT_HandleFloatingPlusDidLayoutOrMove(UIButton *button, UIView * _Nullable bar) {
    if (!button) return;
    LGT_ApplyLiquidGlassToFloatingPlusButton(button);
    if (bar) {
        LGT_RecordFloatingPlusRestGeometryIfEligible(button, bar);
    }
}

void LGT_HandleFloatingPlusImageUpdated(UIButton *button, UIView * _Nullable bar) {
    if (!button) return;
    LGT_ApplyLiquidGlassToFloatingPlusButton(button);
    if (bar) {
        LGT_RecordFloatingPlusRestGeometryIfEligible(button, bar);
        UIButton *collapsedPlus = LGT_CollapsedPlusButtonForQKBottomBar(bar);
        if (collapsedPlus) {
            LGT_ApplyLiquidGlassToFloatingPlusButton(collapsedPlus);
        }
    }
}

void LGT_HandleFloatingPlusGeometryChanged(UIButton *button, UIView * _Nullable bar) {
    if (!button || gLGTInternalPlusUpdateDepth > 0) return;
    if (!button.window || !button.superview || !bar || bar.hidden || bar.alpha <= 0.01) {
        return;
    }

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    NSInteger activeTag = LGT_ActiveTabTagForBar(bar, nativeBar);
    BOOL homeActive = LGT_IsHomePageActiveWithKnownPlus(bar, nativeBar, button);
    BOOL isCollapsed = LGT_IsQKBottomBarCollapsed(bar);
    BOOL inAnim = [objc_getAssociatedObject(bar, kLGTInCollapseAnimKey) boolValue];

    LGT_RecordFloatingPlusRestGeometryIfEligible(button, bar);

    NSValue *restVal = objc_getAssociatedObject(button, kLGTRestPlusCenterKey);
    if (!restVal) {
        return;
    }

    CGPoint restCenter = [restVal CGPointValue];
    CGFloat effectiveY = button.center.y + button.transform.ty;
    CGFloat dropDelta = effectiveY - restCenter.y;

    UIScrollView *sv = (activeTag == 0) ? LGT_FindHomeScrollViewNearBar(bar) : nil;
    LGTScrollCollapseState *st = sv ? objc_getAssociatedObject(sv, kLGTScrollCollapseStateKey) : nil;

    double now = CACurrentMediaTime();
    double graceUntil = [objc_getAssociatedObject(bar, kLGTPillExpandGraceUntilKey) doubleValue];
    BOOL draggingNow = sv ? sv.isDragging : NO;
    if (draggingNow && st && st.lastDeltaY > 1.5) {
        objc_setAssociatedObject(bar, kLGTPillExpandGraceUntilKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        graceUntil = 0.0;
    }
    BOOL inGraceBlock = (sv != nil)
        ? (now < graceUntil && !(draggingNow && (!st || st.lastDeltaY >= -0.5)))
        : (now < graceUntil);
    BOOL draggingUp = (sv && draggingNow && st && st.lastDeltaY < -1.0);

    if (dropDelta >= 10.0) {
        if (inGraceBlock || draggingUp) {
            if (!isCollapsed && !inAnim) {
                LGT_RestoreFloatingPlusToRest(button);
            }
            return;
        }
        if (isCollapsed) {
            LGT_HideOriginalPlusWithoutAnimation(button);
            return;
        }

        BOOL scrollTriggered = (!sv ||
                                sv.isDragging ||
                                sv.isDecelerating ||
                                sv.isTracking ||
                                sv.contentOffset.y > (-sv.adjustedContentInset.top + 2.0));
        if (homeActive && scrollTriggered) {
            LGT_HideOriginalPlusWithoutAnimation(button);
            LGT_SetHomeBarCollapsed(bar, YES, YES);
        }
    } else if (dropDelta < 6.0) {
        BOOL draggingDown = (sv && draggingNow && st && st.lastDeltaY > 2.0);
        if (isCollapsed && homeActive && !draggingDown) {
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
    }
}

BOOL LGT_ShouldOverrideFloatingPlusAlpha(UIButton *button, CGFloat requestedAlpha, CGFloat *outEffectiveAlpha) {
    (void)requestedAlpha;
    if (!button || gLGTInternalPlusUpdateDepth > 0) return NO;
    if ([objc_getAssociatedObject(button, kLGTDidHideOriginalPlusKey) boolValue]) {
        if (outEffectiveAlpha) *outEffectiveAlpha = 0.0;
        return YES;
    }
    return NO;
}

void LGT_HandleFloatingPlusAlphaChanged(UIButton *button, UIView * _Nullable bar, CGFloat requestedAlpha) {
    if (!button || gLGTInternalPlusUpdateDepth > 0 || !bar || !button.window || button.hidden) return;
    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    NSInteger activeTag = LGT_ActiveTabTagForBar(bar, nativeBar);
    BOOL homeActive = LGT_IsHomePageActiveWithKnownPlus(bar, nativeBar, button);
    BOOL isCollapsed = LGT_IsQKBottomBarCollapsed(bar);
    UIScrollView *sv = (activeTag == 0) ? LGT_FindHomeScrollViewNearBar(bar) : nil;
    LGTScrollCollapseState *st = sv ? objc_getAssociatedObject(sv, kLGTScrollCollapseStateKey) : nil;

    if (requestedAlpha <= 0.05) {
        double lastTouch = [objc_getAssociatedObject(bar, kLGTLastFlutterTouchTimeKey) doubleValue];
        BOOL activeInteraction = sv
            ? (sv.isDragging || sv.isDecelerating)
            : ((CACurrentMediaTime() - lastTouch) < 1.0);
        if (!isCollapsed && homeActive && activeInteraction) {
            LGT_HideOriginalPlusWithoutAnimation(button);
            LGT_SetHomeBarCollapsed(bar, YES, YES);
        }
    } else if (requestedAlpha > 0.5 && isCollapsed && homeActive) {
        NSValue *restVal = objc_getAssociatedObject(button, kLGTRestPlusCenterKey);
        BOOL atRest = YES;
        if (restVal) {
            CGFloat dropDelta = (button.center.y + button.transform.ty) - [restVal CGPointValue].y;
            atRest = (dropDelta < 6.0);
        }
        BOOL draggingDown = (sv && sv.isDragging && st && st.lastDeltaY > 2.0);
        if (atRest && !draggingDown) {
            LGT_SetHomeBarCollapsed(bar, NO, YES);
        }
    }
}

void LGT_HandleFloatingPlusVisibilityChanged(UIButton *button, UIView * _Nullable bar) {
    if (!button || gLGTInternalPlusUpdateDepth > 0 || !bar) return;
    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    BOOL homeActive = LGT_IsHomePageActiveWithKnownPlus(bar, nativeBar, button);
    if (!homeActive && LGT_IsQKBottomBarCollapsed(bar)) {
        LGT_SetHomeBarCollapsed(bar, NO, YES);
    } else if (homeActive && !LGT_IsQKBottomBarCollapsed(bar)) {
        LGT_RecordFloatingPlusRestGeometryIfEligible(button, bar);
    }
}

#pragma mark - QKCloudHomeBottomBar 核心适配

static void LGT_ApplyLiquidGlassToQKBottomBarImpl(UIView *bar);

void LGT_ApplyLiquidGlassToQKBottomBar(UIView *bar) {
    static BOOL sInApply = NO;
    if (sInApply) return;
    sInApply = YES;
    @try {
        LGT_ApplyLiquidGlassToQKBottomBarImpl(bar);
    } @finally {
        sInApply = NO;
    }
}

static void LGT_ApplyLiquidGlassToQKBottomBarImpl(UIView *bar) {
    if (!bar || bar.bounds.size.width <= 40.0 || bar.bounds.size.height <= 20.0) {
        return;
    }

    LGT_ExtendContentBehindBar(bar);
    LGT_HideOriginalBarSubviews(bar, LGTNativeTabBarTag);

    UIStackView *tabStack = nil;
    for (UIView *sub in bar.subviews) {
        if ([sub isKindOfClass:[UIStackView class]]) {
            tabStack = (UIStackView *)sub;
            break;
        }
    }

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kLGTNativeTabBarKey);
    LGTNativeTabBarDelegate *delegate = objc_getAssociatedObject(bar, kLGTNativeDelegateKey);

    UIColor *accent = [UIColor colorWithRed:13.0/255.0 green:83.0/255.0 blue:1.0 alpha:1.0];
    UIColor *inactive = [[UIColor labelColor] colorWithAlphaComponent:0.65];
    BOOL isCollapsed = LGT_IsQKBottomBarCollapsed(bar);
    BOOL inAnim = [objc_getAssociatedObject(bar, kLGTInCollapseAnimKey) boolValue];
    BOOL inHandoff = [objc_getAssociatedObject(bar, kLGTInHandoffAnimKey) boolValue];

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
        nativeBar.userInteractionEnabled = !isCollapsed;
        nativeBar.tintColor = accent;
        nativeBar.unselectedItemTintColor = inactive;

        delegate = [[LGTNativeTabBarDelegate alloc] init];
        delegate.hostBar = bar;
        delegate.sourceStack = tabStack;
        nativeBar.delegate = delegate;

        objc_setAssociatedObject(bar, kLGTNativeTabBarKey, nativeBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTNativeDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:nativeBar];
        LGT_EnsureBarSubviewOrder(bar, nativeBar);
    } else {
        delegate.hostBar = bar;
        delegate.sourceStack = tabStack;
        nativeBar.opaque = NO;
        nativeBar.backgroundColor = nil;
        nativeBar.layer.backgroundColor = NULL;
        nativeBar.userInteractionEnabled = !isCollapsed;
        if (!inAnim && !inHandoff) {
            LGT_EnsureBarSubviewOrder(bar, nativeBar);
        }
    }

    if (CGAffineTransformIsIdentity(nativeBar.transform) && !CGRectEqualToRect(nativeBar.frame, bar.bounds)) {
        nativeBar.frame = bar.bounds;
    }

    if (!objc_getAssociatedObject(bar, kLGTInitialSyncDoneKey)) {
        objc_setAssociatedObject(bar, kLGTInitialSyncDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        static const double startupDelays[4] = { 0.30, 0.90, 1.80, 3.20 };
        LGT_ScheduleDelayedSync(bar, startupDelays, 4);
    }

    if (tabStack && tabStack.arrangedSubviews.count > 0) {
        NSArray<UIView *> *arranged = tabStack.arrangedSubviews;
        NSInteger activeIdx = nativeBar.selectedItem ? nativeBar.selectedItem.tag : 0;

        if (nativeBar.items.count != arranged.count) {
            objc_setAssociatedObject(bar, kLGTCachedSlotMetricsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:arranged.count];
            for (NSUInteger i = 0; i < arranged.count; i++) {
                NSString *title = LGT_FindFirstLabelText(arranged[i]) ?: [NSString stringWithFormat:@"Tab %lu", (unsigned long)(i + 1)];
                UIImage *realNormal = nil;
                UIImage *realSelected = nil;
                LGT_UpdateCachedIconsForTab(bar, arranged[i], i, ((NSInteger)i == activeIdx), &realNormal, &realSelected);

                UIImage *img = realNormal ?: LGT_FallbackSymbolForTab(title, i, NO);
                UIImage *selImg = realSelected ?: LGT_FallbackSymbolForTab(title, i, YES);
                UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:title image:img selectedImage:selImg];
                item.tag = (NSInteger)i;
                [items addObject:item];
            }
            [nativeBar setItems:items animated:NO];
            if (items.count > 0 && !nativeBar.selectedItem) {
                nativeBar.selectedItem = items.firstObject;
            }
        } else {
            BOOL iconUpdated = NO;
            for (NSUInteger i = 0; i < arranged.count && i < nativeBar.items.count; i++) {
                UITabBarItem *item = nativeBar.items[i];
                UIImage *realNormal = nil;
                UIImage *realSelected = nil;
                LGT_UpdateCachedIconsForTab(bar, arranged[i], i, ((NSInteger)i == activeIdx), &realNormal, &realSelected);

                if (realNormal && item.image != realNormal) {
                    item.image = realNormal;
                    iconUpdated = YES;
                }
                if (realSelected && item.selectedImage != realSelected) {
                    item.selectedImage = realSelected;
                    iconUpdated = YES;
                }
                NSString *title = LGT_FindFirstLabelText(arranged[i]);
                if (title.length > 0 && ![item.title isEqualToString:title]) {
                    item.title = title;
                    iconUpdated = YES;
                }
                NSString *badge = LGT_HasVisibleTipsBadge(arranged[i]) ? @" " : nil;
                if ((item.badgeValue != badge) && ![item.badgeValue isEqualToString:badge]) {
                    item.badgeValue = badge;
                }
            }

            if (iconUpdated) {
                UITabBarItem *cur = nativeBar.selectedItem;
                [nativeBar setItems:[nativeBar.items copy] animated:NO];
                if (cur) nativeBar.selectedItem = cur;
            }
        }
    }

    if (!isCollapsed && !inAnim && !inHandoff &&
        !nativeBar.hidden && nativeBar.alpha > 0.5 && nativeBar.window &&
        nativeBar.bounds.size.width > 40.0 && nativeBar.items.count > 0 &&
        (!objc_getAssociatedObject(bar, kLGTCachedPlatterRectKey) ||
         !objc_getAssociatedObject(bar, kLGTCachedSlotMetricsKey) ||
         nativeBar.subviews.count == 0)) {
        [nativeBar setNeedsLayout];
        [nativeBar layoutIfNeeded];
    }

    UIButton *plusBtn = nil;
    BOOL homeActive = LGT_IsHomePageActive(bar, nativeBar, &plusBtn);
    if (plusBtn) {
        LGT_ApplyLiquidGlassToFloatingPlusButton(plusBtn);
    }
    if (!homeActive && LGT_IsQKBottomBarCollapsed(bar)) {
        LGT_SetHomeBarCollapsed(bar, NO, YES);
    } else {
        LGT_SetHomeBarCollapsed(bar, LGT_IsQKBottomBarCollapsed(bar), NO);
    }
}
