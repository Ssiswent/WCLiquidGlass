#import "WCLiquidGlassChatRefreshDiagnostics.h"

#import "WCLiquidGlassCrashLogger.h"

#import <CydiaSubstrate.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Repairs the chat page corruption triggered by background -> foreground
// cycles on some devices: while backgrounded, the scene is re-laid-out at
// transient multitasking sizes and the chat message table ends up with a
// degenerate frame (bottom pushed off screen) and a clamped scroll offset,
// neither of which WeChat corrects when returning to the foreground.
//
// Strategy:
// - While the app is foreground-active, continuously record the table's
//   correct frame as a baseline keyed by the window size.
// - From resign-active until 1s after the next activation (the corruption
//   window), any frame write at the baseline window size that deviates from
//   the baseline is replaced by the baseline. Writes at transient sizes
//   pass through untouched so WeChat's own layout chain stays intact.
// - The scroll offset is captured on resign and restored when re-entering
//   the foreground (before the first live frame renders).
// - Outside the corruption window, frames overflowing the window bottom are
//   clamped as a fallback, and the activation-time repair pass remains as a
//   second line of defense.

static void (*WCLiquidGlassOriginalRefreshTableSetFrame)(UITableView *, SEL, CGRect) = NULL;

@interface WCLiquidGlassChatRefreshBaseline : NSObject
@property(nonatomic) CGRect frame;
@property(nonatomic) CGSize windowSize;
@property(nonatomic) BOOL hasFrame;
@property(nonatomic) CGPoint savedOffset;
@property(nonatomic) BOOL hasSavedOffset;
@end

@implementation WCLiquidGlassChatRefreshBaseline
@end

static BOOL WCLiquidGlassChatRefreshCorruptionWindowActive = NO;
static NSUInteger WCLiquidGlassChatRefreshCorruptionGeneration = 0;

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

static void WCLiquidGlassChatRefreshTableSetFrame(UITableView *self, SEL selector, CGRect frame) {
    BOOL watched = WCLiquidGlassChatRefreshIsChatContentTable(self);
    CGRect applied = frame;
    BOOL clamped = NO;
    BOOL restoredBaseline = NO;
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
    }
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

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MSHookMessageEx(UITableView.class,
                        @selector(setFrame:),
                        (IMP)&WCLiquidGlassChatRefreshTableSetFrame,
                        (IMP *)&WCLiquidGlassOriginalRefreshTableSetFrame);
        [WCLiquidGlassCrashLogger.sharedLogger recordEvent:
            WCLiquidGlassOriginalRefreshTableSetFrame != NULL
                ? @"ChatRefresh repair hooks installed"
                : @"ChatRefresh repair hooks failed"];
    });
}
