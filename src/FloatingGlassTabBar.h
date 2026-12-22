#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^LGTFloatingTabSelectBlock)(NSInteger index);

/// 真正的 iOS 26+ 悬浮液态玻璃底栏组件：
/// - 底层：UIVisualEffectView (UIGlassEffect regular/clear, interactive=YES) + 独立柔光阴影层
/// - 中层：可跟手拖动、弹簧吸附、按下微膨的胶囊滑块
/// - 顶层：永远位于滑块与玻璃之上的 SF Symbol 图标 + 标题按钮 + 品牌蓝点角标
@interface LGTFloatingGlassTabBar : UIView

@property (nonatomic, assign, readonly) NSInteger selectedIndex;
@property (nonatomic, copy, nullable) LGTFloatingTabSelectBlock onSelectTab;

- (void)configureWithTitles:(NSArray<NSString *> *)titles;
- (void)setCustomNormalImage:(nullable UIImage *)normalImage
               selectedImage:(nullable UIImage *)selectedImage
                     atIndex:(NSInteger)index;
- (void)setBadgeVisible:(BOOL)visible atIndex:(NSInteger)index;
- (void)setSelectedIndex:(NSInteger)index animated:(BOOL)animated notify:(BOOL)notify;
- (void)applyGlassStyleClear:(BOOL)useClear interactive:(BOOL)interactive;
- (void)applyPillHeight:(CGFloat)pillHeight
             sideMargin:(CGFloat)sideMargin
        bottomGapOffset:(CGFloat)bottomGapOffset
            accentColor:(nullable UIColor *)accentColor;

@end

NS_ASSUME_NONNULL_END
