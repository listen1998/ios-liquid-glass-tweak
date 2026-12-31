#import "PageScanner.h"
#import "GlassNavBar.h"
#import "SwizzleHelper.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static const void *kLGTScannerGestureKey = &kLGTScannerGestureKey;
static const void *kLGTScannerObserversKey = &kLGTScannerObserversKey;

typedef NS_ENUM(NSInteger, LGTScanMode) {
    LGTScanModeFull = 0,
    LGTScanModeHomePlusAndScroll,
    LGTScanModeBottomFooterAndFlutter,
    LGTScanModeIOS26GlassAPIs,
    LGTScanModeFlutterProbe,
};

#pragma mark - 基础辅助

static UIWindow *LGT_ActiveKeyWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow) return w;
            if (!fallback && !w.hidden) fallback = w;
        }
    }
    if (fallback) return fallback;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (!w.hidden) return w;
        }
    }
    return nil;
}

static UIViewController *LGT_TopMostViewController(UIViewController *root) {
    UIViewController *cur = root;
    while (cur.presentedViewController) {
        cur = cur.presentedViewController;
    }
    if ([cur isKindOfClass:[UINavigationController class]]) {
        UINavigationController *nav = (UINavigationController *)cur;
        if (nav.visibleViewController) return LGT_TopMostViewController(nav.visibleViewController);
    }
    if ([cur isKindOfClass:[UITabBarController class]]) {
        UITabBarController *tab = (UITabBarController *)cur;
        if (tab.selectedViewController) return LGT_TopMostViewController(tab.selectedViewController);
    }
    return cur;
}

static NSString *LGT_HexColor(UIColor * _Nullable color) {
    if (!color) return @"nil";
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        if (a <= 0.005) return @"clear";
        return [NSString stringWithFormat:@"#%02X%02X%02X(%.2f)",
                (int)(r * 255.0 + 0.5),
                (int)(g * 255.0 + 0.5),
                (int)(b * 255.0 + 0.5),
                a];
    }
    CGColorRef cg = color.CGColor;
    if (!cg) return @"nil";
    CGFloat alpha = CGColorGetAlpha(cg);
    if (alpha <= 0.005) return @"clear";
    return [NSString stringWithFormat:@"color(a=%.2f)", alpha];
}

static NSString *LGT_HexCGColor(CGColorRef _Nullable cg) {
    if (!cg) return @"NULL";
    return LGT_HexColor([UIColor colorWithCGColor:cg]);
}

static NSString *LGT_TruncateSingleLine(NSString * _Nullable s, NSUInteger maxLen) {
    if (s.length == 0) return @"";
    NSString *clean = [[s stringByReplacingOccurrencesOfString:@"\n" withString:@" "]
                       stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    if (clean.length > maxLen) {
        return [[clean substringToIndex:maxLen] stringByAppendingString:@"..."];
    }
    return clean;
}

static BOOL LGT_ContainsAnyKeyword(NSString * _Nullable str, NSArray<NSString *> *keywords) {
    if (str.length == 0) return NO;
    NSString *low = str.lowercaseString;
    for (NSString *kw in keywords) {
        if ([low containsString:kw.lowercaseString]) return YES;
    }
    return NO;
}

static NSString *LGT_SafeInvokeZeroArgGetter(id obj, SEL sel) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod([obj class], sel);
    if (!m || method_getNumberOfArguments(m) != 2) return nil;

    char *retType = method_copyReturnType(m);
    if (!retType) return nil;

    NSString *result = nil;
    @try {
        char t = retType[0];
        if (t == '@') {
            id val = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
            result = val ? [val description] : @"nil";
        } else if (t == 'B' || t == 'c') {
            BOOL b = ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
            result = b ? @"YES" : @"NO";
        } else if (t == 'd') {
            double d = ((double (*)(id, SEL))objc_msgSend)(obj, sel);
            result = [NSString stringWithFormat:@"%.2f", d];
        } else if (t == 'f') {
            float f = ((float (*)(id, SEL))objc_msgSend)(obj, sel);
            result = [NSString stringWithFormat:@"%.2f", f];
        } else if (t == 'q' || t == 'i' || t == 'l') {
            long long v = ((long long (*)(id, SEL))objc_msgSend)(obj, sel);
            result = [NSString stringWithFormat:@"%lld", v];
        } else if (t == 'Q' || t == 'I' || t == 'L') {
            unsigned long long v = ((unsigned long long (*)(id, SEL))objc_msgSend)(obj, sel);
            result = [NSString stringWithFormat:@"%llu", v];
        } else if (strncmp(retType, "{CGRect", 7) == 0) {
            CGRect r = ((CGRect (*)(id, SEL))objc_msgSend)(obj, sel);
            result = NSStringFromCGRect(r);
        } else if (strncmp(retType, "{UIEdgeInsets", 13) == 0) {
            UIEdgeInsets e = ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(obj, sel);
            result = NSStringFromUIEdgeInsets(e);
        }
    } @catch (NSException *ex) {
        result = [NSString stringWithFormat:@"<EXC:%@>", ex.name];
    }
    free(retType);
    return result;
}

static UIViewController * _Nullable LGT_NearestViewController(UIView *view) {
    UIResponder *resp = view.nextResponder;
    NSUInteger steps = 0;
    while (resp && steps < 12) {
        if ([resp isKindOfClass:[UIViewController class]]) {
            return (UIViewController *)resp;
        }
        if ([resp isKindOfClass:[UIWindow class]]) break;
        resp = resp.nextResponder;
        steps++;
    }
    return nil;
}

static BOOL LGT_IsInsideListCell(UIView *view) {
    UIView *cur = view;
    NSUInteger steps = 0;
    while (cur && steps < 6) {
        if ([cur isKindOfClass:[UITableViewCell class]] ||
            [cur isKindOfClass:[UICollectionViewCell class]]) {
            return YES;
        }
        cur = cur.superview;
        steps++;
    }
    return NO;
}

static NSString *LGT_DescribeGestures(UIView *view) {
    if (view.gestureRecognizers.count == 0) return @"";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        NSString *grName = NSStringFromClass([gr class]);
        NSString *ta = @"";
        @try {
            Ivar targetsIvar = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
            if (targetsIvar) {
                id targets = object_getIvar(gr, targetsIvar);
                if ([targets isKindOfClass:[NSArray class]]) {
                    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
                    for (id container in (NSArray *)targets) {
                        Ivar tIvar = class_getInstanceVariable([container class], "_target");
                        Ivar aIvar = class_getInstanceVariable([container class], "_action");
                        if (!tIvar || !aIvar) continue;
                        id target = object_getIvar(container, tIvar);
                        ptrdiff_t offset = ivar_getOffset(aIvar);
                        SEL action = *(SEL *)((const char *)(__bridge const void *)container + offset);
                        if (target && action) {
                            [pairs addObject:[NSString stringWithFormat:@"%@.%@",
                                              NSStringFromClass([target class]),
                                              NSStringFromSelector(action)]];
                        }
                    }
                    if (pairs.count > 0) {
                        ta = [NSString stringWithFormat:@"(%@)", [pairs componentsJoinedByString:@","]];
                    }
                }
            }
        } @catch (NSException * __unused ex) {
        }
        [parts addObject:[NSString stringWithFormat:@"%@%s%@",
                          grName, gr.enabled ? "" : "[dis]", ta]];
    }
    return [parts componentsJoinedByString:@";"];
}

static NSString *LGT_DescribeControlTargets(UIControl *ctrl) {
    if (!ctrl) return @"";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    UIControlEvents events = ctrl.allControlEvents;
    for (id target in ctrl.allTargets) {
        NSArray<NSString *> *actions = [ctrl actionsForTarget:target forControlEvent:events];
        if (actions.count == 0) {
            actions = [ctrl actionsForTarget:target forControlEvent:UIControlEventTouchUpInside];
        }
        NSString *tName = NSStringFromClass([target class]);
        if (actions.count > 0) {
            [parts addObject:[NSString stringWithFormat:@"%@.%@", tName, [actions componentsJoinedByString:@","]]];
        } else {
            [parts addObject:tName];
        }
    }
    return [parts componentsJoinedByString:@";"];
}

static NSString *LGT_ViewSummaryLine(UIView *v, UIView *root) {
    CGRect f = [v convertRect:v.bounds toView:root];
    NSMutableString *extra = [NSMutableString string];

    if ([v.nextResponder isKindOfClass:[UIViewController class]]) {
        [extra appendFormat:@" vc=%@", NSStringFromClass([v.nextResponder class])];
    }
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = LGT_TruncateSingleLine(((UILabel *)v).text ?: ((UILabel *)v).attributedText.string, 32);
        if (t.length > 0) [extra appendFormat:@" txt=\"%@\"", t];
    } else if ([v isKindOfClass:[UIImageView class]]) {
        UIImage *img = ((UIImageView *)v).image;
        if (img) {
            [extra appendFormat:@" img=%.0fx%.0f", img.size.width, img.size.height];
        } else {
            [extra appendString:@" img=nil"];
        }
    } else if ([v isKindOfClass:[UIVisualEffectView class]]) {
        UIVisualEffect *eff = ((UIVisualEffectView *)v).effect;
        [extra appendFormat:@" eff=%@", eff ? NSStringFromClass([eff class]) : @"nil"];
    } else if ([v isKindOfClass:[UIControl class]]) {
        NSString *ta = LGT_DescribeControlTargets((UIControl *)v);
        [extra appendFormat:@" ctrl%@", ta.length > 0 ? [NSString stringWithFormat:@"(%@)", ta] : @""];
    }

    if (v.gestureRecognizers.count > 0) {
        [extra appendFormat:@" gest=[%@]", LGT_DescribeGestures(v)];
    }
    if (v.accessibilityLabel.length > 0) {
        [extra appendFormat:@" a11y=\"%@\"", LGT_TruncateSingleLine(v.accessibilityLabel, 24)];
    }
    if (v.accessibilityIdentifier.length > 0) {
        [extra appendFormat:@" aid=%@", LGT_TruncateSingleLine(v.accessibilityIdentifier, 24)];
    }
    if (v.layer.cornerRadius > 0.5) {
        [extra appendFormat:@" cr=%.1f", v.layer.cornerRadius];
    }

    NSString *lbg = v.layer.backgroundColor ? [NSString stringWithFormat:@" lbg=%@", LGT_HexCGColor(v.layer.backgroundColor)] : @"";
    return [NSString stringWithFormat:@"%@ (%.0f,%.0f %.0fx%.0f) bg=%@%@ opq=%d a=%.2f clip=%d al=%d sab=%.0f%s%@",
            NSStringFromClass([v class]),
            f.origin.x, f.origin.y, f.size.width, f.size.height,
            LGT_HexColor(v.backgroundColor),
            lbg,
            v.opaque ? 1 : 0,
            v.alpha,
            v.clipsToBounds ? 1 : 0,
            v.translatesAutoresizingMaskIntoConstraints ? 0 : 1,
            v.safeAreaInsets.bottom,
            v.hidden ? " HID" : "",
            extra];
}

#pragma mark - 报告各模块采集

static UIViewController * _Nullable LGT_FindVCByClass(UIViewController *root, Class targetCls) {
    if (!root || !targetCls) return nil;
    if ([root isKindOfClass:targetCls]) return root;
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *found = LGT_FindVCByClass(child, targetCls);
        if (found) return found;
    }
    if (root.presentedViewController) {
        UIViewController *found = LGT_FindVCByClass(root.presentedViewController, targetCls);
        if (found) return found;
    }
    return nil;
}

static UIView * _Nullable LGT_FindFirstViewByClass(UIView *root, Class targetCls) {
    if (!root || !targetCls) return nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    NSUInteger count = 0;
    while (q.count > 0 && count < 600) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        count++;
        if ([v isKindOfClass:targetCls]) return v;
        [q addObjectsFromArray:v.subviews];
    }
    return nil;
}

static void LGT_AppendEnvironmentSection(UIWindow *window, NSMutableArray<NSString *> *lines) {
    [lines addObject:@"=== 1. 环境与窗口 ==="];
    UIScreen *scr = window.screen ?: UIScreen.mainScreen;
    [lines addObject:[NSString stringWithFormat:@"screen=%.0fx%.0f scale=%.0f winBounds=%@ winSafe=%@",
                      scr.bounds.size.width, scr.bounds.size.height, scr.scale,
                      NSStringFromCGRect(window.bounds),
                      NSStringFromUIEdgeInsets(window.safeAreaInsets)]];
    [lines addObject:[NSString stringWithFormat:@"UIGlassEffect=%d UIGlassContainerEffect=%d UITab=%d",
                      NSClassFromString(@"UIGlassEffect") != nil ? 1 : 0,
                      NSClassFromString(@"UIGlassContainerEffect") != nil ? 1 : 0,
                      NSClassFromString(@"UITab") != nil ? 1 : 0]];

    UIViewController *rootVC = window.rootViewController;
    UIViewController *topVC = rootVC ? LGT_TopMostViewController(rootVC) : nil;
    [lines addObject:[NSString stringWithFormat:@"rootVC=%@ topVC=%@",
                      rootVC ? NSStringFromClass([rootVC class]) : @"nil",
                      topVC ? NSStringFromClass([topVC class]) : @"nil"]];

    Class homeCls = NSClassFromString(@"QKCloudHomePageViewController");
    UIViewController *homeVC = homeCls ? LGT_FindVCByClass(rootVC, homeCls) : nil;
    if (!homeVC) {
        Class barCls = NSClassFromString(@"QKCloudHomeBottomBar");
        UIView *bar = barCls ? LGT_FindFirstViewByClass(window, barCls) : nil;
        if (bar) homeVC = LGT_NearestViewController(bar);
    }
    if (homeVC) {
        [lines addObject:[NSString stringWithFormat:@"homeVC=%@ tabIdx=%@ lastTabIdx=%@ barH=%@ asab=%.0f",
                          NSStringFromClass([homeVC class]),
                          LGT_SafeInvokeZeroArgGetter(homeVC, NSSelectorFromString(@"tabIndex")) ?: @"?",
                          LGT_SafeInvokeZeroArgGetter(homeVC, NSSelectorFromString(@"lastTabIndex")) ?: @"?",
                          LGT_SafeInvokeZeroArgGetter(homeVC, NSSelectorFromString(@"bottomBarHeight")) ?: @"?",
                          homeVC.additionalSafeAreaInsets.bottom]];
        for (UIViewController *child in homeVC.childViewControllers) {
            CGRect f = child.isViewLoaded ? [child.view convertRect:child.view.bounds toView:window] : CGRectZero;
            [lines addObject:[NSString stringWithFormat:@"  childVC: %@ loaded=%d frame=(%.0f,%.0f %.0fx%.0f) sab=%.0f asab=%.0f hid=%d bg=%@",
                              NSStringFromClass([child class]),
                              child.isViewLoaded ? 1 : 0,
                              f.origin.x, f.origin.y, f.size.width, f.size.height,
                              child.isViewLoaded ? child.view.safeAreaInsets.bottom : 0.0,
                              child.additionalSafeAreaInsets.bottom,
                              (child.isViewLoaded && child.view.hidden) ? 1 : 0,
                              child.isViewLoaded ? LGT_HexColor(child.view.backgroundColor) : @"n/a"]];
        }
    }
}

static void LGT_AppendPlusCandidatesSection(UIWindow *window,
                                            NSMutableArray<NSString *> *lines,
                                            NSMutableSet<NSString *> *interestingClasses) {
    [lines addObject:@""];
    [lines addObject:@"=== 2. 疑似首页「+」号与悬浮交互控件 ==="];

    CGFloat winH = window.bounds.size.height;
    NSArray<NSString *> *nameKeywords = @[@"add", @"plus", @"create", @"fab", @"float", @"more", @"action", @"menu", @"upload", @"btn", @"button", @"pop", @"entry"];
    NSArray<NSString *> *textKeywords = @[@"+", @"＋", @"添加", @"新建", @"上传", @"更多"];

    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:window];
    NSMutableArray<UIView *> *matches = [NSMutableArray array];
    NSUInteger visited = 0;

    while (q.count > 0 && visited < 900) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        visited++;

        if (v.tag == LGTNativeTabBarTag || v.tag == LGTGlassViewTag) continue;
        if (v != window && (v.hidden || v.alpha <= 0.05)) continue;

        CGRect f = [v convertRect:v.bounds toView:window];
        BOOL inCell = LGT_IsInsideListCell(v);
        BOOL compact = (f.size.width >= 18.0 && f.size.width <= 130.0 && f.size.height >= 18.0 && f.size.height <= 130.0);
        BOOL inLowerHalf = (f.origin.y >= winH * 0.45 && f.origin.y <= winH);
        BOOL hasTapOrCtrl = [v isKindOfClass:[UIControl class]] || v.gestureRecognizers.count > 0;
        NSString *clsName = NSStringFromClass([v class]);
        BOOL clsHit = LGT_ContainsAnyKeyword(clsName, nameKeywords);
        BOOL a11yHit = LGT_ContainsAnyKeyword(v.accessibilityLabel, textKeywords) ||
                       LGT_ContainsAnyKeyword(v.accessibilityIdentifier, nameKeywords);
        BOOL txtHit = ([v isKindOfClass:[UILabel class]] && LGT_ContainsAnyKeyword(((UILabel *)v).text, textKeywords));
        BOOL roundedFloating = (v.layer.cornerRadius >= 12.0 && compact && inLowerHalf);

        BOOL shouldRecord = NO;
        if (v != window && !inCell) {
            if ((hasTapOrCtrl && (compact || inLowerHalf)) ||
                (clsHit && compact) ||
                a11yHit ||
                txtHit ||
                roundedFloating) {
                shouldRecord = YES;
            }
        }

        if (shouldRecord && matches.count < 28) {
            [matches addObject:v];
            if ([clsName hasPrefix:@"QK"]) {
                [interestingClasses addObject:clsName];
            }
        }

        [q addObjectsFromArray:v.subviews];
    }

    if (matches.count == 0) {
        [lines addObject:@"(未命中明显的独立交互或 + 号候选视图)"];
        return;
    }

    for (NSUInteger i = 0; i < matches.count; i++) {
        UIView *v = matches[i];
        [lines addObject:[NSString stringWithFormat:@"#%lu %@", (unsigned long)(i + 1), LGT_ViewSummaryLine(v, window)]];

        UIView *p = v.superview;
        for (NSUInteger up = 1; p && up <= 4; up++) {
            NSString *pCls = NSStringFromClass([p class]);
            if ([pCls hasPrefix:@"QK"]) [interestingClasses addObject:pCls];
            CGRect pf = [p convertRect:p.bounds toView:window];
            UIViewController *pvc = ([p.nextResponder isKindOfClass:[UIViewController class]]) ? (UIViewController *)p.nextResponder : nil;
            [lines addObject:[NSString stringWithFormat:@"   up%lu: %@ (%.0f,%.0f %.0fx%.0f)%@",
                              (unsigned long)up, pCls, pf.origin.x, pf.origin.y, pf.size.width, pf.size.height,
                              pvc ? [NSString stringWithFormat:@" vc=%@", NSStringFromClass([pvc class])] : @""]];
            if (p == window) break;
            p = p.superview;
        }

        NSUInteger shownSub = 0;
        for (UIView *sub in v.subviews) {
            if (shownSub >= 4) break;
            [lines addObject:[NSString stringWithFormat:@"   sub: %@", LGT_ViewSummaryLine(sub, window)]];
            shownSub++;
        }
    }
}

static void LGT_AppendScrollViewsSection(UIWindow *window, NSMutableArray<NSString *> *lines) {
    [lines addObject:@""];
    [lines addObject:@"=== 3. 滚动视图与网页容器 ==="];

    Class wkCls = NSClassFromString(@"WKWebView");
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:window];
    NSUInteger found = 0;
    NSUInteger visited = 0;

    while (q.count > 0 && visited < 900 && found < 20) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        visited++;

        if (v.tag == LGTNativeTabBarTag || v.tag == LGTGlassViewTag) continue;

        BOOL isScroll = [v isKindOfClass:[UIScrollView class]];
        BOOL isWK = (wkCls && [v isKindOfClass:wkCls]);
        if (isScroll || isWK) {
            found++;
            CGRect f = [v convertRect:v.bounds toView:window];
            UIViewController *vc = LGT_NearestViewController(v);
            if (isScroll) {
                UIScrollView *sv = (UIScrollView *)v;
                [lines addObject:[NSString stringWithFormat:@"#%lu %@ (%.0f,%.0f %.0fx%.0f) content=%.0fx%.0f off=(%.0f,%.0f) ins=(t=%.0f,b=%.0f) adj=(t=%.0f,b=%.0f) page=%d scr=%d hid=%d a=%.2f del=%@ vc=%@",
                                  (unsigned long)found,
                                  NSStringFromClass([sv class]),
                                  f.origin.x, f.origin.y, f.size.width, f.size.height,
                                  sv.contentSize.width, sv.contentSize.height,
                                  sv.contentOffset.x, sv.contentOffset.y,
                                  sv.contentInset.top, sv.contentInset.bottom,
                                  sv.adjustedContentInset.top, sv.adjustedContentInset.bottom,
                                  sv.pagingEnabled ? 1 : 0,
                                  sv.scrollEnabled ? 1 : 0,
                                  sv.hidden ? 1 : 0,
                                  sv.alpha,
                                  sv.delegate ? NSStringFromClass([sv.delegate class]) : @"nil",
                                  vc ? NSStringFromClass([vc class]) : @"nil"]];
            } else {
                [lines addObject:[NSString stringWithFormat:@"#%lu %@ (%.0f,%.0f %.0fx%.0f) hid=%d a=%.2f vc=%@",
                                  (unsigned long)found,
                                  NSStringFromClass([v class]),
                                  f.origin.x, f.origin.y, f.size.width, f.size.height,
                                  v.hidden ? 1 : 0, v.alpha,
                                  vc ? NSStringFromClass([vc class]) : @"nil"]];
            }
            UIView *p = v.superview;
            for (NSUInteger up = 1; p && up <= 3; up++) {
                CGRect pf = [p convertRect:p.bounds toView:window];
                [lines addObject:[NSString stringWithFormat:@"   up%lu: %@ (%.0f,%.0f %.0fx%.0f)",
                                  (unsigned long)up, NSStringFromClass([p class]),
                                  pf.origin.x, pf.origin.y, pf.size.width, pf.size.height]];
                if (p == window) break;
                p = p.superview;
            }
        }

        [q addObjectsFromArray:v.subviews];
    }

    if (found == 0) {
        [lines addObject:@"(当前窗口未发现 UIScrollView / WKWebView)"];
    }
}

static void LGT_AppendTreeRecursive(UIView *v,
                                    UIView *root,
                                    NSUInteger depth,
                                    NSUInteger maxDepth,
                                    NSMutableArray<NSString *> *lines,
                                    NSUInteger maxLines) {
    if (!v || depth > maxDepth || lines.count >= maxLines) return;
    if (v.tag == LGTNativeTabBarTag || v.tag == LGTGlassViewTag) {
        NSMutableString *pad = [NSMutableString string];
        for (NSUInteger i = 0; i < depth; i++) [pad appendString:@"  "];
        [lines addObject:[NSString stringWithFormat:@"%@%@ [LGT injected tag=%ld]",
                          pad, NSStringFromClass([v class]), (long)v.tag]];
        return;
    }

    NSMutableString *pad = [NSMutableString string];
    for (NSUInteger i = 0; i < depth; i++) [pad appendString:@"  "];
    [lines addObject:[NSString stringWithFormat:@"%@%@", pad, LGT_ViewSummaryLine(v, root)]];

    if ([v isKindOfClass:[UITableViewCell class]] ||
        [v isKindOfClass:[UICollectionViewCell class]] ||
        LGT_ContainsAnyKeyword(NSStringFromClass([v class]), @[@"WKWebView"])) {
        return;
    }

    for (UIView *sub in v.subviews) {
        if (lines.count >= maxLines) break;
        LGT_AppendTreeRecursive(sub, root, depth + 1, maxDepth, lines, maxLines);
    }
}

static void LGT_AppendHomeContainerAndBottomZone(UIWindow *window, NSMutableArray<NSString *> *lines) {
    [lines addObject:@""];
    [lines addObject:@"=== 4. 宿主容器树与底栏区域 ==="];

    Class barCls = NSClassFromString(@"QKCloudHomeBottomBar");
    UIView *bar = barCls ? LGT_FindFirstViewByClass(window, barCls) : nil;
    if (bar) {
        UIView *parent = bar.superview;
        [lines addObject:[NSString stringWithFormat:@"QKCloudHomeBottomBar: %@", LGT_ViewSummaryLine(bar, window)]];
        if (parent) {
            [lines addObject:[NSString stringWithFormat:@"bar.superview: %@", LGT_ViewSummaryLine(parent, window)]];
            for (UIView *sib in parent.subviews) {
                [lines addObject:[NSString stringWithFormat:@"  sib%@: %@",
                                  (sib == bar ? @" [BAR]" : @""),
                                  LGT_ViewSummaryLine(sib, window)]];
            }
        }
        [lines addObject:@"-- bar.layer.sublayers --"];
        for (CALayer *layer in bar.layer.sublayers) {
            [lines addObject:[NSString stringWithFormat:@"  layer: %@ frame=%@ hid=%d op=%.2f bg=%@ del=%@",
                              NSStringFromClass([layer class]),
                              NSStringFromCGRect(layer.frame),
                              layer.hidden ? 1 : 0,
                              layer.opacity,
                              LGT_HexCGColor(layer.backgroundColor),
                              layer.delegate ? NSStringFromClass([layer.delegate class]) : @"nil"]];
        }
    } else {
        [lines addObject:@"(当前页面未找到 QKCloudHomeBottomBar)"];
    }

    CGFloat winH = window.bounds.size.height;
    [lines addObject:@"-- 底部 160pt 区域内所有可见视图 --"];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    NSUInteger shownBottom = 0;
    while (q.count > 0 && visited < 700 && shownBottom < 45) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        visited++;
        if (v.tag == LGTNativeTabBarTag || v.tag == LGTGlassViewTag) continue;
        if (v != window && (v.hidden || v.alpha <= 0.01)) continue;
        if (LGT_IsInsideListCell(v)) continue;

        CGRect f = [v convertRect:v.bounds toView:window];
        if (v != window && CGRectGetMaxY(f) >= winH - 160.0 && f.origin.y >= winH - 220.0) {
            [lines addObject:[NSString stringWithFormat:@"  btm: %@", LGT_ViewSummaryLine(v, window)]];
            shownBottom++;
        }
        [q addObjectsFromArray:v.subviews];
    }

    UIViewController *homeVC = NSClassFromString(@"QKCloudHomePageViewController")
        ? LGT_FindVCByClass(window.rootViewController, NSClassFromString(@"QKCloudHomePageViewController"))
        : nil;
    UIView *treeRoot = (homeVC && homeVC.isViewLoaded) ? homeVC.view : (bar.superview ?: window.rootViewController.view);
    if (treeRoot) {
        [lines addObject:[NSString stringWithFormat:@"-- 容器视图树 (root=%@, depth<=5) --", NSStringFromClass([treeRoot class])]];
        NSUInteger limit = lines.count + 150;
        LGT_AppendTreeRecursive(treeRoot, window, 0, 5, lines, limit);
    }
}

static void LGT_AppendObjCClassSummary(Class cls, NSString * _Nullable filterCSV, NSMutableArray<NSString *> *lines) {
    if (!cls) return;
    NSArray<NSString *> *filters = filterCSV.length > 0 ? [filterCSV componentsSeparatedByString:@","] : nil;
    Class superCls = class_getSuperclass(cls);
    [lines addObject:[NSString stringWithFormat:@"class %@ : %@",
                      NSStringFromClass(cls), superCls ? NSStringFromClass(superCls) : @"nil"]];

    unsigned int pCount = 0;
    objc_property_t *props = class_copyPropertyList(cls, &pCount);
    NSMutableArray<NSString *> *pList = [NSMutableArray array];
    for (unsigned int i = 0; i < pCount && pList.count < 40; i++) {
        NSString *name = [NSString stringWithUTF8String:property_getName(props[i])];
        if (filters && !LGT_ContainsAnyKeyword(name, filters)) continue;
        [pList addObject:name];
    }
    if (props) free(props);
    if (pList.count > 0) {
        [lines addObject:[NSString stringWithFormat:@"  props: %@", [pList componentsJoinedByString:@", "]]];
    }

    unsigned int mCount = 0;
    Method *methods = class_copyMethodList(cls, &mCount);
    NSMutableArray<NSString *> *mList = [NSMutableArray array];
    for (unsigned int i = 0; i < mCount && mList.count < 55; i++) {
        NSString *name = NSStringFromSelector(method_getName(methods[i]));
        if (filters && !LGT_ContainsAnyKeyword(name, filters)) continue;
        [mList addObject:name];
    }
    if (methods) free(methods);
    if (mList.count > 0) {
        [lines addObject:[NSString stringWithFormat:@"  methods: %@", [mList componentsJoinedByString:@", "]]];
    }
}

static void LGT_AppendFlutterAndParamsSection(UIWindow *window,
                                             NSMutableSet<NSString *> *interestingClasses,
                                             NSMutableArray<NSString *> *lines) {
    [lines addObject:@""];
    [lines addObject:@"=== 5. HomeVC / Flutter 参数与类结构 ==="];

    Class homeCls = NSClassFromString(@"QKCloudHomePageViewController");
    UIViewController *homeVC = homeCls ? LGT_FindVCByClass(window.rootViewController, homeCls) : nil;
    if (homeVC) {
        NSString *ext = LGT_SafeInvokeZeroArgGetter(homeVC, NSSelectorFromString(@"flutterExtParams"));
        [lines addObject:[NSString stringWithFormat:@"flutterExtParams=%@",
                          ext.length > 0 ? LGT_TruncateSingleLine(ext, 1200) : @"nil"]];

        NSArray<NSString *> *tabKeys = @[@"flutterVCFile", @"flutterVCTransfer", @"flutterVCUser"];
        for (NSString *k in tabKeys) {
            SEL sel = NSSelectorFromString(k);
            if (![homeVC respondsToSelector:sel]) continue;
            Method m = class_getInstanceMethod([homeVC class], sel);
            if (!m || method_getNumberOfArguments(m) != 2) continue;
            char *rt = method_copyReturnType(m);
            BOOL isObj = (rt && rt[0] == '@');
            if (rt) free(rt);
            if (!isObj) continue;

            id vcObj = ((id (*)(id, SEL))objc_msgSend)(homeVC, sel);
            if (![vcObj isKindOfClass:[UIViewController class]]) {
                [lines addObject:[NSString stringWithFormat:@"  %@: nil", k]];
                continue;
            }
            UIViewController *tvc = (UIViewController *)vcObj;
            NSString *route = LGT_SafeInvokeZeroArgGetter(tvc, NSSelectorFromString(@"pageRoute"));
            NSString *pname = LGT_SafeInvokeZeroArgGetter(tvc, NSSelectorFromString(@"pageName"));
            NSString *fs = LGT_SafeInvokeZeroArgGetter(tvc, NSSelectorFromString(@"shouldUseFullScreenLayout"));
            NSString *params = LGT_SafeInvokeZeroArgGetter(tvc, NSSelectorFromString(@"params"));
            CGRect tf = tvc.isViewLoaded ? [tvc.view convertRect:tvc.view.bounds toView:window] : CGRectZero;
            [lines addObject:[NSString stringWithFormat:@"  %@: %@ route=%@ name=%@ fs=%@ frame=(%.0f,%.0f %.0fx%.0f) sab=%.0f asab=%.0f",
                              k, NSStringFromClass([tvc class]),
                              route ?: @"nil", pname ?: @"nil", fs ?: @"?",
                              tf.origin.x, tf.origin.y, tf.size.width, tf.size.height,
                              tvc.isViewLoaded ? tvc.view.safeAreaInsets.bottom : 0.0,
                              tvc.additionalSafeAreaInsets.bottom]];
            if (params.length > 0) {
                [lines addObject:[NSString stringWithFormat:@"    params=%@", LGT_TruncateSingleLine(params, 700)]];
            }
        }

        LGT_AppendObjCClassSummary([homeVC class],
                                   @"bottom,bar,tab,flutter,ext,param,add,plus,home,scroll,float,search,minimiz,collapse",
                                   lines);
    }

    for (NSString *clsName in [interestingClasses.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        Class c = NSClassFromString(clsName);
        if (c) {
            LGT_AppendObjCClassSummary(c, nil, lines);
        }
    }
}

static void LGT_AppendIOS26APISection(NSMutableArray<NSString *> *lines) {
    [lines addObject:@""];
    [lines addObject:@"=== 6. iOS 26 Glass / TabBar 可用 API ==="];
    LGT_AppendObjCClassSummary(NSClassFromString(@"UIGlassEffect"), nil, lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"UIGlassContainerEffect"), nil, lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"UITab"), @"title,image,place,hide,hidden,glass,badge,control", lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"UITabBar"), @"minimiz,collapse,glass,platter,accessory,scroll,compact,item,bar,layout,trait", lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"UITabBarController"), @"minimiz,collapse,bottom,accessory,sidebar,tab,glass,mode", lines);
}

#pragma mark - Flutter 通道与容器运行时探测

typedef void (^LGTFlutterResultBlock)(id _Nullable result);
typedef void (^LGTFlutterMethodHandlerBlock)(id call, LGTFlutterResultBlock result);
typedef void (^LGTFlutterBasicHandlerBlock)(id _Nullable message, LGTFlutterResultBlock reply);

static void (*gOrigMCInvoke)(id, SEL, NSString *, id _Nullable) = NULL;
static void (*gOrigMCInvokeResult)(id, SEL, NSString *, id _Nullable, LGTFlutterResultBlock _Nullable) = NULL;
static void (*gOrigMCSetHandler)(id, SEL, LGTFlutterMethodHandlerBlock _Nullable) = NULL;

static void (*gOrigBCSend)(id, SEL, id _Nullable) = NULL;
static void (*gOrigBCSendReply)(id, SEL, id _Nullable, LGTFlutterResultBlock _Nullable) = NULL;
static void (*gOrigBCSetHandler)(id, SEL, LGTFlutterBasicHandlerBlock _Nullable) = NULL;

static double (*gOrigHomeVCBottomBarHeight)(id, SEL) = NULL;
static void (*gOrigHomeVCSetFlutterParams)(id, SEL, id _Nullable) = NULL;
static void (*gOrigHomeVCNotifySwitchObj)(id, SEL, id _Nullable) = NULL;
static void (*gOrigHomeVCNotifySwitchInt)(id, SEL, long long) = NULL;

static __thread int tLGTMCInvokeDepth = 0;
static __thread int tLGTBCSendDepth = 0;

static NSMutableArray<NSString *> *LGT_FlutterProbeLogs(void) {
    static NSMutableArray<NSString *> *buf = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        buf = [NSMutableArray array];
    });
    return buf;
}

static NSMutableSet<NSString *> *LGT_SeenFlutterChannels(void) {
    static NSMutableSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSMutableSet set];
    });
    return set;
}

static void LGT_AppendFlutterProbeLog(NSString *line) {
    if (line.length == 0) return;
    NSMutableArray<NSString *> *buf = LGT_FlutterProbeLogs();
    @synchronized (buf) {
        [buf addObject:line];
        while (buf.count > 120) {
            [buf removeObjectAtIndex:0];
        }
    }
}

static void LGT_RecordSeenChannel(NSString * _Nullable name) {
    if (name.length == 0) return;
    NSMutableSet<NSString *> *set = LGT_SeenFlutterChannels();
    @synchronized (set) {
        if (set.count < 100) {
            [set addObject:name];
        }
    }
}

static void LGT_ClearFlutterProbeLogs(void) {
    NSMutableArray<NSString *> *buf = LGT_FlutterProbeLogs();
    @synchronized (buf) {
        [buf removeAllObjects];
    }
}

static id _Nullable LGT_SafeObjGetter(id obj, NSString *selName) {
    if (!obj || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod([obj class], sel);
    if (!m || method_getNumberOfArguments(m) != 2) return nil;
    char *rt = method_copyReturnType(m);
    BOOL isObj = (rt && rt[0] == '@');
    if (rt) free(rt);
    if (!isObj) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (NSException * __unused ex) {
        return nil;
    }
}

static NSString *LGT_ChannelNameOf(id channel) {
    id name = LGT_SafeObjGetter(channel, @"name");
    if ([name isKindOfClass:[NSString class]] && ((NSString *)name).length > 0) {
        return (NSString *)name;
    }
    @try {
        Ivar iv = class_getInstanceVariable([channel class], "_name");
        if (iv) {
            id ivVal = object_getIvar(channel, iv);
            if ([ivVal isKindOfClass:[NSString class]] && ((NSString *)ivVal).length > 0) {
                return (NSString *)ivVal;
            }
        }
    } @catch (NSException * __unused ex) {
    }
    return NSStringFromClass([channel class]);
}

static BOOL LGT_ShouldLogChannelTraffic(NSString * _Nullable name) {
    if (name.length == 0) return YES;
    static NSArray<NSString *> *noisy = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        noisy = @[
            @"flutter/keyevent",
            @"flutter/mousecursor",
            @"flutter/accessibility",
            @"flutter/textinput",
            @"flutter/skia",
            @"flutter/deferredcomponent",
            @"flutter/spellcheck",
            @"flutter/scribe"
        ];
    });
    for (NSString *n in noisy) {
        if ([name isEqualToString:n]) return NO;
    }
    return YES;
}

static NSString *LGT_FormatProbeValue(id _Nullable val) {
    if (!val || val == [NSNull null]) return @"nil";
    if ([val isKindOfClass:[NSData class]]) {
        NSData *d = (NSData *)val;
        const uint8_t *bytes = (const uint8_t *)d.bytes;
        NSUInteger n = MIN(d.length, (NSUInteger)16);
        NSMutableString *hex = [NSMutableString stringWithCapacity:n * 2];
        for (NSUInteger i = 0; i < n; i++) {
            [hex appendFormat:@"%02X", bytes[i]];
        }
        return [NSString stringWithFormat:@"<NSData len=%lu hex=%@%s>",
                (unsigned long)d.length, hex, d.length > 16 ? "..." : ""];
    }
    return LGT_TruncateSingleLine([val description], 260);
}

static void hook_mc_invokeMethod(id self, SEL _cmd, NSString *method, id _Nullable arguments) {
    NSString *ch = LGT_ChannelNameOf(self);
    LGT_RecordSeenChannel([NSString stringWithFormat:@"MC:%@", ch]);
    BOOL shouldLog = (tLGTMCInvokeDepth == 0 && LGT_ShouldLogChannelTraffic(ch));
    if (shouldLog) {
        LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[MC N->D] %@ :: %@(%@)",
                                   ch, method ?: @"?", LGT_FormatProbeValue(arguments)]);
    }
    tLGTMCInvokeDepth++;
    @try {
        if (gOrigMCInvoke) {
            gOrigMCInvoke(self, _cmd, method, arguments);
        }
    } @finally {
        tLGTMCInvokeDepth--;
    }
}

static void hook_mc_invokeMethodResult(id self,
                                       SEL _cmd,
                                       NSString *method,
                                       id _Nullable arguments,
                                       LGTFlutterResultBlock _Nullable callback) {
    NSString *ch = LGT_ChannelNameOf(self);
    LGT_RecordSeenChannel([NSString stringWithFormat:@"MC:%@", ch]);
    BOOL shouldLog = (tLGTMCInvokeDepth == 0 && LGT_ShouldLogChannelTraffic(ch));
    if (shouldLog) {
        LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[MC N->D] %@ :: %@(%@)",
                                   ch, method ?: @"?", LGT_FormatProbeValue(arguments)]);
    }

    LGTFlutterResultBlock origCb = [callback copy];
    LGTFlutterResultBlock forwardCb = origCb;
    if (shouldLog && origCb) {
        NSString *chCopy = [ch copy];
        NSString *mCopy = [method copy];
        forwardCb = ^(id _Nullable res) {
            LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[MC D=>N] %@ :: %@ -> %@",
                                       chCopy, mCopy ?: @"?", LGT_FormatProbeValue(res)]);
            origCb(res);
        };
    }

    tLGTMCInvokeDepth++;
    @try {
        if (gOrigMCInvokeResult) {
            gOrigMCInvokeResult(self, _cmd, method, arguments, forwardCb);
        }
    } @finally {
        tLGTMCInvokeDepth--;
    }
}

static void hook_mc_setMethodCallHandler(id self, SEL _cmd, LGTFlutterMethodHandlerBlock _Nullable handler) {
    NSString *ch = LGT_ChannelNameOf(self);
    LGT_RecordSeenChannel([NSString stringWithFormat:@"MC:%@ (handler=%d)", ch, handler ? 1 : 0]);
    if (!handler) {
        if (gOrigMCSetHandler) gOrigMCSetHandler(self, _cmd, nil);
        return;
    }

    LGTFlutterMethodHandlerBlock origHandler = [handler copy];
    NSString *chCopy = [ch copy];
    LGTFlutterMethodHandlerBlock wrapped = ^(id call, LGTFlutterResultBlock result) {
        id mNameObj = LGT_SafeObjGetter(call, @"method");
        NSString *mName = [mNameObj isKindOfClass:[NSString class]] ? (NSString *)mNameObj : @"?";
        id args = LGT_SafeObjGetter(call, @"arguments");
        BOOL logThis = LGT_ShouldLogChannelTraffic(chCopy);
        if (logThis) {
            LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[MC D->N] %@ :: %@(%@)",
                                       chCopy, mName, LGT_FormatProbeValue(args)]);
        }

        LGTFlutterResultBlock origRes = [result copy];
        LGTFlutterResultBlock wrappedRes = origRes;
        if (logThis && origRes) {
            wrappedRes = ^(id _Nullable res) {
                LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[MC N=>D] %@ :: %@ => %@",
                                           chCopy, mName, LGT_FormatProbeValue(res)]);
                origRes(res);
            };
        }
        origHandler(call, wrappedRes);
    };

    if (gOrigMCSetHandler) {
        gOrigMCSetHandler(self, _cmd, wrapped);
    }
}

static void hook_bc_sendMessage(id self, SEL _cmd, id _Nullable message) {
    NSString *ch = LGT_ChannelNameOf(self);
    LGT_RecordSeenChannel([NSString stringWithFormat:@"BC:%@", ch]);
    BOOL shouldLog = (tLGTBCSendDepth == 0 && LGT_ShouldLogChannelTraffic(ch));
    if (shouldLog) {
        LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[BC N->D] %@ :: %@",
                                   ch, LGT_FormatProbeValue(message)]);
    }
    tLGTBCSendDepth++;
    @try {
        if (gOrigBCSend) {
            gOrigBCSend(self, _cmd, message);
        }
    } @finally {
        tLGTBCSendDepth--;
    }
}

static void hook_bc_sendMessageReply(id self,
                                     SEL _cmd,
                                     id _Nullable message,
                                     LGTFlutterResultBlock _Nullable callback) {
    NSString *ch = LGT_ChannelNameOf(self);
    LGT_RecordSeenChannel([NSString stringWithFormat:@"BC:%@", ch]);
    BOOL shouldLog = (tLGTBCSendDepth == 0 && LGT_ShouldLogChannelTraffic(ch));
    if (shouldLog) {
        LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[BC N->D] %@ :: %@",
                                   ch, LGT_FormatProbeValue(message)]);
    }
    LGTFlutterResultBlock origCb = [callback copy];
    LGTFlutterResultBlock forwardCb = origCb;
    if (shouldLog && origCb) {
        NSString *chCopy = [ch copy];
        forwardCb = ^(id _Nullable reply) {
            LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[BC D=>N] %@ -> %@",
                                       chCopy, LGT_FormatProbeValue(reply)]);
            origCb(reply);
        };
    }
    tLGTBCSendDepth++;
    @try {
        if (gOrigBCSendReply) {
            gOrigBCSendReply(self, _cmd, message, forwardCb);
        }
    } @finally {
        tLGTBCSendDepth--;
    }
}

static void hook_bc_setMessageHandler(id self, SEL _cmd, LGTFlutterBasicHandlerBlock _Nullable handler) {
    NSString *ch = LGT_ChannelNameOf(self);
    LGT_RecordSeenChannel([NSString stringWithFormat:@"BC:%@ (handler=%d)", ch, handler ? 1 : 0]);
    if (!handler) {
        if (gOrigBCSetHandler) gOrigBCSetHandler(self, _cmd, nil);
        return;
    }

    LGTFlutterBasicHandlerBlock origHandler = [handler copy];
    NSString *chCopy = [ch copy];
    LGTFlutterBasicHandlerBlock wrapped = ^(id _Nullable message, LGTFlutterResultBlock reply) {
        BOOL logThis = LGT_ShouldLogChannelTraffic(chCopy);
        if (logThis) {
            LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[BC D->N] %@ :: %@",
                                       chCopy, LGT_FormatProbeValue(message)]);
        }
        LGTFlutterResultBlock origReply = [reply copy];
        LGTFlutterResultBlock wrappedReply = origReply;
        if (logThis && origReply) {
            wrappedReply = ^(id _Nullable r) {
                LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[BC N=>D] %@ => %@",
                                           chCopy, LGT_FormatProbeValue(r)]);
                origReply(r);
            };
        }
        origHandler(message, wrappedReply);
    };

    if (gOrigBCSetHandler) {
        gOrigBCSetHandler(self, _cmd, wrapped);
    }
}

static double hook_homeVC_bottomBarHeight(id self, SEL _cmd) {
    double orig = gOrigHomeVCBottomBarHeight ? gOrigHomeVCBottomBarHeight(self, _cmd) : 0.0;
    LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[HomeVC] bottomBarHeight -> %.2f", orig]);
    return orig;
}

static void hook_homeVC_setFlutterParams(id self, SEL _cmd, id _Nullable params) {
    LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[HomeVC] setFlutterPageParams: %@",
                               LGT_FormatProbeValue(params)]);
    if (gOrigHomeVCSetFlutterParams) {
        gOrigHomeVCSetFlutterParams(self, _cmd, params);
    }
}

static void hook_homeVC_notifySwitchObj(id self, SEL _cmd, id _Nullable arg) {
    LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[HomeVC] notifyFlutterPageSwitch: %@",
                               LGT_FormatProbeValue(arg)]);
    if (gOrigHomeVCNotifySwitchObj) {
        gOrigHomeVCNotifySwitchObj(self, _cmd, arg);
    }
}

static void hook_homeVC_notifySwitchInt(id self, SEL _cmd, long long arg) {
    LGT_AppendFlutterProbeLog([NSString stringWithFormat:@"[HomeVC] notifyFlutterPageSwitch: %lld", arg]);
    if (gOrigHomeVCNotifySwitchInt) {
        gOrigHomeVCNotifySwitchInt(self, _cmd, arg);
    }
}

static BOOL LGT_CheckMethodArgCountAndChar(Class cls, SEL sel, unsigned int expectedArgs, int argIndex, const char *allowedChars) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != expectedArgs) return NO;
    char *t = (argIndex < 0) ? method_copyReturnType(m) : method_copyArgumentType(m, (unsigned int)argIndex);
    BOOL ok = (t != NULL && strchr(allowedChars, t[0]) != NULL);
    if (t) free(t);
    return ok;
}

static void LGT_InstallFlutterProbeHooksIfAvailable(void) {
    static BOOL sMCHooked = NO;
    static BOOL sBCHooked = NO;
    static BOOL sHomeVCHooked = NO;

    if (!sMCHooked) {
        Class mcCls = NSClassFromString(@"FlutterMethodChannel");
        if (mcCls) {
            sMCHooked = YES;
            if (LGT_CheckMethodArgCountAndChar(mcCls, @selector(invokeMethod:arguments:), 4, 2, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(mcCls, @selector(invokeMethod:arguments:), (IMP)hook_mc_invokeMethod, &orig)) {
                    gOrigMCInvoke = (void (*)(id, SEL, NSString *, id))orig;
                }
            }
            if (LGT_CheckMethodArgCountAndChar(mcCls, @selector(invokeMethod:arguments:result:), 5, 4, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(mcCls, @selector(invokeMethod:arguments:result:), (IMP)hook_mc_invokeMethodResult, &orig)) {
                    gOrigMCInvokeResult = (void (*)(id, SEL, NSString *, id, LGTFlutterResultBlock))orig;
                }
            }
            if (LGT_CheckMethodArgCountAndChar(mcCls, @selector(setMethodCallHandler:), 3, 2, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(mcCls, @selector(setMethodCallHandler:), (IMP)hook_mc_setMethodCallHandler, &orig)) {
                    gOrigMCSetHandler = (void (*)(id, SEL, LGTFlutterMethodHandlerBlock))orig;
                }
            }
        }
    }

    if (!sBCHooked) {
        Class bcCls = NSClassFromString(@"FlutterBasicMessageChannel");
        if (bcCls) {
            sBCHooked = YES;
            if (LGT_CheckMethodArgCountAndChar(bcCls, @selector(sendMessage:), 3, 2, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(bcCls, @selector(sendMessage:), (IMP)hook_bc_sendMessage, &orig)) {
                    gOrigBCSend = (void (*)(id, SEL, id))orig;
                }
            }
            if (LGT_CheckMethodArgCountAndChar(bcCls, @selector(sendMessage:reply:), 4, 3, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(bcCls, @selector(sendMessage:reply:), (IMP)hook_bc_sendMessageReply, &orig)) {
                    gOrigBCSendReply = (void (*)(id, SEL, id, LGTFlutterResultBlock))orig;
                }
            }
            if (LGT_CheckMethodArgCountAndChar(bcCls, @selector(setMessageHandler:), 3, 2, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(bcCls, @selector(setMessageHandler:), (IMP)hook_bc_setMessageHandler, &orig)) {
                    gOrigBCSetHandler = (void (*)(id, SEL, LGTFlutterBasicHandlerBlock))orig;
                }
            }
        }
    }

    if (!sHomeVCHooked) {
        Class homeVCCls = NSClassFromString(@"QKCloudHomePageViewController");
        if (homeVCCls) {
            sHomeVCHooked = YES;
            SEL bhSel = NSSelectorFromString(@"bottomBarHeight");
            if (LGT_CheckMethodArgCountAndChar(homeVCCls, bhSel, 2, -1, "d")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(homeVCCls, bhSel, (IMP)hook_homeVC_bottomBarHeight, &orig)) {
                    gOrigHomeVCBottomBarHeight = (double (*)(id, SEL))orig;
                }
            }
            SEL spSel = NSSelectorFromString(@"setFlutterPageParams:");
            if (LGT_CheckMethodArgCountAndChar(homeVCCls, spSel, 3, 2, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(homeVCCls, spSel, (IMP)hook_homeVC_setFlutterParams, &orig)) {
                    gOrigHomeVCSetFlutterParams = (void (*)(id, SEL, id))orig;
                }
            }
            SEL nsSel = NSSelectorFromString(@"notifyFlutterPageSwitch:");
            if (LGT_CheckMethodArgCountAndChar(homeVCCls, nsSel, 3, 2, "@")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(homeVCCls, nsSel, (IMP)hook_homeVC_notifySwitchObj, &orig)) {
                    gOrigHomeVCNotifySwitchObj = (void (*)(id, SEL, id))orig;
                }
            } else if (LGT_CheckMethodArgCountAndChar(homeVCCls, nsSel, 3, 2, "qilQILBc")) {
                IMP orig = NULL;
                if (LGT_SwizzleInstanceMethod(homeVCCls, nsSel, (IMP)hook_homeVC_notifySwitchInt, &orig)) {
                    gOrigHomeVCNotifySwitchInt = (void (*)(id, SEL, long long))orig;
                }
            }
        }
    }
}

static void LGT_AppendFlutterProbeSection(UIWindow *window, NSMutableArray<NSString *> *lines) {
    [lines addObject:@""];
    [lines addObject:@"=== 7. Flutter 类结构、悬浮球管理器与通道日志 ==="];
    [lines addObject:[NSString stringWithFormat:@"ChannelClasses: FlutterMethodChannel=%d FlutterBasicMessageChannel=%d",
                      NSClassFromString(@"FlutterMethodChannel") != nil ? 1 : 0,
                      NSClassFromString(@"FlutterBasicMessageChannel") != nil ? 1 : 0]];

    LGT_AppendObjCClassSummary(NSClassFromString(@"QKCloudFloatingBallManager"), nil, lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"QKCloudFlutterTabViewController"), nil, lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"QKFlutterViewController"), nil, lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"FlutterViewControllerEx"), nil, lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"FlutterViewController"),
                               @"channel,messenger,engine,plugin,view,safe,bottom,bar,inset,metric,viewport,semantic",
                               lines);
    LGT_AppendObjCClassSummary(NSClassFromString(@"FlutterEngine"),
                               @"channel,messenger,plugin,navigation,isolate,binary,run,entry,view",
                               lines);

    Class fvCls = NSClassFromString(@"FlutterView");
    UIView *fv = fvCls ? LGT_FindFirstViewByClass(window, fvCls) : nil;
    if (fv) {
        NSArray *a11yEls = fv.accessibilityElements;
        [lines addObject:[NSString stringWithFormat:@"FlutterView runtime: subviews=%lu layers=%lu a11yCount=%lu",
                          (unsigned long)fv.subviews.count,
                          (unsigned long)fv.layer.sublayers.count,
                          (unsigned long)a11yEls.count]];
        NSUInteger lIdx = 0;
        for (CALayer *layer in fv.layer.sublayers) {
            if (lIdx >= 10) break;
            [lines addObject:[NSString stringWithFormat:@"  fv.layer[%lu]: %@ frame=%@ hid=%d op=%.2f",
                              (unsigned long)lIdx, NSStringFromClass([layer class]),
                              NSStringFromCGRect(layer.frame), layer.hidden ? 1 : 0, layer.opacity]];
            lIdx++;
        }
    }

    NSMutableSet<NSString *> *seen = LGT_SeenFlutterChannels();
    NSArray<NSString *> *sortedSeen = nil;
    @synchronized (seen) {
        sortedSeen = [seen.allObjects sortedArrayUsingSelector:@selector(compare:)];
    }
    [lines addObject:[NSString stringWithFormat:@"-- 已观测到的 Flutter 通道 (%lu) --", (unsigned long)sortedSeen.count]];
    for (NSString *ch in sortedSeen) {
        [lines addObject:[NSString stringWithFormat:@"  ch: %@", ch]];
    }

    NSMutableArray<NSString *> *buf = LGT_FlutterProbeLogs();
    NSArray<NSString *> *snap = nil;
    @synchronized (buf) {
        snap = [buf copy];
    }
    [lines addObject:[NSString stringWithFormat:@"-- 通道与参数调用流水 (%lu) --", (unsigned long)snap.count]];
    if (snap.count == 0) {
        [lines addObject:@"  (暂无记录，请先在首页/文件/传输间切换一次或滑动列表后再扫描)"];
    } else {
        for (NSString *entry in snap) {
            [lines addObject:[NSString stringWithFormat:@"  %@", entry]];
        }
    }
}

static NSString *LGT_BuildScanReportWithMode(UIWindow * _Nullable window, LGTScanMode mode) {
    LGT_InstallFlutterProbeHooksIfAvailable();
    UIWindow *targetWin = window ?: LGT_ActiveKeyWindow();
    if (!targetWin) return @"未找到活跃 UIWindow";

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableSet<NSString *> *interestingClasses = [NSMutableSet set];

    LGT_AppendEnvironmentSection(targetWin, lines);

    if (mode == LGTScanModeFull || mode == LGTScanModeHomePlusAndScroll) {
        LGT_AppendPlusCandidatesSection(targetWin, lines, interestingClasses);
        LGT_AppendScrollViewsSection(targetWin, lines);
    }
    if (mode == LGTScanModeFull || mode == LGTScanModeHomePlusAndScroll || mode == LGTScanModeBottomFooterAndFlutter) {
        LGT_AppendHomeContainerAndBottomZone(targetWin, lines);
    }
    if (mode == LGTScanModeFull || mode == LGTScanModeBottomFooterAndFlutter || mode == LGTScanModeFlutterProbe) {
        LGT_AppendFlutterAndParamsSection(targetWin, interestingClasses, lines);
        LGT_AppendFlutterProbeSection(targetWin, lines);
    }
    if (mode == LGTScanModeFull || mode == LGTScanModeIOS26GlassAPIs) {
        LGT_AppendIOS26APISection(lines);
    }

    return [lines componentsJoinedByString:@"\n"];
}

NSString *LGT_BuildPageScanReport(UIWindow * _Nullable window) {
    return LGT_BuildScanReportWithMode(window, LGTScanModeFull);
}

#pragma mark - 三指长按触发菜单

@interface LGTPageScannerHandler : NSObject
@end

@implementation LGTPageScannerHandler

+ (instancetype)shared {
    static LGTPageScannerHandler *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LGTPageScannerHandler alloc] init];
    });
    return instance;
}

- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;

    UIWindow *window = [gesture.view isKindOfClass:[UIWindow class]]
        ? (UIWindow *)gesture.view
        : LGT_ActiveKeyWindow();
    if (!window || !window.rootViewController) return;

    UIViewController *topVC = LGT_TopMostViewController(window.rootViewController);
    if (!topVC || [topVC isKindOfClass:[UIAlertController class]]) return;

    void (^runAndPresent)(NSString *, LGTScanMode) = ^(NSString *title, LGTScanMode mode) {
        NSString *report = LGT_BuildScanReportWithMode(window, mode);
        [UIPasteboard generalPasteboard].string = report;

        NSString *preview = report.length > 1400
            ? [[report substringToIndex:1400] stringByAppendingFormat:@"\n\n... (完整报告共 %lu 字符，已自动复制到剪贴板)", (unsigned long)report.length]
            : [NSString stringWithFormat:@"%@\n\n(已自动复制到剪贴板，共 %lu 字符)", report, (unsigned long)report.length];

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%@（已复制）", title]
                                                                       message:preview
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"再次复制完整报告"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            [UIPasteboard generalPasteboard].string = report;
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"关闭"
                                                  style:UIAlertActionStyleCancel
                                                handler:nil]];
        [topVC presentViewController:alert animated:YES completion:nil];
    };

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"页面容器扫描工具"
                                                                   message:@"选择扫描范围（生成后将自动复制到剪贴板）"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"一键完整扫描并复制（推荐）"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        runAndPresent(@"完整页面容器报告", LGTScanModeFull);
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"扫描首页「+」号与滚动容器"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        runAndPresent(@"首页+号与滚动容器报告", LGTScanModeHomePlusAndScroll);
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"扫描底栏区域与 Flutter 参数"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        runAndPresent(@"底栏与Flutter参数报告", LGTScanModeBottomFooterAndFlutter);
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"探测 Flutter 类结构与 MethodChannel 日志"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        runAndPresent(@"Flutter 通道与类结构探测报告", LGTScanModeFlutterProbe);
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"清空已记录的 Flutter 通道日志"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        LGT_ClearFlutterProbeLogs();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"探测 iOS 26 液态玻璃 / TabBar API"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        runAndPresent(@"iOS 26 API 报告", LGTScanModeIOS26GlassAPIs);
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = window;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(window.bounds),
                                                                    CGRectGetMidY(window.bounds), 1, 1);
    }

    [topVC presentViewController:sheet animated:YES completion:nil];
}

@end

static void LGT_ShowScannerReadyTip(UIWindow *window) {
    static BOOL sTipShown = NO;
    if (sTipShown || !window || window.bounds.size.width < 200.0) return;
    sTipShown = YES;

    CGFloat topY = MAX(window.safeAreaInsets.top + 8.0, 56.0);
    CGFloat w = MIN(window.bounds.size.width - 48.0, 290.0);
    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake((window.bounds.size.width - w) * 0.5, topY, w, 32.0)];
    tip.text = @"页面扫描就绪 · 三指长按 0.8s 导出";
    tip.textColor = [UIColor whiteColor];
    tip.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.88];
    tip.font = [UIFont boldSystemFontOfSize:12.0];
    tip.textAlignment = NSTextAlignmentCenter;
    tip.layer.cornerRadius = 16.0;
    tip.clipsToBounds = YES;
    tip.userInteractionEnabled = NO;
    tip.alpha = 0.0;
    [window addSubview:tip];

    [UIView animateWithDuration:0.25 animations:^{
        tip.alpha = 1.0;
    } completion:^(BOOL finished) {
        (void)finished;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.3 animations:^{
                tip.alpha = 0.0;
            } completion:^(BOOL done) {
                (void)done;
                [tip removeFromSuperview];
            }];
        });
    }];
}

static void LGT_AttachScannerGestureToWindow(UIWindow *window) {
    if (!window || objc_getAssociatedObject(window, kLGTScannerGestureKey)) return;
    UILongPressGestureRecognizer *press =
        [[UILongPressGestureRecognizer alloc] initWithTarget:[LGTPageScannerHandler shared]
                                                      action:@selector(handleThreeFingerLongPress:)];
    press.numberOfTouchesRequired = 3;
    press.minimumPressDuration = 0.8;
    press.cancelsTouchesInView = NO;
    press.delaysTouchesBegan = NO;
    [window addGestureRecognizer:press];
    objc_setAssociatedObject(window, kLGTScannerGestureKey, press, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGT_ShowScannerReadyTip(window);
}

static void LGT_AttachScannerToAllActiveWindows(void) {
    LGT_InstallFlutterProbeHooksIfAvailable();
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (!w.hidden) {
                LGT_AttachScannerGestureToWindow(w);
            }
        }
    }
}

void LGT_InstallPageScanner(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        LGT_InstallFlutterProbeHooksIfAvailable();
        id keyToken = [[NSNotificationCenter defaultCenter]
            addObserverForName:UIWindowDidBecomeKeyNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
            LGT_InstallFlutterProbeHooksIfAvailable();
            if ([note.object isKindOfClass:[UIWindow class]]) {
                LGT_AttachScannerGestureToWindow((UIWindow *)note.object);
            }
        }];
        id sceneToken = [[NSNotificationCenter defaultCenter]
            addObserverForName:UISceneDidActivateNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
            (void)note;
            LGT_AttachScannerToAllActiveWindows();
        }];
        objc_setAssociatedObject([LGTPageScannerHandler shared],
                                 kLGTScannerObserversKey,
                                 @[keyToken, sceneToken],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        const double delays[2] = { 1.5, 3.5 };
        for (int i = 0; i < 2; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LGT_AttachScannerToAllActiveWindows();
            });
        }
    });
}
