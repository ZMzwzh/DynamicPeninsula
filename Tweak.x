#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "DIIsland.h"

// 返回 YES：灵动半岛已接管这条通知（显示为刘海下方悬浮卡片），调用方跳过系统顶部横幅
static BOOL dpForwardBulletin(id bulletin) {
    @try {
        NSString *title = nil, *message = nil, *section = nil;
        if ([bulletin respondsToSelector:@selector(title)]) title = [bulletin performSelector:@selector(title)];
        if ([bulletin respondsToSelector:@selector(message)]) message = [bulletin performSelector:@selector(message)];
        if ([bulletin respondsToSelector:@selector(sectionID)]) section = [bulletin performSelector:@selector(sectionID)];
        if (![title isKindOfClass:[NSString class]]) title = nil;
        if (![message isKindOfClass:[NSString class]]) message = nil;
        if (![section isKindOfClass:[NSString class]]) section = nil;
        return [[DIIsland shared] handleBulletinTitle:title message:message sectionID:section];
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL dpProcessStateIsForeground(id state) {
    if (!state) return NO;
    @try {
        NSString *desc = [state description];
        if ([desc isKindOfClass:[NSString class]]) {
            if ([desc rangeOfString:@"visibility: Foreground"].location != NSNotFound) return YES;
            if ([desc rangeOfString:@"visibility: Background"].location != NSNotFound) return NO;
        }
        id ts = nil;
        @try { ts = [state valueForKey:@"taskState"]; } @catch (NSException *e) { ts = nil; }
        if ([ts respondsToSelector:@selector(intValue)]) {
            return ([ts intValue] == 2);
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[DIIsland shared] start];
}
%end

// 媒体类 App 上滑退出到桌面时，触发「飞入灵动岛」过渡动画
static BOOL dpProcessStateIsTerminated(id state) {
    if (!state) return NO;
    @try {
        NSString *desc = [state description];
        if ([desc isKindOfClass:[NSString class]]) {
            NSString *d = desc.lowercaseString;
            if ([d rangeOfString:@"taskstate: terminated"].location != NSNotFound) return YES;
            if ([d rangeOfString:@"taskstate: exited"].location != NSNotFound) return YES;
            if ([d rangeOfString:@"not running"].location != NSNotFound) return YES;
            if ([d rangeOfString:@"terminated"].location != NSNotFound) return YES;
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

%hook SBMainWorkspace
- (void)process:(id)process stateDidChangeFromState:(id)fromState toState:(id)toState {
    %orig;
    @try {
        BOOL wasFG = dpProcessStateIsForeground(fromState);
        BOOL nowFG = dpProcessStateIsForeground(toState);
        NSString *bid = nil;
        if ([process respondsToSelector:@selector(bundleIdentifier)]) bid = [process performSelector:@selector(bundleIdentifier)];
        if (![bid isKindOfClass:[NSString class]]) bid = nil;
        if (bid.length > 0) {
            if (wasFG && !nowFG) {
                [[DIIsland shared] handleAppDidEnterBackground:bid];
            } else if (!wasFG && nowFG) {
                [[DIIsland shared] handleAppDidBecomeForeground:bid];
            }
            if (!nowFG && dpProcessStateIsTerminated(toState)) {
                [[DIIsland shared] handleAppTerminated:bid];
            }
        }
    } @catch (NSException *exception) {
    }
}
%end

%hook SBBulletinBannerController
- (void)observer:(id)observer addBulletin:(id)bulletin forFeed:(unsigned long long)feed {
    // 岛已接管 → 不再弹系统顶部横幅；未接管 → 保留系统横幅并把它整体下移到刘海下方
    if (dpForwardBulletin(bulletin)) return;
    %orig;
    [[DIIsland shared] repositionSystemBanners];
}
- (void)observer:(id)observer addBulletin:(id)bulletin forFeed:(unsigned long long)feed playLightsAndSirens:(BOOL)playLightsAndSirens withReply:(id)reply {
    if (dpForwardBulletin(bulletin)) return;
    %orig;
    [[DIIsland shared] repositionSystemBanners];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[DIIsland shared] repositionSystemBanners];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[DIIsland shared] repositionSystemBanners];
    });
}
%end

// 桌面「×」删除 App：由 _SBAlertController addAction: 的运行时 hook（DIIsland.m）为系统删除弹框追加「从主屏幕移除」选项

// 手电筒：iOS 12 的 SBUIFlashlightController 实际方法为 _turnPowerOn / _turnPowerOff / setLevel:
// （状态检测另有每 0.3 秒轮询 + AVCaptureDevice 兜底，不依赖 hook 是否命中）
%hook SBUIFlashlightController
- (void)_turnPowerOn {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:YES];
}
- (void)_turnPowerOff {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:NO];
}
- (void)turnFlashlightOnForReason:(id)reason {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:YES];
}
- (void)turnFlashlightOffForReason:(id)reason {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:NO];
}
- (void)setLevel:(unsigned long long)level {
    %orig;
    [[DIIsland shared] handleTorchLevelChanged:level];
}
%end

// Siri 唤出/收起：触发跑马灯边缘光效
%hook SBAssistantController
- (void)_viewDidAppearWithType:(long long)type {
    %orig;
    [[DIIsland shared] handleSiriActiveChanged:YES];
}
- (void)_viewDidDisappearWithType:(long long)type {
    %orig;
    [[DIIsland shared] handleSiriActiveChanged:NO];
}
%end

// 静音拨片：拦截系统静音 HUD，改为灵动刘海提示
%hook SBRingerHUDController
+ (void)activate:(int)mode {
    [[DIIsland shared] handleRingerHUDActivate:mode];
}
%end

// 音量：拦截系统音量 HUD，改为 iOS 16 风格竖向音量条
%hook VolumeControl
- (void)_presentVolumeHUDWithMode:(int)mode volume:(float)volume {
    if ([[DIIsland shared] volumeHUDEnabled]) {
        [[DIIsland shared] handleVolumeHUDWithMode:mode volume:volume];
    } else {
        %orig;
    }
}
- (void)_effectiveVolumeChanged:(id)changed {
    %orig;
    if ([[DIIsland shared] volumeHUDEnabled]) {
        float v = 0.0f;
        SEL volSel = sel_registerName("volume");
        id obj = (id)self;
        if ([obj respondsToSelector:volSel]) v = ((float (*)(id, SEL))objc_msgSend)(obj, volSel);
        [[DIIsland shared] updateVolumeFromSystem:v];
    }
}
- (void)hideVolumeHUDIfVisible {
    %orig;
    [[DIIsland shared] forceHideVolumeHUD];
}
%end

%ctor {
    @autoreleasepool {
        if ([[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[DIIsland shared] start];
            });
        }
    }
}
