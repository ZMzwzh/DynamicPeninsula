#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "DIIsland.h"

static void dpForwardBulletin(id bulletin) {
    @try {
        NSString *title = nil, *message = nil, *section = nil;
        if ([bulletin respondsToSelector:@selector(title)]) title = [bulletin performSelector:@selector(title)];
        if ([bulletin respondsToSelector:@selector(message)]) message = [bulletin performSelector:@selector(message)];
        if ([bulletin respondsToSelector:@selector(sectionID)]) section = [bulletin performSelector:@selector(sectionID)];
        if (![title isKindOfClass:[NSString class]]) title = nil;
        if (![message isKindOfClass:[NSString class]]) message = nil;
        if (![section isKindOfClass:[NSString class]]) section = nil;
        [[DIIsland shared] handleBulletinTitle:title message:message sectionID:section];
    } @catch (NSException *exception) {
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
%hook SBMainWorkspace
- (void)process:(id)process stateDidChangeFromState:(id)fromState toState:(id)toState {
    %orig;
    @try {
        BOOL wasFG = dpProcessStateIsForeground(fromState);
        BOOL nowFG = dpProcessStateIsForeground(toState);
        if (wasFG && !nowFG) {
            NSString *bid = nil;
            if ([process respondsToSelector:@selector(bundleIdentifier)]) bid = [process performSelector:@selector(bundleIdentifier)];
            if (![bid isKindOfClass:[NSString class]]) bid = nil;
            if (bid.length > 0) [[DIIsland shared] handleAppDidEnterBackground:bid];
        }
    } @catch (NSException *exception) {
    }
}
%end

%hook SBBulletinBannerController
- (void)observer:(id)observer addBulletin:(id)bulletin forFeed:(unsigned long long)feed {
    %orig;
    dpForwardBulletin(bulletin);
}
- (void)observer:(id)observer addBulletin:(id)bulletin forFeed:(unsigned long long)feed playLightsAndSirens:(BOOL)playLightsAndSirens withReply:(id)reply {
    %orig;
    dpForwardBulletin(bulletin);
}
%end

// 手电筒：接管系统手电筒开关/亮度变化（锁屏按钮与控制中心都走这里）
%hook SBUIFlashlightController
- (void)turnFlashlightOn {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:YES];
}
- (void)turnFlashlightOff {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:NO];
}
- (void)_turnPowerOn {
    %orig;
    [[DIIsland shared] handleTorchPowerChanged:YES];
}
- (void)_turnPowerOff {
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
