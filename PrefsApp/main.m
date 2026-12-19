#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <notify.h>

static NSString *const kDPDomain = @"com.qwenwork.dynamicpeninsula";
static NSString *const kDPNotify = @"com.qwenwork.dynamicpeninsula.prefschanged";

static id dpPrefValue(NSString *key) {
    return (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kDPDomain);
}
static BOOL dpBool(NSString *key, BOOL def) {
    id v = dpPrefValue(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : def;
}
static double dpDouble(NSString *key, double def) {
    id v = dpPrefValue(key);
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : def;
}
static NSString *dpString(NSString *key, NSString *def) {
    id v = dpPrefValue(key);
    return [v isKindOfClass:[NSString class]] ? v : def;
}
static void dpSetPref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)kDPDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDPDomain);
    notify_post(kDPNotify.UTF8String);
}

static UIColor *dpCardColor(void) { return [UIColor whiteColor]; }
static UIColor *dpBgColor(void) { return [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0]; }

@interface DPSettingsViewController : UIViewController
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, assign) CGFloat y;
@property (nonatomic, assign) CGFloat rowY;
@end

@implementation DPSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"灵动半岛";
    self.view.backgroundColor = dpBgColor();

    self.scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.scroll.alwaysBounceVertical = YES;
    [self.view addSubview:self.scroll];

    CGFloat w = self.view.bounds.size.width;
    if (w < 100.0) w = 375.0;
    self.y = 18.0;

    UILabel *head = [[UILabel alloc] initWithFrame:CGRectMake(20, self.y, w - 40, 34)];
    head.font = [UIFont systemFontOfSize:28.0 weight:UIFontWeightBold];
    head.text = @"灵动半岛";
    [self.scroll addSubview:head];
    self.y += 36.0;
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(20, self.y, w - 40, 40)];
    sub.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    sub.textColor = [UIColor colorWithWhite:0.42 alpha:1.0];
    sub.numberOfLines = 2;
    sub.text = @"DynamicPeninsula 设置 · 修改后立即生效（无需注销）";
    [self.scroll addSubview:sub];
    self.y += 52.0;

    [self buildAppearance];
    [self buildContent];
    [self buildExtras];
    [self buildFooter];

    self.scroll.contentSize = CGSizeMake(w, self.y + 30.0);
}

- (void)beginCard {
    CGFloat w = self.view.bounds.size.width;
    if (w < 100.0) w = 375.0;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, self.y, w - 32.0, 0.0)];
    card.backgroundColor = dpCardColor();
    card.layer.cornerRadius = 12.0;
    card.clipsToBounds = YES;
    [self.scroll addSubview:card];
    self.card = card;
    self.rowY = 0.0;
}

- (void)endCard {
    CGRect f = self.card.frame;
    f.size.height = self.rowY;
    self.card.frame = f;
    self.y = CGRectGetMaxY(f) + 22.0;
    self.card = nil;
    self.rowY = 0.0;
}

- (UILabel *)addSectionTitle:(NSString *)title {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(28.0, self.y, self.scroll.bounds.size.width - 56.0, 18.0)];
    l.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    l.textColor = [UIColor colorWithWhite:0.42 alpha:1.0];
    l.text = title;
    [self.scroll addSubview:l];
    self.y += 26.0;
    return l;
}

- (void)addSeparator {
    UIView *s = [[UIView alloc] initWithFrame:CGRectMake(16.0, self.rowY - 0.5, self.card.bounds.size.width - 32.0, 0.5)];
    s.backgroundColor = [UIColor colorWithRed:0.90 green:0.90 blue:0.92 alpha:1.0];
    s.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.card addSubview:s];
}

- (void)addSwitchRow:(NSString *)title key:(NSString *)key def:(BOOL)def {
    CGFloat h = 48.0, cw = 51.0, ch = 31.0;
    CGFloat w = self.card.bounds.size.width;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16.0, self.rowY + (h - 22.0) / 2.0, w - 16.0 - cw - 30.0, 22.0)];
    l.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    l.text = title;
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.8;
    [self.card addSubview:l];
    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(w - 16.0 - cw, self.rowY + (h - ch) / 2.0, cw, ch)];
    sw.on = dpBool(key, def);
    sw.onTintColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    objc_setAssociatedObject(sw, "dpKey", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    [self.card addSubview:sw];
    self.rowY += h;
    [self addSeparator];
}

- (void)addSliderRow:(NSString *)title key:(NSString *)key def:(double)def min:(double)mn max:(double)mx integer:(BOOL)integer {
    CGFloat h = 66.0;
    CGFloat w = self.card.bounds.size.width;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16.0, self.rowY + 9.0, w - 32.0, 20.0)];
    l.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    l.text = title;
    [self.card addSubview:l];

    double v = dpDouble(key, def);
    UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(16.0, self.rowY + 32.0, w - 32.0 - 54.0, 28.0)];
    sl.minimumValue = (float)mn;
    sl.maximumValue = (float)mx;
    sl.value = (float)v;
    sl.continuous = YES;
    sl.minimumTrackTintColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    objc_setAssociatedObject(sl, "dpKey", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(sl, "dpInt", @(integer), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [sl addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.card addSubview:sl];

    UILabel *val = [[UILabel alloc] initWithFrame:CGRectMake(w - 70.0, self.rowY + 32.0, 54.0, 28.0)];
    val.font = [UIFont monospacedDigitSystemFontOfSize:17.0 weight:UIFontWeightMedium];
    val.textAlignment = NSTextAlignmentRight;
    val.textColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    val.text = integer ? [NSString stringWithFormat:@"%d", (int)round(sl.value)] : [NSString stringWithFormat:@"%.1f", sl.value];
    [self.card addSubview:val];
    objc_setAssociatedObject(sl, "dpValLabel", val, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    self.rowY += h;
    [self addSeparator];
}

- (void)addSegmentedRow:(NSString *)title items:(NSArray *)items values:(NSArray *)values key:(NSString *)key def:(NSString *)def {
    CGFloat w = self.card.bounds.size.width;
    CGFloat h = 86.0;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16.0, self.rowY + 10.0, w - 32.0, 20.0)];
    l.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    l.text = title;
    [self.card addSubview:l];

    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:items];
    seg.frame = CGRectMake(16.0, self.rowY + 38.0, w - 32.0, 32.0);
    seg.tintColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    NSString *cur = dpString(key, def);
    NSUInteger idx = [values indexOfObject:cur];
    if (idx == NSNotFound) idx = 0;
    seg.selectedSegmentIndex = (NSInteger)idx;
    objc_setAssociatedObject(seg, "dpKey", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(seg, "dpValues", values, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [seg addTarget:self action:@selector(segChanged:) forControlEvents:UIControlEventValueChanged];
    [self.card addSubview:seg];

    self.rowY += h;
    [self addSeparator];
}

- (void)switchChanged:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, "dpKey");
    if (key) dpSetPref(key, @(sw.isOn));
}

- (void)sliderChanged:(UISlider *)sl {
    NSString *key = objc_getAssociatedObject(sl, "dpKey");
    BOOL integer = [objc_getAssociatedObject(sl, "dpInt") boolValue];
    UILabel *val = objc_getAssociatedObject(sl, "dpValLabel");
    if (integer) {
        float rounded = roundf(sl.value);
        val.text = [NSString stringWithFormat:@"%d", (int)rounded];
        if (key) dpSetPref(key, @((double)rounded));
    } else {
        val.text = [NSString stringWithFormat:@"%.1f", sl.value];
        if (key) dpSetPref(key, @((double)sl.value));
    }
}

- (void)segChanged:(UISegmentedControl *)seg {
    NSString *key = objc_getAssociatedObject(seg, "dpKey");
    NSArray *values = objc_getAssociatedObject(seg, "dpValues");
    NSInteger i = seg.selectedSegmentIndex;
    if (key && values && i >= 0 && i < (NSInteger)values.count) {
        dpSetPref(key, values[(NSUInteger)i]);
    }
}

- (void)buildAppearance {
    [self addSectionTitle:@"外观"];
    [self beginCard];
    [self addSwitchRow:@"启用灵动半岛" key:@"enabled" def:YES];
    [self addSegmentedRow:@"平时刘海样式" items:@[@"小刘海13", @"宽刘海12", @"悬浮胶囊", @"无"] values:@[@"notch13", @"notch12", @"capsule", @"none"] key:@"idleStyle" def:@"notch13"];
    [self addSliderRow:@"悬浮胶囊宽度（胶囊样式）" key:@"compactWidth" def:126 min:104 max:170 integer:YES];
    [self addSliderRow:@"自动收起时间（秒）" key:@"autoCollapse" def:6 min:2 max:15 integer:YES];
    [self addSegmentedRow:@"律动条渐变色" items:@[@"粉", @"橙", @"绿", @"蓝", @"紫", @"红", @"薄荷", @"白"] values:@[@"pink", @"orange", @"green", @"blue", @"purple", @"red", @"mint", @"white"] key:@"eqColor" def:@"pink"];
    [self endCard];
}

- (void)buildContent {
    [self addSectionTitle:@"上岛内容"];
    [self beginCard];
    [self addSwitchRow:@"音乐播放上岛（暂停保留）" key:@"music" def:YES];
    [self addSwitchRow:@"展开面板显示歌词（在线获取）" key:@"lyrics" def:YES];
    [self addSwitchRow:@"退出播放软件时飞入灵动岛" key:@"flyin" def:YES];
    [self addSwitchRow:@"通知消息上岛（微信/短信等）" key:@"notifications" def:YES];
    [self addSwitchRow:@"来电与通话上岛" key:@"calls" def:YES];
    [self addSwitchRow:@"低电量与充电上岛" key:@"battery" def:YES];
    [self addSwitchRow:@"计时器上岛（含系统时钟）" key:@"timer" def:YES];
    [self addSwitchRow:@"录屏上岛（点击胶囊停止录制）" key:@"recording" def:YES];
    [self endCard];
}

- (void)buildExtras {
    [self addSectionTitle:@"特色效果"];
    [self beginCard];
    [self addSwitchRow:@"手电筒上岛（拖动调亮度）" key:@"flashlight" def:YES];
    [self addSwitchRow:@"静音拨片提示（铃铛 + 震动）" key:@"ringer" def:YES];
    [self addSwitchRow:@"音量条替换为 iOS 16 竖向样式" key:@"volumeHUD" def:YES];
    [self addSwitchRow:@"Siri 跑马灯边缘光效" key:@"siri" def:YES];
    [self endCard];
}

- (void)buildFooter {
    CGFloat w = self.scroll.bounds.size.width;
    if (w < 100.0) w = 375.0;
    UILabel *f = [[UILabel alloc] initWithFrame:CGRectMake(28.0, self.y, w - 56.0, 150.0)];
    f.numberOfLines = 0;
    f.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    f.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    f.text = @"手势：轻点活动直接展开（录屏中=停止录制）；轻点空闲刘海小幅弹一下；长按展开详情（空闲长按=快速计时面板）；上滑收起；侧滑隐藏 / 右向左恢复；外向滑拆出多任务圆点（最多 3 活动），拖圆点回胶囊收回。\n\n锁屏时刘海左侧显示小锁，解锁开锁后回到待机。横屏时自动居中。本页面与「设置 → 灵动半岛」使用同一份配置（com.qwenwork.dynamicpeninsula），修改后立即同步到桌面。";
    f.textAlignment = NSTextAlignmentLeft;
    [self.scroll addSubview:f];
    self.y += 160.0;
}

@end

@interface DPAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation DPAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = dpBgColor();
    DPSettingsViewController *vc = [[DPSettingsViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.navigationBar.translucent = NO;
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([DPAppDelegate class]));
    }
}
