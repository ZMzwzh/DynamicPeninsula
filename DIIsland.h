#import <UIKit/UIKit.h>

@interface DIIsland : NSObject
+ (instancetype)shared;
- (void)start;
- (BOOL)handleBulletinTitle:(NSString *)title message:(NSString *)message sectionID:(NSString *)sectionID;
- (void)repositionSystemBanners;
- (BOOL)interceptDeleteAlertItem:(id)item;
- (void)handleRecordingRequested;
- (void)handleRecordingStopped;
- (void)handleAppDidEnterBackground:(NSString *)bundleID;
- (void)handleAppDidBecomeForeground:(NSString *)bundleID;
- (void)handleAppTerminated:(NSString *)bundleID;
- (void)removeIconFromHomeScreenForAlert:(id)icon bundleID:(NSString *)bundleID;
- (void)decorateDeleteAlertController:(id)controller;
- (void)iconViewPressDown:(id)iconView;
- (void)iconViewPressUp:(id)iconView;
- (void)refreshMedia;
- (void)handleTorchPowerChanged:(BOOL)on;
- (void)handleTorchLevelChanged:(unsigned long long)level;
- (void)handleRingerHUDActivate:(int)mode;
- (void)handleSiriActiveChanged:(BOOL)active;
- (BOOL)volumeHUDEnabled;
- (void)handleVolumeHUDWithMode:(int)mode volume:(float)volume;
- (void)updateVolumeFromSystem:(float)volume;
- (void)forceHideVolumeHUD;
@end
