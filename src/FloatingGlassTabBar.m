#import "FloatingGlassTabBar.h"
#import "GlassNavBar.h"
#import <objc/message.h>

static const CGFloat kLGTFloatingPillHeight = 62.0;
static const CGFloat kLGTFloatingInnerPad   = 4.0;
static const CGFloat kLGTFloatingSideMargin = 18.0;

@interface LGTFloatingTabItemView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *badgeDot;
@property (nonatomic, copy) NSString *normalSymbol;
@property (nonatomic, copy) NSString *selectedSymbol;
@property (nonatomic, strong, nullable) UIImage *customNormalImage;
@property (nonatomic, strong, nullable) UIImage *customSelectedImage;
@property (nonatomic, strong, nullable) UIColor *accentColor;
@property (nonatomic, assign) BOOL selected;
@end

@implementation LGTFloatingTabItemView

- (instancetype)initWithTitle:(NSString *)title
                 normalSymbol:(NSString *)normalSymbol
               selectedSymbol:(NSString *)selectedSymbol {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = nil;
        self.userInteractionEnabled = NO; // 由外层统一处理点击与跟手拖动
        _normalSymbol = [normalSymbol copy];
        _selectedSymbol = [selectedSymbol copy];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.opaque = NO;
        _iconView.backgroundColor = nil;
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.text = title;
        _titleLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.opaque = NO;
        _titleLabel.backgroundColor = nil;
        [self addSubview:_titleLabel];

        _badgeDot = [[UIView alloc] init];
        _badgeDot.backgroundColor = [UIColor colorWithRed:13.0/255.0 green:83.0/255.0 blue:1.0 alpha:1.0];
        _badgeDot.layer.cornerRadius = 3.5;
        _badgeDot.hidden = YES;
        [self addSubview:_badgeDot];

        [self updateAppearance];
    }
    return self;
}

- (void)setSelected:(BOOL)selected {
    if (_selected == selected) return;
    _selected = selected;
    [self updateAppearance];
}

- (void)updateAppearance {
    UIColor *accent = _accentColor ?: [UIColor colorWithRed:13.0/255.0 green:83.0/255.0 blue:1.0 alpha:1.0];
    UIColor *inactive = [[UIColor labelColor] colorWithAlphaComponent:0.78];
    UIColor *tint = _selected ? accent : inactive;
    _badgeDot.backgroundColor = accent;

    UIImage *img = _selected ? (_customSelectedImage ?: _customNormalImage)
                             : (_customNormalImage ?: _customSelectedImage);
    if (!img) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                                                          weight:_selected ? UIImageSymbolWeightSemibold : UIImageSymbolWeightRegular];
        img = [UIImage systemImageNamed:(_selected ? _selectedSymbol : _normalSymbol) withConfiguration:cfg];
    }
    _iconView.image = img;
    _iconView.tintColor = tint;
    _titleLabel.textColor = tint;
    _titleLabel.font = [UIFont systemFontOfSize:10.0 weight:(_selected ? UIFontWeightSemibold : UIFontWeightMedium)];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat iconSize = 24.0;
    CGFloat labelH = 13.0;
    CGFloat spacing = 2.0;
    CGFloat totalH = iconSize + spacing + labelH;
    CGFloat topY = (h - totalH) * 0.5;

    _iconView.frame = CGRectMake((w - iconSize) * 0.5, topY, iconSize, iconSize);
    _titleLabel.frame = CGRectMake(2.0, CGRectGetMaxY(_iconView.frame) + spacing, MAX(w - 4.0, 0.0), labelH);
    _badgeDot.frame = CGRectMake(CGRectGetMaxX(_iconView.frame) - 2.0, topY - 1.0, 7.0, 7.0);
}

@end

@interface LGTFloatingGlassTabBar () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *pillContainer;
@property (nonatomic, strong) UIView *shadowView;
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, strong) UIView *selectionThumb;
@property (nonatomic, strong) UIView *itemsContainer;
@property (nonatomic, strong) NSMutableArray<LGTFloatingTabItemView *> *itemViews;
@property (nonatomic, strong) NSArray<NSString *> *titles;
@property (nonatomic, assign, readwrite) NSInteger selectedIndex;
@property (nonatomic, assign) BOOL isDragging;
@property (nonatomic, assign) NSInteger hoverIndex;
@property (nonatomic, assign) BOOL lastClear;
@property (nonatomic, assign) BOOL lastInteractive;
@property (nonatomic, assign) BOOL lastReduceTrans;
@property (nonatomic, assign) CGFloat pillHeight;
@property (nonatomic, assign) CGFloat sideMargin;
@property (nonatomic, assign) CGFloat bottomGapOffset;
@property (nonatomic, strong, nullable) UIColor *accentColor;
@property (nonatomic, strong) UISelectionFeedbackGenerator *feedback;
@end

@implementation LGTFloatingGlassTabBar

static UIVisualEffect *LGT_MakeFloatingEffect(BOOL useClear, BOOL interactive) {
    if (UIAccessibilityIsReduceTransparencyEnabled()) {
        return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    }
    if (LGT_IsNativeLiquidGlassAvailable()) {
        NSInteger style = useClear ? 1 : 0;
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
            id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassCls, factorySel, style);
            SEL setInteractiveSel = @selector(setInteractive:);
            if (effect && [effect respondsToSelector:setInteractiveSel]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, setInteractiveSel, interactive);
            }
            if ([effect isKindOfClass:[UIVisualEffect class]]) {
                return (UIVisualEffect *)effect;
            }
        }
#endif
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
}

static void LGT_SymbolsForTitle(NSString *title, NSUInteger index, NSString **outNormal, NSString **outSelected) {
    if ([title containsString:@"首页"] || index == 0) {
        *outNormal = @"house";
        *outSelected = @"house.fill";
    } else if ([title containsString:@"文件"] || index == 1) {
        *outNormal = @"folder";
        *outSelected = @"folder.fill";
    } else if ([title containsString:@"传输"] || index == 2) {
        *outNormal = @"arrow.up.arrow.down.circle";
        *outSelected = @"arrow.up.arrow.down.circle.fill";
    } else if ([title containsString:@"我的"] || index == 3) {
        *outNormal = @"person";
        *outSelected = @"person.fill";
    } else {
        *outNormal = @"circle";
        *outSelected = @"circle.fill";
    }
}

static UIColor *LGT_AdaptiveThumbColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithWhite:1.0 alpha:0.18];
        }
        return [UIColor colorWithWhite:0.0 alpha:0.075];
    }];
}

static UIColor *LGT_AdaptiveRimColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithWhite:1.0 alpha:0.18];
        }
        return [UIColor colorWithWhite:1.0 alpha:0.62];
    }];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = nil;
        self.clipsToBounds = NO;
        _itemViews = [NSMutableArray array];
        _selectedIndex = 0;
        _hoverIndex = 0;
        _lastClear = NO;
        _lastInteractive = YES;
        _lastReduceTrans = UIAccessibilityIsReduceTransparencyEnabled();
        _pillHeight = kLGTFloatingPillHeight;
        _sideMargin = kLGTFloatingSideMargin;
        _bottomGapOffset = 0.0;
        _feedback = [[UISelectionFeedbackGenerator alloc] init];

        _pillContainer = [[UIView alloc] init];
        _pillContainer.opaque = NO;
        _pillContainer.backgroundColor = nil;
        _pillContainer.clipsToBounds = NO;
        [self addSubview:_pillContainer];

        // 1. 外部柔和阴影（与玻璃裁剪层分离，避免被 clipsToBounds 截掉）
        _shadowView = [[UIView alloc] init];
        _shadowView.opaque = NO;
        _shadowView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.001];
        _shadowView.userInteractionEnabled = NO;
        _shadowView.layer.shadowColor = [UIColor blackColor].CGColor;
        _shadowView.layer.shadowOpacity = 0.14;
        _shadowView.layer.shadowRadius = 16.0;
        _shadowView.layer.shadowOffset = CGSizeMake(0.0, 6.0);
        [_pillContainer addSubview:_shadowView];

        // 2. 底层原生 iOS 26 UIGlassEffect 悬浮胶囊
        _glassView = [[UIVisualEffectView alloc] initWithEffect:LGT_MakeFloatingEffect(NO, YES)];
        _glassView.tag = LGTGlassViewTag;
        _glassView.opaque = NO;
        _glassView.backgroundColor = nil;
        _glassView.layer.backgroundColor = NULL;
        _glassView.userInteractionEnabled = NO;
        _glassView.clipsToBounds = YES;
        _glassView.layer.cornerCurve = kCACornerCurveContinuous;
        _glassView.layer.borderWidth = 0.6;
        _glassView.layer.borderColor = LGT_AdaptiveRimColor().CGColor;
        [_pillContainer addSubview:_glassView];

        // 3. 中层跟手滑块胶囊（选中态高亮）
        _selectionThumb = [[UIView alloc] init];
        _selectionThumb.opaque = NO;
        _selectionThumb.backgroundColor = LGT_AdaptiveThumbColor();
        _selectionThumb.layer.cornerCurve = kCACornerCurveContinuous;
        _selectionThumb.layer.borderWidth = 0.5;
        _selectionThumb.layer.borderColor = LGT_AdaptiveRimColor().CGColor;
        _selectionThumb.userInteractionEnabled = NO;
        [_pillContainer addSubview:_selectionThumb];

        // 4. 顶层按钮容器（永远处于玻璃与滑块之上）
        _itemsContainer = [[UIView alloc] init];
        _itemsContainer.opaque = NO;
        _itemsContainer.backgroundColor = nil;
        [_pillContainer addSubview:_itemsContainer];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.cancelsTouchesInView = YES;
        [_pillContainer addGestureRecognizer:tap];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.delegate = self;
        pan.cancelsTouchesInView = YES;
        [_pillContainer addGestureRecognizer:pan];
    }
    return self;
}

- (void)applyGlassStyleClear:(BOOL)useClear interactive:(BOOL)interactive {
    BOOL reduce = UIAccessibilityIsReduceTransparencyEnabled();
    if (_lastClear == useClear && _lastInteractive == interactive && _lastReduceTrans == reduce) {
        return;
    }
    _lastClear = useClear;
    _lastInteractive = interactive;
    _lastReduceTrans = reduce;
    _glassView.effect = LGT_MakeFloatingEffect(useClear, interactive);
}

- (void)applyPillHeight:(CGFloat)pillHeight
             sideMargin:(CGFloat)sideMargin
        bottomGapOffset:(CGFloat)bottomGapOffset
            accentColor:(nullable UIColor *)accentColor {
    BOOL layoutChanged = (fabs(_pillHeight - pillHeight) > 0.25 ||
                          fabs(_sideMargin - sideMargin) > 0.25 ||
                          fabs(_bottomGapOffset - bottomGapOffset) > 0.25);
    _pillHeight = pillHeight;
    _sideMargin = sideMargin;
    _bottomGapOffset = bottomGapOffset;
    if (accentColor && ![_accentColor isEqual:accentColor]) {
        _accentColor = accentColor;
        for (LGTFloatingTabItemView *item in _itemViews) {
            item.accentColor = accentColor;
            [item updateAppearance];
        }
    }
    if (layoutChanged) {
        [self setNeedsLayout];
    }
}

- (void)configureWithTitles:(NSArray<NSString *> *)titles {
    if (titles.count == 0) return;
    if (_titles && [_titles isEqualToArray:titles] && _itemViews.count == titles.count) {
        return;
    }

    _titles = [titles copy];
    for (UIView *v in _itemViews) {
        [v removeFromSuperview];
    }
    [_itemViews removeAllObjects];

    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *normal = nil;
        NSString *selected = nil;
        LGT_SymbolsForTitle(titles[i], i, &normal, &selected);
        LGTFloatingTabItemView *item = [[LGTFloatingTabItemView alloc] initWithTitle:titles[i]
                                                                        normalSymbol:normal
                                                                      selectedSymbol:selected];
        item.accentColor = _accentColor;
        item.selected = ((NSInteger)i == _selectedIndex);
        [item updateAppearance];
        [_itemsContainer addSubview:item];
        [_itemViews addObject:item];
    }

    if (_selectedIndex >= (NSInteger)_itemViews.count) {
        _selectedIndex = 0;
    }
    [self setNeedsLayout];
    [self layoutIfNeeded];
}

- (void)setCustomNormalImage:(nullable UIImage *)normalImage
               selectedImage:(nullable UIImage *)selectedImage
                     atIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_itemViews.count) return;
    LGTFloatingTabItemView *item = _itemViews[index];
    BOOL changed = NO;
    if (normalImage && item.customNormalImage != normalImage) {
        item.customNormalImage = normalImage;
        changed = YES;
    }
    if (selectedImage && item.customSelectedImage != selectedImage) {
        item.customSelectedImage = selectedImage;
        changed = YES;
    }
    if (changed) {
        [item updateAppearance];
    }
}

- (void)setBadgeVisible:(BOOL)visible atIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_itemViews.count) return;
    _itemViews[index].badgeDot.hidden = !visible;
}

- (void)setSelectedIndex:(NSInteger)index animated:(BOOL)animated notify:(BOOL)notify {
    if (_itemViews.count == 0) return;
    NSInteger clamped = MAX(0, MIN(index, (NSInteger)_itemViews.count - 1));
    _selectedIndex = clamped;
    _hoverIndex = clamped;

    for (NSInteger i = 0; i < (NSInteger)_itemViews.count; i++) {
        _itemViews[i].selected = (i == clamped);
    }

    CGRect targetThumb = [self thumbFrameForIndex:clamped];
    if (animated) {
        [UIView animateWithDuration:0.38
                              delay:0.0
             usingSpringWithDamping:0.78
              initialSpringVelocity:0.65
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.selectionThumb.frame = targetThumb;
            self.selectionThumb.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        _selectionThumb.frame = targetThumb;
        _selectionThumb.transform = CGAffineTransformIdentity;
    }

    if (notify && _onSelectTab) {
        _onSelectTab(clamped);
    }
}

- (CGRect)thumbFrameForIndex:(NSInteger)index {
    NSUInteger count = _itemViews.count;
    if (count == 0) return CGRectZero;
    CGFloat innerW = _pillContainer.bounds.size.width - kLGTFloatingInnerPad * 2.0;
    CGFloat innerH = _pillContainer.bounds.size.height - kLGTFloatingInnerPad * 2.0;
    if (innerW <= 0 || innerH <= 0) return CGRectZero;
    CGFloat itemW = innerW / (CGFloat)count;
    return CGRectMake(kLGTFloatingInnerPad + itemW * (CGFloat)index, kLGTFloatingInnerPad, itemW, innerH);
}

- (NSInteger)indexForPointX:(CGFloat)x {
    NSUInteger count = _itemViews.count;
    if (count == 0) return 0;
    CGFloat innerW = _pillContainer.bounds.size.width - kLGTFloatingInnerPad * 2.0;
    if (innerW <= 0) return 0;
    CGFloat rel = x - kLGTFloatingInnerPad;
    NSInteger idx = (NSInteger)floor((rel / innerW) * (CGFloat)count);
    return MAX(0, MIN(idx, (NSInteger)count - 1));
}

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    CGPoint pt = [tap locationInView:_pillContainer];
    NSInteger idx = [self indexForPointX:pt.x];
    [_feedback selectionChanged];
    [self setSelectedIndex:idx animated:YES notify:YES];

    // 轻弹选中图标
    if (idx >= 0 && idx < (NSInteger)_itemViews.count) {
        UIImageView *icon = _itemViews[idx].iconView;
        [UIView animateWithDuration:0.12 animations:^{
            icon.transform = CGAffineTransformMakeScale(0.88, 0.88);
        } completion:^(BOOL __unused finished) {
            [UIView animateWithDuration:0.28
                                  delay:0.0
                 usingSpringWithDamping:0.55
                  initialSpringVelocity:0.8
                                options:UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                icon.transform = CGAffineTransformIdentity;
            } completion:nil];
        }];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    NSUInteger count = _itemViews.count;
    if (count == 0) return;

    CGPoint pt = [pan locationInView:_pillContainer];
    CGFloat innerW = _pillContainer.bounds.size.width - kLGTFloatingInnerPad * 2.0;
    CGFloat innerH = _pillContainer.bounds.size.height - kLGTFloatingInnerPad * 2.0;
    CGFloat itemW = innerW / (CGFloat)count;

    if (pan.state == UIGestureRecognizerStateBegan) {
        _isDragging = YES;
        _hoverIndex = _selectedIndex;
        [_feedback prepare];
        [UIView animateWithDuration:0.18 animations:^{
            self.selectionThumb.transform = CGAffineTransformMakeScale(1.06, 1.12);
        }];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat minCenterX = kLGTFloatingInnerPad + itemW * 0.5;
        CGFloat maxCenterX = kLGTFloatingInnerPad + innerW - itemW * 0.5;
        CGFloat clampedX = MAX(minCenterX, MIN(pt.x, maxCenterX));
        _selectionThumb.center = CGPointMake(clampedX, kLGTFloatingInnerPad + innerH * 0.5);

        NSInteger idx = [self indexForPointX:pt.x];
        if (idx != _hoverIndex) {
            _hoverIndex = idx;
            [_feedback selectionChanged];
            for (NSInteger i = 0; i < (NSInteger)count; i++) {
                _itemViews[i].selected = (i == idx);
            }
        }
    } else {
        _isDragging = NO;
        NSInteger target = [self indexForPointX:pt.x];
        [self setSelectedIndex:target animated:YES notify:YES];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint v = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:_pillContainer];
        return fabs(v.x) > fabs(v.y) * 0.6;
    }
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 40.0 || h <= 40.0) return;

    CGFloat safeBottom = self.safeAreaInsets.bottom;
    if (safeBottom <= 0 && self.window) safeBottom = self.window.safeAreaInsets.bottom;
    CGFloat bottomGap = MAX(safeBottom - 10.0 + _bottomGapOffset, 4.0);
    CGFloat side = MAX(_sideMargin, 6.0);
    CGFloat pillH = MAX(_pillHeight, 48.0);
    CGFloat pillW = MAX(w - side * 2.0, 0.0);
    CGFloat pillY = h - bottomGap - pillH;
    if (pillY < 0.0) pillY = 0.0;

    _pillContainer.frame = CGRectMake(side, pillY, pillW, pillH);
    CGRect pb = _pillContainer.bounds;
    CGFloat radius = pb.size.height * 0.5;

    _shadowView.frame = pb;
    _shadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:pb cornerRadius:radius].CGPath;

    _glassView.frame = pb;
    _glassView.opaque = NO;
    _glassView.backgroundColor = nil;
    _glassView.layer.backgroundColor = NULL;
    _glassView.layer.cornerRadius = radius;
    _glassView.layer.borderColor = LGT_AdaptiveRimColor().CGColor;

    _selectionThumb.backgroundColor = LGT_AdaptiveThumbColor();
    _selectionThumb.layer.borderColor = LGT_AdaptiveRimColor().CGColor;
    _selectionThumb.layer.cornerRadius = (pb.size.height - kLGTFloatingInnerPad * 2.0) * 0.5;
    if (!_isDragging) {
        _selectionThumb.frame = [self thumbFrameForIndex:_selectedIndex];
    }

    _itemsContainer.frame = pb;
    NSUInteger count = _itemViews.count;
    if (count > 0) {
        CGFloat innerW = pb.size.width - kLGTFloatingInnerPad * 2.0;
        CGFloat innerH = pb.size.height - kLGTFloatingInnerPad * 2.0;
        CGFloat itemW = innerW / (CGFloat)count;
        for (NSUInteger i = 0; i < count; i++) {
            _itemViews[i].frame = CGRectMake(kLGTFloatingInnerPad + itemW * (CGFloat)i,
                                             kLGTFloatingInnerPad,
                                             itemW,
                                             innerH);
        }
    }
    // 保证顺序：阴影 -> 玻璃底 -> 滑块 -> 图标按钮顶层
    [_pillContainer bringSubviewToFront:_glassView];
    [_pillContainer bringSubviewToFront:_selectionThumb];
    [_pillContainer bringSubviewToFront:_itemsContainer];
}

// 让胶囊外透明区域的点击穿透到下方的滚动列表，不会挡住内容点击
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGPoint ptInPill = [self convertPoint:point toView:_pillContainer];
    return [_pillContainer pointInside:ptInPill withEvent:event];
}

@end
