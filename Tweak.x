#import <UIKit/UIKit.h>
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

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[DIIsland shared] start];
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

%ctor {
    @autoreleasepool {
        if ([[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[DIIsland shared] start];
            });
        }
    }
}
