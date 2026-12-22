#import "HotConfig.h"
#import "GlassNavBar.h"

NSString * const LGTConfigHotJSONKey      = @"com.lgt.hotConfigJSON";
NSString * const LGTConfigHotConfigURLKey = @"com.lgt.hotConfigURL";
NSString * const LGTConfigHotScriptURLKey = @"com.lgt.hotScriptURL";

static CGFloat LGT_ClampFloat(CGFloat val, CGFloat minVal, CGFloat maxVal) {
    if (val < minVal) return minVal;
    if (val > maxVal) return maxVal;
    return val;
}

@interface LGTHotConfig ()
@property (nonatomic, copy) NSString *accentHex;
@property (nonatomic, assign, readwrite) CGFloat unselectedAlpha;
@property (nonatomic, assign, readwrite) CGFloat barOffsetY;
@property (nonatomic, assign, readwrite) CGFloat barHeightDelta;
@property (nonatomic, assign, readwrite) CGFloat floatingPillHeight;
@property (nonatomic, assign, readwrite) CGFloat floatingSideMargin;
@property (nonatomic, assign, readwrite) CGFloat floatingBottomGapOffset;
@property (nonatomic, assign, readwrite) CGFloat iconSize;
@property (nonatomic, assign, readwrite) CGFloat avatarCanvasSize;
@property (nonatomic, assign, readwrite) BOOL autoLoadURLOnLaunch;
@property (nonatomic, assign, readwrite) BOOL forceFlutterFullScreen;
@property (nonatomic, assign, readwrite) CGFloat overrideBottomBarHeight;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *hideClassNames;
@end

@implementation LGTHotConfig

+ (instancetype)shared {
    static LGTHotConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LGTHotConfig alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self loadDefaultsValues];
        NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:LGTConfigHotJSONKey];
        if (saved.length > 0) {
            NSData *data = [saved dataUsingEncoding:NSUTF8StringEncoding];
            if (data) {
                id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([obj isKindOfClass:[NSDictionary class]]) {
                    [self applyInternalDictionary:(NSDictionary *)obj syncUserDefaults:NO];
                }
            }
        }
    }
    return self;
}

- (void)loadDefaultsValues {
    _accentHex = @"#0D53FF";
    _unselectedAlpha = 0.65;
    _barOffsetY = 0.0;
    _barHeightDelta = 0.0;
    _floatingPillHeight = 62.0;
    _floatingSideMargin = 18.0;
    _floatingBottomGapOffset = 0.0;
    _iconSize = 24.0;
    _avatarCanvasSize = 26.0;
    _autoLoadURLOnLaunch = NO;
    _forceFlutterFullScreen = NO;
    _overrideBottomBarHeight = -1.0;
    _hideClassNames = @[];
}

+ (nullable UIColor *)colorFromHexString:(NSString *)hexString {
    if (![hexString isKindOfClass:[NSString class]]) return nil;
    NSString *trimmed = [[hexString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([trimmed hasPrefix:@"#"]) trimmed = [trimmed substringFromIndex:1];
    if ([trimmed hasPrefix:@"0X"]) trimmed = [trimmed substringFromIndex:2];
    if ([trimmed isEqualToString:@"CLEAR"]) return [UIColor clearColor];

    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:trimmed];
    if (![scanner scanHexInt:&value]) return nil;

    if (trimmed.length == 6) {
        return [UIColor colorWithRed:((value >> 16) & 0xFF) / 255.0
                               green:((value >> 8) & 0xFF) / 255.0
                                blue:(value & 0xFF) / 255.0
                               alpha:1.0];
    } else if (trimmed.length == 8) {
        return [UIColor colorWithRed:((value >> 24) & 0xFF) / 255.0
                               green:((value >> 16) & 0xFF) / 255.0
                                blue:((value >> 8) & 0xFF) / 255.0
                               alpha:(value & 0xFF) / 255.0];
    }
    return nil;
}

- (UIColor *)accentColor {
    return [LGTHotConfig colorFromHexString:_accentHex]
        ?: [UIColor colorWithRed:13.0/255.0 green:83.0/255.0 blue:1.0 alpha:1.0];
}

- (UIColor *)unselectedTintColor {
    return [[UIColor labelColor] colorWithAlphaComponent:LGT_ClampFloat(_unselectedAlpha, 0.15, 1.0)];
}

- (void)applyInternalDictionary:(NSDictionary *)dict syncUserDefaults:(BOOL)syncDefaults {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    if (syncDefaults) {
        if ([dict[@"enabled"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"enabled"] boolValue] forKey:LGTConfigEnabledKey];
        }
        if ([dict[@"qkBottomBarEnabled"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"qkBottomBarEnabled"] boolValue] forKey:LGTConfigQKBottomBarEnabledKey];
        }
        if ([dict[@"tabBarMode"] isKindOfClass:[NSNumber class]]) {
            NSInteger mode = [dict[@"tabBarMode"] integerValue];
            if (mode >= LGTTabBarModeNativeUITabBar && mode <= LGTTabBarModeInPlaceGlass) {
                [defaults setInteger:mode forKey:LGTConfigTabBarModeKey];
            }
        }
        if ([dict[@"extendContent"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"extendContent"] boolValue] forKey:LGTConfigExtendContentKey];
        }
        if ([dict[@"customBarsEnabled"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"customBarsEnabled"] boolValue] forKey:LGTConfigCustomBarsEnabledKey];
        }
        if ([dict[@"highlightBars"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"highlightBars"] boolValue] forKey:LGTConfigHighlightBarsKey];
        }
        if ([dict[@"useClearStyle"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"useClearStyle"] boolValue] forKey:LGTConfigUseClearStyleKey];
        }
        if ([dict[@"interactive"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"interactive"] boolValue] forKey:LGTConfigInteractiveKey];
        }
        if ([dict[@"showStartupBadge"] isKindOfClass:[NSNumber class]]) {
            [defaults setBool:[dict[@"showStartupBadge"] boolValue] forKey:LGTConfigShowBadgeKey];
        }
        if ([dict[@"hotConfigURL"] isKindOfClass:[NSString class]]) {
            [defaults setObject:dict[@"hotConfigURL"] forKey:LGTConfigHotConfigURLKey];
        }
        if ([dict[@"hotScriptURL"] isKindOfClass:[NSString class]]) {
            [defaults setObject:dict[@"hotScriptURL"] forKey:LGTConfigHotScriptURLKey];
        }
    }

    if ([dict[@"accentColor"] isKindOfClass:[NSString class]] &&
        [LGTHotConfig colorFromHexString:dict[@"accentColor"]]) {
        _accentHex = [dict[@"accentColor"] copy];
    }
    if ([dict[@"unselectedAlpha"] isKindOfClass:[NSNumber class]]) {
        _unselectedAlpha = LGT_ClampFloat([dict[@"unselectedAlpha"] doubleValue], 0.15, 1.0);
    }
    if ([dict[@"barOffsetY"] isKindOfClass:[NSNumber class]]) {
        _barOffsetY = LGT_ClampFloat([dict[@"barOffsetY"] doubleValue], -40.0, 40.0);
    }
    if ([dict[@"barHeightDelta"] isKindOfClass:[NSNumber class]]) {
        _barHeightDelta = LGT_ClampFloat([dict[@"barHeightDelta"] doubleValue], -30.0, 40.0);
    }
    if ([dict[@"floatingPillHeight"] isKindOfClass:[NSNumber class]]) {
        _floatingPillHeight = LGT_ClampFloat([dict[@"floatingPillHeight"] doubleValue], 48.0, 78.0);
    }
    if ([dict[@"floatingSideMargin"] isKindOfClass:[NSNumber class]]) {
        _floatingSideMargin = LGT_ClampFloat([dict[@"floatingSideMargin"] doubleValue], 6.0, 48.0);
    }
    if ([dict[@"floatingBottomGapOffset"] isKindOfClass:[NSNumber class]]) {
        _floatingBottomGapOffset = LGT_ClampFloat([dict[@"floatingBottomGapOffset"] doubleValue], -20.0, 36.0);
    }
    if ([dict[@"iconSize"] isKindOfClass:[NSNumber class]]) {
        _iconSize = LGT_ClampFloat([dict[@"iconSize"] doubleValue], 16.0, 34.0);
    }
    if ([dict[@"avatarCanvasSize"] isKindOfClass:[NSNumber class]]) {
        _avatarCanvasSize = LGT_ClampFloat([dict[@"avatarCanvasSize"] doubleValue], 18.0, 36.0);
    }
    if ([dict[@"autoLoadURLOnLaunch"] isKindOfClass:[NSNumber class]]) {
        _autoLoadURLOnLaunch = [dict[@"autoLoadURLOnLaunch"] boolValue];
    }
    if ([dict[@"forceFlutterFullScreen"] isKindOfClass:[NSNumber class]]) {
        _forceFlutterFullScreen = [dict[@"forceFlutterFullScreen"] boolValue];
    }
    if ([dict[@"overrideBottomBarHeight"] isKindOfClass:[NSNumber class]]) {
        CGFloat raw = [dict[@"overrideBottomBarHeight"] doubleValue];
        _overrideBottomBarHeight = (raw < 0.0) ? -1.0 : LGT_ClampFloat(raw, 0.0, 140.0);
    }
    if ([dict[@"hideClassNames"] isKindOfClass:[NSArray class]]) {
        NSMutableArray<NSString *> *cleaned = [NSMutableArray array];
        for (id item in (NSArray *)dict[@"hideClassNames"]) {
            if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) {
                [cleaned addObject:item];
            }
        }
        _hideClassNames = [cleaned copy];
    }
}

- (BOOL)applyDictionary:(NSDictionary *)dict error:(NSError * _Nullable * _Nullable)error {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lgt.hotconfig"
                                         code:1
                                     userInfo:@{ NSLocalizedDescriptionKey: @"配置必须是 JSON 对象（{ ... }）" }];
        }
        return NO;
    }

    NSError *serErr = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingPrettyPrinted error:&serErr];
    if (!data || serErr) {
        if (error) *error = serErr;
        return NO;
    }

    [self applyInternalDictionary:dict syncUserDefaults:YES];
    NSString *jsonStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (jsonStr) {
        [[NSUserDefaults standardUserDefaults] setObject:jsonStr forKey:LGTConfigHotJSONKey];
    }
    LGT_RefreshAllBars();
    return YES;
}

- (BOOL)applyJSONString:(NSString *)jsonString error:(NSError * _Nullable * _Nullable)error {
    if (jsonString.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lgt.hotconfig"
                                         code:2
                                     userInfo:@{ NSLocalizedDescriptionKey: @"JSON 内容为空" }];
        }
        return NO;
    }
    NSData *data = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        if (error && !*error) {
            *error = [NSError errorWithDomain:@"com.lgt.hotconfig"
                                         code:3
                                     userInfo:@{ NSLocalizedDescriptionKey: @"顶层结构必须是 JSON 对象（{ ... }）" }];
        }
        return NO;
    }
    return [self applyDictionary:(NSDictionary *)obj error:error];
}

- (NSString *)currentJSONString {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *snapshot = @{
        @"enabled": [defaults objectForKey:LGTConfigEnabledKey] ?: @YES,
        @"qkBottomBarEnabled": [defaults objectForKey:LGTConfigQKBottomBarEnabledKey] ?: @YES,
        @"tabBarMode": [defaults objectForKey:LGTConfigTabBarModeKey] ?: @(LGTTabBarModeNativeUITabBar),
        @"extendContent": [defaults objectForKey:LGTConfigExtendContentKey] ?: @YES,
        @"useClearStyle": [defaults objectForKey:LGTConfigUseClearStyleKey] ?: @NO,
        @"interactive": [defaults objectForKey:LGTConfigInteractiveKey] ?: @YES,
        @"customBarsEnabled": [defaults objectForKey:LGTConfigCustomBarsEnabledKey] ?: @NO,
        @"highlightBars": [defaults objectForKey:LGTConfigHighlightBarsKey] ?: @NO,
        @"showStartupBadge": [defaults objectForKey:LGTConfigShowBadgeKey] ?: @YES,
        @"accentColor": _accentHex ?: @"#0D53FF",
        @"unselectedAlpha": @(_unselectedAlpha),
        @"barOffsetY": @(_barOffsetY),
        @"barHeightDelta": @(_barHeightDelta),
        @"floatingPillHeight": @(_floatingPillHeight),
        @"floatingSideMargin": @(_floatingSideMargin),
        @"floatingBottomGapOffset": @(_floatingBottomGapOffset),
        @"iconSize": @(_iconSize),
        @"avatarCanvasSize": @(_avatarCanvasSize),
        @"autoLoadURLOnLaunch": @(_autoLoadURLOnLaunch),
        @"forceFlutterFullScreen": @(_forceFlutterFullScreen),
        @"overrideBottomBarHeight": @(_overrideBottomBarHeight),
        @"hideClassNames": _hideClassNames ?: @[],
        @"hotConfigURL": [defaults stringForKey:LGTConfigHotConfigURLKey] ?: @"",
        @"hotScriptURL": [defaults stringForKey:LGTConfigHotScriptURLKey] ?: @"",
    };

    NSData *data = [NSJSONSerialization dataWithJSONObject:snapshot
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{}";
}

- (void)resetToDefaults {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:LGTConfigHotJSONKey];
    [self loadDefaultsValues];
    LGT_RefreshAllBars();
}

- (void)fetchJSONFromURLString:(NSString *)urlString
                    completion:(void (^)(BOOL ok, NSString *message))completion {
    NSString *trimmed = [urlString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *url = [NSURL URLWithString:trimmed];
    if (!url || (![url.scheme.lowercaseString isEqualToString:@"http"] &&
                 ![url.scheme.lowercaseString isEqualToString:@"https"])) {
        if (completion) completion(NO, @"请输入有效的 http:// 或 https:// 地址");
        return;
    }

    [[NSUserDefaults standardUserDefaults] setObject:trimmed forKey:LGTConfigHotConfigURLKey];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:10.0];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
                                     completionHandler:^(NSData * _Nullable data,
                                                         NSURLResponse * _Nullable response,
                                                         NSError * _Nullable err) {
        (void)response;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err || !data) {
                if (completion) {
                    completion(NO, [NSString stringWithFormat:@"拉取失败：%@\n（提示：局域网 http 可能受 ATS 限制，可改用 https 或直接粘贴 JSON）",
                                    err.localizedDescription ?: @"无响应数据"]);
                }
                return;
            }
            NSString *jsonStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            NSError *parseErr = nil;
            BOOL ok = [self applyJSONString:(jsonStr ?: @"") error:&parseErr];
            if (completion) {
                completion(ok, ok ? @"热配置已拉取并立即生效！" : (parseErr.localizedDescription ?: @"JSON 解析失败"));
            }
        });
    }] resume];
}

@end
