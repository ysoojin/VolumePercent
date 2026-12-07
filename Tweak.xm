#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>

static char VPLabelKey;
static char VPValueKey;

// Find the actual visible vertical pill, not the controller's full-screen view.
static void VPFindBar(UIView *view, UIWindow *window, UIView **best, CGFloat *bestScore) {
    if (view.hidden || view.alpha < 0.05 || [view isKindOfClass:UILabel.class]) return;
    CGRect r = [view convertRect:view.bounds toView:window];
    CGFloat w = CGRectGetWidth(r), h = CGRectGetHeight(r);
    if (w >= 18 && w <= 100 && h >= 65 && h >= w * 1.65 &&
        CGRectIntersectsRect(r, window.bounds) &&
        CGRectGetMidX(r) < CGRectGetMidX(window.bounds)) {
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        CGFloat score = h;
        if ([name containsString:@"volume"]) score += 200;
        if ([name containsString:@"slider"] || [name containsString:@"track"]) score += 100;
        if (view.layer.cornerRadius >= w * 0.2) score += 80;
        if ([name containsString:@"fill"]) score -= 150;
        if (score > *bestScore) { *bestScore = score; *best = view; }
    }
    for (UIView *child in view.subviews) VPFindBar(child, window, best, bestScore);
}

static void VPRefresh(UIViewController *controller) {
    if (!controller.isViewLoaded) return;
    UIView *host = controller.view;
    if (CGRectIsEmpty(host.bounds)) return;
    NSNumber *actual = objc_getAssociatedObject(controller, &VPValueKey);
    float volume = actual ? actual.floatValue : [AVAudioSession sharedInstance].outputVolume;
    if (!isfinite(volume)) return;
    NSInteger percent = lroundf(fminf(1.f, fmaxf(0.f, volume)) * 100.f);
    UILabel *label = objc_getAssociatedObject(controller, &VPLabelKey);
    if (!label) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.userInteractionEnabled = NO;
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
        label.textColor = UIColor.blackColor;
        label.backgroundColor = UIColor.clearColor;
        label.layer.cornerRadius = 0;
        label.clipsToBounds = YES;
        objc_setAssociatedObject(controller, &VPLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    label.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
    // Anchor to the center of the vertical HUD, using its window to avoid clipping.
    UIWindow *window = host.window;
    if (!window) return;
    UIView *bar = nil;
    CGFloat score = -CGFLOAT_MAX;
    VPFindBar(host, window, &bar, &score);
    if (!bar) {
        [label removeFromSuperview];
        return;
    }
    CGRect hud = [bar convertRect:bar.bounds toView:window];
    CGRect visible = window.bounds;
    CGFloat width = MIN(44.0, CGRectGetWidth(hud) - 2.0), height = 18.0;
    if (width <= 0) return;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.65;
    if (CGRectGetWidth(visible) < width || CGRectGetHeight(visible) < height) return;
    CGFloat x = CGRectGetMidX(hud) - width / 2.0;
    // The HUD can be flush with the screen edge; keep the text on-screen.
    x = MAX(CGRectGetMinX(visible), MIN(x, CGRectGetMaxX(visible) - width));
    CGFloat y = CGRectGetMidY(hud) - height / 2.0;
    y = MAX(CGRectGetMinY(visible), MIN(y, CGRectGetMaxY(visible) - height));
    label.frame = CGRectMake(x, y, width, height);
    if (label.superview != window) [window addSubview:label];
    [window bringSubviewToFront:label];
    label.hidden = NO;
    label.alpha = 1.0;
}

%group VolumeHUD
%hook SBElasticVolumeViewController
- (void)viewDidLayoutSubviews {
    %orig;
    VPRefresh((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    VPRefresh((UIViewController *)self);
}
- (void)viewWillDisappear:(BOOL)animated {
    UILabel *label = objc_getAssociatedObject(self, &VPLabelKey);
    [label removeFromSuperview];
    %orig;
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    UILabel *label = objc_getAssociatedObject(self, &VPLabelKey);
    [label removeFromSuperview];
}
%end
%end

%group VolumeUpdates
%hook SBElasticVolumeViewController
- (void)updateValue:(float)value {
    %orig;
    objc_setAssociatedObject(self, &VPValueKey, @(value), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    VPRefresh((UIViewController *)self);
}
%end
%end

%group DoubleUpdates
%hook SBElasticVolumeViewController
- (void)updateValue:(double)value {
    %orig;
    objc_setAssociatedObject(self, &VPValueKey, @(value), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    VPRefresh((UIViewController *)self);
}
%end
%end

static void VPInstall(void) {
    static BOOL installed = NO;
    if (installed) return;
    Class cls = NSClassFromString(@"SBElasticVolumeViewController");
    if (!cls || ![cls isSubclassOfClass:UIViewController.class]) {
        NSLog(@"[VolumePercent] HUD class unavailable");
        return;
    }
    installed = YES;
    %init(VolumeHUD);
    Method method = class_getInstanceMethod(cls, @selector(updateValue:));
    if (method && method_getNumberOfArguments(method) == 3) {
        char arg[16] = {0}, ret[16] = {0};
        method_getArgumentType(method, 2, arg, sizeof(arg));
        method_getReturnType(method, ret, sizeof(ret));
        NSLog(@"[VolumePercent] updateValue type %s -> %s", arg, ret);
        if (arg[0] == 'f' && ret[0] == 'v') { %init(VolumeUpdates); }
        else if (arg[0] == 'd' && ret[0] == 'v') { %init(DoubleUpdates); }
    }
    NSLog(@"[VolumePercent] HUD hooks installed");
}


#import <stdlib.h>

#import <string.h>

// Trace native calls without changing volume behavior.
static void VPTrace(NSString *name, double value) {
    static NSUInteger count = 0;
    @synchronized ([NSProcessInfo processInfo]) {
        if (count++ >= 500) return;
        NSString *path = @"/var/mobile/Media/VolumePercent-trace.txt";
        NSString *line = [NSString stringWithFormat:@"%@ %@ %.6f media=%.6f\n", [NSDate date], name, value, [AVAudioSession sharedInstance].outputVolume];
        NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
        if (file) {
            [file seekToEndOfFile];
            [file writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [file closeFile];
        }
    }
}

static BOOL VPTraceMatch(NSString *cls, NSString *sel, const char *args, char ret) {
    Method m = class_getInstanceMethod(NSClassFromString(cls), NSSelectorFromString(sel));
    if (!m || method_getNumberOfArguments(m) != 2 + strlen(args)) return NO;
    char buf[32] = {0};
    method_getReturnType(m, buf, sizeof(buf));
    if (buf[0] != ret) return NO;
    for (unsigned i = 0; i < strlen(args); i++) {
        method_getArgumentType(m, i+2, buf, sizeof(buf));
        if (buf[0] != args[i]) return NO;
    }
    return YES;
}

%group Trace0
%hook SBVolumeControl
- (void)changeVolumeByDelta:(float)value {
    VPTrace(@"SBVolumeControl changeVolumeByDelta:", value);
    %orig;
}
%end
%end

%group Trace1
%hook MRUHardwareVolumeDataSource
- (void)changeVolumeBy:(double)value {
    VPTrace(@"MRUHardwareVolumeDataSource changeVolumeBy:", value);
    %orig;
}
%end
%end

%group Trace2
%hook MPVolumeHardwareButtonController
- (void)_changeVolumeBy:(double)value {
    VPTrace(@"MPVolumeHardwareButtonController _changeVolumeBy:", value);
    %orig;
}
%end
%end

%group Trace3
%hook SBVolumeControl
- (void)increaseVolume {
    VPTrace(@"SBVolumeControl increaseVolume", 0);
    %orig;
}
%end
%end

%group Trace4
%hook SBVolumeControl
- (void)decreaseVolume {
    VPTrace(@"SBVolumeControl decreaseVolume", 0);
    %orig;
}
%end
%end

%group Trace5
%hook MRUHardwareVolumeDataSource
- (void)increaseVolume {
    VPTrace(@"MRUHardwareVolumeDataSource increaseVolume", 0);
    %orig;
}
%end
%end

%group Trace6
%hook MRUHardwareVolumeDataSource
- (void)decreaseVolume {
    VPTrace(@"MRUHardwareVolumeDataSource decreaseVolume", 0);
    %orig;
}
%end
%end

%group Trace7
%hook MPVolumeHardwareButtonController
- (void)increaseVolume {
    VPTrace(@"MPVolumeHardwareButtonController increaseVolume", 0);
    %orig;
}
%end
%end

%group Trace8
%hook MPVolumeHardwareButtonController
- (void)decreaseVolume {
    VPTrace(@"MPVolumeHardwareButtonController decreaseVolume", 0);
    %orig;
}
%end
%end

%group Trace9
%hook MPVolumeController
- (void)adjustVolumeValue:(float)value {
    VPTrace(@"MPVolumeController adjustVolumeValue:", value);
    %orig;
}
%end
%end

%group Trace10
%hook MPVolumeControllerSystemDataSource
- (void)adjustVolumeValue:(float)value {
    VPTrace(@"MPVolumeControllerSystemDataSource adjustVolumeValue:", value);
    %orig;
}
%end
%end

%group Trace11
%hook SBVolumeControl
- (void)setActiveCategoryVolume:(float)value {
    VPTrace(@"SBVolumeControl setActiveCategoryVolume:", value);
    %orig;
}
%end
%end

%group Trace12
%hook SBVolumeControl
- (void)_presentVolumeHUDWithVolume:(float)value {
    VPTrace(@"SBVolumeControl _presentVolumeHUDWithVolume:", value);
    %orig;
}
%end
%end

%group Trace13
%hook SBVolumeHardwareButtonActions
- (void)volumeIncreasePressDownWithModifiers:(long long)value {
    VPTrace(@"SBVolumeHardwareButtonActions volumeIncreasePressDownWithModifiers:", value);
    %orig;
}
%end
%end

%group Trace14
%hook SBVolumeHardwareButtonActions
- (void)volumeDecreasePressDownWithModifiers:(long long)value {
    VPTrace(@"SBVolumeHardwareButtonActions volumeDecreasePressDownWithModifiers:", value);
    %orig;
}
%end
%end

%group Trace15
%hook MPVolumeControllerSystemDataSource
- (void)setVolume:(float)value {
    VPTrace(@"MPVolumeControllerSystemDataSource setVolume:", value);
    %orig;
}
%end
%end

%group Trace16
%hook AVSystemVolumeController
- (void)setVolume:(float)value {
    VPTrace(@"AVSystemVolumeController setVolume:", value);
    %orig;
}
%end
%end

%group Trace17
%hook SBVolumeControl
- (void)_updateEffectiveVolume:(float)value {
    VPTrace(@"SBVolumeControl _updateEffectiveVolume:", value);
    %orig;
}
%end
%end

%ctor {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 17) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        VPInstall();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            VPInstall();
            [@"VolumePercent beta12 trace\n" writeToFile:@"/var/mobile/Media/VolumePercent-trace.txt" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    if (VPTraceMatch(@"SBVolumeControl", @"changeVolumeByDelta:", "f", 'v')) { %init(Trace0); VPTrace(@"installed SBVolumeControl changeVolumeByDelta:", 0); }
    if (VPTraceMatch(@"MRUHardwareVolumeDataSource", @"changeVolumeBy:", "d", 'v')) { %init(Trace1); VPTrace(@"installed MRUHardwareVolumeDataSource changeVolumeBy:", 0); }
    if (VPTraceMatch(@"MPVolumeHardwareButtonController", @"_changeVolumeBy:", "d", 'v')) { %init(Trace2); VPTrace(@"installed MPVolumeHardwareButtonController _changeVolumeBy:", 0); }
    if (VPTraceMatch(@"SBVolumeControl", @"increaseVolume", "", 'v')) { %init(Trace3); VPTrace(@"installed SBVolumeControl increaseVolume", 0); }
    if (VPTraceMatch(@"SBVolumeControl", @"decreaseVolume", "", 'v')) { %init(Trace4); VPTrace(@"installed SBVolumeControl decreaseVolume", 0); }
    if (VPTraceMatch(@"MRUHardwareVolumeDataSource", @"increaseVolume", "", 'v')) { %init(Trace5); VPTrace(@"installed MRUHardwareVolumeDataSource increaseVolume", 0); }
    if (VPTraceMatch(@"MRUHardwareVolumeDataSource", @"decreaseVolume", "", 'v')) { %init(Trace6); VPTrace(@"installed MRUHardwareVolumeDataSource decreaseVolume", 0); }
    if (VPTraceMatch(@"MPVolumeHardwareButtonController", @"increaseVolume", "", 'v')) { %init(Trace7); VPTrace(@"installed MPVolumeHardwareButtonController increaseVolume", 0); }
    if (VPTraceMatch(@"MPVolumeHardwareButtonController", @"decreaseVolume", "", 'v')) { %init(Trace8); VPTrace(@"installed MPVolumeHardwareButtonController decreaseVolume", 0); }
    if (VPTraceMatch(@"MPVolumeController", @"adjustVolumeValue:", "f", 'v')) { %init(Trace9); VPTrace(@"installed MPVolumeController adjustVolumeValue:", 0); }
    if (VPTraceMatch(@"MPVolumeControllerSystemDataSource", @"adjustVolumeValue:", "f", 'v')) { %init(Trace10); VPTrace(@"installed MPVolumeControllerSystemDataSource adjustVolumeValue:", 0); }
    if (VPTraceMatch(@"SBVolumeControl", @"setActiveCategoryVolume:", "f", 'v')) { %init(Trace11); VPTrace(@"installed SBVolumeControl setActiveCategoryVolume:", 0); }
    if (VPTraceMatch(@"SBVolumeControl", @"_presentVolumeHUDWithVolume:", "f", 'v')) { %init(Trace12); VPTrace(@"installed SBVolumeControl _presentVolumeHUDWithVolume:", 0); }
    if (VPTraceMatch(@"SBVolumeHardwareButtonActions", @"volumeIncreasePressDownWithModifiers:", "q", 'v')) { %init(Trace13); VPTrace(@"installed SBVolumeHardwareButtonActions volumeIncreasePressDownWithModifiers:", 0); }
    if (VPTraceMatch(@"SBVolumeHardwareButtonActions", @"volumeDecreasePressDownWithModifiers:", "q", 'v')) { %init(Trace14); VPTrace(@"installed SBVolumeHardwareButtonActions volumeDecreasePressDownWithModifiers:", 0); }
    if (VPTraceMatch(@"MPVolumeControllerSystemDataSource", @"setVolume:", "f", 'v')) { %init(Trace15); VPTrace(@"installed MPVolumeControllerSystemDataSource setVolume:", 0); }
    if (VPTraceMatch(@"AVSystemVolumeController", @"setVolume:", "f", 'v')) { %init(Trace16); VPTrace(@"installed AVSystemVolumeController setVolume:", 0); }
    if (VPTraceMatch(@"SBVolumeControl", @"_updateEffectiveVolume:", "f", 'v')) { %init(Trace17); VPTrace(@"installed SBVolumeControl _updateEffectiveVolume:", 0); }
        });
    });
}
