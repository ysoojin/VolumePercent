#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>

static char VPLabelKey;

static void VPRefresh(UIViewController *controller) {
    if (!controller.isViewLoaded || !controller.view.window) return;
    UIView *host = controller.view;
    if (CGRectIsEmpty(host.bounds)) return;
    float volume = [AVAudioSession sharedInstance].outputVolume;
    if (!isfinite(volume)) return;
    NSInteger percent = lroundf(fminf(1.f, fmaxf(0.f, volume)) * 100.f);
    UILabel *label = objc_getAssociatedObject(controller, &VPLabelKey);
    if (!label) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.userInteractionEnabled = NO;
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
        label.textColor = UIColor.whiteColor;
        label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
        label.layer.cornerRadius = 7;
        label.clipsToBounds = YES;
        objc_setAssociatedObject(controller, &VPLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    label.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
    CGFloat width = MIN(44, CGRectGetWidth(host.bounds));
    label.frame = CGRectMake(CGRectGetMidX(host.bounds) - width / 2, CGRectGetMinY(host.bounds) + 4, width, 18);
    if (label.superview != host) [host addSubview:label];
    [host bringSubviewToFront:label];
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
%end
%end

%group VolumeUpdates
%hook SBElasticVolumeViewController
- (void)updateValue:(float)value {
    %orig;
    VPRefresh((UIViewController *)self);
}
%end
%end

%ctor {
    if (@available(iOS 17.0, *)) {
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 17) return;
        Class cls = NSClassFromString(@"SBElasticVolumeViewController");
        if (!cls || ![cls isSubclassOfClass:UIViewController.class]) return;
        %init(VolumeHUD);
        Method method = class_getInstanceMethod(cls, @selector(updateValue:));
        if (method && method_getNumberOfArguments(method) == 3) {
            char arg[16] = {0}, ret[16] = {0};
            method_getArgumentType(method, 2, arg, sizeof(arg));
            method_getReturnType(method, ret, sizeof(ret));
            if (arg[0] == 'f' && ret[0] == 'v') { %init(VolumeUpdates); }
        }
    }
}
