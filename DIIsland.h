#import <UIKit/UIKit.h>

@interface DIIsland : NSObject
+ (instancetype)shared;
- (void)start;
- (void)handleBulletinTitle:(NSString *)title message:(NSString *)message sectionID:(NSString *)sectionID;
- (void)refreshMedia;
@end
