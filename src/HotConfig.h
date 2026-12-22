#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 零重签 JSON 热配置键（存储在 NSUserDefaults）。
extern NSString * const LGTConfigHotJSONKey;
extern NSString * const LGTConfigHotConfigURLKey;
extern NSString * const LGTConfigHotScriptURLKey;

/// 管理远程/剪贴板 JSON 热配置，支持无需重编重签实时调节底栏样式与参数。
@interface LGTHotConfig : NSObject

@property (nonatomic, strong, readonly) UIColor *accentColor;
@property (nonatomic, strong, readonly) UIColor *unselectedTintColor;
@property (nonatomic, assign, readonly) CGFloat unselectedAlpha;
@property (nonatomic, assign, readonly) CGFloat barOffsetY;
@property (nonatomic, assign, readonly) CGFloat barHeightDelta;
@property (nonatomic, assign, readonly) CGFloat floatingPillHeight;
@property (nonatomic, assign, readonly) CGFloat floatingSideMargin;
@property (nonatomic, assign, readonly) CGFloat floatingBottomGapOffset;
@property (nonatomic, assign, readonly) CGFloat iconSize;
@property (nonatomic, assign, readonly) CGFloat avatarCanvasSize;
@property (nonatomic, assign, readonly) BOOL autoLoadURLOnLaunch;
@property (nonatomic, assign, readonly) BOOL forceFlutterFullScreen;
@property (nonatomic, assign, readonly) CGFloat overrideBottomBarHeight; // < 0 表示不覆盖
@property (nonatomic, copy, readonly) NSArray<NSString *> *hideClassNames;

+ (instancetype)shared;

/// 解析并保存 JSON 字符串，立即同步到开关配置并刷新全部底栏。
- (BOOL)applyJSONString:(NSString *)jsonString error:(NSError * _Nullable * _Nullable)error;

/// 应用已解析的 JSON 字典（供 JavaScriptCore 桥接直接调用）。
- (BOOL)applyDictionary:(NSDictionary *)dict error:(NSError * _Nullable * _Nullable)error;

/// 导出当前生效的完整 JSON 配置模板（美化格式，方便复制修改）。
- (NSString *)currentJSONString;

/// 清空自定义热配置并恢复默认参数。
- (void)resetToDefaults;

/// 从远程/局域网 URL 拉取 JSON 配置并立即热生效（禁止缓存）。
- (void)fetchJSONFromURLString:(NSString *)urlString
                    completion:(void (^)(BOOL ok, NSString *message))completion;

/// 工具方法：解析 "#RRGGBB" / "#RRGGBBAA" 颜色字符串。
+ (nullable UIColor *)colorFromHexString:(NSString *)hexString;

@end

NS_ASSUME_NONNULL_END
