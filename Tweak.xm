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


%group VPDelta0f
%hook SBVolumeControl
- (float)volumeStepUp {
    float original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (float)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta0d
%hook SBVolumeControl
- (double)volumeStepUp {
    double original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (double)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta1f
%hook SBVolumeControl
- (float)volumeStepDown {
    float original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (float)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta1d
%hook SBVolumeControl
- (double)volumeStepDown {
    double original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (double)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta2f
%hook SBVolumeControl
- (float)_volumeStepUp:(BOOL)flag {
    float original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (float)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta2d
%hook SBVolumeControl
- (double)_volumeStepUp:(BOOL)flag {
    double original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (double)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta3f
%hook SBVolumeControl
- (float)_volumeStepDown:(BOOL)flag {
    float original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (float)copysign(0.05, original) : original;
}
%end
%end

%group VPDelta3d
%hook SBVolumeControl
- (double)_volumeStepDown:(BOOL)flag {
    double original = %orig;
    return isfinite(original) && fabs(original) > 0.00001 ? (double)copysign(0.05, original) : original;
}
%end
%end

static BOOL VPMatchStep(Class cls, SEL sel, char result, BOOL hasArg) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != (hasArg ? 3 : 2)) return NO;
    char type[16] = {0};
    method_getReturnType(m, type, sizeof(type));
    if (type[0] != result) return NO;
    if (hasArg) {
        method_getArgumentType(m, 2, type, sizeof(type));
        if (type[0] != 'B' && type[0] != 'c') return NO;
    }
    return YES;
}

static void VPInstallSteps(void) {
    static BOOL done[4] = {NO};
    Class cls = NSClassFromString(@"SBVolumeControl");
    if (!done[0] && VPMatchStep(cls, NSSelectorFromString(@"volumeStepUp"), 'f', NO)) {
        %init(VPDelta0f);
        done[0] = YES;
        NSLog(@"[VolumePercent] hooked volumeStepUp (f)");
    }
    if (!done[0] && VPMatchStep(cls, NSSelectorFromString(@"volumeStepUp"), 'd', NO)) {
        %init(VPDelta0d);
        done[0] = YES;
        NSLog(@"[VolumePercent] hooked volumeStepUp (d)");
    }
    if (!done[1] && VPMatchStep(cls, NSSelectorFromString(@"volumeStepDown"), 'f', NO)) {
        %init(VPDelta1f);
        done[1] = YES;
        NSLog(@"[VolumePercent] hooked volumeStepDown (f)");
    }
    if (!done[1] && VPMatchStep(cls, NSSelectorFromString(@"volumeStepDown"), 'd', NO)) {
        %init(VPDelta1d);
        done[1] = YES;
        NSLog(@"[VolumePercent] hooked volumeStepDown (d)");
    }
    if (!done[2] && VPMatchStep(cls, NSSelectorFromString(@"_volumeStepUp:"), 'f', YES)) {
        %init(VPDelta2f);
        done[2] = YES;
        NSLog(@"[VolumePercent] hooked _volumeStepUp: (f)");
    }
    if (!done[2] && VPMatchStep(cls, NSSelectorFromString(@"_volumeStepUp:"), 'd', YES)) {
        %init(VPDelta2d);
        done[2] = YES;
        NSLog(@"[VolumePercent] hooked _volumeStepUp: (d)");
    }
    if (!done[3] && VPMatchStep(cls, NSSelectorFromString(@"_volumeStepDown:"), 'f', YES)) {
        %init(VPDelta3f);
        done[3] = YES;
        NSLog(@"[VolumePercent] hooked _volumeStepDown: (f)");
    }
    if (!done[3] && VPMatchStep(cls, NSSelectorFromString(@"_volumeStepDown:"), 'd', YES)) {
        %init(VPDelta3d);
        done[3] = YES;
        NSLog(@"[VolumePercent] hooked _volumeStepDown: (d)");
    }
    NSLog(@"[VolumePercent] step hooks: %d %d %d %d", done[0], done[1], done[2], done[3]);
}

%ctor {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 17) return;
    NSLog(@"[VolumePercent] beta9 loaded");
    dispatch_async(dispatch_get_main_queue(), ^{
        VPInstall();
        VPInstallSteps();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ VPInstall(); VPInstallSteps(); });
    });
}
