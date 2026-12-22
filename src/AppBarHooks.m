#import "AppBarHooks.h"
#import "GlassNavBar.h"
#import "SwizzleHelper.h"
#import <objc/runtime.h>

typedef NS_ENUM(NSUInteger, LGTCustomBarID) {
    LGTCustomBarCommonPageTopBar = 0,
    LGTCustomBarQKCloudHMTopBarCard,
    LGTCustomBarQKCloudHMCustomSearchBar,
    LGTCustomBarQKCloudHomeBottomBar,
    LGTCustomBarQKMutilWindowControlBar,
    LGTCustomBarCount,
};

typedef struct {
    const char *className;
    const char *colorLabel;
    LGTGlassBarStyle style;
    BOOL isBottomBar;
    BOOL isSearchBar;
} LGTCustomBarSpec;

static const LGTCustomBarSpec kBarSpecs[LGTCustomBarCount] = {
    [LGTCustomBarCommonPageTopBar] = {
        .className   = "CommonPageTopBar",       // y=54 h=60 w=402
        .colorLabel  = "🔴",
        .style       = LGTGlassBarStylePill,
        .isBottomBar = NO,
        .isSearchBar = NO,
    },
    [LGTCustomBarQKCloudHMTopBarCard] = {
        .className   = "QKCloudHMTopBarCard",    // y=0 h=122 w=402
        .colorLabel  = "🔵",
        .style       = LGTGlassBarStyleTopSheet,
        .isBottomBar = NO,
        .isSearchBar = NO,
    },
    [LGTCustomBarQKCloudHMCustomSearchBar] = {
        .className   = "QKCloudHMCustomSearchBar", // h=40 w=378
        .colorLabel  = "🟡",
        .style       = LGTGlassBarStylePill,
        .isBottomBar = NO,
        .isSearchBar = YES,
    },
    [LGTCustomBarQKCloudHomeBottomBar] = {
        .className   = "QKCloudHomeBottomBar",   // y=776 h=98 w=402
        .colorLabel  = "🟢",
        .style       = LGTGlassBarStylePill,
        .isBottomBar = YES,
        .isSearchBar = NO,
    },
    [LGTCustomBarQKMutilWindowControlBar] = {
        .className   = "QKMutilWindowControlBar", // y=755 h=119 w=402
        .colorLabel  = "🟣",
        .style       = LGTGlassBarStyleRoundedRect,
        .isBottomBar = YES,
        .isSearchBar = NO,
    },
};

static void (*gOrigLayoutIMPs[LGTCustomBarCount])(UIView *, SEL) = {0};
static Class gResolvedClasses[LGTCustomBarCount] = {0};

static BOOL LGT_IsViewVisible(UIView *v) {
    return v && !v.hidden && v.alpha > 0.01 &&
           v.bounds.size.width > 1.0 && v.bounds.size.height > 1.0;
}

static BOOL LGT_MatchBarID(UIView *view, LGTCustomBarID *outID) {
    if (!view) return NO;
    for (NSUInteger i = 0; i < LGTCustomBarCount; i++) {
        Class cls = gResolvedClasses[i];
        if (!cls) {
            cls = NSClassFromString([NSString stringWithUTF8String:kBarSpecs[i].className]);
            if (cls) gResolvedClasses[i] = cls;
        }
        if (cls && [view isKindOfClass:cls]) {
            if (outID) *outID = (LGTCustomBarID)i;
            return YES;
        }
    }
    return NO;
}

static BOOL LGT_HasVisibleTargetBarDescendant(UIView *root, LGTCustomBarID excludeID) {
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:root.subviews];
    NSUInteger checked = 0;
    while (queue.count > 0 && checked < 120) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        checked++;

        if (!LGT_IsViewVisible(v)) continue;
        LGTCustomBarID childID = LGTCustomBarCount;
        if (LGT_MatchBarID(v, &childID) && childID != excludeID) {
            return YES;
        }
        [queue addObjectsFromArray:v.subviews];
    }
    return NO;
}

static void LGT_UpdateDebugBorder(UIView *bar, LGTCustomBarID barID) {
    id val = [[NSUserDefaults standardUserDefaults] objectForKey:LGTConfigHighlightBarsKey];
    BOOL highlight = val ? [val boolValue] : NO;
    if (!highlight) {
        if (bar.tag == LGTGlassViewTag) return;
        bar.layer.borderWidth = 0.0;
        bar.layer.borderColor = nil;
        return;
    }

    UIColor *colors[LGTCustomBarCount] = {
        [LGTCustomBarCommonPageTopBar]        = [UIColor systemRedColor],
        [LGTCustomBarQKCloudHMTopBarCard]     = [UIColor systemBlueColor],
        [LGTCustomBarQKCloudHMCustomSearchBar] = [UIColor systemYellowColor],
        [LGTCustomBarQKCloudHomeBottomBar]    = [UIColor systemGreenColor],
        [LGTCustomBarQKMutilWindowControlBar] = [UIColor systemPurpleColor],
    };
    bar.layer.borderColor = colors[barID].CGColor;
    bar.layer.borderWidth = 2.0;
}

static void LGT_ApplyForSpec(UIView *bar, LGTCustomBarID barID) {
    if (!bar || barID >= LGTCustomBarCount) return;

    LGT_UpdateDebugBorder(bar, barID);

    // 已完成子视图精调的首页底栏：走专属适配器，默认开启
    if (barID == LGTCustomBarQKCloudHomeBottomBar) {
        LGT_ApplyLiquidGlassToQKBottomBar(bar);
        return;
    }

    // 若外层容器（如 QKMutilWindowControlBar）内部已嵌套了另一条可见的目标栏，跳过外层避免双层叠玻璃
    if (barID == LGTCustomBarQKMutilWindowControlBar || barID == LGTCustomBarQKCloudHMTopBarCard) {
        if (LGT_HasVisibleTargetBarDescendant(bar, barID)) {
            LGT_RemoveLiquidGlassFromView(bar);
            return;
        }
    }

    const LGTCustomBarSpec spec = kBarSpecs[barID];
    CGFloat safeBottom = bar.safeAreaInsets.bottom;
    if (safeBottom <= 0 && bar.window) {
        safeBottom = bar.window.safeAreaInsets.bottom;
    }

    UIEdgeInsets insets = UIEdgeInsetsZero;
    CGFloat cornerRadius = 24.0;

    if (spec.isSearchBar) {
        insets = UIEdgeInsetsZero;
        cornerRadius = bar.bounds.size.height * 0.5;
    } else if (barID == LGTCustomBarCommonPageTopBar) {
        insets = UIEdgeInsetsMake(4.0, 12.0, 4.0, 12.0);
        cornerRadius = 26.0;
    } else if (barID == LGTCustomBarQKCloudHMTopBarCard) {
        insets = UIEdgeInsetsZero;
        cornerRadius = 26.0;
    } else if (barID == LGTCustomBarQKMutilWindowControlBar) {
        CGFloat bottomInset = MAX(safeBottom - 8.0, 8.0);
        insets = UIEdgeInsetsMake(8.0, 14.0, bottomInset, 14.0);
        cornerRadius = 28.0;
    }

    LGT_ApplyLiquidGlassToCustomBar(bar, insets, cornerRadius, spec.style);
}

#define DEFINE_BAR_HOOK(ID_ENUM)                                                \
static void hook_layout_##ID_ENUM(UIView *self, SEL _cmd) {                     \
    if (gOrigLayoutIMPs[ID_ENUM]) {                                             \
        gOrigLayoutIMPs[ID_ENUM](self, _cmd);                                   \
    }                                                                           \
    LGT_ApplyForSpec(self, ID_ENUM);                                            \
}

DEFINE_BAR_HOOK(LGTCustomBarCommonPageTopBar)
DEFINE_BAR_HOOK(LGTCustomBarQKCloudHMTopBarCard)
DEFINE_BAR_HOOK(LGTCustomBarQKCloudHMCustomSearchBar)
DEFINE_BAR_HOOK(LGTCustomBarQKCloudHomeBottomBar)
DEFINE_BAR_HOOK(LGTCustomBarQKMutilWindowControlBar)

static const IMP kHookIMPs[LGTCustomBarCount] = {
    [LGTCustomBarCommonPageTopBar]        = (IMP)hook_layout_LGTCustomBarCommonPageTopBar,
    [LGTCustomBarQKCloudHMTopBarCard]     = (IMP)hook_layout_LGTCustomBarQKCloudHMTopBarCard,
    [LGTCustomBarQKCloudHMCustomSearchBar] = (IMP)hook_layout_LGTCustomBarQKCloudHMCustomSearchBar,
    [LGTCustomBarQKCloudHomeBottomBar]    = (IMP)hook_layout_LGTCustomBarQKCloudHomeBottomBar,
    [LGTCustomBarQKMutilWindowControlBar] = (IMP)hook_layout_LGTCustomBarQKMutilWindowControlBar,
};

void LGT_InstallAppBarHooks(void) {
    SEL sel = @selector(layoutSubviews);
    for (NSUInteger i = 0; i < LGTCustomBarCount; i++) {
        NSString *name = [NSString stringWithUTF8String:kBarSpecs[i].className];
        Class cls = NSClassFromString(name);
        if (!cls) continue;

        gResolvedClasses[i] = cls;
        IMP orig = NULL;
        if (LGT_SwizzleInstanceMethod(cls, sel, kHookIMPs[i], &orig)) {
            gOrigLayoutIMPs[i] = (void (*)(UIView *, SEL))orig;
            NSLog(@"[LiquidGlassTweak] Hooked %@", name);
        }
    }
}

BOOL LGT_ApplyAppBarIfMatched(UIView *view) {
    LGTCustomBarID barID = LGTCustomBarCount;
    if (LGT_MatchBarID(view, &barID)) {
        LGT_ApplyForSpec(view, barID);
        return YES;
    }
    return NO;
}

static NSString *LGT_DescribeCGColor(CGColorRef cgColor) {
    if (!cgColor) return @"nil";
    return [NSString stringWithFormat:@"%@", [UIColor colorWithCGColor:cgColor]];
}

static NSString *LGT_DescribeColor(UIColor *color) {
    if (!color) return @"nil";
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        if (a <= 0.001) return @"clear";
        return [NSString stringWithFormat:@"#%02X%02X%02X(%.2f)",
                (int)(r * 255.0 + 0.5), (int)(g * 255.0 + 0.5), (int)(b * 255.0 + 0.5), a];
    }
    return [color description];
}

static void LGT_AppendViewTree(UIView *view,
                               UIView *root,
                               NSUInteger depth,
                               NSUInteger maxDepth,
                               NSUInteger maxLines,
                               NSMutableArray<NSString *> *outLines) {
    if (!view || outLines.count >= maxLines) return;

    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger i = 0; i < depth; i++) [indent appendString:@"  "];

    CGRect f = [view convertRect:view.bounds toView:root];
    NSString *clsName = NSStringFromClass([view class]);
    NSString *extra = @"";
    if ([view isKindOfClass:[UIVisualEffectView class]]) {
        UIVisualEffect *eff = ((UIVisualEffectView *)view).effect;
        extra = [NSString stringWithFormat:@" eff=%@", eff ? NSStringFromClass([eff class]) : @"nil"];
    } else if ([view isKindOfClass:[UILabel class]]) {
        NSString *txt = ((UILabel *)view).text;
        if (txt.length > 0) extra = [NSString stringWithFormat:@" txt=\"%@\"", txt];
    } else if ([view isKindOfClass:[UIImageView class]]) {
        UIImage *img = ((UIImageView *)view).image;
        extra = img ? [NSString stringWithFormat:@" img=Y(%.0fx%.0f@%.0fx) cr=%.0f",
                       img.size.width, img.size.height, img.scale, view.layer.cornerRadius]
                    : @" img=N";
    } else if ([view isKindOfClass:[UIButton class]] || [view isKindOfClass:[UIControl class]]) {
        extra = @" ctrl";
    }
    if (view.gestureRecognizers.count > 0) {
        extra = [extra stringByAppendingFormat:@" gest=%lu", (unsigned long)view.gestureRecognizers.count];
    }

    NSString *layerBg = (view.layer.backgroundColor && !view.backgroundColor)
        ? [NSString stringWithFormat:@" lbg=%@", LGT_DescribeCGColor(view.layer.backgroundColor)]
        : @"";
    NSString *superName = (depth == 0 && view.superview)
        ? [NSString stringWithFormat:@" super=%@", NSStringFromClass([view.superview class])]
        : @"";
    NSString *tag = @"";
    if (view.tag == LGTGlassViewTag) tag = @" [LGT_GLASS]";
    else if (view.tag == LGTNativeTabBarTag) tag = @" [LGT_NATIVE_TABBAR]";
    else if (view.tag == LGTFloatingTabBarTag) tag = @" [LGT_FLOATING]";

    [outLines addObject:[NSString stringWithFormat:@"%@%@%@%@ (y=%.0f h=%.0f w=%.0f) bg=%@%@ opq=%d clip=%d ui=%d a=%.2f%s%@ sub=%lu lyr=%lu",
                         indent,
                         clsName,
                         tag,
                         superName,
                         f.origin.y, f.size.height, f.size.width,
                         LGT_DescribeColor(view.backgroundColor),
                         layerBg,
                         view.opaque ? 1 : 0,
                         view.clipsToBounds ? 1 : 0,
                         view.userInteractionEnabled ? 1 : 0,
                         view.alpha,
                         view.hidden ? " HID" : "",
                         extra,
                         (unsigned long)view.subviews.count,
                         (unsigned long)view.layer.sublayers.count]];

    if (depth >= maxDepth) return;
    for (UIView *sub in view.subviews) {
        LGT_AppendViewTree(sub, root, depth + 1, maxDepth, maxLines, outLines);
    }
}

NSArray<NSDictionary<NSString *, NSString *> *> *LGT_TargetBarMenuEntries(void) {
    NSMutableArray *entries = [NSMutableArray arrayWithCapacity:LGTCustomBarCount];
    for (NSUInteger i = 0; i < LGTCustomBarCount; i++) {
        NSString *clsName = [NSString stringWithUTF8String:kBarSpecs[i].className];
        NSString *emoji = [NSString stringWithUTF8String:kBarSpecs[i].colorLabel];
        [entries addObject:@{
            @"title": [NSString stringWithFormat:@"%@ %@", emoji, clsName],
            @"className": clsName,
        }];
    }
    return entries;
}

static void LGT_AppendAncestorsAndSiblings(UIView *target, UIView *root, NSMutableArray<NSString *> *outLines) {
    if (!target || !target.superview) return;
    [outLines addObject:@"=== 父级与同级视图 ==="];

    UIView *parent = target.superview;
    NSUInteger bottomConstraints = 0;
    for (NSLayoutConstraint *c in parent.constraints) {
        if (!c.active) continue;
        if (c.firstAttribute == NSLayoutAttributeBottom || c.secondAttribute == NSLayoutAttributeBottom) {
            bottomConstraints++;
        }
    }

    for (UIView *sib in parent.subviews) {
        CGRect f = [sib convertRect:sib.bounds toView:root];
        NSString *mark = (sib == target) ? @" <-- TARGET" : @"";
        [outLines addObject:[NSString stringWithFormat:@"  sib: %@ (y=%.0f h=%.0f w=%.0f) bg=%@ opq=%d clip=%d al=%d sab=%.0f a=%.2f%s%@",
                             NSStringFromClass([sib class]),
                             f.origin.y, f.size.height, f.size.width,
                             LGT_DescribeColor(sib.backgroundColor),
                             sib.opaque ? 1 : 0,
                             sib.clipsToBounds ? 1 : 0,
                             sib.translatesAutoresizingMaskIntoConstraints ? 0 : 1,
                             sib.safeAreaInsets.bottom,
                             sib.alpha,
                             sib.hidden ? " HID" : "",
                             mark]];
        if (sib != target && f.size.width >= parent.bounds.size.width * 0.9 && sib.subviews.count > 0) {
            NSUInteger shown = 0;
            for (UIView *csub in sib.subviews) {
                if (shown >= 4) break;
                CGRect cf = [csub convertRect:csub.bounds toView:root];
                NSString *vcInfo = @"";
                UIResponder *resp = csub.nextResponder;
                if ([resp isKindOfClass:[UIViewController class]]) {
                    UIViewController *vc = (UIViewController *)resp;
                    vcInfo = [NSString stringWithFormat:@" vc=%@ asab=%.0f",
                              NSStringFromClass([vc class]),
                              vc.additionalSafeAreaInsets.bottom];
                }
                [outLines addObject:[NSString stringWithFormat:@"    sib> %@ (y=%.0f h=%.0f w=%.0f) bg=%@ opq=%d clip=%d sab=%.0f%@",
                                     NSStringFromClass([csub class]),
                                     cf.origin.y, cf.size.height, cf.size.width,
                                     LGT_DescribeColor(csub.backgroundColor),
                                     csub.opaque ? 1 : 0,
                                     csub.clipsToBounds ? 1 : 0,
                                     csub.safeAreaInsets.bottom,
                                     vcInfo]];
                shown++;
            }
        }
    }

    [outLines addObject:[NSString stringWithFormat:@"  parent.sab=%.0f bottomConstraints=%lu",
                         parent.safeAreaInsets.bottom, (unsigned long)bottomConstraints]];

    UIView *cur = parent;
    NSUInteger level = 1;
    while (cur && level <= 6) {
        CGRect f = [cur convertRect:cur.bounds toView:root];
        [outLines addObject:[NSString stringWithFormat:@"  up%lu: %@ (y=%.0f h=%.0f w=%.0f) bg=%@ opq=%d",
                             (unsigned long)level,
                             NSStringFromClass([cur class]),
                             f.origin.y, f.size.height, f.size.width,
                             LGT_DescribeColor(cur.backgroundColor),
                             cur.opaque ? 1 : 0]];
        cur = cur.superview;
        level++;
    }
}

NSString *LGT_DumpSingleTargetBarTree(UIView *root, NSString *targetClassName) {
    if (!root || targetClassName.length == 0) return @"参数无效";
    Class targetCls = NSClassFromString(targetClassName);
    if (!targetCls) {
        return [NSString stringWithFormat:@"当前进程中未找到类：%@", targetClassName];
    }

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger found = 0;

    while (queue.count > 0 && lines.count < 220) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];

        if ([v isKindOfClass:targetCls]) {
            found++;
            if (lines.count > 0) [lines addObject:@"---"];
            if (found == 1) {
                LGT_AppendAncestorsAndSiblings(v, root, lines);
                [lines addObject:@"=== 目标视图树 ==="];
            }
            LGT_AppendViewTree(v, root, 0, 5, 220, lines);
        }
        [queue addObjectsFromArray:v.subviews];
    }

    if (found == 0) {
        return [NSString stringWithFormat:@"当前页面未找到 %@ 实例。", targetClassName];
    }
    return [lines componentsJoinedByString:@"\n"];
}

NSString *LGT_DumpTargetBarTrees(UIView *root) {
    if (!root) return @"root window 为空";

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger found = 0;

    while (queue.count > 0 && lines.count < 160) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];

        LGTCustomBarID barID = LGTCustomBarCount;
        BOOL matched = LGT_MatchBarID(v, &barID) ||
                       [v isKindOfClass:[UITabBar class]] ||
                       [v isKindOfClass:[UINavigationBar class]];
        if (matched) {
            found++;
            if (lines.count > 0) [lines addObject:@"---"];
            if (barID < LGTCustomBarCount) {
                [lines addObject:[NSString stringWithFormat:@"[%s %s]",
                                  kBarSpecs[barID].colorLabel, kBarSpecs[barID].className]];
            }
            LGT_AppendViewTree(v, root, 0, 3, 160, lines);
        }
        [queue addObjectsFromArray:v.subviews];
    }

    if (found == 0) {
        return @"当前页面未找到已配置的自定义栏或原生 UITabBar/UINavigationBar。";
    }
    return [lines componentsJoinedByString:@"\n"];
}
