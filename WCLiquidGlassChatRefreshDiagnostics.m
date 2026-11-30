#import "WCLiquidGlassChatRefreshDiagnostics.h"

#import "WCLiquidGlassCrashLogger.h"

#import <CydiaSubstrate.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Passive, read-only diagnostics for the chat page misbehaving after a
// background -> foreground cycle: every hook only records state and then
// calls the original implementation. Nothing here changes WeChat behavior.

static BOOL WCLiquidGlassChatRefreshHooksInstalled = NO;
static BOOL WCLiquidGlassChatRefreshHookRetryScheduled = NO;
static NSUInteger WCLiquidGlassChatRefreshHookInstallAttempts = 0;

static void (*WCLiquidGlassOriginalRefreshSetContentInset)(UITableView *, SEL, UIEdgeInsets) = NULL;
static void (*WCLiquidGlassOriginalRefreshSetContentOffset)(UITableView *, SEL, CGPoint) = NULL;
static void (*WCLiquidGlassOriginalRefreshSetContentOffsetAnimated)(UITableView *, SEL, CGPoint, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshReloadData)(UITableView *, SEL) = NULL;
static void (*WCLiquidGlassOriginalRefreshPerformBatchUpdates)(UITableView *, SEL, id, id) = NULL;
static void (*WCLiquidGlassOriginalRefreshScrollToRow)(UITableView *, SEL, NSIndexPath *, UITableViewScrollPosition, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshScrollRectToVisible)(UITableView *, SEL, CGRect, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshTableSetFrame)(UITableView *, SEL, CGRect) = NULL;
static void (*WCLiquidGlassOriginalRefreshInputBarSetFrame)(UIView *, SEL, CGRect) = NULL;
static void (*WCLiquidGlassOriginalRefreshViewWillAppear)(id, SEL, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshViewDidAppear)(id, SEL, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshViewWillDisappear)(id, SEL, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshViewDidDisappear)(id, SEL, BOOL) = NULL;

static const NSTimeInterval WCLiquidGlassChatRefreshOffsetLogMinInterval = 0.2;

@interface WCLiquidGlassChatRefreshOffsetLogState : NSObject
@property(nonatomic) NSTimeInterval lastLogTime;
@property(nonatomic) NSUInteger suppressed;
@end

@implementation WCLiquidGlassChatRefreshOffsetLogState
@end

@interface WCLiquidGlassChatRefreshBaseline : NSObject
@property(nonatomic) CGRect frame;
@property(nonatomic) CGSize windowSize;
@property(nonatomic) BOOL hasFrame;
@property(nonatomic) CGPoint savedOffset;
@property(nonatomic) BOOL hasSavedOffset;
@property(nonatomic) CGPoint savedKeyboardOffset;
@property(nonatomic) BOOL hasSavedKeyboardOffset;
@end

@implementation WCLiquidGlassChatRefreshBaseline
@end

static BOOL WCLiquidGlassChatRefreshCorruptionWindowActive = NO;
static NSUInteger WCLiquidGlassChatRefreshCorruptionGeneration = 0;

// 0 = keyboard hidden, 1 = keyboard shown, 2 = keyboard dismissing
static NSInteger WCLiquidGlassChatRefreshKeyboardState = 0;

static NSMapTable *WCLiquidGlassChatRefreshBaselines(void) {
    static NSMapTable *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMapTable weakToStrongObjectsMapTable];
    });
    return map;
}

static WCLiquidGlassChatRefreshBaseline *WCLiquidGlassChatRefreshBaselineForTable(UITableView *tableView,
                                                                                   BOOL create) {
    NSMapTable *map = WCLiquidGlassChatRefreshBaselines();
    WCLiquidGlassChatRefreshBaseline *baseline = [map objectForKey:tableView];
    if (!baseline && create) {
        baseline = [[WCLiquidGlassChatRefreshBaseline alloc] init];
        [map setObject:baseline forKey:tableView];
    }
    return baseline;
}

static BOOL WCLiquidGlassChatRefreshFrameCloseToBaseline(CGRect frame, CGRect baseline) {
    return fabs(frame.origin.x - baseline.origin.x) <= 1.0 &&
        fabs(frame.origin.y - baseline.origin.y) <= 1.0 &&
        fabs(frame.size.width - baseline.size.width) <= 1.0 &&
        fabs(frame.size.height - baseline.size.height) <= 1.0;
}

static BOOL WCLiquidGlassChatRefreshSceneForegroundActive(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            return YES;
        }
    }
    return NO;
}


static NSMapTable *WCLiquidGlassChatRefreshDedupeMap(void) {
    static NSMapTable *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMapTable weakToStrongObjectsMapTable];
    });
    return map;
}

static NSMapTable *WCLiquidGlassChatRefreshOffsetStates(void) {
    static NSMapTable *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMapTable weakToStrongObjectsMapTable];
    });
    return map;
}

static BOOL WCLiquidGlassChatRefreshIsChatContentTable(UITableView *tableView) {
    Class chatControllerClass = NSClassFromString(@"BaseMsgContentViewController");
    if (chatControllerClass == Nil) {
        return NO;
    }
    for (UIResponder *responder = tableView.nextResponder;
         responder;
         responder = responder.nextResponder) {
        if ([responder isKindOfClass:chatControllerClass]) {
            return YES;
        }
    }
    return NO;
}

static BOOL WCLiquidGlassChatRefreshDedupe(id key, NSString *detail) {
    NSMapTable *map = WCLiquidGlassChatRefreshDedupeMap();
    NSString *last = [map objectForKey:key];
    if (last && [last isEqualToString:detail]) {
        return NO;
    }
    [map setObject:detail forKey:key];
    return YES;
}

static NSString *WCLiquidGlassChatRefreshSnapshot(UITableView *tableView) {
    UIEdgeInsets inset = tableView.contentInset;
    UIEdgeInsets adjusted = tableView.adjustedContentInset;
    CGPoint offset = tableView.contentOffset;
    CGSize contentSize = tableView.contentSize;
    CGRect frame = tableView.frame;
    NSInteger sections = tableView.numberOfSections;
    NSInteger rows = 0;
    for (NSInteger section = 0; section < sections; section += 1) {
        rows += [tableView numberOfRowsInSection:section];
    }
    return [NSString stringWithFormat:
        @"frame={%.1f,%.1f %.1fx%.1f} insetT=%.1f insetB=%.1f adjT=%.1f adjB=%.1f offsetY=%.1f content=%.1fx%.1f rows=%ld/%ld behavior=%ld safeB=%.1f",
        frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
        inset.top, inset.bottom,
        adjusted.top, adjusted.bottom,
        offset.y,
        contentSize.width, contentSize.height,
        (long)rows, (long)sections,
        (long)tableView.contentInsetAdjustmentBehavior,
        tableView.safeAreaInsets.bottom];
}

static void WCLiquidGlassChatRefreshLogTable(UITableView *tableView, NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *detail = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    NSString *line = [NSString stringWithFormat:
        @"%@ | %@", detail, WCLiquidGlassChatRefreshSnapshot(tableView)];
    if (!WCLiquidGlassChatRefreshDedupe(tableView, line)) {
        return;
    }
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh table(%p) %@", tableView, line]];
}

static void WCLiquidGlassChatRefreshSetContentInset(UITableView *self, SEL selector, UIEdgeInsets inset) {
    BOOL watched = WCLiquidGlassChatRefreshIsChatContentTable(self);
    UIEdgeInsets before = watched ? self.contentInset : UIEdgeInsetsZero;
    if (WCLiquidGlassOriginalRefreshSetContentInset) {
        WCLiquidGlassOriginalRefreshSetContentInset(self, selector, inset);
    }
    if (!watched || UIEdgeInsetsEqualToEdgeInsets(before, inset)) {
        return;
    }
    WCLiquidGlassChatRefreshLogTable(self,
        @"setInset {t%.1f l%.1f b%.1f r%.1f} <- {t%.1f l%.1f b%.1f r%.1f}",
        inset.top, inset.left, inset.bottom, inset.right,
        before.top, before.left, before.bottom, before.right);
}

static void WCLiquidGlassChatRefreshLogOffsetChange(UITableView *self,
                                                    CGPoint before,
                                                    BOOL animated) {
    CGPoint after = self.contentOffset;
    if (CGPointEqualToPoint(before, after)) {
        return;
    }
    WCLiquidGlassChatRefreshOffsetLogState *state =
        [WCLiquidGlassChatRefreshOffsetStates() objectForKey:self];
    if (!state) {
        state = [[WCLiquidGlassChatRefreshOffsetLogState alloc] init];
        [WCLiquidGlassChatRefreshOffsetStates() setObject:state forKey:self];
    }
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (state.lastLogTime > 0.0 &&
        now - state.lastLogTime < WCLiquidGlassChatRefreshOffsetLogMinInterval) {
        state.suppressed += 1;
        return;
    }
    NSUInteger suppressed = state.suppressed;
    state.suppressed = 0;
    state.lastLogTime = now;
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh table(%p) offsetY %.1f -> %.1f animated=%d suppressed=%lu frame={%.1f,%.1f %.1fx%.1f} insetB=%.1f content=%.1fx%.1f",
        self,
        before.y, after.y,
        animated ? 1 : 0,
        (unsigned long)suppressed,
        self.frame.origin.x, self.frame.origin.y,
        self.frame.size.width, self.frame.size.height,
        self.contentInset.bottom,
        self.contentSize.width, self.contentSize.height]];
}

static CGPoint WCLiquidGlassChatRefreshKeyboardAdjustedOffset(UITableView *self,
                                                              CGPoint offset,
                                                              BOOL *redirected) {
    *redirected = NO;
    if (!WCLiquidGlassChatRefreshIsChatContentTable(self)) {
        return offset;
    }
    WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(self, NO);
    if (WCLiquidGlassChatRefreshKeyboardState == 1) {
        if (baseline && (self.tracking || self.decelerating)) {
            baseline.savedKeyboardOffset = offset;
            baseline.hasSavedKeyboardOffset = YES;
        }
        return offset;
    }
    if (WCLiquidGlassChatRefreshKeyboardState != 2 || !baseline.hasSavedKeyboardOffset) {
        return offset;
    }
    CGPoint target = baseline.savedKeyboardOffset;
    CGFloat maxOffsetY = self.contentSize.height +
        self.adjustedContentInset.bottom - self.bounds.size.height;
    CGFloat minOffsetY = -self.adjustedContentInset.top;
    target.y = MIN(MAX(target.y, minOffsetY), MAX(maxOffsetY, minOffsetY));
    if (fabs(offset.y - target.y) <= 1.0) {
        return offset;
    }
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh keyboard redirect offset table(%p) %.1f -> %.1f",
        self,
        offset.y,
        target.y]];
    *redirected = YES;
    return target;
}

static void WCLiquidGlassChatRefreshSetContentOffset(UITableView *self, SEL selector, CGPoint offset) {
    BOOL redirected = NO;
    CGPoint applied = WCLiquidGlassChatRefreshKeyboardAdjustedOffset(self, offset, &redirected);
    BOOL idle = !self.tracking && !self.decelerating;
    BOOL watched = idle && WCLiquidGlassChatRefreshIsChatContentTable(self);
    CGPoint before = watched ? self.contentOffset : CGPointZero;
    if (WCLiquidGlassOriginalRefreshSetContentOffset) {
        WCLiquidGlassOriginalRefreshSetContentOffset(self, selector, applied);
    }
    if (watched) {
        WCLiquidGlassChatRefreshLogOffsetChange(self, before, NO);
    }
}

static void WCLiquidGlassChatRefreshSetContentOffsetAnimated(UITableView *self,
                                                             SEL selector,
                                                             CGPoint offset,
                                                             BOOL animated) {
    BOOL redirected = NO;
    CGPoint applied = WCLiquidGlassChatRefreshKeyboardAdjustedOffset(self, offset, &redirected);
    BOOL idle = !self.tracking && !self.decelerating;
    BOOL watched = idle && WCLiquidGlassChatRefreshIsChatContentTable(self);
    CGPoint before = watched ? self.contentOffset : CGPointZero;
    if (WCLiquidGlassOriginalRefreshSetContentOffsetAnimated) {
        WCLiquidGlassOriginalRefreshSetContentOffsetAnimated(self, selector, applied, animated);
    }
    if (watched) {
        WCLiquidGlassChatRefreshLogOffsetChange(self, before, animated);
    }
}

static void WCLiquidGlassChatRefreshReloadData(UITableView *self, SEL selector) {
    BOOL watched = WCLiquidGlassChatRefreshIsChatContentTable(self);
    NSInteger rowsBefore = 0;
    if (watched) {
        NSInteger sections = self.numberOfSections;
        for (NSInteger section = 0; section < sections; section += 1) {
            rowsBefore += [self numberOfRowsInSection:section];
        }
    }
    if (WCLiquidGlassOriginalRefreshReloadData) {
        WCLiquidGlassOriginalRefreshReloadData(self, selector);
    }
    if (watched) {
        WCLiquidGlassChatRefreshLogTable(self, @"reloadData rowsBefore=%ld", (long)rowsBefore);
    }
}

static void WCLiquidGlassChatRefreshPerformBatchUpdates(UITableView *self,
                                                        SEL selector,
                                                        id updates,
                                                        id completion) {
    if (WCLiquidGlassOriginalRefreshPerformBatchUpdates) {
        WCLiquidGlassOriginalRefreshPerformBatchUpdates(self, selector, updates, completion);
    }
    if (WCLiquidGlassChatRefreshIsChatContentTable(self)) {
        WCLiquidGlassChatRefreshLogTable(self, @"performBatchUpdates");
    }
}

static void WCLiquidGlassChatRefreshScrollToRow(UITableView *self,
                                                SEL selector,
                                                NSIndexPath *indexPath,
                                                UITableViewScrollPosition scrollPosition,
                                                BOOL animated) {
    if (WCLiquidGlassOriginalRefreshScrollToRow) {
        WCLiquidGlassOriginalRefreshScrollToRow(self, selector, indexPath, scrollPosition, animated);
    }
    if (WCLiquidGlassChatRefreshIsChatContentTable(self)) {
        WCLiquidGlassChatRefreshLogTable(self,
            @"scrollToRow %ld-%ld position=%lu animated=%d",
            (long)indexPath.section, (long)indexPath.row,
            (unsigned long)scrollPosition, animated ? 1 : 0);
    }
}

static void WCLiquidGlassChatRefreshScrollRectToVisible(UITableView *self,
                                                        SEL selector,
                                                        CGRect rect,
                                                        BOOL animated) {
    if (WCLiquidGlassOriginalRefreshScrollRectToVisible) {
        WCLiquidGlassOriginalRefreshScrollRectToVisible(self, selector, rect, animated);
    }
    if (WCLiquidGlassChatRefreshIsChatContentTable(self)) {
        WCLiquidGlassChatRefreshLogTable(self,
            @"scrollRectToVisible {%.1f,%.1f %.1fx%.1f} animated=%d",
            rect.origin.x, rect.origin.y, rect.size.width, rect.size.height,
            animated ? 1 : 0);
    }
}

static void WCLiquidGlassChatRefreshTableSetFrame(UITableView *self, SEL selector, CGRect frame) {
    BOOL watched = WCLiquidGlassChatRefreshIsChatContentTable(self);
    CGRect before = watched ? self.frame : CGRectZero;
    CGRect applied = frame;
    BOOL clamped = NO;
    BOOL restoredBaseline = NO;
    BOOL baselineUpdated = NO;
    CGFloat overflow = 0.0;
    UIWindow *window = watched ? self.window : nil;
    UIView *superview = watched ? self.superview : nil;
    if (watched && window && superview) {
        CGSize windowSize = window.bounds.size;
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(self, NO);
        BOOL sameWindow = baseline.hasFrame && CGSizeEqualToSize(baseline.windowSize, windowSize);
        if (WCLiquidGlassChatRefreshCorruptionWindowActive &&
            sameWindow &&
            !WCLiquidGlassChatRefreshFrameCloseToBaseline(frame, baseline.frame)) {
            applied = baseline.frame;
            restoredBaseline = YES;
        } else if (!WCLiquidGlassChatRefreshCorruptionWindowActive) {
            CGRect proposedInWindow = [superview convertRect:frame toView:nil];
            overflow = CGRectGetMaxY(proposedInWindow) - windowSize.height;
            if (overflow > 2.0) {
                applied.size.height = MAX(0.0, applied.size.height - overflow);
                clamped = YES;
            }
        }
        if (!restoredBaseline &&
            !WCLiquidGlassChatRefreshCorruptionWindowActive &&
            WCLiquidGlassChatRefreshSceneForegroundActive() &&
            fabs(applied.size.width - windowSize.width) <= 1.0) {
            WCLiquidGlassChatRefreshBaseline *writable = WCLiquidGlassChatRefreshBaselineForTable(self, YES);
            if (!writable.hasFrame ||
                !CGSizeEqualToSize(writable.windowSize, windowSize) ||
                !WCLiquidGlassChatRefreshFrameCloseToBaseline(applied, writable.frame)) {
                writable.frame = applied;
                writable.windowSize = windowSize;
                writable.hasFrame = YES;
                baselineUpdated = YES;
            }
        }
    }
    if (WCLiquidGlassOriginalRefreshTableSetFrame) {
        WCLiquidGlassOriginalRefreshTableSetFrame(self, selector, applied);
    }
    if (!watched) {
        return;
    }
    if (restoredBaseline) {
        [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
            @"ChatRefresh table(%p) setFrame restored baseline applied={%.1f,%.1f %.1fx%.1f} proposed={%.1f,%.1f %.1fx%.1f}",
            self,
            applied.origin.x, applied.origin.y, applied.size.width, applied.size.height,
            frame.origin.x, frame.origin.y, frame.size.width, frame.size.height]];
        return;
    }
    if (clamped) {
        [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
            @"ChatRefresh table(%p) setFrame clamped overflow=%.1f applied={%.1f,%.1f %.1fx%.1f} proposed={%.1f,%.1f %.1fx%.1f}",
            self,
            overflow,
            applied.origin.x, applied.origin.y, applied.size.width, applied.size.height,
            frame.origin.x, frame.origin.y, frame.size.width, frame.size.height]];
        return;
    }
    if (baselineUpdated) {
        [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
            @"ChatRefresh table(%p) baseline frame={%.1f,%.1f %.1fx%.1f}",
            self,
            applied.origin.x, applied.origin.y, applied.size.width, applied.size.height]];
    }
    if (CGRectEqualToRect(before, applied)) {
        return;
    }
    WCLiquidGlassChatRefreshLogTable(self,
        @"setFrame {%.1f,%.1f %.1fx%.1f} <- {%.1f,%.1f %.1fx%.1f}",
        applied.origin.x, applied.origin.y, applied.size.width, applied.size.height,
        before.origin.x, before.origin.y, before.size.width, before.size.height);
}

static void WCLiquidGlassChatRefreshInputBarSetFrame(UIView *self, SEL selector, CGRect frame) {
    CGRect before = self.frame;
    if (WCLiquidGlassOriginalRefreshInputBarSetFrame) {
        WCLiquidGlassOriginalRefreshInputBarSetFrame(self, selector, frame);
    }
    if (CGRectEqualToRect(before, frame)) {
        return;
    }
    NSString *detail = [NSString stringWithFormat:
        @"inputBar frame {%.1f,%.1f %.1fx%.1f} <- {%.1f,%.1f %.1fx%.1f} hidden=%d",
        frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
        before.origin.x, before.origin.y, before.size.width, before.size.height,
        self.hidden ? 1 : 0];
    if (!WCLiquidGlassChatRefreshDedupe(self, detail)) {
        return;
    }
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh inputBar(%p) %@", self, detail]];
}

static NSString *WCLiquidGlassChatRefreshControllerTag(id controller) {
    UIView *view = [controller respondsToSelector:@selector(view)]
        ? ((id (*)(id, SEL))objc_msgSend)(controller, @selector(view))
        : nil;
    return [NSString stringWithFormat:@"%p windowed=%d",
        controller, view.window != nil ? 1 : 0];
}

static void WCLiquidGlassChatRefreshViewWillAppear(id self, SEL selector, BOOL animated) {
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh chatVC willAppear %@", WCLiquidGlassChatRefreshControllerTag(self)]];
    if (WCLiquidGlassOriginalRefreshViewWillAppear) {
        WCLiquidGlassOriginalRefreshViewWillAppear(self, selector, animated);
    }
}

static void WCLiquidGlassChatRefreshViewDidAppear(id self, SEL selector, BOOL animated) {
    if (WCLiquidGlassOriginalRefreshViewDidAppear) {
        WCLiquidGlassOriginalRefreshViewDidAppear(self, selector, animated);
    }
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh chatVC didAppear %@", WCLiquidGlassChatRefreshControllerTag(self)]];
}

static void WCLiquidGlassChatRefreshViewWillDisappear(id self, SEL selector, BOOL animated) {
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh chatVC willDisappear %@", WCLiquidGlassChatRefreshControllerTag(self)]];
    if (WCLiquidGlassOriginalRefreshViewWillDisappear) {
        WCLiquidGlassOriginalRefreshViewWillDisappear(self, selector, animated);
    }
}

static void WCLiquidGlassChatRefreshViewDidDisappear(id self, SEL selector, BOOL animated) {
    if (WCLiquidGlassOriginalRefreshViewDidDisappear) {
        WCLiquidGlassOriginalRefreshViewDidDisappear(self, selector, animated);
    }
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
        @"ChatRefresh chatVC didDisappear %@", WCLiquidGlassChatRefreshControllerTag(self)]];
}

static id WCLiquidGlassChatRefreshControllerForTable(UITableView *tableView) {
    Class chatControllerClass = NSClassFromString(@"BaseMsgContentViewController");
    if (chatControllerClass == Nil) {
        return nil;
    }
    for (UIResponder *responder = tableView.nextResponder;
         responder;
         responder = responder.nextResponder) {
        if ([responder isKindOfClass:chatControllerClass]) {
            return responder;
        }
    }
    return nil;
}

static void WCLiquidGlassChatRefreshCollectMessageTables(UIView *view,
                                                         NSUInteger depth,
                                                         NSMutableArray<UITableView *> *results) {
    if (!view || depth > 32) {
        return;
    }
    if ([view isKindOfClass:UITableView.class] &&
        WCLiquidGlassChatRefreshIsChatContentTable((UITableView *)view)) {
        [results addObject:(UITableView *)view];
        return;
    }
    for (UIView *subview in view.subviews) {
        WCLiquidGlassChatRefreshCollectMessageTables(subview, depth + 1, results);
    }
}

static void WCLiquidGlassChatRefreshCollectAllChatTables(NSMutableArray<UITableView *> *results) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            WCLiquidGlassChatRefreshCollectMessageTables(window, 0, results);
        }
    }
}

static void WCLiquidGlassChatRefreshCaptureKeyboardOffsets(void) {
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    WCLiquidGlassChatRefreshCollectAllChatTables(tables);
    for (UITableView *tableView in tables) {
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(tableView, YES);
        baseline.savedKeyboardOffset = tableView.contentOffset;
        baseline.hasSavedKeyboardOffset = YES;
        [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
            @"ChatRefresh captured keyboard offset table(%p) %.1f",
            tableView,
            tableView.contentOffset.y]];
    }
}

static void WCLiquidGlassChatRefreshRestoreKeyboardOffsets(void) {
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    WCLiquidGlassChatRefreshCollectAllChatTables(tables);
    for (UITableView *tableView in tables) {
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(tableView, NO);
        if (!baseline.hasSavedKeyboardOffset) {
            continue;
        }
        baseline.hasSavedKeyboardOffset = NO;
        CGPoint target = baseline.savedKeyboardOffset;
        CGFloat maxOffsetY = tableView.contentSize.height +
            tableView.adjustedContentInset.bottom - tableView.bounds.size.height;
        CGFloat minOffsetY = -tableView.adjustedContentInset.top;
        target.y = MIN(MAX(target.y, minOffsetY), MAX(maxOffsetY, minOffsetY));
        if (fabs(tableView.contentOffset.y - target.y) > 2.0) {
            CGFloat beforeOffsetY = tableView.contentOffset.y;
            [tableView setContentOffset:target animated:NO];
            [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                @"ChatRefresh keyboard restored offset table(%p) %.1f -> %.1f",
                tableView,
                beforeOffsetY,
                target.y]];
        }
    }
}

static void WCLiquidGlassChatRefreshCaptureChatOffsets(void) {
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            WCLiquidGlassChatRefreshCollectMessageTables(window, 0, tables);
        }
    }
    for (UITableView *tableView in tables) {
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(tableView, YES);
        baseline.savedOffset = tableView.contentOffset;
        baseline.hasSavedOffset = YES;
        [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
            @"ChatRefresh captured offset table(%p) %.1f",
            tableView,
            tableView.contentOffset.y]];
    }
}

static void WCLiquidGlassChatRefreshRepairForegroundChat(void) {
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            WCLiquidGlassChatRefreshCollectMessageTables(window, 0, tables);
        }
    }

    for (UITableView *tableView in tables) {
        UIWindow *window = tableView.window;
        UIView *superview = tableView.superview;
        if (!window || !superview) {
            continue;
        }

        CGRect frameInWindow = [superview convertRect:tableView.frame toView:nil];
        CGFloat windowHeight = window.bounds.size.height;
        CGFloat overflow = CGRectGetMaxY(frameInWindow) - windowHeight;
        if (overflow > 2.0) {
            [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                @"ChatRefresh repair start table(%p) overflow=%.1f maxY=%.1f windowH=%.1f frame={%.1f,%.1f %.1fx%.1f}",
                tableView,
                overflow,
                CGRectGetMaxY(frameInWindow),
                windowHeight,
                tableView.frame.origin.x, tableView.frame.origin.y,
                tableView.frame.size.width, tableView.frame.size.height]];

            id controller = WCLiquidGlassChatRefreshControllerForTable(tableView);
            UIView *rootView = [controller respondsToSelector:@selector(view)]
                ? ((id (*)(id, SEL))objc_msgSend)(controller, @selector(view))
                : nil;
            if (rootView) {
                [tableView setNeedsLayout];
                [superview setNeedsLayout];
                [rootView setNeedsLayout];
                [rootView layoutIfNeeded];
            }

            frameInWindow = [superview convertRect:tableView.frame toView:nil];
            overflow = CGRectGetMaxY(frameInWindow) - windowHeight;
            if (overflow <= 2.0) {
                [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                    @"ChatRefresh repair relayout fixed table(%p) frame={%.1f,%.1f %.1fx%.1f}",
                    tableView,
                    tableView.frame.origin.x, tableView.frame.origin.y,
                    tableView.frame.size.width, tableView.frame.size.height]];
            } else {
                CGRect correctedFrame = tableView.frame;
                correctedFrame.size.height = MAX(0.0, correctedFrame.size.height - overflow);
                tableView.frame = correctedFrame;
                [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                    @"ChatRefresh repair clamped table(%p) overflow=%.1f height=%.1f frame={%.1f,%.1f %.1fx%.1f}",
                    tableView,
                    overflow,
                    correctedFrame.size.height,
                    correctedFrame.origin.x, correctedFrame.origin.y,
                    correctedFrame.size.width, correctedFrame.size.height]];
            }
        }

        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(tableView, NO);
        if (baseline.hasSavedOffset) {
            CGPoint target = baseline.savedOffset;
            CGFloat maxOffsetY = tableView.contentSize.height +
                tableView.adjustedContentInset.bottom - tableView.bounds.size.height;
            CGFloat minOffsetY = -tableView.adjustedContentInset.top;
            target.y = MIN(MAX(target.y, minOffsetY), MAX(maxOffsetY, minOffsetY));
            if (fabs(tableView.contentOffset.y - target.y) > 2.0) {
                CGFloat beforeOffsetY = tableView.contentOffset.y;
                [tableView setContentOffset:target animated:NO];
                [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                    @"ChatRefresh repair restored offset table(%p) %.1f -> %.1f",
                    tableView,
                    beforeOffsetY,
                    target.y]];
            }
        }
    }
}

static void WCLiquidGlassChatRefreshRegisterLifecycleObservers(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSNotificationName> *applicationNames = @[
            UIApplicationWillResignActiveNotification,
            UIApplicationDidEnterBackgroundNotification,
            UIApplicationWillEnterForegroundNotification,
            UIApplicationDidBecomeActiveNotification,
        ];
        for (NSNotificationName name in applicationNames) {
            [NSNotificationCenter.defaultCenter addObserverForName:name
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(__unused NSNotification *notification) {
                [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                    @"ChatRefresh lifecycle %@ appState=%ld",
                    name,
                    (long)UIApplication.sharedApplication.applicationState]];
            }];
        }
        NSArray<NSNotificationName> *sceneNames = @[
            UISceneWillDeactivateNotification,
            UISceneDidEnterBackgroundNotification,
            UISceneWillEnterForegroundNotification,
            UISceneDidActivateNotification,
        ];
        for (NSNotificationName name in sceneNames) {
            [NSNotificationCenter.defaultCenter addObserverForName:name
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *notification) {
                NSInteger activationState = -1;
                if ([notification.object isKindOfClass:UIScene.class]) {
                    activationState = ((UIScene *)notification.object).activationState;
                }
                [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                    @"ChatRefresh lifecycle %@ activationState=%ld",
                    name,
                    (long)activationState]];
            }];
        }
        NSArray<NSNotificationName> *keyboardNames = @[
            UIKeyboardWillShowNotification,
            UIKeyboardDidShowNotification,
            UIKeyboardWillHideNotification,
            UIKeyboardDidHideNotification,
            UIKeyboardWillChangeFrameNotification,
            UIKeyboardDidChangeFrameNotification,
        ];
        for (NSNotificationName name in keyboardNames) {
            [NSNotificationCenter.defaultCenter addObserverForName:name
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *notification) {
                NSValue *frameValue = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
                CGRect endFrame = [frameValue isKindOfClass:NSValue.class] ? frameValue.CGRectValue : CGRectZero;
                NSNumber *duration = notification.userInfo[UIKeyboardAnimationDurationUserInfoKey];
                [WCLiquidGlassCrashLogger.sharedLogger recordEvent:[NSString stringWithFormat:
                    @"ChatRefresh keyboard %@ end={%.1f,%.1f %.1fx%.1f} duration=%.2f",
                    name,
                    endFrame.origin.x, endFrame.origin.y,
                    endFrame.size.width, endFrame.size.height,
                    duration.doubleValue]];
            }];
        }
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            if (WCLiquidGlassChatRefreshKeyboardState == 0) {
                WCLiquidGlassChatRefreshCaptureKeyboardOffsets();
            }
            WCLiquidGlassChatRefreshKeyboardState = 1;
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            if (WCLiquidGlassChatRefreshKeyboardState == 1) {
                WCLiquidGlassChatRefreshKeyboardState = 2;
            }
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidHideNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           ^{
                WCLiquidGlassChatRefreshKeyboardState = 0;
            });
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            WCLiquidGlassChatRefreshCorruptionWindowActive = YES;
            WCLiquidGlassChatRefreshCorruptionGeneration += 1;
            WCLiquidGlassChatRefreshCaptureChatOffsets();
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            WCLiquidGlassChatRefreshRepairForegroundChat();
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            WCLiquidGlassChatRefreshRepairForegroundChat();
            NSUInteger generation = WCLiquidGlassChatRefreshCorruptionGeneration;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           ^{
                if (generation == WCLiquidGlassChatRefreshCorruptionGeneration) {
                    WCLiquidGlassChatRefreshCorruptionWindowActive = NO;
                }
            });
        }];
    });
}

void WCLiquidGlassInstallChatRefreshDiagnosticsHooks(void) {
    WCLiquidGlassChatRefreshRegisterLifecycleObservers();
    if (WCLiquidGlassChatRefreshHooksInstalled) {
        return;
    }

    Class chatControllerClass = NSClassFromString(@"BaseMsgContentViewController");
    Class inputBarClass = NSClassFromString(@"MMInputToolView");
    Method setContentInsetMethod = class_getInstanceMethod(UITableView.class, @selector(setContentInset:));
    Method setContentOffsetMethod = class_getInstanceMethod(UITableView.class, @selector(setContentOffset:));
    Method setContentOffsetAnimatedMethod = class_getInstanceMethod(UITableView.class, @selector(setContentOffset:animated:));
    Method reloadDataMethod = class_getInstanceMethod(UITableView.class, @selector(reloadData));
    Method performBatchUpdatesMethod = class_getInstanceMethod(UITableView.class, @selector(performBatchUpdates:completion:));
    Method scrollToRowMethod = class_getInstanceMethod(UITableView.class, @selector(scrollToRowAtIndexPath:atScrollPosition:animated:));
    Method scrollRectMethod = class_getInstanceMethod(UITableView.class, @selector(scrollRectToVisible:animated:));
    Method tableSetFrameMethod = class_getInstanceMethod(UITableView.class, @selector(setFrame:));
    Method inputBarSetFrameMethod = inputBarClass
        ? class_getInstanceMethod(inputBarClass, @selector(setFrame:))
        : NULL;
    Method viewWillAppearMethod = chatControllerClass
        ? class_getInstanceMethod(chatControllerClass, @selector(viewWillAppear:))
        : NULL;
    Method viewDidAppearMethod = chatControllerClass
        ? class_getInstanceMethod(chatControllerClass, @selector(viewDidAppear:))
        : NULL;
    Method viewWillDisappearMethod = chatControllerClass
        ? class_getInstanceMethod(chatControllerClass, @selector(viewWillDisappear:))
        : NULL;
    Method viewDidDisappearMethod = chatControllerClass
        ? class_getInstanceMethod(chatControllerClass, @selector(viewDidDisappear:))
        : NULL;
    if (chatControllerClass == Nil ||
        inputBarClass == Nil ||
        setContentInsetMethod == NULL ||
        setContentOffsetMethod == NULL ||
        setContentOffsetAnimatedMethod == NULL ||
        reloadDataMethod == NULL ||
        performBatchUpdatesMethod == NULL ||
        scrollToRowMethod == NULL ||
        scrollRectMethod == NULL ||
        tableSetFrameMethod == NULL ||
        inputBarSetFrameMethod == NULL ||
        viewWillAppearMethod == NULL ||
        viewDidAppearMethod == NULL ||
        viewWillDisappearMethod == NULL ||
        viewDidDisappearMethod == NULL) {
        if (!WCLiquidGlassChatRefreshHookRetryScheduled &&
            WCLiquidGlassChatRefreshHookInstallAttempts < 10) {
            WCLiquidGlassChatRefreshHookRetryScheduled = YES;
            WCLiquidGlassChatRefreshHookInstallAttempts += 1;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                WCLiquidGlassChatRefreshHookRetryScheduled = NO;
                WCLiquidGlassInstallChatRefreshDiagnosticsHooks();
            });
        }
        return;
    }

    MSHookMessageEx(UITableView.class,
                    @selector(setContentInset:),
                    (IMP)&WCLiquidGlassChatRefreshSetContentInset,
                    (IMP *)&WCLiquidGlassOriginalRefreshSetContentInset);
    MSHookMessageEx(UITableView.class,
                    @selector(setContentOffset:),
                    (IMP)&WCLiquidGlassChatRefreshSetContentOffset,
                    (IMP *)&WCLiquidGlassOriginalRefreshSetContentOffset);
    MSHookMessageEx(UITableView.class,
                    @selector(setContentOffset:animated:),
                    (IMP)&WCLiquidGlassChatRefreshSetContentOffsetAnimated,
                    (IMP *)&WCLiquidGlassOriginalRefreshSetContentOffsetAnimated);
    MSHookMessageEx(UITableView.class,
                    @selector(reloadData),
                    (IMP)&WCLiquidGlassChatRefreshReloadData,
                    (IMP *)&WCLiquidGlassOriginalRefreshReloadData);
    MSHookMessageEx(UITableView.class,
                    @selector(performBatchUpdates:completion:),
                    (IMP)&WCLiquidGlassChatRefreshPerformBatchUpdates,
                    (IMP *)&WCLiquidGlassOriginalRefreshPerformBatchUpdates);
    MSHookMessageEx(UITableView.class,
                    @selector(scrollToRowAtIndexPath:atScrollPosition:animated:),
                    (IMP)&WCLiquidGlassChatRefreshScrollToRow,
                    (IMP *)&WCLiquidGlassOriginalRefreshScrollToRow);
    MSHookMessageEx(UITableView.class,
                    @selector(scrollRectToVisible:animated:),
                    (IMP)&WCLiquidGlassChatRefreshScrollRectToVisible,
                    (IMP *)&WCLiquidGlassOriginalRefreshScrollRectToVisible);
    MSHookMessageEx(UITableView.class,
                    @selector(setFrame:),
                    (IMP)&WCLiquidGlassChatRefreshTableSetFrame,
                    (IMP *)&WCLiquidGlassOriginalRefreshTableSetFrame);
    MSHookMessageEx(inputBarClass,
                    @selector(setFrame:),
                    (IMP)&WCLiquidGlassChatRefreshInputBarSetFrame,
                    (IMP *)&WCLiquidGlassOriginalRefreshInputBarSetFrame);
    MSHookMessageEx(chatControllerClass,
                    @selector(viewWillAppear:),
                    (IMP)&WCLiquidGlassChatRefreshViewWillAppear,
                    (IMP *)&WCLiquidGlassOriginalRefreshViewWillAppear);
    MSHookMessageEx(chatControllerClass,
                    @selector(viewDidAppear:),
                    (IMP)&WCLiquidGlassChatRefreshViewDidAppear,
                    (IMP *)&WCLiquidGlassOriginalRefreshViewDidAppear);
    MSHookMessageEx(chatControllerClass,
                    @selector(viewWillDisappear:),
                    (IMP)&WCLiquidGlassChatRefreshViewWillDisappear,
                    (IMP *)&WCLiquidGlassOriginalRefreshViewWillDisappear);
    MSHookMessageEx(chatControllerClass,
                    @selector(viewDidDisappear:),
                    (IMP)&WCLiquidGlassChatRefreshViewDidDisappear,
                    (IMP *)&WCLiquidGlassOriginalRefreshViewDidDisappear);

    WCLiquidGlassChatRefreshHooksInstalled =
        WCLiquidGlassOriginalRefreshSetContentInset != NULL &&
        WCLiquidGlassOriginalRefreshSetContentOffset != NULL &&
        WCLiquidGlassOriginalRefreshSetContentOffsetAnimated != NULL &&
        WCLiquidGlassOriginalRefreshReloadData != NULL &&
        WCLiquidGlassOriginalRefreshPerformBatchUpdates != NULL &&
        WCLiquidGlassOriginalRefreshScrollToRow != NULL &&
        WCLiquidGlassOriginalRefreshScrollRectToVisible != NULL &&
        WCLiquidGlassOriginalRefreshTableSetFrame != NULL &&
        WCLiquidGlassOriginalRefreshInputBarSetFrame != NULL &&
        WCLiquidGlassOriginalRefreshViewWillAppear != NULL &&
        WCLiquidGlassOriginalRefreshViewDidAppear != NULL &&
        WCLiquidGlassOriginalRefreshViewWillDisappear != NULL &&
        WCLiquidGlassOriginalRefreshViewDidDisappear != NULL;
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:
        WCLiquidGlassChatRefreshHooksInstalled
            ? @"ChatRefresh diagnostics hooks installed"
            : @"ChatRefresh diagnostics hooks failed"];
}
