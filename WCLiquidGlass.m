#import "WCLiquidGlass.h"
#import "WCLiquidGlassCrashLogger.h"
#import "WCLiquidGlassHomeCorners.h"
#import "WCLiquidGlassMessageNotificationSettings.h"
#import "WCLiquidGlassMenu.h"
#import "WCLiquidGlassPreferences.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static const NSUInteger WCLiquidGlassMaximumButtonCount = 16;

@interface WCLiquidGlassMenuProxyButton : UIButton
@end

@implementation WCLiquidGlassMenuProxyButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *superview = self.superview;
    if (!superview) {
        return [super pointInside:point withEvent:event];
    }
    CGPoint superviewPoint = [self convertPoint:point toView:superview];
    return CGRectContainsPoint(superview.bounds, superviewPoint);
}

@end

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <math.h>

#ifndef WCLIQUIDGLASS_VERSION
#define WCLIQUIDGLASS_VERSION "Unknown"
#endif

static UIColor *WCLiquidGlassBackdropTopColor(UITraitCollection *traits) {
    return traits.userInterfaceStyle == UIUserInterfaceStyleDark
        ? [UIColor colorWithRed:0.10 green:0.16 blue:0.15 alpha:1.0]
        : [UIColor colorWithRed:0.98 green:0.88 blue:0.77 alpha:1.0];
}

static UIColor *WCLiquidGlassBackdropBaseColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return WCLiquidGlassBackdropTopColor(traits);
    }];
}

@interface WCLiquidGlassBackdropView : UIView
@end

@implementation WCLiquidGlassBackdropView

+ (Class)layerClass {
    return CAGradientLayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self wc_updateColors];
    }
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self wc_updateColors];
    }
}

- (void)wc_updateColors {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
    gradient.colors = dark
        ? @[(id)WCLiquidGlassBackdropTopColor(self.traitCollection).CGColor,
            (id)[UIColor colorWithRed:0.15 green:0.20 blue:0.23 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.08 green:0.07 blue:0.15 alpha:1.0].CGColor]
        : @[(id)WCLiquidGlassBackdropTopColor(self.traitCollection).CGColor,
            (id)[UIColor colorWithRed:0.75 green:0.89 blue:0.83 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.82 green:0.84 blue:0.96 alpha:1.0].CGColor];
    gradient.locations = @[@0.0, @0.52, @1.0];
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
}

@end

static UIVisualEffect *WCLiquidGlassGlassEffect(WCLiquidGlassGlassAppearance appearance);

static UIVisualEffect *WCLiquidGlassSettingsEffect(void) {
    return WCLiquidGlassGlassEffect(WCLiquidGlassGlassAppearanceBalanced);
}

static UIVisualEffect *WCLiquidGlassGlassEffect(WCLiquidGlassGlassAppearance appearance) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    SEL factorySelector = NSSelectorFromString(@"effectWithStyle:");
    if (glassClass && [glassClass respondsToSelector:factorySelector]) {
        UIVisualEffect *effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassClass,
                                                                           factorySelector,
                                                                           appearance == WCLiquidGlassGlassAppearanceClear ? 1 : 0);
        if (appearance == WCLiquidGlassGlassAppearanceTinted) {
            SEL tintColorSelector = NSSelectorFromString(@"setTintColor:");
            if ([effect respondsToSelector:tintColorSelector]) {
                UIColor *tintColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
                    return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                        ? [UIColor colorWithWhite:1.0 alpha:0.23]
                        : [UIColor colorWithWhite:1.0 alpha:0.16];
                }];
                ((void (*)(id, SEL, id))objc_msgSend)(effect, tintColorSelector, tintColor);
            }
        }
        if (effect) {
            return effect;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
}

static const CGFloat WCLiquidGlassSettingsCardRadius = 22.0;
static const CGFloat WCLiquidGlassSettingsCardMargin = 20.0;

// Inset-grouped geometry already includes safe-area compensation on Duo.
// Prefer actual inset rows; never add the default margin to a larger safe inset.
static CGRect WCLiquidGlassSettingsCardHorizontalFrame(UITableView *tableView, UITableViewCell *cell) {
    CGRect bounds = tableView.bounds;
    CGRect safeFrame = tableView.safeAreaLayoutGuide.layoutFrame;
    CGFloat left = MAX(CGRectGetMinX(bounds) + WCLiquidGlassSettingsCardMargin, CGRectGetMinX(safeFrame));
    CGFloat right = MIN(CGRectGetMaxX(bounds) - WCLiquidGlassSettingsCardMargin, CGRectGetMaxX(safeFrame));
    if (cell.superview && [cell isDescendantOfView:tableView]) {
        CGRect rowFrame = [cell convertRect:cell.bounds toView:tableView];
        CGFloat rowLeft = CGRectGetMinX(rowFrame);
        CGFloat rowRight = CGRectGetMaxX(rowFrame);
        if (rowLeft >= left - 0.5 && rowRight <= right + 0.5 && rowRight > rowLeft) {
            left = rowLeft;
            right = rowRight;
        }
    }
    return CGRectMake(left, 0.0, MAX(0.0, right - left), 0.0);
}

static UIVisualEffectView *WCLiquidGlassMakeSettingsCard(void) {
    UIVisualEffectView *card = [[UIVisualEffectView alloc] initWithEffect:WCLiquidGlassSettingsEffect()];
    card.layer.cornerRadius = WCLiquidGlassSettingsCardRadius;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    return card;
}

// One continuous effect per visible section, rather than one effect per row.
// UIKit still owns cell layout, editing, accessories, selection and scrolling.
@interface WCLiquidGlassSettingsTableView : UITableView
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, UIVisualEffectView *> *sectionCards;
@end

@implementation WCLiquidGlassSettingsTableView

- (instancetype)initWithFrame:(CGRect)frame style:(UITableViewStyle)style {
    self = [super initWithFrame:frame style:style];
    if (self) {
        _sectionCards = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    NSMutableDictionary<NSNumber *, UITableViewCell *> *active = [NSMutableDictionary dictionary];
    UIView *firstCellContainer = nil;
    NSUInteger firstIndex = NSNotFound;
    NSArray<UIView *> *subviews = self.subviews;
    for (UITableViewCell *cell in self.visibleCells) {
        NSIndexPath *indexPath = [self indexPathForCell:cell];
        if (!indexPath || indexPath.section >= self.numberOfSections) {
            continue;
        }
        active[@(indexPath.section)] = cell;
        UIView *container = cell;
        while (container.superview && container.superview != self) {
            container = container.superview;
        }
        if (container.superview == self) {
            NSUInteger index = [subviews indexOfObjectIdenticalTo:container];
            if (index != NSNotFound && index < firstIndex) {
                firstIndex = index;
                firstCellContainer = container;
            }
        }
    }
    for (NSNumber *key in self.sectionCards.allKeys.copy) {
        if (!active[key] || !firstCellContainer) {
            [self.sectionCards[key] removeFromSuperview];
            [self.sectionCards removeObjectForKey:key];
        }
    }
    if (!firstCellContainer) {
        return;
    }
    [active enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, UITableViewCell *cell, __unused BOOL *stop) {
        NSInteger section = key.integerValue;
        NSInteger rows = [self numberOfRowsInSection:section];
        if (rows <= 0) {
            return;
        }
        CGRect first = [self rectForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
        CGRect last = [self rectForRowAtIndexPath:[NSIndexPath indexPathForRow:rows - 1 inSection:section]];
        CGRect horizontal = WCLiquidGlassSettingsCardHorizontalFrame(self, cell);
        CGRect frame = CGRectMake(CGRectGetMinX(horizontal), CGRectGetMinY(first),
                                  CGRectGetWidth(horizontal), CGRectGetMaxY(last) - CGRectGetMinY(first));
        UIVisualEffectView *card = self.sectionCards[key];
        if (CGRectIsEmpty(frame) || CGRectIsNull(frame) || CGRectIsInfinite(frame)) {
            [card removeFromSuperview];
            [self.sectionCards removeObjectForKey:key];
            return;
        }
        if (!card) {
            card = WCLiquidGlassMakeSettingsCard();
            card.userInteractionEnabled = NO;
            card.accessibilityElementsHidden = YES;
            self.sectionCards[key] = card;
        }
        if (card.superview != self ||
            [self.subviews indexOfObjectIdenticalTo:card] > [self.subviews indexOfObjectIdenticalTo:firstCellContainer]) {
            [self insertSubview:card belowSubview:firstCellContainer];
        }
        if (!CGRectEqualToRect(card.frame, frame)) {
            [UIView performWithoutAnimation:^{ card.frame = frame; }];
        }
    }];
}

@end

static UIFont *WCLiquidGlassFont(CGFloat size, UIFontWeight weight);

static UIFontTextStyle WCLiquidGlassTextStyleForSize(CGFloat size) {
    if (size >= 20.0) {
        return UIFontTextStyleTitle2;
    }
    if (size >= 16.0) {
        return UIFontTextStyleBody;
    }
    if (size >= 14.0) {
        return UIFontTextStyleSubheadline;
    }
    if (size >= 12.0) {
        return UIFontTextStyleFootnote;
    }
    return UIFontTextStyleCaption2;
}

static BOOL WCLiquidGlassHasDifferentContentSizeCategory(UITraitCollection *current,
                                                          UITraitCollection *previous) {
    return ![current.preferredContentSizeCategory isEqualToString:previous.preferredContentSizeCategory];
}

static CGFloat WCLiquidGlassSectionHeaderHeight(void) {
    return MAX(38.0, ceil(WCLiquidGlassFont(13.0, UIFontWeightSemibold).lineHeight + 8.0));
}

static CGFloat WCLiquidGlassFooterHeight(NSString *text, CGFloat minimumHeight, UITableView *tableView) {
    UIFont *font = WCLiquidGlassFont(13.0, UIFontWeightRegular);
    CGFloat cardWidth = CGRectGetWidth(WCLiquidGlassSettingsCardHorizontalFrame(tableView, nil));
    if (cardWidth <= 40.0) {
        cardWidth = MAX(40.0, CGRectGetWidth(UIScreen.mainScreen.bounds) - 2.0 * WCLiquidGlassSettingsCardMargin);
    }
    CGFloat width = MAX(1.0, cardWidth - 24.0);
    CGRect textBounds = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                           options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                        attributes:@{NSFontAttributeName: font}
                                           context:nil];
    return MAX(minimumHeight, ceil(textBounds.size.height + 12.0));
}

static CGFloat WCLiquidGlassHeaderHeight(void) {
    CGFloat textHeight = WCLiquidGlassFont(22.0, UIFontWeightSemibold).lineHeight + 4.0 +
        WCLiquidGlassFont(14.0, UIFontWeightRegular).lineHeight * 2.0 + 10.0 +
        MAX(24.0, WCLiquidGlassFont(11.5, UIFontWeightSemibold).lineHeight + 8.0);
    return MAX(164.0, ceil(50.0 + textHeight));
}

static void WCLiquidGlassConfigureTableBackground(UITableViewController *controller) {
    UIColor *backgroundColor = WCLiquidGlassBackdropBaseColor();
    controller.view.backgroundColor = backgroundColor;
    controller.tableView.backgroundColor = backgroundColor;
    controller.tableView.backgroundView = [[WCLiquidGlassBackdropView alloc] init];
}

static void WCLiquidGlassMakeSettingsCellTransparent(UITableViewCell *cell) {
    cell.backgroundView = nil;
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    cell.backgroundConfiguration = [UIBackgroundConfiguration clearConfiguration];
    // Preserve press feedback without an opaque grouped-cell fill.
    cell.configurationUpdateHandler = ^(UITableViewCell *updatedCell, UICellConfigurationState *state) {
        UIBackgroundConfiguration *background = [UIBackgroundConfiguration clearConfiguration];
        if (state.isHighlighted && updatedCell.selectionStyle != UITableViewCellSelectionStyleNone) {
            background.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.07];
        }
        updatedCell.backgroundConfiguration = background;
    };
}

static void WCLiquidGlassStyleCardCell(UITableViewCell *cell,
                                       NSIndexPath *indexPath,
                                       UITableView *tableView) {
    (void)indexPath;
    (void)tableView;
    WCLiquidGlassMakeSettingsCellTransparent(cell);
}

@implementation WCLiquidGlassSettingsTableController

- (void)loadView {
    WCLiquidGlassSettingsTableView *table = [[WCLiquidGlassSettingsTableView alloc] initWithFrame:CGRectZero
                                                                                          style:UITableViewStyleInsetGrouped];
    self.tableView = table;
    table.delegate = self;
    table.dataSource = self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WCLiquidGlassConfigureTableBackground(self);
    self.tableView.separatorColor = [UIColor.separatorColor colorWithAlphaComponent:0.28];
}

@end

static UIFont *WCLiquidGlassFont(CGFloat size, UIFontWeight weight) {
    NSString *fontName = weight >= UIFontWeightSemibold ? @"PingFangSC-Semibold" : @"PingFangSC-Regular";
    UIFont *font = [UIFont fontWithName:fontName size:size] ?: [UIFont systemFontOfSize:size weight:weight];
    return [[UIFontMetrics metricsForTextStyle:WCLiquidGlassTextStyleForSize(size)] scaledFontForFont:font];
}

@interface WCLiquidGlassSettingsSectionTextView : UIView
@property(nonatomic, strong) UILabel *label;
@property(nonatomic) BOOL footer;
@end

@implementation WCLiquidGlassSettingsSectionTextView
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    CGRect horizontal = bounds;
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:UITableView.class]) {
            UITableView *tableView = (UITableView *)ancestor;
            CGRect card = WCLiquidGlassSettingsCardHorizontalFrame(tableView, tableView.visibleCells.firstObject);
            horizontal = [tableView convertRect:CGRectMake(card.origin.x, 0.0, card.size.width, 1.0) toView:self];
            break;
        }
    }
    CGFloat left = MAX(CGRectGetMinX(bounds), CGRectGetMinX(horizontal)) + 12.0;
    CGFloat right = MIN(CGRectGetMaxX(bounds), CGRectGetMaxX(horizontal)) - 12.0;
    self.label.frame = CGRectMake(left, 4.0, MAX(1.0, right - left),
                                  MAX(0.0, CGRectGetHeight(bounds) - 8.0));
}
@end

static UIView *WCLiquidGlassSectionText(NSString *text, UIColor *color, BOOL footer) {
    WCLiquidGlassSettingsSectionTextView *view = [[WCLiquidGlassSettingsSectionTextView alloc] init];
    view.footer = footer;
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = WCLiquidGlassFont(13.0, footer ? UIFontWeightRegular : UIFontWeightSemibold);
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = color;
    label.numberOfLines = footer ? 0 : 1;
    view.label = label;
    [view addSubview:label];
    return view;
}

static UIView *WCLiquidGlassSectionLabel(NSString *text, UIColor *color) {
    return WCLiquidGlassSectionText(text, color, NO);
}

static UIView *WCLiquidGlassFooterLabel(NSString *text) {
    return WCLiquidGlassSectionText(text, UIColor.secondaryLabelColor, YES);
}

static void WCLiquidGlassConfigureCell(UITableViewCell *cell,
                                       NSString *title,
                                       NSString *secondaryText,
                                       UIImage *image,
                                       UIColor *titleColor) {
    UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
    content.text = title;
    content.secondaryText = secondaryText;
    content.image = image;
    content.textProperties.font = WCLiquidGlassFont(17.0, UIFontWeightRegular);
    content.textProperties.adjustsFontForContentSizeCategory = YES;
    content.textProperties.color = titleColor ?: UIColor.labelColor;
    content.secondaryTextProperties.font = WCLiquidGlassFont(15.0, UIFontWeightRegular);
    content.secondaryTextProperties.adjustsFontForContentSizeCategory = YES;
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    content.imageProperties.maximumSize = CGSizeMake(28.0, 28.0);
    content.imageProperties.reservedLayoutSize = CGSizeMake(28.0, 28.0);
    content.imageProperties.tintColor = UIColor.labelColor;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(10.0, 16.0, 10.0, 12.0);
    cell.contentConfiguration = content;
    WCLiquidGlassMakeSettingsCellTransparent(cell);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
}

static UIImageView *WCLiquidGlassSelectedCheckmarkView(void) {
    UIImageView *imageView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill"]];
    imageView.frame = CGRectMake(0.0, 0.0, 28.0, 28.0);
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.tintColor = UIColor.systemBlueColor;
    imageView.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:24.0
                                                                                               weight:UIImageSymbolWeightSemibold];
    return imageView;
}

typedef void (^WCLiquidGlassOptionSelectionHandler)(NSUInteger index);

static void WCLiquidGlassConfigureSheet(UISheetPresentationController *sheet,
                                         BOOL allowsMediumDetent) {
    if (!sheet) {
        return;
    }
    if (@available(iOS 15.0, *)) {
        sheet.detents = allowsMediumDetent
            ? @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]]
            : @[[UISheetPresentationControllerDetent largeDetent]];
        sheet.prefersGrabberVisible = YES;
        if (allowsMediumDetent) {
            sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierMedium;
        }
    }
}

static void WCLiquidGlassPresentSettingsSheet(UIViewController *presenter,
                                              UIViewController *content,
                                              BOOL allowsMediumDetent) {
    UINavigationController *navigationController = [[UINavigationController alloc] initWithRootViewController:content];
    navigationController.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        WCLiquidGlassConfigureSheet(navigationController.sheetPresentationController, allowsMediumDetent);
    }
    [presenter presentViewController:navigationController animated:YES completion:nil];
}

static void WCLiquidGlassPresentActionSheet(UIViewController *controller,
                                             UIView *sourceView,
                                             NSString *title,
                                             NSString *message,
                                             NSArray<NSString *> *options,
                                             WCLiquidGlassOptionSelectionHandler handler) {
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:title
                                                                     message:message
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    [options enumerateObjectsUsingBlock:^(NSString *optionTitle, NSUInteger index, __unused BOOL *stop) {
        [picker addAction:[UIAlertAction actionWithTitle:optionTitle
                                                    style:UIAlertActionStyleDefault
                                                  handler:^(__unused UIAlertAction *action) {
            if (handler) {
                handler(index);
            }
        }]];
    }];
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = sourceView;
    picker.popoverPresentationController.sourceRect = sourceView.bounds;
    [controller presentViewController:picker animated:YES completion:nil];
}

static UIAlertController *WCLiquidGlassMakeActionSheet(UIView *sourceView,
                                                        NSString *title,
                                                        NSString *message) {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                     message:message
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.popoverPresentationController.sourceView = sourceView;
    sheet.popoverPresentationController.sourceRect = sourceView.bounds;
    return sheet;
}

static void WCLiquidGlassPresentMessageSwipeSizePicker(UIViewController *controller, UIView *sourceView) {
    WCLiquidGlassPresentActionSheet(controller,
                                    sourceView,
                                    @"左滑菜单大小",
                                    @"仅影响左滑“引用 / 转发 / 复读”的原生液态面板。",
                                    @[@"Small", @"Medium", @"Large", @"Automatic"],
                                    ^(NSUInteger index) {
        [WCLiquidGlassPreferences setMessageSwipeMenuElementSize:(WCLiquidGlassMenuElementSize)index];
    });
}

void WCLiquidGlassConfigureSettingsTableBackground(UITableViewController *controller) {
    WCLiquidGlassConfigureTableBackground(controller);
}

void WCLiquidGlassStyleSettingsCardCell(UITableViewCell *cell,
                                        NSIndexPath *indexPath,
                                        UITableView *tableView) {
    WCLiquidGlassStyleCardCell(cell, indexPath, tableView);
}

UIView *WCLiquidGlassSettingsSectionHeader(NSString *text) {
    return WCLiquidGlassSectionLabel(text, UIColor.secondaryLabelColor);
}

CGFloat WCLiquidGlassSettingsSectionHeaderHeight(void) {
    return WCLiquidGlassSectionHeaderHeight();
}

UIView *WCLiquidGlassSettingsFooter(NSString *text) {
    return WCLiquidGlassFooterLabel(text);
}

CGFloat WCLiquidGlassSettingsFooterHeight(NSString *text, CGFloat minimumHeight, UITableView *tableView) {
    return WCLiquidGlassFooterHeight(text, minimumHeight, tableView);
}

void WCLiquidGlassConfigureSettingsCell(UITableViewCell *cell,
                                        NSString *title,
                                        NSString *secondaryText,
                                        UIImage * _Nullable image,
                                        UIColor *titleColor) {
    WCLiquidGlassConfigureCell(cell, title, secondaryText, image, titleColor);
}

static NSString *WCLiquidGlassGlassAppearanceTitle(WCLiquidGlassGlassAppearance appearance) {
    switch (appearance) {
        case WCLiquidGlassGlassAppearanceBalanced:
            return @"平衡";
        case WCLiquidGlassGlassAppearanceTinted:
            return @"色调";
        default:
            return @"通透";
    }
}

@interface WCLiquidGlassGlassPreviewView : UIView

@property(nonatomic, strong) UIView *menuPreview;

- (void)setAppearance:(WCLiquidGlassGlassAppearance)appearance;

@end


@implementation WCLiquidGlassGlassPreviewView

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (!self) {
        return nil;
    }

    self.layer.cornerRadius = WCLiquidGlassSettingsCardRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    self.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.07 green:0.10 blue:0.14 alpha:1.0]
            : [UIColor colorWithRed:0.74 green:0.88 blue:0.97 alpha:1.0];
    }];

    UIView *sky = [[UIView alloc] init];
    sky.translatesAutoresizingMaskIntoConstraints = NO;
    sky.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.12 green:0.22 blue:0.31 alpha:0.92]
            : [UIColor colorWithRed:0.44 green:0.75 blue:0.96 alpha:0.88];
    }];

    UIView *building = [[UIView alloc] init];
    building.translatesAutoresizingMaskIntoConstraints = NO;
    building.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.37 green:0.43 blue:0.49 alpha:0.86]
            : [UIColor colorWithRed:0.94 green:0.90 blue:0.80 alpha:0.94];
    }];
    building.layer.cornerRadius = 22.0;
    building.layer.cornerCurve = kCACornerCurveContinuous;
    building.transform = CGAffineTransformMakeRotation(-0.08);

    UIView *foliage = [[UIView alloc] init];
    foliage.translatesAutoresizingMaskIntoConstraints = NO;
    foliage.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.10 green:0.26 blue:0.18 alpha:0.94]
            : [UIColor colorWithRed:0.19 green:0.47 blue:0.31 alpha:0.86];
    }];
    foliage.layer.cornerRadius = 80.0;
    foliage.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"液态，呈现更多内容";
    title.font = WCLiquidGlassFont(22.0, UIFontWeightSemibold);
    title.adjustsFontForContentSizeCategory = YES;
    title.textColor = UIColor.whiteColor;

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.text = @"层次、色彩与光线会自然透过控件。";
    subtitle.font = WCLiquidGlassFont(14.0, UIFontWeightRegular);
    subtitle.adjustsFontForContentSizeCategory = YES;
    subtitle.numberOfLines = 2;
    subtitle.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.86];

    _menuPreview = WCLiquidGlassCreateStaticMenuPreview();
    _menuPreview.translatesAutoresizingMaskIntoConstraints = NO;

    [self addSubview:sky];
    [self addSubview:building];
    [self addSubview:foliage];
    [self addSubview:title];
    [self addSubview:subtitle];
    [self addSubview:_menuPreview];
    [NSLayoutConstraint activateConstraints:@[
        [sky.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [sky.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [sky.topAnchor constraintEqualToAnchor:self.topAnchor],
        [sky.heightAnchor constraintEqualToAnchor:self.heightAnchor multiplier:0.58],
        [building.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:24.0],
        [building.topAnchor constraintEqualToAnchor:self.topAnchor constant:24.0],
        [building.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.62],
        [building.heightAnchor constraintEqualToAnchor:self.heightAnchor multiplier:0.48],
        [foliage.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:-42.0],
        [foliage.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:54.0],
        [foliage.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.70],
        [foliage.heightAnchor constraintEqualToAnchor:self.heightAnchor multiplier:0.40],
        [title.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:22.0],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-22.0],
        [title.topAnchor constraintEqualToAnchor:self.topAnchor constant:26.0],
        [subtitle.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [subtitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-22.0],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:5.0],
        [_menuPreview.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_menuPreview.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_menuPreview.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_menuPreview.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];
    return self;
}

- (void)setAppearance:(WCLiquidGlassGlassAppearance)appearance {
    (void)appearance;
    WCLiquidGlassRefreshStaticMenuPreview(self.menuPreview);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self setAppearance:WCLiquidGlassPreferences.glassAppearance];
    }
}

@end

@interface WCLiquidGlassGlassEndpointIcon : UIView

@property(nonatomic, assign) BOOL filled;
@property(nonatomic, strong) CAShapeLayer *rectangleLayer;
@property(nonatomic, strong) CAShapeLayer *ellipseLayer;

- (instancetype)initWithFilled:(BOOL)filled;

@end


@implementation WCLiquidGlassGlassEndpointIcon

- (instancetype)initWithFilled:(BOOL)filled {
    self = [super initWithFrame:CGRectZero];
    if (!self) {
        return nil;
    }
    _filled = filled;
    self.opaque = NO;
    _rectangleLayer = [CAShapeLayer layer];
    _ellipseLayer = [CAShapeLayer layer];
    [self.layer addSublayer:_rectangleLayer];
    [self.layer addSublayer:_ellipseLayer];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIColor *color = UIColor.secondaryLabelColor;
    CGRect rectangle = CGRectMake(1.5, 2.0, CGRectGetWidth(self.bounds) - 11.0, CGRectGetHeight(self.bounds) - 10.0);
    CGRect ellipse = CGRectMake(CGRectGetWidth(self.bounds) - 20.0,
                                CGRectGetHeight(self.bounds) - 17.0,
                                18.5,
                                14.5);
    self.rectangleLayer.path = [UIBezierPath bezierPathWithRoundedRect:rectangle cornerRadius:4.5].CGPath;
    self.ellipseLayer.path = [UIBezierPath bezierPathWithOvalInRect:ellipse].CGPath;
    if (self.filled) {
        self.rectangleLayer.fillColor = [color colorWithAlphaComponent:0.82].CGColor;
        self.rectangleLayer.strokeColor = UIColor.clearColor.CGColor;
        self.ellipseLayer.fillColor = color.CGColor;
        self.ellipseLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.86].CGColor;
        self.ellipseLayer.lineWidth = 2.4;
    } else {
        self.rectangleLayer.fillColor = UIColor.clearColor.CGColor;
        self.rectangleLayer.strokeColor = color.CGColor;
        self.rectangleLayer.lineWidth = 2.4;
        self.ellipseLayer.fillColor = UIColor.clearColor.CGColor;
        self.ellipseLayer.strokeColor = color.CGColor;
        self.ellipseLayer.lineWidth = 2.4;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self setNeedsLayout];
    }
}

@end

@interface WCLiquidGlassGlassAppearanceControl : UIView

@property(nonatomic, strong) UISlider *slider;
@property(nonatomic, copy) NSArray<UIButton *> *stageButtons;
@property(nonatomic, copy) NSArray<NSLayoutConstraint *> *stageCenterConstraints;
@property(nonatomic, copy) NSArray<UIView *> *markers;
@property(nonatomic, strong) UISelectionFeedbackGenerator *selectionFeedbackGenerator;
@property(nonatomic, copy) void (^appearanceChanged)(WCLiquidGlassGlassAppearance appearance);

- (void)setAppearance:(WCLiquidGlassGlassAppearance)appearance animated:(BOOL)animated;

@end


@implementation WCLiquidGlassGlassAppearanceControl

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (!self) {
        return nil;
    }

    UIVisualEffectView *card = WCLiquidGlassMakeSettingsCard();
    card.frame = self.bounds;
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    card.userInteractionEnabled = NO;
    [self addSubview:card];
    self.backgroundColor = UIColor.clearColor;
    _selectionFeedbackGenerator = [[UISelectionFeedbackGenerator alloc] init];
    [_selectionFeedbackGenerator prepare];

    WCLiquidGlassGlassEndpointIcon *clearIcon = [[WCLiquidGlassGlassEndpointIcon alloc] initWithFilled:NO];
    clearIcon.translatesAutoresizingMaskIntoConstraints = NO;

    WCLiquidGlassGlassEndpointIcon *tintedIcon = [[WCLiquidGlassGlassEndpointIcon alloc] initWithFilled:YES];
    tintedIcon.translatesAutoresizingMaskIntoConstraints = NO;

    _slider = [[UISlider alloc] init];
    _slider.translatesAutoresizingMaskIntoConstraints = NO;
    _slider.minimumValue = WCLiquidGlassGlassAppearanceClear;
    _slider.maximumValue = WCLiquidGlassGlassAppearanceTinted;
    _slider.continuous = YES;
    SEL sliderStyleSelector = NSSelectorFromString(@"setSliderStyle:");
    if ([_slider respondsToSelector:sliderStyleSelector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(_slider, sliderStyleSelector, 0);
    }
    _slider.accessibilityLabel = @"液态效果";
    _slider.accessibilityHint = @"向左更通透，向右增加色调和可读性";
    [_slider addTarget:self action:@selector(wc_sliderChanged:) forControlEvents:UIControlEventValueChanged];
    UITapGestureRecognizer *sliderTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                 action:@selector(wc_sliderTapped:)];
    sliderTap.cancelsTouchesInView = NO;
    [_slider addGestureRecognizer:sliderTap];
    [self addSubview:_slider];

    NSArray<NSString *> *titles = @[@"透明", @"平衡", @"色调"];
    NSMutableArray<UIButton *> *stageButtons = [NSMutableArray arrayWithCapacity:titles.count];
    NSMutableArray<NSLayoutConstraint *> *stageCenterConstraints = [NSMutableArray arrayWithCapacity:titles.count];
    NSMutableArray<UIView *> *markers = [NSMutableArray arrayWithCapacity:titles.count];
    for (NSInteger index = WCLiquidGlassGlassAppearanceClear;
         index <= WCLiquidGlassGlassAppearanceTinted;
         index += 1) {
        UIButton *stageButton = [UIButton buttonWithType:UIButtonTypeCustom];
        stageButton.translatesAutoresizingMaskIntoConstraints = NO;
        stageButton.tag = index;
        stageButton.accessibilityLabel = titles[(NSUInteger)index];
        stageButton.accessibilityHint = @"切换到此液态效果";
        [stageButton addTarget:self action:@selector(wc_stageTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIView *marker = [[UIView alloc] init];
        marker.translatesAutoresizingMaskIntoConstraints = NO;
        marker.layer.cornerRadius = 2.0;

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.text = titles[(NSUInteger)index];
        label.font = WCLiquidGlassFont(12.0, UIFontWeightMedium);
        label.adjustsFontForContentSizeCategory = YES;
        label.textColor = UIColor.secondaryLabelColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;

        [stageButton addSubview:marker];
        [stageButton addSubview:label];
        [self addSubview:stageButton];
        [NSLayoutConstraint activateConstraints:@[
            [marker.widthAnchor constraintEqualToConstant:4.0],
            [marker.heightAnchor constraintEqualToConstant:4.0],
            [marker.centerXAnchor constraintEqualToAnchor:stageButton.centerXAnchor],
            [marker.topAnchor constraintEqualToAnchor:stageButton.topAnchor],
            [label.leadingAnchor constraintEqualToAnchor:stageButton.leadingAnchor],
            [label.trailingAnchor constraintEqualToAnchor:stageButton.trailingAnchor],
            [label.topAnchor constraintEqualToAnchor:marker.bottomAnchor constant:8.0],
            [label.bottomAnchor constraintEqualToAnchor:stageButton.bottomAnchor]
        ]];
        NSLayoutConstraint *centerConstraint = [stageButton.centerXAnchor constraintEqualToAnchor:_slider.leadingAnchor];
        [stageCenterConstraints addObject:centerConstraint];
        [stageButtons addObject:stageButton];
        [markers addObject:marker];
        [NSLayoutConstraint activateConstraints:@[
            [stageButton.widthAnchor constraintEqualToConstant:72.0],
            [stageButton.topAnchor constraintEqualToAnchor:_slider.bottomAnchor constant:7.0],
            centerConstraint
        ]];
    }
    _stageButtons = stageButtons.copy;
    _stageCenterConstraints = stageCenterConstraints.copy;
    _markers = markers.copy;

    [self addSubview:clearIcon];
    [self addSubview:tintedIcon];
    [NSLayoutConstraint activateConstraints:@[
        [clearIcon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:22.0],
        [clearIcon.widthAnchor constraintEqualToConstant:34.0],
        [clearIcon.heightAnchor constraintEqualToConstant:28.0],
        [clearIcon.centerYAnchor constraintEqualToAnchor:_slider.centerYAnchor],
        [_slider.leadingAnchor constraintEqualToAnchor:clearIcon.trailingAnchor constant:15.0],
        [_slider.trailingAnchor constraintEqualToAnchor:tintedIcon.leadingAnchor constant:-15.0],
        [_slider.topAnchor constraintEqualToAnchor:self.topAnchor constant:23.0],
        [tintedIcon.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-22.0],
        [tintedIcon.widthAnchor constraintEqualToConstant:34.0],
        [tintedIcon.heightAnchor constraintEqualToConstant:28.0],
        [tintedIcon.centerYAnchor constraintEqualToAnchor:_slider.centerYAnchor],
        [self.bottomAnchor constraintEqualToAnchor:_slider.bottomAnchor constant:49.0]
    ]];
    [self setAppearance:WCLiquidGlassPreferences.glassAppearance animated:NO];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect sliderBounds = self.slider.bounds;
    CGRect trackRect = [self.slider trackRectForBounds:sliderBounds];
    [self.stageCenterConstraints enumerateObjectsUsingBlock:^(NSLayoutConstraint *constraint, NSUInteger index, BOOL *stop) {
        (void)stop;
        constraint.constant = [self wc_thumbCenterXForAppearance:(WCLiquidGlassGlassAppearance)index
                                                        trackRect:trackRect];
    }];
}

- (CGFloat)wc_thumbCenterXForAppearance:(WCLiquidGlassGlassAppearance)appearance
                               trackRect:(CGRect)trackRect {
    CGRect thumbRect = [self.slider thumbRectForBounds:self.slider.bounds
                                              trackRect:trackRect
                                                  value:appearance];
    return CGRectGetMidX(thumbRect);
}

- (void)wc_sliderChanged:(UISlider *)slider {
    WCLiquidGlassGlassAppearance appearance = (WCLiquidGlassGlassAppearance)lroundf(slider.value);
    [self wc_selectAppearance:appearance animated:YES];
}

- (void)wc_sliderTapped:(UITapGestureRecognizer *)gestureRecognizer {
    CGPoint location = [gestureRecognizer locationInView:self.slider];
    CGRect sliderBounds = self.slider.bounds;
    CGRect trackRect = [self.slider trackRectForBounds:sliderBounds];
    WCLiquidGlassGlassAppearance closestAppearance = WCLiquidGlassGlassAppearanceClear;
    CGFloat closestDistance = CGFLOAT_MAX;
    for (NSInteger index = WCLiquidGlassGlassAppearanceClear;
         index <= WCLiquidGlassGlassAppearanceTinted;
         index += 1) {
        CGFloat distance = fabs(location.x - [self wc_thumbCenterXForAppearance:(WCLiquidGlassGlassAppearance)index
                                                                        trackRect:trackRect]);
        if (distance < closestDistance) {
            closestDistance = distance;
            closestAppearance = (WCLiquidGlassGlassAppearance)index;
        }
    }
    [self wc_selectAppearance:closestAppearance animated:YES];
}

- (void)wc_stageTapped:(UIButton *)stageButton {
    [self wc_selectAppearance:(WCLiquidGlassGlassAppearance)stageButton.tag animated:YES];
}

- (void)wc_selectAppearance:(WCLiquidGlassGlassAppearance)appearance animated:(BOOL)animated {
    [self setAppearance:appearance animated:animated];
    if (WCLiquidGlassPreferences.glassAppearance == appearance) {
        return;
    }
    [self.selectionFeedbackGenerator selectionChanged];
    [self.selectionFeedbackGenerator prepare];
    if (self.appearanceChanged) {
        self.appearanceChanged(appearance);
    }
}

- (void)setAppearance:(WCLiquidGlassGlassAppearance)appearance animated:(BOOL)animated {
    [self.slider setValue:appearance animated:animated];
    self.slider.accessibilityValue = WCLiquidGlassGlassAppearanceTitle(appearance);
    [self.markers enumerateObjectsUsingBlock:^(UIView *marker, NSUInteger index, BOOL *stop) {
        (void)stop;
        marker.backgroundColor = index == (NSUInteger)appearance
            ? UIColor.labelColor
            : [UIColor.secondaryLabelColor colorWithAlphaComponent:0.38];
    }];
    [self.stageButtons enumerateObjectsUsingBlock:^(UIButton *stageButton, NSUInteger index, BOOL *stop) {
        (void)stop;
        stageButton.accessibilityTraits = index == (NSUInteger)appearance
            ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected
            : UIAccessibilityTraitButton;
    }];
}

@end

@interface WCLiquidGlassGlassAppearanceController : UIViewController

@property(nonatomic, strong) WCLiquidGlassGlassPreviewView *previewView;
@property(nonatomic, strong) WCLiquidGlassGlassAppearanceControl *appearanceControl;
@property(nonatomic, strong) UILabel *detailLabel;

@end


@implementation WCLiquidGlassGlassAppearanceController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"液态效果";
    self.view.backgroundColor = WCLiquidGlassBackdropBaseColor();
    WCLiquidGlassBackdropView *backdrop = [[WCLiquidGlassBackdropView alloc] initWithFrame:self.view.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.userInteractionEnabled = NO;
    [self.view addSubview:backdrop];

    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    UIView *contentView = [[UIView alloc] init];
    contentView.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *intro = [[UILabel alloc] init];
    intro.translatesAutoresizingMaskIntoConstraints = NO;
    intro.text = @"调节悬浮入口与环形菜单的液态层次";
    intro.font = WCLiquidGlassFont(16.0, UIFontWeightRegular);
    intro.adjustsFontForContentSizeCategory = YES;
    intro.numberOfLines = 0;
    intro.textColor = UIColor.secondaryLabelColor;

    _previewView = [[WCLiquidGlassGlassPreviewView alloc] init];
    _previewView.translatesAutoresizingMaskIntoConstraints = NO;

    _appearanceControl = [[WCLiquidGlassGlassAppearanceControl alloc] init];
    _appearanceControl.translatesAutoresizingMaskIntoConstraints = NO;
    _appearanceControl.appearanceChanged = ^(WCLiquidGlassGlassAppearance appearance) {
        [WCLiquidGlassPreferences setGlassAppearance:appearance];
    };

    _detailLabel = [[UILabel alloc] init];
    _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _detailLabel.font = WCLiquidGlassFont(14.0, UIFontWeightRegular);
    _detailLabel.adjustsFontForContentSizeCategory = YES;
    _detailLabel.numberOfLines = 0;
    _detailLabel.textColor = UIColor.secondaryLabelColor;

    [self.view addSubview:scrollView];
    [scrollView addSubview:contentView];
    [contentView addSubview:intro];
    [contentView addSubview:_previewView];
    [contentView addSubview:_appearanceControl];
    [contentView addSubview:_detailLabel];
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [contentView.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor],
        [contentView.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor],
        [contentView.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor],
        [contentView.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor],
        [contentView.widthAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.widthAnchor],
        [intro.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:24.0],
        [intro.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-24.0],
        [intro.topAnchor constraintEqualToAnchor:contentView.topAnchor constant:18.0],
        [_previewView.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:20.0],
        [_previewView.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-20.0],
        [_previewView.topAnchor constraintEqualToAnchor:intro.bottomAnchor constant:18.0],
        [_previewView.heightAnchor constraintEqualToConstant:270.0],
        [_appearanceControl.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:20.0],
        [_appearanceControl.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-20.0],
        [_appearanceControl.topAnchor constraintEqualToAnchor:_previewView.bottomAnchor constant:28.0],
        [_detailLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:28.0],
        [_detailLabel.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-28.0],
        [_detailLabel.topAnchor constraintEqualToAnchor:_appearanceControl.bottomAnchor constant:16.0],
        [_detailLabel.bottomAnchor constraintEqualToAnchor:contentView.bottomAnchor constant:-32.0]
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(wc_preferencesChanged:)
                                               name:WCLiquidGlassPreferencesDidChangeNotification
                                             object:nil];
    [self wc_updateAppearance];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection] ||
        WCLiquidGlassHasDifferentContentSizeCategory(self.traitCollection, previousTraitCollection)) {
        [self wc_updateAppearance];
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)wc_preferencesChanged:(NSNotification *)notification {
    [self wc_updateAppearance];
}

- (void)wc_updateAppearance {
    WCLiquidGlassGlassAppearance appearance = WCLiquidGlassPreferences.glassAppearance;
    [self.previewView setAppearance:appearance];
    [self.appearanceControl setAppearance:appearance animated:NO];
    self.detailLabel.text = @"“透明”更通透，“色调”可增加不透明度，提升内容和控制项对比度。";
}

@end

@interface WCLiquidGlassButtonEditorController : WCLiquidGlassSettingsTableController

@property(nonatomic, strong) NSMutableArray<NSMutableDictionary<NSString *, id> *> *items;

@end

@interface WCLiquidGlassButtonEditorCell : UITableViewCell

@property(nonatomic, strong) UISwitch *actionSwitch;
@property(nonatomic, strong) UIView *actionDivider;

@end

@implementation WCLiquidGlassButtonEditorCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _actionSwitch = [[UISwitch alloc] init];
        _actionSwitch.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_actionSwitch];

        UIView *divider = [[UIView alloc] init];
        divider.translatesAutoresizingMaskIntoConstraints = NO;
        divider.backgroundColor = [UIColor.separatorColor colorWithAlphaComponent:0.20];
        self.actionDivider = divider;
        [self addSubview:divider];
        [NSLayoutConstraint activateConstraints:@[
            [_actionSwitch.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_actionSwitch.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-84.0],
            [divider.topAnchor constraintEqualToAnchor:self.topAnchor],
            [divider.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [divider.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-70.0],
            [divider.widthAnchor constraintEqualToConstant:1.0]
        ]];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self bringSubviewToFront:self.actionSwitch];
    [self bringSubviewToFront:self.actionDivider];
}

@end


@implementation WCLiquidGlassButtonEditorController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"按钮与动作";
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.tableView.separatorColor = [UIColor.separatorColor colorWithAlphaComponent:0.28];
    self.tableView.rowHeight = 63.0;
    self.tableView.estimatedRowHeight = 63.0;
    self.tableView.layoutMargins = UIEdgeInsetsMake(0.0, 32.0, 0.0, 16.0);
    self.tableView.allowsSelectionDuringEditing = NO;
    [self.tableView setEditing:YES animated:NO];
    [self wc_reloadItems];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    if (self.tableView.editing != editing) {
        [self.tableView setEditing:editing animated:animated];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection] ||
        WCLiquidGlassHasDifferentContentSizeCategory(self.traitCollection, previousTraitCollection)) {
        [self.tableView reloadData];
    }
}

- (void)wc_reloadItems {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary<NSString *, id> *item in WCLiquidGlassPreferences.allButtonItems) {
        [items addObject:item.mutableCopy];
    }
    self.items = items;
    [self.tableView reloadData];
}

- (void)wc_saveItems {
    [WCLiquidGlassPreferences setButtonItems:self.items.copy];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items.count;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return tableView.editing && indexPath.section == 0;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return tableView.editing && indexPath.section == 0;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (NSUInteger)wc_enabledItemCount {
    NSUInteger count = 0;
    for (NSDictionary<NSString *, id> *item in self.items) {
        count += ![item[@"hidden"] boolValue];
    }
    return count;
}

- (void)wc_actionSwitchChanged:(UISwitch *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.items.count) {
        return;
    }
    if (sender.isOn && [self wc_enabledItemCount] >= WCLiquidGlassMaximumButtonCount) {
        sender.on = NO;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"已达到动作上限"
                                                                       message:@"最多同时启用 16 个动作，请先关闭一个动作。"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    self.items[(NSUInteger)row][@"hidden"] = @(!sender.isOn);
    [self wc_saveItems];
}

- (void)tableView:(UITableView *)tableView
 moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
        toIndexPath:(NSIndexPath *)destinationIndexPath {
    NSMutableDictionary *item = self.items[sourceIndexPath.row];
    [self.items removeObjectAtIndex:sourceIndexPath.row];
    [self.items insertObject:item atIndex:destinationIndexPath.row];
    [self wc_saveItems];
}

- (NSIndexPath *)tableView:(UITableView *)tableView
targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath
       toProposedIndexPath:(NSIndexPath *)proposedDestinationIndexPath {
    if (proposedDestinationIndexPath.section == 0) {
        return proposedDestinationIndexPath;
    }
    return [NSIndexPath indexPathForRow:self.items.count - 1 inSection:0];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"WCLiquidGlassButtonEditorCell";
    WCLiquidGlassButtonEditorCell *cell = (WCLiquidGlassButtonEditorCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[WCLiquidGlassButtonEditorCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    }

    NSString *actionIdentifier = self.items[indexPath.row][@"action"];
    BOOL hidden = [self.items[indexPath.row][@"hidden"] boolValue];
    UIImage *actionImage = [WCLiquidGlassImageForAction(actionIdentifier, 60.0)
                            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    WCLiquidGlassConfigureCell(cell,
                               WCLiquidGlassActionTitle(actionIdentifier),
                               nil,
                               actionImage,
                               UIColor.labelColor);
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    content.imageProperties.tintColor = UIColor.labelColor;
    content.secondaryTextProperties.font = WCLiquidGlassFont(13.0, UIFontWeightRegular);
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0.0, 11.0, 0.0, 104.0);
    cell.preservesSuperviewLayoutMargins = NO;
    cell.layoutMargins = UIEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
    cell.contentView.layoutMargins = UIEdgeInsetsZero;
    cell.contentConfiguration = content;
    WCLiquidGlassMakeSettingsCellTransparent(cell);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.accessoryType = UITableViewCellAccessoryNone;
    WCLiquidGlassButtonEditorCell *editorCell = (WCLiquidGlassButtonEditorCell *)cell;
    UISwitch *toggle = editorCell.actionSwitch;
    toggle.on = !hidden;
    toggle.tag = indexPath.row;
    toggle.accessibilityLabel = WCLiquidGlassActionTitle(actionIdentifier);
    toggle.accessibilityValue = hidden ? @"关闭" : @"开启";
    [toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [toggle addTarget:self action:@selector(wc_actionSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = nil;
    cell.showsReorderControl = YES;
    [cell bringSubviewToFront:toggle];
    [cell bringSubviewToFront:editorCell.actionDivider];
    cell.contentView.alpha = 1.0;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

@end

static NSString *WCLiquidGlassLogTitle(NSURL *URL) {
    NSString *name = URL.lastPathComponent.lowercaseString;
    if ([name containsString:@"pagehierarchy"] || [name hasPrefix:@"diagnostic-"]) {
        return @"页面层级诊断";
    }
    if ([name containsString:@"objectivec"]) {
        return @"Objective-C 异常";
    }
    if ([name containsString:@"-native."] || [name containsString:@"-full."]) {
        return @"原生崩溃";
    }
    return @"诊断日志";
}

@interface WCLiquidGlassCrashLogsController : WCLiquidGlassSettingsTableController

@property(nonatomic, copy) NSArray<NSURL *> *logURLs;
@property(nonatomic, strong) UIMenu *clearMenu;
@property(nonatomic, strong) UIMenu *emptyMenu;

@end


@implementation WCLiquidGlassCrashLogsController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"日志";
    self.tableView.separatorColor = [UIColor.separatorColor colorWithAlphaComponent:0.30];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 76.0;
    UIAction *clearAction = [UIAction actionWithTitle:@"确认清空"
                                                   image:[UIImage systemImageNamed:@"trash"]
                                              identifier:nil
                                                 handler:^(__unused UIAction *action) {
        [WCLiquidGlassCrashLogger.sharedLogger deleteAllLogs];
    }];
    clearAction.attributes = UIMenuElementAttributesDestructive;
    UIMenu *clearMenu = [UIMenu menuWithTitle:@"" children:@[clearAction]];
    self.clearMenu = clearMenu;
    UIAction *emptyAction = [UIAction actionWithTitle:@"暂无日志"
                                                  image:[UIImage systemImageNamed:@"info.circle"]
                                             identifier:nil
                                                handler:^(__unused UIAction *action) {
    }];
    self.emptyMenu = [UIMenu menuWithTitle:@"" children:@[emptyAction]];
    UIBarButtonItem *clearItem = [[UIBarButtonItem alloc] initWithTitle:@"清空" menu:clearMenu];
    clearItem.tintColor = UIColor.systemRedColor;
    clearItem.accessibilityLabel = @"清空日志";
    self.navigationItem.rightBarButtonItem = clearItem;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(wc_logsChanged:)
                                               name:WCLiquidGlassCrashLogsDidChangeNotification
                                             object:nil];
    [self wc_reloadLogs];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection] ||
        WCLiquidGlassHasDifferentContentSizeCategory(self.traitCollection, previousTraitCollection)) {
        [self.tableView reloadData];
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.logURLs.count;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionLabel(@"最近日志", UIColor.secondaryLabelColor);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionHeaderHeight();
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    if (self.logURLs.count == 0) {
        return WCLiquidGlassFooterLabel(@"暂无日志。可捕获的异常或崩溃会自动出现在这里。");
    }
    return WCLiquidGlassFooterLabel(@"最多保留 20 份。点击日志可调用 iOS 系统分享；插件不主动读取聊天内容，系统异常原因可能包含运行时上下文。");
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    if (self.logURLs.count == 0) {
        return WCLiquidGlassFooterHeight(@"暂无日志。可捕获的异常或崩溃会自动出现在这里。", 72.0, tableView);
    }
    return WCLiquidGlassFooterHeight(@"最多保留 20 份。点击日志可调用 iOS 系统分享；插件不主动读取聊天内容，系统异常原因可能包含运行时上下文。", 72.0, tableView);
}

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    WCLiquidGlassMakeSettingsCellTransparent(cell);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSURL *URL = self.logURLs[indexPath.row];
    NSNumber *fileSize = nil;
    NSDate *modifiedAt = nil;
    [URL getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil];
    [URL getResourceValue:&modifiedAt forKey:NSURLContentModificationDateKey error:nil];
    NSString *title = WCLiquidGlassLogTitle(URL);
    NSString *detail = [NSString stringWithFormat:@"%@ · %@",
                        modifiedAt ? [NSDateFormatter localizedStringFromDate:modifiedAt
                                                                    dateStyle:NSDateFormatterShortStyle
                                                                    timeStyle:NSDateFormatterMediumStyle] : @"未知时间",
                        [NSByteCountFormatter stringFromByteCount:fileSize.longLongValue
                                                      countStyle:NSByteCountFormatterCountStyleFile]];
    WCLiquidGlassConfigureCell(cell, title, detail,
                               WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindCrashLogs, 32.0), UIColor.labelColor);
    cell.accessibilityHint = URL.lastPathComponent;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    WCLiquidGlassMakeSettingsCellTransparent(cell);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSURL *URL = self.logURLs[indexPath.row];
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[URL]
                                                                        applicationActivities:nil];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    share.popoverPresentationController.sourceView = cell;
    share.popoverPresentationController.sourceRect = cell.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
 forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) {
        return;
    }
    [[WCLiquidGlassCrashLogger sharedLogger] deleteLogAtURL:self.logURLs[indexPath.row] error:nil];
}

- (void)wc_reloadLogs {
    self.logURLs = WCLiquidGlassCrashLogger.sharedLogger.crashLogURLs;
    self.navigationItem.rightBarButtonItem.menu = self.logURLs.count > 0 ? self.clearMenu : self.emptyMenu;
    [self.tableView reloadData];
}

- (void)wc_logsChanged:(NSNotification *)notification {
    [self wc_reloadLogs];
}

@end


@interface WCLiquidGlassLiquidFeaturesController : WCLiquidGlassSettingsTableController
@end

@implementation WCLiquidGlassLiquidFeaturesController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"液态功能";
    [WCLiquidGlassPreferences registerDefaults];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 66.0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : 6;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"全局液态" : @"页面液态";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0
        ? @"液态效果控制悬浮入口与环形菜单的材质层次。"
        : @"这些开关分别控制微信页面中的液态适配；通知圆角与首页圆角可进入子页面继续调整。";
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionLabel([self tableView:tableView titleForHeaderInSection:section],
                                     UIColor.secondaryLabelColor);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionHeaderHeight();
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return WCLiquidGlassFooterLabel([self tableView:tableView titleForFooterInSection:section]);
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return WCLiquidGlassFooterHeight([self tableView:tableView titleForFooterInSection:section], 48.0, tableView);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIImage *image = [UIImage systemImageNamed:@"circle.lefthalf.filled"];

    if (indexPath.section == 0) {
        WCLiquidGlassConfigureCell(cell,
                                   @"液态效果",
                                   WCLiquidGlassGlassAppearanceTitle(WCLiquidGlassPreferences.glassAppearance),
                                   image,
                                   UIColor.labelColor);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    NSArray<NSString *> *titles = @[
        @"聊天时间条液态",
        @"长按菜单液态",
        @"通讯录索引液态",
        @"未读消息提示液态",
        @"通知圆角与液态",
        @"首页圆角与液态"
    ];
    NSString *detail = nil;
    if (indexPath.row == 1) {
        detail = [self wc_longPressAppearanceTitle];
    }
    WCLiquidGlassConfigureCell(cell, titles[indexPath.row], detail, image, UIColor.labelColor);
    if (indexPath.row == 1) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.row < 4) {
        UISwitch *toggle = [[UISwitch alloc] init];
        switch (indexPath.row) {
            case 0:
                toggle.on = WCLiquidGlassPreferences.chatTimeGlassEnabled;
                [toggle addTarget:self action:@selector(wc_chatTimeChanged:) forControlEvents:UIControlEventValueChanged];
                break;
            case 2:
                toggle.on = WCLiquidGlassPreferences.contactsIndexGlassEnabled;
                [toggle addTarget:self action:@selector(wc_contactsChanged:) forControlEvents:UIControlEventValueChanged];
                break;
            default:
                toggle.on = WCLiquidGlassPreferences.unreadMessageTipGlassEnabled;
                [toggle addTarget:self action:@selector(wc_unreadChanged:) forControlEvents:UIControlEventValueChanged];
                break;
        }
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    WCLiquidGlassMakeSettingsCellTransparent(cell);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        [self.navigationController pushViewController:[[WCLiquidGlassGlassAppearanceController alloc] init] animated:YES];
    } else if (indexPath.row == 1) {
        [self wc_presentLongPressAppearancePickerFromView:[tableView cellForRowAtIndexPath:indexPath]];
    } else if (indexPath.row == 4) {
        [self.navigationController pushViewController:[[WCLiquidGlassMessageNotificationSettingsController alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
    } else if (indexPath.row == 5) {
        [self.navigationController pushViewController:[[WCLiquidGlassHomeCornersController alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
    }
}

- (void)wc_chatTimeChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setChatTimeGlassEnabled:sender.isOn];
}

- (void)wc_contactsChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setContactsIndexGlassEnabled:sender.isOn];
}

- (void)wc_unreadChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setUnreadMessageTipGlassEnabled:sender.isOn];
}

- (NSString *)wc_longPressAppearanceTitle {
    if (!WCLiquidGlassPreferences.wcGlassLongPressMenuEnabled) {
        return @"关闭";
    }
    switch (WCLiquidGlassPreferences.wcGlassLongPressMenuAppearance) {
        case WCLiquidGlassGlassAppearanceBalanced:
            return @"平衡";
        case WCLiquidGlassGlassAppearanceTinted:
            return @"色调";
        default:
            return @"透明";
    }
}

- (void)wc_presentLongPressAppearancePickerFromView:(UIView *)sourceView {
    NSInteger currentAppearance = WCLiquidGlassPreferences.wcGlassLongPressMenuAppearance;
    BOOL enabled = WCLiquidGlassPreferences.wcGlassLongPressMenuEnabled;
    NSMutableArray<NSString *> *options = [NSMutableArray arrayWithObject:@"关闭"];
    NSArray<NSString *> *appearanceTitles = @[@"透明", @"平衡", @"色调"];
    for (NSInteger appearance = WCLiquidGlassGlassAppearanceClear;
         appearance <= WCLiquidGlassGlassAppearanceTinted;
         appearance += 1) {
        NSString *title = appearanceTitles[(NSUInteger)appearance];
        if (enabled && appearance == currentAppearance) {
            title = [title stringByAppendingString:@" ✓"];
        }
        [options addObject:title];
    }
    if (!enabled) {
        options[0] = @"关闭 ✓";
    }
    WCLiquidGlassPresentActionSheet(self,
                                    sourceView,
                                    @"液态效果",
                                    @"仅应用于消息长按菜单",
                                    options,
                                    ^(NSUInteger index) {
        if (index == 0) {
            [WCLiquidGlassPreferences setWCGlassLongPressMenuEnabled:NO];
            [self.tableView reloadData];
            return;
        }
        WCLiquidGlassGlassAppearance appearance =
            (WCLiquidGlassGlassAppearance)(index - 1);
        [WCLiquidGlassPreferences setWCGlassLongPressMenuAppearance:appearance];
        [WCLiquidGlassPreferences setWCGlassLongPressMenuEnabled:YES];
        [self.tableView reloadData];
    });
}

@end


@interface WCLiquidGlassMessageSwipeSettingsController : WCLiquidGlassSettingsTableController
@end


@implementation WCLiquidGlassMessageSwipeSettingsController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"左滑引用/复读";
    self.tableView.separatorColor = [UIColor.separatorColor colorWithAlphaComponent:0.30];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 66.0;
    [WCLiquidGlassPreferences registerDefaults];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(wc_preferencesChanged:)
                                               name:WCLiquidGlassPreferencesDidChangeNotification
                                             object:nil];
}

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    WCLiquidGlassStyleCardCell(cell, indexPath, tableView);
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 2;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionLabel(@"聊天界面", UIColor.secondaryLabelColor);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionHeaderHeight();
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return WCLiquidGlassFooterLabel(@"整行左滑后弹出引用、转发或复读菜单；菜单大小只影响左滑菜单，不影响全局悬浮菜单。向左滑动时会跟随手指实时移动。");
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    NSString *text = @"整行左滑后弹出引用、转发或复读菜单；菜单大小只影响左滑菜单，不影响全局悬浮菜单。向左滑动时会跟随手指实时移动。";
    return WCLiquidGlassFooterHeight(text, 64.0, tableView);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"WCLiquidGlassMessageSwipeSettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    }
    if (indexPath.row == 0) {
        WCLiquidGlassConfigureCell(cell, @"左滑引用/复读消息", @"整行左滑，选择引用、转发或复读",
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindActions, 32.0), UIColor.labelColor);
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = WCLiquidGlassPreferences.messageSwipeActionsEnabled;
        [toggle addTarget:self action:@selector(wc_messageSwipeChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
    WCLiquidGlassConfigureCell(cell, @"左滑菜单大小", [self wc_messageSwipeMenuElementSizeTitle],
                               WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindSize, 32.0), UIColor.labelColor);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 1) {
        WCLiquidGlassPresentMessageSwipeSizePicker(self, [tableView cellForRowAtIndexPath:indexPath]);
    }
}

- (NSString *)wc_messageSwipeMenuElementSizeTitle {
    switch (WCLiquidGlassPreferences.messageSwipeMenuElementSize) {
        case WCLiquidGlassMenuElementSizeSmall:
            return @"Small";
        case WCLiquidGlassMenuElementSizeMedium:
            return @"Medium";
        case WCLiquidGlassMenuElementSizeLarge:
            return @"Large";
        default:
            return @"Automatic";
    }
}

- (void)wc_messageSwipeChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setMessageSwipeActionsEnabled:sender.isOn];
}

- (void)wc_preferencesChanged:(NSNotification *)notification {
    [self.tableView reloadData];
}

@end


@interface WCLiquidGlassMenuStyleSettingsController : WCLiquidGlassSettingsTableController
@end


@implementation WCLiquidGlassMenuStyleSettingsController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"菜单样式";
    self.tableView.rowHeight = 60.0;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                                                                 style:UIBarButtonItemStyleDone
                                                                                target:self
                                                                                action:@selector(wc_done)];
    [WCLiquidGlassPreferences registerDefaults];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing ? 2 : 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return 2;
    }
    if (WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing) {
        return 4;
    }
    return section == 1 ? 4 : 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return @"菜单样式";
    }
    if (WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing) {
        return @"环形菜单 · 紧凑布局";
    }
    return section == 1 ? @"液态面板 · 菜单大小" : @"液态面板 · 悬浮按钮轨迹";
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionLabel([self tableView:tableView titleForHeaderInSection:section],
                                     UIColor.secondaryLabelColor);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionHeaderHeight();
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                       reuseIdentifier:nil];

    NSArray<NSString *> *titles;
    NSInteger selectedIndex = NSNotFound;
    if (indexPath.section == 0) {
        titles = @[@"环形菜单", @"液态面板"];
        selectedIndex = WCLiquidGlassPreferences.menuStyle;
    } else if (WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing) {
        titles = @[@"双层月牙", @"流动 S 弧", @"宽扇形", @"花瓣环簇"];
        selectedIndex = WCLiquidGlassPreferences.compactLayoutStyle;
    } else if (indexPath.section == 1) {
        titles = @[@"Small", @"Medium", @"Large", @"Automatic"];
        selectedIndex = WCLiquidGlassPreferences.menuElementSize;
    } else {
        titles = @[@"隐藏位置直接打开菜单", @"点击时先自动归位"];
        selectedIndex = WCLiquidGlassPreferences.floatingMenuStrategy == WCLiquidGlassFloatingMenuStrategyHiddenAnchor ? 0 : 1;
    }

    WCLiquidGlassConfigureCell(cell, titles[indexPath.row], nil, nil, UIColor.labelColor);
    cell.accessoryView = indexPath.row == selectedIndex ? WCLiquidGlassSelectedCheckmarkView() : nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    WCLiquidGlassMakeSettingsCellTransparent(cell);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        [WCLiquidGlassPreferences setMenuStyle:(WCLiquidGlassMenuStyle)indexPath.row];
    } else if (WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing) {
        [WCLiquidGlassPreferences setCompactLayoutStyle:(WCLiquidGlassCompactLayoutStyle)indexPath.row];
    } else if (indexPath.section == 1) {
        [WCLiquidGlassPreferences setMenuElementSize:(WCLiquidGlassMenuElementSize)indexPath.row];
    } else {
        [WCLiquidGlassPreferences setFloatingMenuStrategy:indexPath.row == 0
            ? WCLiquidGlassFloatingMenuStrategyHiddenAnchor
            : WCLiquidGlassFloatingMenuStrategyPreflightSpring];
    }
    [tableView reloadData];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

- (void)wc_done {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end


@interface WCLiquidGlass () <UIDocumentPickerDelegate>

@property(nonatomic, strong) UISwitch *enabledSwitch;
@property(nonatomic, strong) UISwitch *materialFileProtectionSwitch;
@property(nonatomic, weak) UIView *configurationActionSourceView;
@property(nonatomic, strong) NSLayoutConstraint *brandCardLeadingConstraint;
@property(nonatomic, strong) NSLayoutConstraint *brandCardTrailingConstraint;

- (void)wc_alignBrandCardWithCell:(UITableViewCell *)cell;
- (NSString *)wc_menuStylePresentationTitle;
- (UIMenu *)wc_menuStyleHierarchyMenu;
- (void)wc_presentMenuStyleSheet;
- (void)wc_presentMenuStylePresentationPickerFromView:(UIView *)sourceView;
- (void)wc_exportConfigurationFromView:(UIView *)sourceView;
- (void)wc_importConfigurationFromView:(UIView *)sourceView;

@end


@implementation WCLiquidGlass

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"WCLiquidGlass";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 66.0;
    self.tableView.separatorColor = [UIColor.separatorColor colorWithAlphaComponent:0.30];
    self.tableView.tableHeaderView = [self wc_makeHeaderView];
    [WCLiquidGlassPreferences registerDefaults];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(wc_preferencesChanged:)
                                           name:WCLiquidGlassPreferencesDidChangeNotification
                                           object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(wc_crashLogsChanged:)
                                               name:WCLiquidGlassCrashLogsDidChangeNotification
                                             object:nil];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection] ||
        WCLiquidGlassHasDifferentContentSizeCategory(self.traitCollection, previousTraitCollection)) {
        self.tableView.tableHeaderView = [self wc_makeHeaderView];
        [self.tableView reloadData];
    }
}

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    WCLiquidGlassStyleCardCell(cell, indexPath, tableView);
    [self wc_alignBrandCardWithCell:cell];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    if (!header) {
        return;
    }
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (fabs(CGRectGetWidth(header.frame) - width) > 0.5) {
        header.frame = CGRectMake(0.0, 0.0, width, WCLiquidGlassHeaderHeight());
        self.tableView.tableHeaderView = header;
    }

    [self wc_alignBrandCardWithCell:self.tableView.visibleCells.firstObject];
}

- (void)wc_alignBrandCardWithCell:(UITableViewCell *)cell {
    UIView *header = self.tableView.tableHeaderView;
    if (!header || !self.brandCardLeadingConstraint || !self.brandCardTrailingConstraint) {
        return;
    }

    CGRect horizontal = WCLiquidGlassSettingsCardHorizontalFrame(self.tableView, cell);
    CGRect cardFrame = [self.tableView convertRect:CGRectMake(horizontal.origin.x, 0.0, horizontal.size.width, 1.0) toView:header];
    CGFloat leading = CGRectGetMinX(cardFrame) - CGRectGetMinX(header.bounds);
    CGFloat trailing = CGRectGetMaxX(cardFrame) - CGRectGetMaxX(header.bounds);
    if (CGRectGetWidth(horizontal) <= 0.0) {
        return;
    }
    if (fabs(self.brandCardLeadingConstraint.constant - leading) > 0.5 ||
        fabs(self.brandCardTrailingConstraint.constant - trailing) > 0.5) {
        self.brandCardLeadingConstraint.constant = leading;
        self.brandCardTrailingConstraint.constant = trailing;
    }
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self.view setNeedsLayout];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (UIView *)wc_makeHeaderView {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 320.0, WCLiquidGlassHeaderHeight())];
    UIVisualEffectView *card = WCLiquidGlassMakeSettingsCard();
    card.translatesAutoresizingMaskIntoConstraints = NO;

    __block UIImage *brandImage;
    [self.traitCollection performAsCurrentTraitCollection:^{
        brandImage = WCLiquidGlassBrandIconImage(58.0, NO);
    }];
    UIImageView *brandIcon = [[UIImageView alloc] initWithImage:brandImage];
    brandIcon.translatesAutoresizingMaskIntoConstraints = NO;
    brandIcon.contentMode = UIViewContentModeScaleAspectFit;

    UIView *brandDetails = [[UIView alloc] init];
    brandDetails.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"WCLiquidGlass";
    title.font = WCLiquidGlassFont(22.0, UIFontWeightSemibold);
    title.adjustsFontForContentSizeCategory = YES;
    title.adjustsFontSizeToFitWidth = YES;
    title.minimumScaleFactor = 0.75;
    title.textColor = UIColor.labelColor;

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.text = @"为微信打造的模块化交互增强";
    subtitle.textColor = UIColor.secondaryLabelColor;
    subtitle.font = WCLiquidGlassFont(14.0, UIFontWeightRegular);
    subtitle.adjustsFontForContentSizeCategory = YES;
    subtitle.numberOfLines = 2;

    UIView *versionBadge = [[UIView alloc] init];
    versionBadge.translatesAutoresizingMaskIntoConstraints = NO;
    versionBadge.backgroundColor = UIColor.secondarySystemFillColor;
    versionBadge.layer.cornerRadius = 12.0;
    versionBadge.layer.cornerCurve = kCACornerCurveContinuous;
    versionBadge.layer.borderWidth = 0.5;
    versionBadge.layer.borderColor = [UIColor.separatorColor colorWithAlphaComponent:0.34].CGColor;

    UILabel *version = [[UILabel alloc] init];
    version.translatesAutoresizingMaskIntoConstraints = NO;
    NSString *displayVersion = [NSString stringWithUTF8String:WCLIQUIDGLASS_VERSION];
    displayVersion = [[displayVersion stringByReplacingOccurrencesOfString:@"~" withString:@" "] uppercaseString];
    version.text = [NSString stringWithFormat:@"Version %@", displayVersion];
    version.font = WCLiquidGlassFont(11.5, UIFontWeightSemibold);
    version.adjustsFontForContentSizeCategory = YES;
    version.textColor = UIColor.secondaryLabelColor;
    version.textAlignment = NSTextAlignmentCenter;

    [header addSubview:card];
    [card.contentView addSubview:brandIcon];
    [card.contentView addSubview:brandDetails];
    [brandDetails addSubview:title];
    [brandDetails addSubview:subtitle];
    [brandDetails addSubview:versionBadge];
    [versionBadge addSubview:version];
    UIEdgeInsets safeInsets = self.tableView.safeAreaInsets;
    self.brandCardLeadingConstraint = [card.leftAnchor constraintEqualToAnchor:header.leftAnchor constant:MAX(20.0, safeInsets.left)];
    self.brandCardTrailingConstraint = [card.rightAnchor constraintEqualToAnchor:header.rightAnchor constant:-MAX(20.0, safeInsets.right)];
    [NSLayoutConstraint activateConstraints:@[
        self.brandCardLeadingConstraint,
        self.brandCardTrailingConstraint,
        [card.topAnchor constraintEqualToAnchor:header.topAnchor constant:14.0],
        [card.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-12.0],
        [brandIcon.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:22.0],
        [brandIcon.centerYAnchor constraintEqualToAnchor:card.contentView.centerYAnchor],
        [brandIcon.widthAnchor constraintEqualToConstant:58.0],
        [brandIcon.heightAnchor constraintEqualToConstant:58.0],
        [brandDetails.leadingAnchor constraintEqualToAnchor:brandIcon.trailingAnchor constant:15.0],
        [brandDetails.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-20.0],
        [brandDetails.centerYAnchor constraintEqualToAnchor:card.contentView.centerYAnchor],
        [title.leadingAnchor constraintEqualToAnchor:brandDetails.leadingAnchor],
        [title.topAnchor constraintEqualToAnchor:brandDetails.topAnchor],
        [title.trailingAnchor constraintEqualToAnchor:brandDetails.trailingAnchor],
        [subtitle.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4.0],
        [subtitle.trailingAnchor constraintEqualToAnchor:brandDetails.trailingAnchor],
        [versionBadge.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [versionBadge.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:10.0],
        [versionBadge.heightAnchor constraintEqualToConstant:MAX(24.0, ceil(version.font.lineHeight + 8.0))],
        [versionBadge.bottomAnchor constraintEqualToAnchor:brandDetails.bottomAnchor],
        [version.leadingAnchor constraintEqualToAnchor:versionBadge.leadingAnchor constant:10.0],
        [version.trailingAnchor constraintEqualToAnchor:versionBadge.trailingAnchor constant:-10.0],
        [version.centerYAnchor constraintEqualToAnchor:versionBadge.centerYAnchor]
    ]];
    return header;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSArray<NSString *> *)wc_menuRowKeys {
    return @[@"enabled", @"menuStyle", @"menuStylePresentation"];
}

- (NSArray<NSString *> *)wc_contentRowKeys {
    return @[@"buttonActions", @"liquidFeatures", @"messageSwipe"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 5;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return self.wc_menuRowKeys.count;
    }
    if (section == 1) {
        return self.wc_contentRowKeys.count;
    }
    if (section == 2) {
        return 4;
    }
    return section == 3 ? 1 : 3;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSArray<NSString *> *titles = @[@"菜单", @"内容", @"保护与兼容", @"日志", @"维护"];
    return WCLiquidGlassSectionLabel(titles[section], UIColor.secondaryLabelColor);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return WCLiquidGlassSectionHeaderHeight();
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return WCLiquidGlassFooterLabel(@"入口可在微信任意页面呼出，可选择环形菜单或系统液态面板；菜单样式设置支持层级 UIMenu 或二级 Sheet，面板大小、悬浮按钮轨迹与紧凑布局均在其中设置。");
    }
    if (section == 1) {
        return WCLiquidGlassFooterLabel(@"按钮与动作、液态适配进入结构化设置页；左滑引用/复读保留独立二级页，左滑菜单大小只影响左滑菜单。");
    }
    if (section == 2) {
        return WCLiquidGlassFooterLabel(@"WCGlass 返回修复与素材文件保护立即生效。聊天前后台与键盘布局修复默认开启、独立控制；完全退出并重新启动微信后生效。键盘修复可单独启用，但不会替代前后台的布局与滚动恢复。");
    }
    if (section == 3) {
        return WCLiquidGlassFooterLabel(@"默认自动采集尽可能详细的异常与崩溃信息；页面层级诊断也在日志中。插件不主动读取聊天内容，系统异常原因可能包含运行时上下文。");
    }
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return WCLiquidGlassFooterHeight(@"入口可在微信任意页面呼出，可选择环形菜单或系统液态面板；菜单样式设置支持层级 UIMenu 或二级 Sheet，面板大小、悬浮按钮轨迹与紧凑布局均在其中设置。", 80.0, tableView);
    }
    if (section == 1) {
        return WCLiquidGlassFooterHeight(@"按钮与动作、液态适配进入结构化设置页；左滑引用/复读保留独立二级页，左滑菜单大小只影响左滑菜单。", 80.0, tableView);
    }
    if (section == 2) {
        return WCLiquidGlassFooterHeight(@"WCGlass 返回修复与素材文件保护立即生效。聊天前后台与键盘布局修复默认开启、独立控制；完全退出并重新启动微信后生效。键盘修复可单独启用，但不会替代前后台的布局与滚动恢复。", 104.0, tableView);
    }
    return section == 3
        ? WCLiquidGlassFooterHeight(@"默认自动采集尽可能详细的异常与崩溃信息；页面层级诊断也在日志中。插件不主动读取聊天内容，系统异常原因可能包含运行时上下文。", 88.0, tableView)
        : CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"WCLiquidGlassSettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    }
    for (UIView *subview in cell.subviews.copy) {
        if ([subview isKindOfClass:WCLiquidGlassMenuProxyButton.class]) {
            [subview removeFromSuperview];
        }
    }
    for (UIView *subview in cell.contentView.subviews.copy) {
        if ([subview isKindOfClass:WCLiquidGlassMenuProxyButton.class]) {
            [subview removeFromSuperview];
        }
    }
    if (indexPath.section == 0) {
        NSString *key = self.wc_menuRowKeys[indexPath.row];
        if ([key isEqualToString:@"enabled"]) {
            WCLiquidGlassConfigureCell(cell, @"启用全局菜单", nil,
                                       WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindMenu, 32.0), UIColor.labelColor);
            self.enabledSwitch = [[UISwitch alloc] init];
            self.enabledSwitch.on = WCLiquidGlassPreferences.enabled;
            [self.enabledSwitch addTarget:self action:@selector(wc_enabledChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = self.enabledSwitch;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if ([key isEqualToString:@"menuStyle"]) {
            WCLiquidGlassConfigureCell(cell, @"菜单样式", [self wc_menuStyleTitle],
                                       WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindMenu, 32.0), UIColor.labelColor);
            BOOL usesHierarchyMenu = NO;
            if (@available(iOS 16.0, *)) {
                usesHierarchyMenu = WCLiquidGlassPreferences.menuStylePresentation == WCLiquidGlassMenuStylePresentationHierarchyMenu;
            }
            if (usesHierarchyMenu) {
                WCLiquidGlassMenuProxyButton *menuButton = [WCLiquidGlassMenuProxyButton buttonWithType:UIButtonTypeCustom];
                menuButton.translatesAutoresizingMaskIntoConstraints = NO;
                menuButton.menu = [self wc_menuStyleHierarchyMenu];
                menuButton.showsMenuAsPrimaryAction = YES;
                menuButton.accessibilityLabel = @"打开菜单样式层级菜单";
                [cell.contentView addSubview:menuButton];
                [NSLayoutConstraint activateConstraints:@[
                    [menuButton.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
                    [menuButton.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
                    [menuButton.widthAnchor constraintEqualToConstant:1.0],
                    [menuButton.heightAnchor constraintEqualToConstant:1.0]
                ]];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else {
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
        } else if ([key isEqualToString:@"menuStylePresentation"]) {
            WCLiquidGlassConfigureCell(cell, @"菜单样式设置", [self wc_menuStylePresentationTitle],
                                       WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindMenu, 32.0), UIColor.labelColor);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (indexPath.section == 1) {
        NSString *key = self.wc_contentRowKeys[indexPath.row];
        if ([key isEqualToString:@"buttonActions"]) {
            NSString *count = [NSString stringWithFormat:@"%lu 个已启用", (unsigned long)WCLiquidGlassPreferences.buttonItems.count];
            WCLiquidGlassConfigureCell(cell, @"按钮与动作", count,
                                       WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindActions, 32.0), UIColor.labelColor);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if ([key isEqualToString:@"liquidFeatures"]) {
            WCLiquidGlassConfigureCell(cell, @"液态功能", @"液态效果与页面液态适配",
                                       WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindGlassAppearance, 32.0), UIColor.labelColor);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            WCLiquidGlassConfigureCell(cell, @"左滑引用/复读消息", @"整行左滑，选择引用、转发或复读",
                                       WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindActions, 32.0), UIColor.labelColor);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (indexPath.section == 2 && indexPath.row == 0) {
        WCLiquidGlassConfigureCell(cell, @"WCGlass iOS 27 兼容修复", @"修复带键盘返回时的闪退",
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindCompatibility, 32.0), UIColor.labelColor);
        UISwitch *wcGlassCompatibilitySwitch = [[UISwitch alloc] init];
        wcGlassCompatibilitySwitch.on = WCLiquidGlassPreferences.wcGlassIOS27CompatibilityEnabled;
        [wcGlassCompatibilitySwitch addTarget:self action:@selector(wc_wcGlassCompatibilityChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = wcGlassCompatibilitySwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 2 && indexPath.row == 1) {
        WCLiquidGlassConfigureCell(cell, @"聊天前后台恢复修复", @"修复切回微信后消息遮挡、滚动错位",
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindCompatibility, 32.0), UIColor.labelColor);
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = WCLiquidGlassPreferences.chatForegroundRepairEnabled;
        [toggle addTarget:self action:@selector(wc_chatForegroundRepairChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 2 && indexPath.row == 2) {
        WCLiquidGlassConfigureCell(cell, @"聊天键盘布局修复", @"修复键盘弹收后遮挡、错位与闪烁",
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindCompatibility, 32.0), UIColor.labelColor);
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = WCLiquidGlassPreferences.chatKeyboardRepairEnabled;
        [toggle addTarget:self action:@selector(wc_chatKeyboardRepairChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 2) {
        WCLiquidGlassConfigureCell(cell, @"素材文件保护", @"保护未知素材，阻止删除与移动清理",
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindCompatibility, 32.0), UIColor.labelColor);
        self.materialFileProtectionSwitch = [[UISwitch alloc] init];
        self.materialFileProtectionSwitch.on = WCLiquidGlassPreferences.materialFileProtectionEnabled;
        [self.materialFileProtectionSwitch addTarget:self action:@selector(wc_materialFileProtectionChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = self.materialFileProtectionSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 3 && indexPath.row == 0) {
        NSUInteger count = WCLiquidGlassCrashLogger.sharedLogger.crashLogURLs.count;
        NSString *detail = count > 0 ? [NSString stringWithFormat:@"%lu 份", (unsigned long)count] : @"暂无日志";
        WCLiquidGlassConfigureCell(cell, @"日志", detail,
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindCrashLogs, 32.0), UIColor.labelColor);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.row == 0) {
        WCLiquidGlassConfigureCell(cell, @"备份插件配置", @"导出 JSON 配置文件",
                                   [UIImage systemImageNamed:@"square.and.arrow.up"], UIColor.labelColor);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.row == 1) {
        WCLiquidGlassConfigureCell(cell, @"恢复插件配置", @"从 JSON 配置文件导入",
                                   [UIImage systemImageNamed:@"square.and.arrow.down"], UIColor.labelColor);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        WCLiquidGlassConfigureCell(cell, @"恢复默认设置", nil,
                                   WCLiquidGlassSettingsIconImage(WCLiquidGlassSettingsIconKindRestore, 32.0), UIColor.systemRedColor);
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        NSString *key = self.wc_menuRowKeys[indexPath.row];
        if ([key isEqualToString:@"menuStyle"]) {
            if (WCLiquidGlassPreferences.menuStylePresentation == WCLiquidGlassMenuStylePresentationSecondarySheet) {
                [self wc_presentMenuStyleSheet];
            }
        } else if ([key isEqualToString:@"menuStylePresentation"]) {
            [self wc_presentMenuStylePresentationPickerFromView:[tableView cellForRowAtIndexPath:indexPath]];
        }
    } else if (indexPath.section == 1) {
        NSString *key = self.wc_contentRowKeys[indexPath.row];
        if ([key isEqualToString:@"buttonActions"]) {
            [self.navigationController pushViewController:[[WCLiquidGlassButtonEditorController alloc] init] animated:YES];
        } else if ([key isEqualToString:@"liquidFeatures"]) {
            WCLiquidGlassPresentSettingsSheet(self,
                                              [[WCLiquidGlassLiquidFeaturesController alloc] init],
                                              YES);
        } else {
            [self.navigationController pushViewController:[[WCLiquidGlassMessageSwipeSettingsController alloc] init] animated:YES];
        }
    } else if (indexPath.section == 3 && indexPath.row == 0) {
        [self.navigationController pushViewController:[[WCLiquidGlassCrashLogsController alloc] init] animated:YES];
    } else if (indexPath.section == 4 && indexPath.row == 0) {
        [self wc_exportConfigurationFromView:[tableView cellForRowAtIndexPath:indexPath]];
    } else if (indexPath.section == 4 && indexPath.row == 1) {
        [self wc_importConfigurationFromView:[tableView cellForRowAtIndexPath:indexPath]];
    } else if (indexPath.section == 4) {
        [self wc_confirmRestoreFromView:[tableView cellForRowAtIndexPath:indexPath]];
    }
}

- (void)wc_enabledChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setEnabled:sender.isOn];
}

- (void)wc_wcGlassCompatibilityChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setWCGlassIOS27CompatibilityEnabled:sender.isOn];
}

- (void)wc_chatForegroundRepairChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setChatForegroundRepairEnabled:sender.isOn];
}

- (void)wc_chatKeyboardRepairChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setChatKeyboardRepairEnabled:sender.isOn];
}

- (void)wc_materialFileProtectionChanged:(UISwitch *)sender {
    [WCLiquidGlassPreferences setMaterialFileProtectionEnabled:sender.isOn];
}

- (NSString *)wc_glassAppearanceTitle {
    return WCLiquidGlassGlassAppearanceTitle(WCLiquidGlassPreferences.glassAppearance);
}

- (NSString *)wc_menuStylePresentationTitle {
    return WCLiquidGlassPreferences.menuStylePresentation == WCLiquidGlassMenuStylePresentationSecondarySheet
        ? @"二级 Sheet"
        : @"层级 UIMenu";
}

- (NSString *)wc_menuStyleTitle {
    return WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleLiquidPanel
        ? @"液态面板"
        : @"环形菜单";
}

- (NSString *)wc_messageSwipeMenuElementSizeTitle {
    switch (WCLiquidGlassPreferences.messageSwipeMenuElementSize) {
        case WCLiquidGlassMenuElementSizeSmall:
            return @"Small";
        case WCLiquidGlassMenuElementSizeMedium:
            return @"Medium";
        case WCLiquidGlassMenuElementSizeLarge:
            return @"Large";
        default:
            return @"Automatic";
    }
}

- (UIAction *)wc_menuStyleActionWithTitle:(NSString *)title
                                  selected:(BOOL)selected
                                   handler:(void (^)(void))handler {
    UIAction *action = [UIAction actionWithTitle:title
                                            image:nil
                                       identifier:nil
                                          handler:^(__unused UIAction *sender) {
        if (handler) {
            handler();
        }
    }];
    action.state = selected ? UIMenuElementStateOn : UIMenuElementStateOff;
    return action;
}

- (UIMenu *)wc_menuStyleHierarchyMenu {
    UIAction *ringAction = [self wc_menuStyleActionWithTitle:@"环形菜单"
                                                      selected:WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing
                                                       handler:^{
        [WCLiquidGlassPreferences setMenuStyle:WCLiquidGlassMenuStyleRing];
    }];
    UIAction *panelAction = [self wc_menuStyleActionWithTitle:@"液态面板"
                                                        selected:WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleLiquidPanel
                                                         handler:^{
        [WCLiquidGlassPreferences setMenuStyle:WCLiquidGlassMenuStyleLiquidPanel];
    }];
    UIMenu *styleMenu = [UIMenu menuWithTitle:@"菜单样式"
                                         image:nil
                                    identifier:nil
                                       options:UIMenuOptionsDisplayInline | UIMenuOptionsSingleSelection
                                      children:@[ringAction, panelAction]];

    UIMenu *dependentMenu;
    if (WCLiquidGlassPreferences.menuStyle == WCLiquidGlassMenuStyleRing) {
        NSArray<NSString *> *titles = @[@"双层月牙", @"流动 S 弧", @"宽扇形", @"花瓣环簇"];
        NSMutableArray<UIAction *> *actions = [NSMutableArray arrayWithCapacity:titles.count];
        for (NSUInteger index = 0; index < titles.count; index += 1) {
            NSUInteger value = index;
            [actions addObject:[self wc_menuStyleActionWithTitle:titles[index]
                                                          selected:WCLiquidGlassPreferences.compactLayoutStyle == (WCLiquidGlassCompactLayoutStyle)value
                                                           handler:^{
                [WCLiquidGlassPreferences setCompactLayoutStyle:(WCLiquidGlassCompactLayoutStyle)value];
            }]];
        }
        dependentMenu = [UIMenu menuWithTitle:@"环形菜单 · 紧凑布局"
                                          image:nil
                                     identifier:nil
                                        options:UIMenuOptionsDisplayInline | UIMenuOptionsSingleSelection
                                       children:actions];
    } else {
        NSArray<NSString *> *sizeTitles = @[@"Small", @"Medium", @"Large", @"Automatic"];
        NSMutableArray<UIAction *> *sizeActions = [NSMutableArray arrayWithCapacity:sizeTitles.count];
        for (NSUInteger index = 0; index < sizeTitles.count; index += 1) {
            NSUInteger value = index;
            [sizeActions addObject:[self wc_menuStyleActionWithTitle:sizeTitles[index]
                                                               selected:WCLiquidGlassPreferences.menuElementSize == (WCLiquidGlassMenuElementSize)value
                                                                handler:^{
                [WCLiquidGlassPreferences setMenuElementSize:(WCLiquidGlassMenuElementSize)value];
            }]];
        }
        NSArray<NSString *> *strategyTitles = @[@"隐藏位置直接打开菜单", @"点击时先自动归位"];
        NSMutableArray<UIAction *> *strategyActions = [NSMutableArray arrayWithCapacity:strategyTitles.count];
        for (NSUInteger index = 0; index < strategyTitles.count; index += 1) {
            NSUInteger value = index;
            [strategyActions addObject:[self wc_menuStyleActionWithTitle:strategyTitles[index]
                                                               selected:WCLiquidGlassPreferences.floatingMenuStrategy == (WCLiquidGlassFloatingMenuStrategy)value
                                                                handler:^{
                [WCLiquidGlassPreferences setFloatingMenuStrategy:(WCLiquidGlassFloatingMenuStrategy)value];
            }]];
        }
        UIMenu *sizeMenu = [UIMenu menuWithTitle:@"面板菜单大小"
                                             image:nil
                                        identifier:nil
                                           options:UIMenuOptionsDisplayInline | UIMenuOptionsSingleSelection
                                          children:sizeActions];
        UIMenu *strategyMenu = [UIMenu menuWithTitle:@"悬浮按钮轨迹"
                                                 image:nil
                                            identifier:nil
                                               options:UIMenuOptionsDisplayInline | UIMenuOptionsSingleSelection
                                              children:strategyActions];
        dependentMenu = [UIMenu menuWithTitle:@"液态面板选项"
                                          image:nil
                                     identifier:nil
                                        options:0
                                       children:@[sizeMenu, strategyMenu]];
    }

    return [UIMenu menuWithTitle:@"菜单样式"
                            image:nil
                       identifier:nil
                          options:0
                         children:@[styleMenu, dependentMenu]];
}

- (void)wc_presentMenuStyleSheet {
    WCLiquidGlassPresentSettingsSheet(self,
                                      [[WCLiquidGlassMenuStyleSettingsController alloc] init],
                                      YES);
}

- (void)wc_presentMenuStylePresentationPickerFromView:(UIView *)sourceView {
    WCLiquidGlassPresentActionSheet(self,
                                    sourceView,
                                    @"菜单样式设置",
                                    @"选择菜单样式设置所使用的系统入口。",
                                    @[@"层级 UIMenu", @"二级 Sheet"],
                                    ^(NSUInteger index) {
        [WCLiquidGlassPreferences setMenuStylePresentation:(WCLiquidGlassMenuStylePresentation)index];
    });
}

- (void)wc_presentMessageSwipeMenuElementSizePickerFromView:(UIView *)sourceView {
    WCLiquidGlassPresentMessageSwipeSizePicker(self, sourceView);
}

- (void)wc_presentConfigurationError:(NSError *)error {
    UIAlertController *sheet = WCLiquidGlassMakeActionSheet(self.configurationActionSourceView ?: self.tableView,
                                                             @"配置操作失败",
                                                             error.localizedDescription);
    [sheet addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)wc_exportConfigurationFromView:(UIView *)sourceView {
    self.configurationActionSourceView = sourceView;
    NSError *error = nil;
    NSData *data = [WCLiquidGlassPreferences configurationExportData:&error];
    NSURL *URL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"WCLiquidGlass-Configuration.json"]];
    if (!data || ![data writeToURL:URL options:NSDataWritingAtomic error:&error]) {
        [self wc_presentConfigurationError:error];
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[URL]
                                                                        applicationActivities:nil];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:4]];
    share.popoverPresentationController.sourceView = cell ?: self.view;
    share.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)wc_importConfigurationFromView:(UIView *)sourceView {
    self.configurationActionSourceView = sourceView;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeJSON]
                                                                                                           asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)URLs {
    NSURL *URL = URLs.firstObject;
    if (!URL) {
        [self wc_presentConfigurationError:[NSError errorWithDomain:@"WCLiquidGlass" code:1 userInfo:@{NSLocalizedDescriptionKey: @"未选择配置文件。"}]];
        return;
    }
    BOOL accessing = [URL startAccessingSecurityScopedResource];
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfURL:URL options:0 error:&error];
    if (accessing) {
        [URL stopAccessingSecurityScopedResource];
    }
    if (!data || ![WCLiquidGlassPreferences restoreConfigurationFromData:data error:&error]) {
        [self wc_presentConfigurationError:error];
        return;
    }
    UIAlertController *sheet = WCLiquidGlassMakeActionSheet(self.configurationActionSourceView ?: self.tableView,
                                                             @"配置已恢复",
                                                             @"已恢复备份中的 WCLiquidGlass 设置。聊天前后台与键盘布局修复将在重新启动微信后生效。");
    [sheet addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)wc_confirmRestoreFromView:(UIView *)sourceView {
    UIAlertController *sheet = WCLiquidGlassMakeActionSheet(sourceView,
                                                             @"恢复默认设置？",
                                                             @"开关、菜单样式与大小、紧凑布局、入口位置、按钮动作、素材保护、兼容性和诊断选项都会恢复，且无法撤销。聊天前后台与键盘布局修复需重新启动微信后生效。");
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"恢复"
                                             style:UIAlertActionStyleDestructive
                                           handler:^(__unused UIAlertAction *action) {
        [WCLiquidGlassPreferences restoreDefaults];
    }]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)wc_preferencesChanged:(NSNotification *)notification {
    self.tableView.tableHeaderView = [self wc_makeHeaderView];
    [self.tableView reloadData];
}

- (void)wc_crashLogsChanged:(NSNotification *)notification {
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:0 inSection:3];
    if ([self.tableView numberOfSections] > indexPath.section &&
        [self.tableView numberOfRowsInSection:indexPath.section] > indexPath.row) {
        [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    }
}

@end
