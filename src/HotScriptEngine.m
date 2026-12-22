#import "HotScriptEngine.h"
#import "HotConfig.h"
#import "GlassNavBar.h"
#import "AppBarHooks.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <objc/runtime.h>

static UIWindow *LGT_ScriptActiveKeyWindow(void) {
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
    return fallback;
}

static NSString *LGT_ScriptHexForColor(UIColor *color) {
    if (!color) return @"nil";
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        if (a <= 0.001) return @"clear";
        return [NSString stringWithFormat:@"#%02X%02X%02X(%.2f)",
                (int)(r * 255.0 + 0.5), (int)(g * 255.0 + 0.5), (int)(b * 255.0 + 0.5), a];
    }
    return [color description];
}

static NSString *LGT_DumpObjCClass(NSString *className, NSString * _Nullable filter) {
    if (className.length == 0) return @"类名为空";
    Class cls = NSClassFromString(className);
    if (!cls) return [NSString stringWithFormat:@"未找到类：%@", className];

    NSString *lowerFilter = filter.lowercaseString;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    Class superCls = class_getSuperclass(cls);
    [lines addObject:[NSString stringWithFormat:@"class %@ : %@",
                      className, superCls ? NSStringFromClass(superCls) : @"nil"]];

    unsigned int pCount = 0;
    objc_property_t *props = class_copyPropertyList(cls, &pCount);
    [lines addObject:[NSString stringWithFormat:@"-- Properties (%u) --", pCount]];
    NSUInteger shown = 0;
    for (unsigned int i = 0; i < pCount && shown < 60; i++) {
        NSString *name = [NSString stringWithUTF8String:property_getName(props[i])];
        if (lowerFilter.length > 0 && ![name.lowercaseString containsString:lowerFilter]) continue;
        [lines addObject:[NSString stringWithFormat:@"  @prop %@", name]];
        shown++;
    }
    if (props) free(props);

    unsigned int iCount = 0;
    Ivar *ivars = class_copyIvarList(cls, &iCount);
    [lines addObject:[NSString stringWithFormat:@"-- Ivars (%u) --", iCount]];
    shown = 0;
    for (unsigned int i = 0; i < iCount && shown < 60; i++) {
        const char *raw = ivar_getName(ivars[i]);
        if (!raw) continue;
        NSString *name = [NSString stringWithUTF8String:raw];
        if (lowerFilter.length > 0 && ![name.lowercaseString containsString:lowerFilter]) continue;
        [lines addObject:[NSString stringWithFormat:@"  ivar %@", name]];
        shown++;
    }
    if (ivars) free(ivars);

    unsigned int mCount = 0;
    Method *methods = class_copyMethodList(cls, &mCount);
    [lines addObject:[NSString stringWithFormat:@"-- Methods (%u) --", mCount]];
    shown = 0;
    for (unsigned int i = 0; i < mCount && shown < 100; i++) {
        NSString *name = NSStringFromSelector(method_getName(methods[i]));
        if (lowerFilter.length > 0 && ![name.lowercaseString containsString:lowerFilter]) continue;
        [lines addObject:[NSString stringWithFormat:@"  - %@", name]];
        shown++;
    }
    if (methods) free(methods);

    return [lines componentsJoinedByString:@"\n"];
}

static NSString *LGT_BuildFlutterInspectionReport(UIWindow *window) {
    if (!window) return @"未找到活跃 UIWindow";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    NSUInteger foundViews = 0;
    NSMutableSet<NSString *> *seenVCs = [NSMutableSet set];

    while (queue.count > 0 && foundViews < 10) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        NSString *clsName = NSStringFromClass([v class]);
        if ([clsName.lowercaseString containsString:@"flutter"]) {
            foundViews++;
            CGRect f = [v convertRect:v.bounds toView:window];
            [lines addObject:[NSString stringWithFormat:@"#%lu %@ (x=%.0f y=%.0f w=%.0f h=%.0f) bg=%@ sab=%.0f hid=%d",
                              (unsigned long)foundViews, clsName,
                              f.origin.x, f.origin.y, f.size.width, f.size.height,
                              LGT_ScriptHexForColor(v.backgroundColor),
                              v.safeAreaInsets.bottom,
                              v.hidden ? 1 : 0]];

            UIResponder *resp = v.nextResponder;
            while (resp && ![resp isKindOfClass:[UIViewController class]]) {
                resp = resp.nextResponder;
            }
            if ([resp isKindOfClass:[UIViewController class]]) {
                UIViewController *vc = (UIViewController *)resp;
                NSString *vcName = NSStringFromClass([vc class]);
                [lines addObject:[NSString stringWithFormat:@"   vc=%@ asab=%.0f sab=%.0f children=%lu",
                                  vcName,
                                  vc.additionalSafeAreaInsets.bottom,
                                  vc.view.safeAreaInsets.bottom,
                                  (unsigned long)vc.childViewControllers.count]];

                if (![seenVCs containsObject:vcName]) {
                    [seenVCs addObject:vcName];
                    NSArray<NSString *> *keywords = @[@"bar", @"tab", @"inset", @"pad", @"safe", @"height", @"bottom", @"channel", @"flutter", @"margin"];
                    unsigned int mCount = 0;
                    Method *methods = class_copyMethodList([vc class], &mCount);
                    NSMutableArray<NSString *> *hits = [NSMutableArray array];
                    for (unsigned int i = 0; i < mCount && hits.count < 40; i++) {
                        NSString *selName = NSStringFromSelector(method_getName(methods[i]));
                        NSString *low = selName.lowercaseString;
                        for (NSString *kw in keywords) {
                            if ([low containsString:kw]) {
                                [hits addObject:selName];
                                break;
                            }
                        }
                    }
                    if (methods) free(methods);
                    if (hits.count > 0) {
                        [lines addObject:[NSString stringWithFormat:@"   匹配方法 (%lu): %@",
                                          (unsigned long)hits.count,
                                          [hits componentsJoinedByString:@", "]]];
                    }
                }
            }
        }
        [queue addObjectsFromArray:v.subviews];
    }

    if (foundViews == 0) {
        return @"当前页面未检测到 Flutter 相关视图（可能不在 Flutter Tab）。";
    }

    // 检查是否存在常见 Flutter 通道类名
    NSArray<NSString *> *channelHints = @[@"FlutterMethodChannel", @"FlutterBasicMessageChannel", @"FlutterEventChannel"];
    NSMutableArray<NSString *> *present = [NSMutableArray array];
    for (NSString *cName in channelHints) {
        if (NSClassFromString(cName)) [present addObject:cName];
    }
    if (present.count > 0) {
        [lines addObject:[NSString stringWithFormat:@"已加载通道类: %@", [present componentsJoinedByString:@", "]]];
    }

    return [lines componentsJoinedByString:@"\n"];
}

@implementation LGTHotScriptEngine

+ (instancetype)shared {
    static LGTHotScriptEngine *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LGTHotScriptEngine alloc] init];
    });
    return instance;
}

- (NSString *)inspectFlutterReport {
    UIWindow *window = LGT_ScriptActiveKeyWindow();
    return LGT_BuildFlutterInspectionReport(window);
}

+ (NSString *)sampleScript {
    return @"// LiquidGlassTweak JS 热调试示例（粘贴后执行，无需重签）\n"
            "lgt.log('screen: ' + JSON.stringify(lgt.screen()));\n"
            "lgt.log(lgt.inspectFlutter());\n"
            "// 也可直接热改配置：\n"
            "// lgt.applyConfig({ barOffsetY: 4, accentColor: '#0D53FF' });\n"
            "// 或直接查找并临时调整视图：\n"
            "// var bars = lgt.findViews('QKCloudHomeBottomBar');\n"
            "// lgt.log('found bars: ' + bars.length);\n";
}

- (void)executeScript:(NSString *)script
           completion:(void (^)(BOOL ok, NSString *output))completion {
    if (script.length == 0) {
        if (completion) completion(NO, @"脚本内容为空");
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = LGT_ScriptActiveKeyWindow();
        if (!window) {
            if (completion) completion(NO, @"未找到活跃 UIWindow");
            return;
        }

        JSContext *ctx = [[JSContext alloc] init];
        NSMutableArray<NSString *> *logs = [NSMutableArray array];
        NSMutableDictionary<NSString *, UIView *> *viewRegistry = [NSMutableDictionary dictionary];
        __block NSUInteger nextID = 1;
        __block BOOL hadException = NO;

        ctx.exceptionHandler = ^(JSContext *context, JSValue *exception) {
            (void)context;
            hadException = YES;
            NSString *msg = [NSString stringWithFormat:@"[JS Error] %@", exception.toString ?: @"unknown"];
            [logs addObject:msg];
            NSLog(@"[LiquidGlassTweak] %@", msg);
        };

        NSMutableDictionary *lgtAPI = [NSMutableDictionary dictionary];

        lgtAPI[@"log"] = ^(JSValue *val) {
            NSString *line = val ? val.toString : @"(null)";
            [logs addObject:line];
            NSLog(@"[LiquidGlassTweak][JS] %@", line);
        };

        lgtAPI[@"screen"] = ^NSDictionary * {
            return @{
                @"width": @(window.bounds.size.width),
                @"height": @(window.bounds.size.height),
                @"safeTop": @(window.safeAreaInsets.top),
                @"safeBottom": @(window.safeAreaInsets.bottom),
            };
        };

        lgtAPI[@"findViews"] = ^NSArray *(NSString *className) {
            if (className.length == 0) return @[];
            Class cls = NSClassFromString(className);
            if (!cls) return @[];
            NSMutableArray *results = [NSMutableArray array];
            NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
            while (queue.count > 0 && results.count < 50) {
                UIView *v = queue.firstObject;
                [queue removeObjectAtIndex:0];
                if ([v isKindOfClass:cls]) {
                    NSString *vid = [NSString stringWithFormat:@"v%lu", (unsigned long)(nextID++)];
                    viewRegistry[vid] = v;
                    CGRect f = [v convertRect:v.bounds toView:window];
                    [results addObject:@{
                        @"id": vid,
                        @"class": NSStringFromClass([v class]),
                        @"x": @(f.origin.x),
                        @"y": @(f.origin.y),
                        @"w": @(f.size.width),
                        @"h": @(f.size.height),
                        @"bg": LGT_ScriptHexForColor(v.backgroundColor),
                        @"hidden": @(v.hidden),
                        @"alpha": @(v.alpha),
                        @"tag": @(v.tag),
                    }];
                }
                [queue addObjectsFromArray:v.subviews];
            }
            return results;
        };

        lgtAPI[@"setViewProps"] = ^BOOL(NSString *vid, NSDictionary *props) {
            UIView *v = viewRegistry[vid];
            if (!v || ![props isKindOfClass:[NSDictionary class]]) return NO;

            if ([props[@"hidden"] isKindOfClass:[NSNumber class]]) {
                v.hidden = [props[@"hidden"] boolValue];
            }
            if ([props[@"alpha"] isKindOfClass:[NSNumber class]]) {
                v.alpha = [props[@"alpha"] doubleValue];
            }
            if ([props[@"opaque"] isKindOfClass:[NSNumber class]]) {
                v.opaque = [props[@"opaque"] boolValue];
            }
            if ([props[@"clipsToBounds"] isKindOfClass:[NSNumber class]]) {
                v.clipsToBounds = [props[@"clipsToBounds"] boolValue];
            }
            if ([props[@"userInteractionEnabled"] isKindOfClass:[NSNumber class]]) {
                v.userInteractionEnabled = [props[@"userInteractionEnabled"] boolValue];
            }
            if ([props[@"bg"] isKindOfClass:[NSString class]]) {
                UIColor *c = [LGTHotConfig colorFromHexString:props[@"bg"]];
                if (c) {
                    v.backgroundColor = c;
                    if (CGColorGetAlpha(c.CGColor) < 0.99) v.opaque = NO;
                }
            }
            if ([props[@"cornerRadius"] isKindOfClass:[NSNumber class]]) {
                v.layer.cornerRadius = [props[@"cornerRadius"] doubleValue];
            }
            if ([props[@"borderWidth"] isKindOfClass:[NSNumber class]]) {
                v.layer.borderWidth = [props[@"borderWidth"] doubleValue];
            }
            if ([props[@"borderColor"] isKindOfClass:[NSString class]]) {
                UIColor *bc = [LGTHotConfig colorFromHexString:props[@"borderColor"]];
                v.layer.borderColor = bc.CGColor;
            }
            CGRect f = v.frame;
            BOOL frameChanged = NO;
            if ([props[@"x"] isKindOfClass:[NSNumber class]]) { f.origin.x = [props[@"x"] doubleValue]; frameChanged = YES; }
            if ([props[@"y"] isKindOfClass:[NSNumber class]]) { f.origin.y = [props[@"y"] doubleValue]; frameChanged = YES; }
            if ([props[@"w"] isKindOfClass:[NSNumber class]]) { f.size.width = [props[@"w"] doubleValue]; frameChanged = YES; }
            if ([props[@"h"] isKindOfClass:[NSNumber class]]) { f.size.height = [props[@"h"] doubleValue]; frameChanged = YES; }
            if ([props[@"dx"] isKindOfClass:[NSNumber class]]) { f.origin.x += [props[@"dx"] doubleValue]; frameChanged = YES; }
            if ([props[@"dy"] isKindOfClass:[NSNumber class]]) { f.origin.y += [props[@"dy"] doubleValue]; frameChanged = YES; }
            if (frameChanged) v.frame = f;
            return YES;
        };

        lgtAPI[@"getVCInfo"] = ^NSDictionary *(NSString *vid) {
            UIView *v = viewRegistry[vid];
            if (!v) return @{};
            UIResponder *resp = v.nextResponder;
            while (resp && ![resp isKindOfClass:[UIViewController class]]) {
                resp = resp.nextResponder;
            }
            if (![resp isKindOfClass:[UIViewController class]]) return @{};
            UIViewController *vc = (UIViewController *)resp;
            NSMutableArray<NSString *> *children = [NSMutableArray array];
            for (UIViewController *c in vc.childViewControllers) {
                [children addObject:NSStringFromClass([c class])];
            }
            return @{
                @"vcClass": NSStringFromClass([vc class]),
                @"title": vc.title ?: @"",
                @"safeBottom": @(vc.view.safeAreaInsets.bottom),
                @"additionalSafeBottom": @(vc.additionalSafeAreaInsets.bottom),
                @"parentClass": vc.parentViewController ? NSStringFromClass([vc.parentViewController class]) : @"",
                @"children": children,
            };
        };

        lgtAPI[@"dumpTree"] = ^NSString *(NSString *className) {
            return LGT_DumpSingleTargetBarTree(window, className ?: @"");
        };

        lgtAPI[@"dumpClass"] = ^NSString *(NSString *className, JSValue *filterVal) {
            NSString *filter = (!filterVal || filterVal.isUndefined || filterVal.isNull) ? nil : filterVal.toString;
            return LGT_DumpObjCClass(className ?: @"", filter);
        };

        lgtAPI[@"inspectFlutter"] = ^NSString * {
            return LGT_BuildFlutterInspectionReport(window);
        };

        lgtAPI[@"inspectFlutterParams"] = ^NSString * {
            return LGT_InspectHomeFlutterParams(window);
        };

        lgtAPI[@"getProbeLog"] = ^NSString * {
            return LGT_GetFlutterProbeLog();
        };

        lgtAPI[@"dumpVCKVC"] = ^NSString *(NSString *vid, NSString *keyPath) {
            UIView *v = viewRegistry[vid];
            if (!v || keyPath.length == 0) return @"参数无效";
            UIResponder *resp = v.nextResponder;
            while (resp && ![resp isKindOfClass:[UIViewController class]]) {
                resp = resp.nextResponder;
            }
            if (!resp) return @"未找到所属 UIViewController";
            @try {
                id val = [resp valueForKeyPath:keyPath];
                return val ? [val description] : @"(nil)";
            } @catch (NSException *ex) {
                return [NSString stringWithFormat:@"[KVC Error] %@", ex.reason ?: ex.name];
            }
        };

        lgtAPI[@"applyConfig"] = ^BOOL(JSValue *val) {
            if (!val || val.isUndefined || val.isNull) return NO;
            NSError *err = nil;
            BOOL ok = NO;
            if (val.isString) {
                ok = [[LGTHotConfig shared] applyJSONString:val.toString error:&err];
            } else if (val.isObject) {
                NSDictionary *dict = [val toDictionary];
                if ([dict isKindOfClass:[NSDictionary class]]) {
                    ok = [[LGTHotConfig shared] applyDictionary:dict error:&err];
                }
            }
            if (!ok && err) {
                [logs addObject:[NSString stringWithFormat:@"[applyConfig Error] %@", err.localizedDescription]];
            }
            return ok;
        };

        lgtAPI[@"refresh"] = ^{
            LGT_RefreshAllBars();
        };

        ctx[@"lgt"] = lgtAPI;

        JSValue *ret = [ctx evaluateScript:script];
        if (!hadException && ret && !ret.isUndefined && logs.count == 0) {
            [logs addObject:[NSString stringWithFormat:@"返回值: %@", ret.toString]];
        }

        // 执行完立刻释放临时视图引用，防止长期持有宿主视图
        [viewRegistry removeAllObjects];

        NSString *output = logs.count > 0 ? [logs componentsJoinedByString:@"\n"] : @"脚本已执行（无日志输出）";
        if (completion) completion(!hadException, output);
    });
}

- (void)fetchAndExecuteFromURLString:(NSString *)urlString
                          completion:(void (^)(BOOL ok, NSString *output))completion {
    NSString *trimmed = [urlString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *url = [NSURL URLWithString:trimmed];
    if (!url || (![url.scheme.lowercaseString isEqualToString:@"http"] &&
                 ![url.scheme.lowercaseString isEqualToString:@"https"])) {
        if (completion) completion(NO, @"请输入有效的 http:// 或 https:// 地址");
        return;
    }

    [[NSUserDefaults standardUserDefaults] setObject:trimmed forKey:LGTConfigHotScriptURLKey];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:10.0];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
                                     completionHandler:^(NSData * _Nullable data,
                                                         NSURLResponse * _Nullable response,
                                                         NSError * _Nullable err) {
        (void)response;
        if (err || !data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    completion(NO, [NSString stringWithFormat:@"拉取失败：%@\n（提示：局域网 http 可能受 ATS 限制，可改用 https 或直接粘贴脚本）",
                                    err.localizedDescription ?: @"无响应数据"]);
                }
            });
            return;
        }
        NSString *script = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        [self executeScript:(script ?: @"") completion:completion];
    }] resume];
}

@end
