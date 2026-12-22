#import <UIKit/UIKit.h>
#import "SwizzleHelper.h"
#import "GlassNavBar.h"
#import "AppBarHooks.h"
#import "DebugOverlay.h"
#import "HotConfig.h"

static void (*orig_tabBar_layoutSubviews)(UITabBar *, SEL) = NULL;
static void (*orig_navBar_layoutSubviews)(UINavigationBar *, SEL) = NULL;

static void hook_tabBar_layoutSubviews(UITabBar *self, SEL _cmd) {
    if (orig_tabBar_layoutSubviews) {
        orig_tabBar_layoutSubviews(self, _cmd);
    }
    LGT_ApplyLiquidGlassToTabBar(self);
}

static void hook_navBar_layoutSubviews(UINavigationBar *self, SEL _cmd) {
    if (orig_navBar_layoutSubviews) {
        orig_navBar_layoutSubviews(self, _cmd);
    }
    LGT_ApplyLiquidGlassToNavigationBar(self);
}

/// 入口函数：在 dyld 加载本 dylib 时执行。
/// 注意：此处只做轻量的 ObjC Swizzling 与通知监听，不直接操作 UIWindow。
__attribute__((constructor))
static void LiquidGlassTweakInit(void) {
    @autoreleasepool {
        IMP origTab = NULL;
        if (LGT_SwizzleInstanceMethod([UITabBar class],
                                      @selector(layoutSubviews),
                                      (IMP)hook_tabBar_layoutSubviews,
                                      &origTab)) {
            orig_tabBar_layoutSubviews = (void (*)(UITabBar *, SEL))origTab;
        }

        IMP origNav = NULL;
        if (LGT_SwizzleInstanceMethod([UINavigationBar class],
                                      @selector(layoutSubviews),
                                      (IMP)hook_navBar_layoutSubviews,
                                      &origNav)) {
            orig_navBar_layoutSubviews = (void (*)(UINavigationBar *, SEL))origNav;
        }

        LGT_InstallAppBarHooks();

        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
                        (void)note;
                        NSLog(@"[LiquidGlassTweak] Loaded. UIGlassEffect available: %@",
                              LGT_IsNativeLiquidGlassAvailable() ? @"YES" : @"NO");
                        LGT_InstallDebugOverlay();

                        LGTHotConfig *cfg = [LGTHotConfig shared];
                        NSString *urlStr = [[NSUserDefaults standardUserDefaults] stringForKey:LGTConfigHotConfigURLKey];
                        if (cfg.autoLoadURLOnLaunch && urlStr.length > 0) {
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                                           dispatch_get_main_queue(), ^{
                                [cfg fetchJSONFromURLString:urlStr completion:^(BOOL ok, NSString *msg) {
                                    NSLog(@"[LiquidGlassTweak] Auto hot config (%@): %@", ok ? @"OK" : @"FAIL", msg);
                                }];
                            });
                        }
                    }];
    }
}
