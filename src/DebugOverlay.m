#import "DebugOverlay.h"
#import "GlassNavBar.h"
#import "AppBarHooks.h"
#import "HotConfig.h"
#import "HotScriptEngine.h"
#import <objc/message.h>
#import <objc/runtime.h>

static const void *kLGTGestureInstalledKey = &kLGTGestureInstalledKey;

@interface LGTDebugHandler : NSObject
+ (instancetype)shared;
- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture;
@end

static UIWindow *LGT_FindActiveKeyWindow(void) {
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

static UIViewController *LGT_TopViewController(UIViewController *root) {
    while (root.presentedViewController) {
        root = root.presentedViewController;
    }
    if ([root isKindOfClass:[UINavigationController class]]) {
        UINavigationController *nav = (UINavigationController *)root;
        if (nav.visibleViewController) return LGT_TopViewController(nav.visibleViewController);
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        UITabBarController *tab = (UITabBarController *)root;
        if (tab.selectedViewController) return LGT_TopViewController(tab.selectedViewController);
    }
    return root;
}

static NSString *LGT_SummarizeBarCandidates(UIView *root) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    CGFloat screenH = root.bounds.size.height;

    while (queue.count > 0 && lines.count < 25) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];

        NSString *clsName = NSStringFromClass([v class]);
        CGRect frameInRoot = [v convertRect:v.bounds toView:root];
        BOOL isKnownBar = [v isKindOfClass:[UITabBar class]] || [v isKindOfClass:[UINavigationBar class]];
        BOOL looksLikeBar = (frameInRoot.size.width >= root.bounds.size.width * 0.7 &&
                             frameInRoot.size.height >= 36.0 &&
                             frameInRoot.size.height <= 130.0 &&
                             (frameInRoot.origin.y <= 120.0 ||
                              CGRectGetMaxY(frameInRoot) >= screenH - 120.0));
        if (isKnownBar || (looksLikeBar && ([clsName.lowercaseString containsString:@"bar"] ||
                                            [clsName.lowercaseString containsString:@"nav"] ||
                                            [clsName.lowercaseString containsString:@"tab"]))) {
            [lines addObject:[NSString stringWithFormat:@"%@ (y=%.0f h=%.0f w=%.0f)",
                              clsName, frameInRoot.origin.y, frameInRoot.size.height, frameInRoot.size.width]];
        }
        [queue addObjectsFromArray:v.subviews];
    }

    if (lines.count == 0) {
        return @"未检测到明显的原生/疑似导航栏。\n如果宿主使用 Flutter/RN/完全自绘底栏，建议注入 FLEX 进一步定位视图类名。";
    }
    return [lines componentsJoinedByString:@"\n"];
}

@implementation LGTDebugHandler

+ (instancetype)shared {
    static LGTDebugHandler *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LGTDebugHandler alloc] init];
    });
    return instance;
}

- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;

    UIWindow *window = LGT_FindActiveKeyWindow();
    if (!window || !window.rootViewController) return;
    UIViewController *topVC = LGT_TopViewController(window.rootViewController);

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL enabled = [([defaults objectForKey:LGTConfigEnabledKey] ?: @YES) boolValue];
    BOOL qkBottomEnabled = [([defaults objectForKey:LGTConfigQKBottomBarEnabledKey] ?: @YES) boolValue];
    NSInteger modeVal = [([defaults objectForKey:LGTConfigTabBarModeKey] ?: @(LGTTabBarModeNativeUITabBar)) integerValue];
    if (modeVal < LGTTabBarModeNativeUITabBar || modeVal > LGTTabBarModeInPlaceGlass) {
        modeVal = LGTTabBarModeNativeUITabBar;
    }
    BOOL extendContent = [([defaults objectForKey:LGTConfigExtendContentKey] ?: @YES) boolValue];
    BOOL customEnabled = [([defaults objectForKey:LGTConfigCustomBarsEnabledKey] ?: @NO) boolValue];
    BOOL highlight = [([defaults objectForKey:LGTConfigHighlightBarsKey] ?: @NO) boolValue];
    BOOL useClear = [([defaults objectForKey:LGTConfigUseClearStyleKey] ?: @NO) boolValue];
    BOOL interactive = [([defaults objectForKey:LGTConfigInteractiveKey] ?: @YES) boolValue];
    BOOL available = LGT_IsNativeLiquidGlassAvailable();

    NSString *modeName = @"原生 UITabBar";
    if (modeVal == LGTTabBarModeFloatingPill) {
        modeName = @"自绘悬浮滑块";
    } else if (modeVal == LGTTabBarModeInPlaceGlass) {
        modeName = @"原地玻璃(无滑块)";
    }
    NSString *modeDesc = !qkBottomEnabled ? @"关闭" : modeName;
    NSString *msg = [NSString stringWithFormat:@"UIGlassEffect: %@\n首页底栏: %@ | 内容穿透: %@ | 风格: %@",
                     available ? @"可用" : @"不可用(已回退模糊)",
                     modeDesc,
                     extendContent ? @"开" : @"关",
                     useClear ? @"clear" : @"regular"];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"LiquidGlassTweak 设置"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:(qkBottomEnabled ? @"🟢 关闭首页底栏改造 (恢复原版)" : @"🟢 开启首页底栏改造")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!qkBottomEnabled forKey:LGTConfigQKBottomBarEnabledKey];
        LGT_RefreshAllBars();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"切换底栏模式 (原生UITabBar / 自绘滑块 / 原地)…"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        UIAlertController *modeSheet = [UIAlertController alertControllerWithTitle:@"选择首页底栏模式"
                                                                           message:@"默认推荐：原生 UITabBar（真实 iOS 26 水滴透镜 + 原图标）"
                                                                    preferredStyle:UIAlertControllerStyleActionSheet];
        [modeSheet addAction:[UIAlertAction actionWithTitle:(modeVal == LGTTabBarModeNativeUITabBar ? @"✓ 原生 UITabBar（真图标+水滴滑动）" : @"原生 UITabBar（真图标+水滴滑动）")
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            [defaults setInteger:LGTTabBarModeNativeUITabBar forKey:LGTConfigTabBarModeKey];
            LGT_RefreshAllBars();
        }]];
        [modeSheet addAction:[UIAlertAction actionWithTitle:(modeVal == LGTTabBarModeFloatingPill ? @"✓ 自绘悬浮滑块液态底栏" : @"自绘悬浮滑块液态底栏")
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            [defaults setInteger:LGTTabBarModeFloatingPill forKey:LGTConfigTabBarModeKey];
            LGT_RefreshAllBars();
        }]];
        [modeSheet addAction:[UIAlertAction actionWithTitle:(modeVal == LGTTabBarModeInPlaceGlass ? @"✓ 原地 UIGlassEffect 胶囊（无滑块）" : @"原地 UIGlassEffect 胶囊（无滑块）")
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            [defaults setInteger:LGTTabBarModeInPlaceGlass forKey:LGTConfigTabBarModeKey];
            LGT_RefreshAllBars();
        }]];
        [modeSheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        if (modeSheet.popoverPresentationController) {
            modeSheet.popoverPresentationController.sourceView = window;
            modeSheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(window.bounds),
                                                                            CGRectGetMidY(window.bounds), 1, 1);
        }
        [topVC presentViewController:modeSheet animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(extendContent ? @"关闭内容区穿透到底部" : @"开启内容区穿透到底部")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!extendContent forKey:LGTConfigExtendContentKey];
        LGT_RefreshAllBars();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"⚡ 热更新 (JSON 配置 / JS 脚本)…"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        void (^showResult)(NSString *, NSString *) = ^(NSString *title, NSString *body) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                           message:body
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"复制"
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull a) {
                (void)a;
                [UIPasteboard generalPasteboard].string = body;
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"关闭"
                                                      style:UIAlertActionStyleCancel
                                                    handler:nil]];
            [topVC presentViewController:alert animated:YES completion:nil];
        };

        void (^promptURL)(NSString *, NSString *, void (^)(NSString *)) =
        ^(NSString *title, NSString *defaultURL, void (^onConfirm)(NSString *)) {
            UIAlertController *input = [UIAlertController alertControllerWithTitle:title
                                                                           message:@"支持 https://（如 GitHub Gist / Raw）或局域网 http://（需宿主允许 ATS）"
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [input addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
                tf.placeholder = @"https://.../config.json";
                tf.text = defaultURL;
                tf.keyboardType = UIKeyboardTypeURL;
                tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
                tf.autocorrectionType = UITextAutocorrectionTypeNo;
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            }];
            [input addAction:[UIAlertAction actionWithTitle:@"拉取并应用"
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull a) {
                (void)a;
                NSString *urlStr = input.textFields.firstObject.text ?: @"";
                if (onConfirm) onConfirm(urlStr);
            }]];
            [input addAction:[UIAlertAction actionWithTitle:@"取消"
                                                      style:UIAlertActionStyleCancel
                                                    handler:nil]];
            [topVC presentViewController:input animated:YES completion:nil];
        };

        UIAlertController *hotSheet = [UIAlertController alertControllerWithTitle:@"热更新控制台（免重签）"
                                                                          message:@"JSON 实时调参 · JavaScriptCore 实时执行脚本"
                                                                   preferredStyle:UIAlertControllerStyleActionSheet];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"从剪贴板应用 JSON 配置"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
            NSError *err = nil;
            BOOL ok = [[LGTHotConfig shared] applyJSONString:clip error:&err];
            showResult(ok ? @"JSON 已生效" : @"JSON 应用失败",
                       ok ? @"配置已保存并立即刷新全部底栏。" : (err.localizedDescription ?: @"格式无效"));
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"从 URL 拉取 JSON 配置…"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *lastURL = [defaults stringForKey:LGTConfigHotConfigURLKey] ?: @"";
            promptURL(@"拉取 JSON 热配置", lastURL, ^(NSString *urlStr) {
                [[LGTHotConfig shared] fetchJSONFromURLString:urlStr completion:^(BOOL ok, NSString *msg) {
                    showResult(ok ? @"JSON 已生效" : @"拉取失败", msg);
                }];
            });
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"复制当前 JSON 配置模板"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *json = [[LGTHotConfig shared] currentJSONString];
            [UIPasteboard generalPasteboard].string = json;
            showResult(@"已复制到剪贴板", json);
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"重置 JSON 热配置为默认"
                                                     style:UIAlertActionStyleDestructive
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            [[LGTHotConfig shared] resetToDefaults];
            showResult(@"已重置", @"所有热配置参数已恢复默认值。");
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"执行剪贴板 JS 脚本 (JavaScriptCore)"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *script = [UIPasteboard generalPasteboard].string ?: @"";
            [[LGTHotScriptEngine shared] executeScript:script completion:^(BOOL ok, NSString *output) {
                showResult(ok ? @"JS 执行成功" : @"JS 执行出错", output);
            }];
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"从 URL 拉取并执行 JS 脚本…"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *lastURL = [defaults stringForKey:LGTConfigHotScriptURLKey] ?: @"";
            promptURL(@"拉取 JS 热调试脚本", lastURL, ^(NSString *urlStr) {
                [[LGTHotScriptEngine shared] fetchAndExecuteFromURLString:urlStr completion:^(BOOL ok, NSString *output) {
                    showResult(ok ? @"JS 执行成功" : @"JS 执行出错", output);
                }];
            });
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"一键探测 FlutterView / 通道信息"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            showResult(@"Flutter 运行时探测", [[LGTHotScriptEngine shared] inspectFlutterReport]);
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"查看 Flutter 参数与 bottomBarHeight"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            showResult(@"Flutter 参数与高度探测", LGT_InspectHomeFlutterParams(window));
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"复制 JS 示例脚本"
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *sample = [LGTHotScriptEngine sampleScript];
            [UIPasteboard generalPasteboard].string = sample;
            showResult(@"示例脚本已复制", sample);
        }]];

        [hotSheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        if (hotSheet.popoverPresentationController) {
            hotSheet.popoverPresentationController.sourceView = window;
            hotSheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(window.bounds),
                                                                           CGRectGetMidY(window.bounds), 1, 1);
        }
        [topVC presentViewController:hotSheet animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(customEnabled ? @"关闭其余自定义栏实验玻璃" : @"开启其余自定义栏实验玻璃")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!customEnabled forKey:LGTConfigCustomBarsEnabledKey];
        LGT_RefreshAllBars();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(highlight ? @"关闭目标栏彩色定位框" : @"开启目标栏彩色定位框")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!highlight forKey:LGTConfigHighlightBarsKey];
        LGT_RefreshAllBars();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(enabled ? @"关闭总开关" : @"开启总开关")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!enabled forKey:LGTConfigEnabledKey];
        LGT_RefreshAllBars();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(useClear ? @"切换为 Regular 玻璃" : @"切换为 Clear 高透玻璃")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!useClear forKey:LGTConfigUseClearStyleKey];
        LGT_RefreshAllBars();
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(interactive ? @"关闭交互弹性 (interactive)" : @"开启交互弹性 (interactive)")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [defaults setBool:!interactive forKey:LGTConfigInteractiveKey];
        LGT_RefreshAllBars();
    }]];

    BOOL flexLoaded = (NSClassFromString(@"FLEXManager") != nil);
    [sheet addAction:[UIAlertAction actionWithTitle:(flexLoaded ? @"打开 FLEX 调试器" : @"打开 FLEX 调试器 (需先注入 FLEX.dylib)")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        Class flexCls = NSClassFromString(@"FLEXManager");
        SEL sharedSel = @selector(sharedManager);
        SEL showSel = @selector(showExplorer);
        if (flexCls && [flexCls respondsToSelector:sharedSel]) {
            id (*getShared)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
            id mgr = getShared(flexCls, sharedSel);
            if (mgr && [mgr respondsToSelector:showSel]) {
                void (*show)(id, SEL) = (void (*)(id, SEL))objc_msgSend;
                show(mgr, showSel);
                return;
            }
        }
        UIAlertController *tip = [UIAlertController alertControllerWithTitle:@"未检测到 FLEX"
                                                                     message:@"请先从 GitHub Actions 的 Build FLEX workflow 下载 FLEX.dylib，并与 LiquidGlassTweak.dylib 一起注入到 IPA 中。"
                                                              preferredStyle:UIAlertControllerStyleAlert];
        [tip addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [topVC presentViewController:tip animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"导出指定颜色栏的子视图树…"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"选择要导出的目标栏"
                                                                        message:@"颜色与定位框边框一一对应"
                                                                 preferredStyle:UIAlertControllerStyleActionSheet];
        void (^presentReport)(NSString *, NSString *) = ^(NSString *title, NSString *report) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                           message:report
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"复制"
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

        for (NSDictionary<NSString *, NSString *> *entry in LGT_TargetBarMenuEntries()) {
            NSString *title = entry[@"title"];
            NSString *clsName = entry[@"className"];
            [picker addAction:[UIAlertAction actionWithTitle:title
                                                       style:UIAlertActionStyleDefault
                                                     handler:^(UIAlertAction * _Nonnull a) {
                (void)a;
                presentReport(title, LGT_DumpSingleTargetBarTree(window, clsName));
            }]];
        }
        [picker addAction:[UIAlertAction actionWithTitle:@"全部目标栏 (简略)"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            presentReport(@"全部目标栏", LGT_DumpTargetBarTrees(window));
        }]];
        [picker addAction:[UIAlertAction actionWithTitle:@"取消"
                                                   style:UIAlertActionStyleCancel
                                                 handler:nil]];
        if (picker.popoverPresentationController) {
            picker.popoverPresentationController.sourceView = window;
            picker.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(window.bounds),
                                                                         CGRectGetMidY(window.bounds), 1, 1);
        }
        [topVC presentViewController:picker animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"扫描疑似导航栏/底栏类名"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        NSString *report = LGT_SummarizeBarCandidates(window);
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导航栏候选视图"
                                                                       message:report
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"复制"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            [UIPasteboard generalPasteboard].string = report;
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"关闭"
                                                  style:UIAlertActionStyleCancel
                                                handler:nil]];
        [topVC presentViewController:alert animated:YES completion:nil];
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

static void LGT_ShowStartupBadge(UIWindow *window) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id val = [defaults objectForKey:LGTConfigShowBadgeKey];
    if (val && ![val boolValue]) return;

    BOOL glassOK = LGT_IsNativeLiquidGlassAvailable();
    CGFloat topY = MAX(window.safeAreaInsets.top + 8.0, 56.0);
    CGFloat width = MIN(window.bounds.size.width - 40.0, 300.0);
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake((window.bounds.size.width - width) * 0.5, topY, width, 34.0)];
    badge.text = glassOK ? @"LiquidGlassTweak 已加载 · UIGlassEffect 就绪"
                         : @"LiquidGlassTweak 已加载 · 模糊回退模式";
    badge.textColor = [UIColor whiteColor];
    badge.backgroundColor = [glassOK ? [UIColor systemGreenColor] : [UIColor systemOrangeColor] colorWithAlphaComponent:0.88];
    badge.font = [UIFont boldSystemFontOfSize:12.5];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.layer.cornerRadius = 17.0;
    badge.clipsToBounds = YES;
    badge.alpha = 0.0;
    [window addSubview:badge];

    [UIView animateWithDuration:0.25 animations:^{
        badge.alpha = 1.0;
    } completion:^(BOOL finished) {
        (void)finished;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.3 animations:^{
                badge.alpha = 0.0;
            } completion:^(BOOL done) {
                (void)done;
                [badge removeFromSuperview];
            }];
        });
    }];
}

void LGT_InstallDebugOverlay(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *window = LGT_FindActiveKeyWindow();
        if (!window) return;

        if (!objc_getAssociatedObject(window, kLGTGestureInstalledKey)) {
            UILongPressGestureRecognizer *press =
                [[UILongPressGestureRecognizer alloc] initWithTarget:[LGTDebugHandler shared]
                                                              action:@selector(handleThreeFingerLongPress:)];
            press.numberOfTouchesRequired = 3;
            press.minimumPressDuration = 0.8;
            press.cancelsTouchesInView = NO;
            [window addGestureRecognizer:press];
            objc_setAssociatedObject(window, kLGTGestureInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        LGT_ShowStartupBadge(window);
    });
}
