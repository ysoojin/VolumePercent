#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>
#import <QuartzCore/QuartzCore.h>

static float VPLastEffective = NAN;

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
    float volume = isfinite(VPLastEffective) ? VPLastEffective : (actual ? actual.floatValue : [AVAudioSession sharedInstance].outputVolume);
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


// Use the native absolute setter for the traced hardware paths.
// Keep the native volume HUD and category handling. No audio safety overrides.
@interface SBVolumeControl : NSObject
- (float)_effectiveVolume;
- (void)setActiveCategoryVolume:(float)value;
@end

static __thread int VPDirection;
static __thread BOOL VPInsideSetter;
static int VPPendingDirection;
static CFTimeInterval VPPendingUntil;
static float VPClamp(float v) { return fminf(1.f, fmaxf(0.f, v)); }

static void VPLog(NSString *message) {
    static unsigned count = 0;
    @synchronized ([NSProcessInfo processInfo]) {
        if (count++ >= 300) return;
        NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:@"/var/mobile/Media/VolumePercent-beta15.txt"];
        if (file) {
            [file seekToEndOfFile];
            [file writeData:[[message stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
            [file closeFile];
        }
    }
}

%group VPButtons
%hook SBVolumeHardwareButtonActions
- (void)volumeIncreasePressDownWithModifiers:(long long)modifiers {
    int previous = VPDirection;
    VPDirection = VPPendingDirection = 1;
    VPPendingUntil = CACurrentMediaTime() + 1.0;
    %orig;
    VPDirection = previous;
}
- (void)volumeDecreasePressDownWithModifiers:(long long)modifiers {
    int previous = VPDirection;
    VPDirection = VPPendingDirection = -1;
    VPPendingUntil = CACurrentMediaTime() + 1.0;
    %orig;
    VPDirection = previous;
}
%end
%end

%group VPAbsolute
%hook SBVolumeControl
- (void)changeVolumeByDelta:(float)delta {
    float current = [self _effectiveVolume];
    if (isfinite(current) && fabsf(fabsf(delta) - 0.0625f) < 0.001f &&
        (VPDirection || (VPPendingDirection && CACurrentMediaTime() <= VPPendingUntil))) {
        float target = VPClamp(current + copysignf(0.05f, delta));
        VPPendingDirection = 0;
        VPInsideSetter = YES;
        VPLog([NSString stringWithFormat:@"relative %.4f target %.4f", current, target]);
        [self setActiveCategoryVolume:target];
        VPInsideSetter = NO;
    } else {
        %orig;
    }
}
- (void)setActiveCategoryVolume:(float)value {
    float current = [self _effectiveVolume];
    int direction = VPPendingDirection && CACurrentMediaTime() <= VPPendingUntil ? VPPendingDirection : 0;
    float diff = value - current;
    float target = value;
    if (!VPInsideSetter && direction && isfinite(current) && isfinite(value) &&
        diff * direction >= -0.0001f && value >= 0.f && value <= 1.f) {
        target = VPClamp(current + direction * 0.05f);
        VPPendingDirection = 0;
    }
    VPLog([NSString stringWithFormat:@"setter current %.4f input %.4f target %.4f dir %d", current, value, target, direction]);
    %orig(target);
}
- (void)_updateEffectiveVolume:(float)value {
    if (isfinite(value)) VPLastEffective = VPClamp(value);
    VPLog([NSString stringWithFormat:@"effective %.4f", value]);
    %orig;
}
- (void)_presentVolumeHUDWithVolume:(float)value {
    if (isfinite(value)) VPLastEffective = VPClamp(value);
    %orig;
}
%end
%end

static BOOL VPMethod(Class cls, SEL sel, char ret, char arg) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != (arg ? 3 : 2)) return NO;
    char buf[16] = {0};
    method_getReturnType(m, buf, sizeof(buf));
    if (buf[0] != ret) return NO;
    if (arg) {
        method_getArgumentType(m, 2, buf, sizeof(buf));
        if (buf[0] != arg) return NO;
    }
    return YES;
}
static void VPInstallSteps(void) {
    static BOOL installed = NO;
    if (installed) return;
    Class c = NSClassFromString(@"SBVolumeControl");
    Class b = NSClassFromString(@"SBVolumeHardwareButtonActions");
    if (!VPMethod(c, @selector(_effectiveVolume), 'f', 0) ||
        !VPMethod(c, @selector(changeVolumeByDelta:), 'v', 'f') ||
        !VPMethod(c, @selector(setActiveCategoryVolume:), 'v', 'f') ||
        !VPMethod(c, @selector(_updateEffectiveVolume:), 'v', 'f') ||
        !VPMethod(c, @selector(_presentVolumeHUDWithVolume:), 'v', 'f') ||
        !VPMethod(b, @selector(volumeIncreasePressDownWithModifiers:), 'v', 'q') ||
        !VPMethod(b, @selector(volumeDecreasePressDownWithModifiers:), 'v', 'q')) { VPLog(@"hook signature mismatch"); return; }
    %init(VPAbsolute);
    %init(VPButtons);
    installed = YES;
    VPLog(@"hooks installed");
}
%ctor {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 17) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [@"VolumePercent beta15\n" writeToFile:@"/var/mobile/Media/VolumePercent-beta15.txt" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        VPInstall();
        VPInstallSteps();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ VPInstall(); VPInstallSteps(); });
    });
}
