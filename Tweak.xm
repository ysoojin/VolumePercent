#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>

static char VPLabelKey;
static char VPValueKey;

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
        label.backgroundColor = [UIColor colorWithWhite:1 alpha:0.85];
        label.layer.cornerRadius = 7;
        label.clipsToBounds = YES;
        objc_setAssociatedObject(controller, &VPLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    label.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
    // Anchor to the center of the vertical HUD, using its window to avoid clipping.
    UIWindow *window = host.window;
    if (!window) return;
    CGRect hud = [host convertRect:host.bounds toView:window];
    CGRect visible = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
    CGFloat width = MIN(44.0, CGRectGetWidth(hud)), height = 18.0;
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

%ctor {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 17) return;
    NSLog(@"[VolumePercent] beta5 loaded");
    dispatch_async(dispatch_get_main_queue(), ^{
        VPInstall();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ VPInstall(); });
    });
}
