#import "WCLiquidGlassChatRefreshDiagnostics.h"

#import "WCLiquidGlassCrashLogger.h"
#import "WCLiquidGlassPreferences.h"
#import "WCLiquidGlassChatRepairPolicy.h"

#import <CydiaSubstrate.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Diagnostics and conservative repair hooks for the chat page misbehaving after a
// background -> foreground cycle. Hooks normally call the original implementation,
// but proven corrupt geometry, inset, and keyboard-dismissal writes are repaired.

// Preferences are intentionally latched for this process. Restarting WeChat
// changes hook installation atomically and avoids stale keyboard/geometry state.
static WCLiquidGlassChatRepairPolicy WCLiquidGlassChatRepair;
static BOOL WCLiquidGlassChatRefreshHooksInstalled = NO;
static BOOL WCLiquidGlassChatRefreshHookRetryScheduled = NO;
static NSUInteger WCLiquidGlassChatRefreshHookInstallAttempts = 0;

static void (*WCLiquidGlassOriginalRefreshSetContentInset)(UITableView *, SEL, UIEdgeInsets) = NULL;
static void (*WCLiquidGlassOriginalRefreshSetContentOffset)(UITableView *, SEL, CGPoint) = NULL;
static void (*WCLiquidGlassOriginalRefreshSetContentOffsetAnimated)(UITableView *, SEL, CGPoint, BOOL) = NULL;
static void (*WCLiquidGlassOriginalRefreshTableSetFrame)(UITableView *, SEL, CGRect) = NULL;
static void (*WCLiquidGlassOriginalRefreshViewWillDisappear)(id, SEL, BOOL) = NULL;

static const CGFloat WCLiquidGlassChatRefreshKeyboardCorruptMinShortfall = 12.0;
static const CGFloat WCLiquidGlassChatRefreshKeyboardCorruptMaxShortfall = 36.0;
static const NSTimeInterval WCLiquidGlassChatRefreshKeyboardDismissalSettleDelay = 0.12;

@interface WCLiquidGlassChatRefreshBaseline : NSObject
@property(nonatomic) CGRect frame;
@property(nonatomic) CGSize windowSize;
@property(nonatomic) BOOL hasFrame;
@property(nonatomic) CGPoint trackedKeyboardOffset;
@property(nonatomic) BOOL hasTrackedKeyboardOffset;
@property(nonatomic) CGFloat topInset;
@property(nonatomic) BOOL hasTopInset;
@property(nonatomic) CGPoint savedOffset;
@property(nonatomic) BOOL hasSavedOffset;
@end

@implementation WCLiquidGlassChatRefreshBaseline
@end

static BOOL WCLiquidGlassChatRefreshCorruptionWindowActive = NO;
// 0 = keyboard hidden, 1 = keyboard shown, 2 = keyboard dismissing
static NSInteger WCLiquidGlassChatRefreshKeyboardState = 0;
static NSUInteger WCLiquidGlassChatRefreshKeyboardGeneration = 0;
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
    static Class chatControllerClass;
    if (chatControllerClass == Nil) {
        chatControllerClass = NSClassFromString(@"BaseMsgContentViewController");
    }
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

static void WCLiquidGlassChatRefreshSetContentInset(UITableView *self, SEL selector, UIEdgeInsets inset) {
    BOOL watched = WCLiquidGlassChatRefreshIsChatContentTable(self);
    UIEdgeInsets applied = inset;
    if (watched) {
        UIWindow *window = self.window;
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(self, NO);
        BOOL frameConsistent = baseline.hasFrame &&
            window &&
            CGSizeEqualToSize(baseline.windowSize, window.bounds.size) &&
            fabs(self.frame.origin.y - baseline.frame.origin.y) <= 1.0 &&
            fabs(self.frame.size.height - baseline.frame.size.height) <= 1.0;
        if (frameConsistent &&
            baseline.hasTopInset &&
            fabs(inset.top - baseline.topInset) > 1.0) {
            applied.top = baseline.topInset;
        } else if (frameConsistent &&
                   !WCLiquidGlassChatRefreshCorruptionWindowActive &&
                   WCLiquidGlassChatRefreshSceneForegroundActive()) {
            WCLiquidGlassChatRefreshBaseline *writable = WCLiquidGlassChatRefreshBaselineForTable(self, YES);
            writable.topInset = inset.top;
            writable.hasTopInset = YES;
        }
    }
    if (WCLiquidGlassOriginalRefreshSetContentInset) {
        WCLiquidGlassOriginalRefreshSetContentInset(self, selector, applied);
    }
}

static void WCLiquidGlassChatRefreshTrackKeyboardOffset(UITableView *self, CGPoint offset) {
    if (WCLiquidGlassChatRefreshCorruptionWindowActive) {
        return;
    }
    if (WCLiquidGlassChatRefreshKeyboardState == 2) {
        return;
    }
    if (WCLiquidGlassChatRefreshKeyboardState == 1 && !self.tracking && !self.decelerating) {
        return;
    }
    WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(self, NO);
    if (!baseline) {
        return;
    }
    baseline.trackedKeyboardOffset = offset;
    baseline.hasTrackedKeyboardOffset = YES;
}

static CGPoint WCLiquidGlassChatRefreshInterceptKeyboardOffset(UITableView *self, CGPoint offset) {
    if (WCLiquidGlassChatRefreshKeyboardState != 2) {
        return offset;
    }
    if (self.tracking || self.decelerating) {
        return offset;
    }
    if (!self.window) {
        return offset;
    }
    if (!WCLiquidGlassChatRefreshIsChatContentTable(self)) {
        return offset;
    }
    WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(self, NO);
    if (!baseline.hasTrackedKeyboardOffset) {
        return offset;
    }
    CGPoint target = baseline.trackedKeyboardOffset;
    CGFloat maxOffsetY = self.contentSize.height +
        self.adjustedContentInset.bottom - self.bounds.size.height;
    CGFloat minOffsetY = -self.adjustedContentInset.top;
    target.y = MIN(MAX(target.y, minOffsetY), MAX(maxOffsetY, minOffsetY));
    CGFloat shortfall = target.y - offset.y;
    if (shortfall < WCLiquidGlassChatRefreshKeyboardCorruptMinShortfall ||
        shortfall > WCLiquidGlassChatRefreshKeyboardCorruptMaxShortfall) {
        return offset;
    }
    return target;
}

static void WCLiquidGlassChatRefreshSetContentOffset(UITableView *self, SEL selector, CGPoint offset) {
    CGPoint applied = WCLiquidGlassChatRefreshInterceptKeyboardOffset(self, offset);
    WCLiquidGlassChatRefreshTrackKeyboardOffset(self, offset);
    if (WCLiquidGlassOriginalRefreshSetContentOffset) {
        WCLiquidGlassOriginalRefreshSetContentOffset(self, selector, applied);
    }
}

static void WCLiquidGlassChatRefreshSetContentOffsetAnimated(UITableView *self,
                                                             SEL selector,
                                                             CGPoint offset,
                                                             BOOL animated) {
    CGPoint applied = WCLiquidGlassChatRefreshInterceptKeyboardOffset(self, offset);
    WCLiquidGlassChatRefreshTrackKeyboardOffset(self, offset);
    if (WCLiquidGlassOriginalRefreshSetContentOffsetAnimated) {
        WCLiquidGlassOriginalRefreshSetContentOffsetAnimated(self, selector, applied, animated);
    }
}

static void WCLiquidGlassChatRefreshTableSetFrame(UITableView *self, SEL selector, CGRect frame) {
    BOOL watched = WCLiquidGlassChatRefreshIsChatContentTable(self);
    CGRect applied = frame;
    BOOL restoredBaseline = NO;
    CGFloat overflow = 0.0;
    UIWindow *window = watched ? self.window : nil;
    UIView *superview = watched ? self.superview : nil;
    if (watched && window && superview) {
        CGSize windowSize = window.bounds.size;
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(self, NO);
        BOOL sameWindow = baseline.hasFrame && CGSizeEqualToSize(baseline.windowSize, windowSize);
        if (WCLiquidGlassChatRepair.foreground &&
            WCLiquidGlassChatRefreshCorruptionWindowActive &&
            sameWindow &&
            !WCLiquidGlassChatRefreshFrameCloseToBaseline(frame, baseline.frame)) {
            applied = baseline.frame;
            restoredBaseline = YES;
        } else if (WCLiquidGlassChatRepair.foreground && !WCLiquidGlassChatRefreshCorruptionWindowActive) {
            CGRect proposedInWindow = [superview convertRect:frame toView:nil];
            overflow = CGRectGetMaxY(proposedInWindow) - windowSize.height;
            if (overflow > 2.0) {
                applied.size.height = MAX(0.0, applied.size.height - overflow);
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
}

static void WCLiquidGlassChatRefreshCollectMessageTables(UIView *view,
                                                         NSUInteger depth,
                                                         NSMutableArray<UITableView *> *results);

static void WCLiquidGlassChatRefreshClearTrackedKeyboardOffsets(UIView *rootView) {
    if (!rootView) {
        return;
    }
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    WCLiquidGlassChatRefreshCollectMessageTables(rootView, 0, tables);
    for (UITableView *tableView in tables) {
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(tableView, NO);
        if (baseline.hasTrackedKeyboardOffset) {
            baseline.hasTrackedKeyboardOffset = NO;
        }
    }
}

static void WCLiquidGlassChatRefreshClearTrackedKeyboardOffsetsForController(id controller) {
    UIView *rootView = [controller respondsToSelector:@selector(view)]
        ? ((id (*)(id, SEL))objc_msgSend)(controller, @selector(view))
        : nil;
    WCLiquidGlassChatRefreshClearTrackedKeyboardOffsets(rootView);
}

static void WCLiquidGlassChatRefreshViewWillDisappear(id self, SEL selector, BOOL animated) {
    WCLiquidGlassChatRefreshClearTrackedKeyboardOffsetsForController(self);
    if (WCLiquidGlassOriginalRefreshViewWillDisappear) {
        WCLiquidGlassOriginalRefreshViewWillDisappear(self, selector, animated);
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



static void WCLiquidGlassChatRefreshCaptureChatOffsets(void) {
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    WCLiquidGlassChatRefreshCollectAllChatTables(tables);
    for (UITableView *tableView in tables) {
        WCLiquidGlassChatRefreshBaseline *baseline = WCLiquidGlassChatRefreshBaselineForTable(tableView, YES);
        baseline.savedOffset = tableView.contentOffset;
        baseline.hasSavedOffset = YES;
    }
}

static void WCLiquidGlassChatRefreshRepairForegroundChat(void) {
    NSMutableArray<UITableView *> *tables = [NSMutableArray array];
    WCLiquidGlassChatRefreshCollectAllChatTables(tables);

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
            if (overflow > 2.0) {
                CGRect correctedFrame = tableView.frame;
                correctedFrame.size.height = MAX(0.0, correctedFrame.size.height - overflow);
                tableView.frame = correctedFrame;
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
                [tableView setContentOffset:target animated:NO];
            }
        }
    }
}

static BOOL WCLiquidGlassChatRefreshKeyboardEndFrameVisible(CGRect endFrame) {
    CGFloat screenHeight = UIScreen.mainScreen.bounds.size.height;
    return endFrame.size.height > 1.0 && endFrame.origin.y < screenHeight - 1.0;
}

static void WCLiquidGlassChatRefreshSetKeyboardState(NSInteger state) {
    if (WCLiquidGlassChatRefreshKeyboardState == state) {
        return;
    }
    WCLiquidGlassChatRefreshKeyboardState = state;
    WCLiquidGlassChatRefreshKeyboardGeneration += 1;
}

static void WCLiquidGlassChatRefreshScheduleKeyboardHiddenReset(NSTimeInterval delay) {
    NSUInteger generation = WCLiquidGlassChatRefreshKeyboardGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(),
                   ^{
        if (generation == WCLiquidGlassChatRefreshKeyboardGeneration &&
            WCLiquidGlassChatRefreshKeyboardState == 2) {
            WCLiquidGlassChatRefreshSetKeyboardState(0);
        }
    });
}

static void WCLiquidGlassChatRefreshRegisterLifecycleObservers(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (WCLiquidGlassChatRepair.keyboard) {
            [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillChangeFrameNotification
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *notification) {
                NSValue *frameValue = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
                CGRect endFrame = [frameValue isKindOfClass:NSValue.class] ? frameValue.CGRectValue : CGRectZero;
                NSNumber *duration = notification.userInfo[UIKeyboardAnimationDurationUserInfoKey];
                BOOL keyboardVisible = WCLiquidGlassChatRefreshKeyboardEndFrameVisible(endFrame);
                WCLiquidGlassChatRefreshSetKeyboardState(keyboardVisible ? 1 : 2);
                if (!keyboardVisible) {
                    WCLiquidGlassChatRefreshScheduleKeyboardHiddenReset(
                        duration.doubleValue + WCLiquidGlassChatRefreshKeyboardDismissalSettleDelay);
                }
            }];
            [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(__unused NSNotification *notification) {
                WCLiquidGlassChatRefreshSetKeyboardState(1);
            }];
            [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(__unused NSNotification *notification) {
                WCLiquidGlassChatRefreshSetKeyboardState(2);
            }];
            [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidHideNotification
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(__unused NSNotification *notification) {
                WCLiquidGlassChatRefreshScheduleKeyboardHiddenReset(
                    WCLiquidGlassChatRefreshKeyboardDismissalSettleDelay);
            }];
        }
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            WCLiquidGlassChatRefreshCorruptionWindowActive = YES;
            WCLiquidGlassChatRefreshCorruptionGeneration += 1;
            if (WCLiquidGlassChatRepair.foreground) {
                WCLiquidGlassChatRefreshCaptureChatOffsets();
            }
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            if (WCLiquidGlassChatRepair.foreground) {
                WCLiquidGlassChatRefreshRepairForegroundChat();
            }
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *notification) {
            if (WCLiquidGlassChatRepair.foreground) {
                WCLiquidGlassChatRefreshRepairForegroundChat();
            }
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
    static dispatch_once_t policyToken;
    dispatch_once(&policyToken, ^{
        WCLiquidGlassChatRepair = WCLiquidGlassChatRepairPolicyMake(
            WCLiquidGlassPreferences.chatForegroundRepairEnabled,
            WCLiquidGlassPreferences.chatKeyboardRepairEnabled);
    });
    if (!WCLiquidGlassChatRepair.observeGeometry) {
        return;
    }
    WCLiquidGlassChatRefreshRegisterLifecycleObservers();
    if (WCLiquidGlassChatRefreshHooksInstalled) {
        return;
    }

    Class chatControllerClass = NSClassFromString(@"BaseMsgContentViewController");
    Method setContentInsetMethod = class_getInstanceMethod(UITableView.class, @selector(setContentInset:));
    Method setContentOffsetMethod = class_getInstanceMethod(UITableView.class, @selector(setContentOffset:));
    Method setContentOffsetAnimatedMethod = class_getInstanceMethod(UITableView.class, @selector(setContentOffset:animated:));
    Method tableSetFrameMethod = class_getInstanceMethod(UITableView.class, @selector(setFrame:));
    Method viewWillDisappearMethod = chatControllerClass
        ? class_getInstanceMethod(chatControllerClass, @selector(viewWillDisappear:))
        : NULL;
    if (chatControllerClass == Nil ||
        tableSetFrameMethod == NULL ||
        (WCLiquidGlassChatRepair.keyboard &&
         (setContentInsetMethod == NULL ||
          setContentOffsetMethod == NULL ||
          setContentOffsetAnimatedMethod == NULL ||
          viewWillDisappearMethod == NULL))) {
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

    if (WCLiquidGlassChatRepair.keyboard) {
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
    }
    MSHookMessageEx(UITableView.class,
                    @selector(setFrame:),
                    (IMP)&WCLiquidGlassChatRefreshTableSetFrame,
                    (IMP *)&WCLiquidGlassOriginalRefreshTableSetFrame);
    if (WCLiquidGlassChatRepair.keyboard) {
        MSHookMessageEx(chatControllerClass,
                        @selector(viewWillDisappear:),
                        (IMP)&WCLiquidGlassChatRefreshViewWillDisappear,
                        (IMP *)&WCLiquidGlassOriginalRefreshViewWillDisappear);
    }

    WCLiquidGlassChatRefreshHooksInstalled =
        WCLiquidGlassOriginalRefreshTableSetFrame != NULL &&
        (!WCLiquidGlassChatRepair.keyboard ||
         (WCLiquidGlassOriginalRefreshSetContentInset != NULL &&
          WCLiquidGlassOriginalRefreshSetContentOffset != NULL &&
          WCLiquidGlassOriginalRefreshSetContentOffsetAnimated != NULL &&
          WCLiquidGlassOriginalRefreshViewWillDisappear != NULL));
    [WCLiquidGlassCrashLogger.sharedLogger recordEvent:
        WCLiquidGlassChatRefreshHooksInstalled
            ? @"ChatRefresh repair hooks installed"
            : @"ChatRefresh repair hooks failed"];
}
