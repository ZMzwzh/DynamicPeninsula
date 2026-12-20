#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <notify.h>

static NSString *const kDPDomain = @"com.qwenwork.dynamicpeninsula";
static NSString *const kDPNotify = @"com.qwenwork.dynamicpeninsula.prefschanged";
static NSString *const kDPPlistPath = @"/var/mobile/Library/Preferences/com.qwenwork.dynamicpeninsula.plist";

// 待应用的修改（点「应用」后一次性写入全局偏好文件并通知 SpringBoard）
static NSMutableDictionary *gValues = nil;
static NSDictionary *gDisk = nil;
static BOOL gDirty = NO;
static UILabel *gStatusLabel = nil;
static UIButton *gApplyButton = nil;
static UIBarButtonItem *gApplyItem = nil;
static UISlider *gLengthSlider = nil;
static UISlider *gHeightSlider = nil;

static void dpRefreshApplyUI(void);

static id dpDiskValue(NSString *key) {
    id v = gValues[key];
    if (v) return v;
    v = gDisk[key];
    if (v) return v;
    return (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kDPDomain);
}
static BOOL dpBool(NSString *key, BOOL def) {
    id v = dpDiskValue(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : def;
}
static double dpDouble(NSString *key, double def) {
    id v = dpDiskValue(key);
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : def;
}
static NSString *dpString(NSString *key, NSString *def) {
    id v = dpDiskValue(key);
    return [v isKindOfClass:[NSString class]] ? v : def;
}
static BOOL dpHasStoredValue(NSString *key) {
    if (gValues[key]) return YES;
    if (gDisk[key]) return YES;
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kDPDomain);
    return v != nil;
}

static void dpSetPref(NSString *key, id value) {
    if (!gValues) gValues = [NSMutableDictionary dictionary];
    gValues[key] = value;
    gDirty = YES;
    dpRefreshApplyUI();
}

static CGFloat dpEffectiveIdleWidth(void) {
    id v = dpDiskValue(@"islandLength");
    if (v && [v respondsToSelector:@selector(doubleValue)]) return (CGFloat)[v doubleValue];
    NSString *st = dpString(@"idleStyle", @"notch13");
    if ([st isEqualToString:@"capsule"]) {
        id cw = dpDiskValue(@"compactWidth");
        if (cw && [cw respondsToSelector:@selector(doubleValue)]) return (CGFloat)[cw doubleValue];
        return 126.0;
    }
    if ([st isEqualToString:@"notch12"]) return 204.0;
    return 162.0;
}

static CGFloat dpEffectiveIdleHeight(void) {
    id v = dpDiskValue(@"islandHeight");
    if (v && [v respondsToSelector:@selector(doubleValue)]) return (CGFloat)[v doubleValue];
    NSString *st = dpString(@"idleStyle", @"notch13");
    if ([st isEqualToString:@"notch12"]) return 33.0;
    if ([st isEqualToString:@"capsule"]) return 34.0;
    return 32.0;
}

static void dpReloadDisk(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kDPPlistPath];
    gDisk = [d isKindOfClass:[NSDictionary class]] ? [d copy] : @{};
}

// 写入 /var/mobile/Library/Preferences（tweak 直接读这个文件），再发 Darwin 通知让 SpringBoard 立即重载
static BOOL dpApplyPrefs(void) {
    if (!gValues) gValues = [NSMutableDictionary dictionary];
    dpReloadDisk();
    NSMutableDictionary *disk = [NSMutableDictionary dictionaryWithDictionary:(gDisk ?: @{})];
    [disk addEntriesFromDictionary:gValues];
    BOOL ok = [disk writeToFile:kDPPlistPath atomically:YES];
    if (ok) {
        [[NSFileManager defaultManager] setAttributes:@{ NSFilePosixPermissions: @(0644) } ofItemAtPath:kDPPlistPath error:nil];
    }
    // 同时同步到 CFPreferences 域（兼容仍用偏好域读取的旧逻辑/设置面板）
    for (NSString *k in gValues) {
        CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)gValues[k], (__bridge CFStringRef)kDPDomain);
    }
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDPDomain);
    if (ok) {
        gDisk = [disk copy];
        [gValues removeAllObjects];
        gDirty = NO;
    }
    dpRefreshApplyUI();
    // Darwin 通知：插件的 notify_register_dispatch 与 CFNotificationCenter 观察者都会收到
    notify_post(kDPNotify.UTF8String);
    notify_post(kDPNotify.UTF8String);
    return ok;
}

static void dpRefreshApplyUI(void) {
    gApplyButton.enabled = YES;
    gApplyButton.alpha = 1.0;
    if (gDirty) {
        gApplyButton.backgroundColor = [UIColor colorWithRed:1.00 green:0.58 blue:0.00 alpha:1.0];
        [gApplyButton setTitle:@"应用修改（有未应用的更改）" forState:UIControlStateNormal];
        gStatusLabel.text = @"有未应用的修改，点上方按钮立即生效";
        gStatusLabel.textColor = [UIColor colorWithRed:0.80 green:0.45 blue:0.00 alpha:1.0];
        gApplyItem.title = @"应用 ●";
    } else {
        gApplyButton.backgroundColor = [UIColor colorWithRed:0.00 green:0.48 blue:1.00 alpha:1.0];
        [gApplyButton setTitle:@"应用设置" forState:UIControlStateNormal];
        gStatusLabel.text = @"所有修改已应用，灵动半岛即时生效";
        gStatusLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
        gApplyItem.title = @"应用";
    }
}

static UIColor *dpCardColor(void) { return [UIColor whiteColor]; }
static UIColor *dpBgColor(void) { return [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1.0]; }

@interface DPSettingsViewController : UIViewController
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, assign) CGFloat y;
@property (nonatomic, assign) CGFloat rowY;
- (void)applyTapped;
@end

@implementation DPSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    dpReloadDisk();
    self.title = @"灵动半岛";
    self.view.backgroundColor = dpBgColor();

    gApplyItem = [[UIBarButtonItem alloc] initWithTitle:@"应用" style:UIBarButtonItemStyleDone target:self action:@selector(applyTapped)];
    gApplyItem.tintColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    self.navigationItem.rightBarButtonItem = gApplyItem;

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
    sub.text = @"DynamicPeninsula 设置 · 调好后点右上角「应用」或页面底部「应用设置」立即生效";
    [self.scroll addSubview:sub];
    self.y += 52.0;

    [self buildAppearance];
    [self buildContent];
    [self buildExtras];
    [self buildApply];
    [self buildFooter];

    self.scroll.contentSize = CGSizeMake(w, self.y + 30.0);
    dpRefreshApplyUI();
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

- (UISlider *)addSliderRow:(NSString *)title key:(NSString *)key def:(double)def min:(double)mn max:(double)mx integer:(BOOL)integer {
    CGFloat h = 66.0;
    CGFloat w = self.card.bounds.size.width;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16.0, self.rowY + 9.0, w - 32.0, 20.0)];
    l.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    l.text = title;
    [self.card addSubview:l];

    double v = dpDouble(key, def);
    if (v < mn) v = mn;
    if (v > mx) v = mx;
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
    return sl;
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
        sl.value = rounded;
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
        if ([key isEqualToString:@"idleStyle"]) {
            [self refreshStyleDependentSliders];
        }
    }
}

// 用户还没手动改过长度/厚度时，切换刘海样式后滑块数值跟随新样式默认值
- (void)refreshStyleDependentSliders {
    if (gLengthSlider && !dpHasStoredValue(@"islandLength")) {
        float v = (float)dpEffectiveIdleWidth();
        gLengthSlider.value = v;
        UILabel *val = objc_getAssociatedObject(gLengthSlider, "dpValLabel");
        val.text = [NSString stringWithFormat:@"%d", (int)roundf(v)];
    }
    if (gHeightSlider && !dpHasStoredValue(@"islandHeight")) {
        float v = (float)dpEffectiveIdleHeight();
        gHeightSlider.value = v;
        UILabel *val = objc_getAssociatedObject(gHeightSlider, "dpValLabel");
        val.text = [NSString stringWithFormat:@"%d", (int)roundf(v)];
    }
}

- (void)buildAppearance {
    [self addSectionTitle:@"外观与尺寸"];
    [self beginCard];
    [self addSwitchRow:@"启用灵动半岛" key:@"enabled" def:YES];
    [self addSegmentedRow:@"平时刘海样式" items:@[@"小刘海13", @"宽刘海12", @"悬浮胶囊", @"无"] values:@[@"notch13", @"notch12", @"capsule", @"none"] key:@"idleStyle" def:@"notch13"];

    // 记录滑块引用，便于切换样式时刷新默认值
    gLengthSlider = [self addSliderRow:@"半岛长度（宽度，可左右拉伸）" key:@"islandLength" def:dpEffectiveIdleWidth() min:120 max:320 integer:YES];
    gHeightSlider = [self addSliderRow:@"半岛厚度（高度，可上下变厚）" key:@"islandHeight" def:dpEffectiveIdleHeight() min:24 max:48 integer:YES];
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
    [self addSwitchRow:@"手电筒上岛（半岛伸长，拖动调亮度）" key:@"flashlight" def:YES];
    [self addSwitchRow:@"静音拨片提示（铃铛 + 震动）" key:@"ringer" def:YES];
    [self addSwitchRow:@"音量条替换为 iOS 16 竖向样式" key:@"volumeHUD" def:YES];
    [self addSwitchRow:@"Siri 跑马灯边缘光效" key:@"siri" def:YES];
    [self endCard];
}

- (void)buildApply {
    [self addSectionTitle:@"应用"];
    [self beginCard];
    CGFloat w = self.card.bounds.size.width;
    gApplyButton = [UIButton buttonWithType:UIButtonTypeCustom];
    gApplyButton.frame = CGRectMake(16.0, 16.0, w - 32.0, 50.0);
    gApplyButton.layer.cornerRadius = 12.0;
    gApplyButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    [gApplyButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [gApplyButton addTarget:self action:@selector(applyTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:gApplyButton];

    gStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 74.0, w - 32.0, 18.0)];
    gStatusLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    gStatusLabel.textAlignment = NSTextAlignmentCenter;
    [self.card addSubview:gStatusLabel];

    self.rowY = 106.0;
    [self endCard];
}

- (void)applyTapped {
    BOOL ok = dpApplyPrefs();
    [self showToast:(ok ? @"已应用 · 灵动半岛立即生效" : @"写入失败：无法保存到系统偏好目录")];
}

- (void)showToast:(NSString *)text {
    UIWindow *win = self.view.window;
    if (!win) return;
    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectZero];
    toast.text = text;
    toast.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    toast.textColor = [UIColor whiteColor];
    toast.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.numberOfLines = 1;
    toast.layer.cornerRadius = 18.0;
    toast.clipsToBounds = YES;
    CGSize sz = [text sizeWithAttributes:@{ NSFontAttributeName: toast.font }];
    CGFloat tw = MIN(win.bounds.size.width - 40.0, sz.width + 44.0);
    toast.frame = CGRectMake((win.bounds.size.width - tw) / 2.0, win.bounds.size.height - 140.0, tw, 36.0);
    toast.alpha = 0.0;
    toast.tag = 91827;
    [[win viewWithTag:91827] removeFromSuperview];
    [win addSubview:toast];
    [UIView animateWithDuration:0.18 animations:^{
        toast.alpha = 1.0;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.35 delay:1.25 options:0 animations:^{
            toast.alpha = 0.0;
        } completion:^(BOOL finished2) {
            [toast removeFromSuperview];
        }];
    }];
}

- (void)buildFooter {
    CGFloat w = self.scroll.bounds.size.width;
    if (w < 100.0) w = 375.0;
    UILabel *f = [[UILabel alloc] initWithFrame:CGRectMake(28.0, self.y, w - 56.0, 190.0)];
    f.numberOfLines = 0;
    f.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    f.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    f.text = @"手势：轻点活动直接展开（录屏中=停止录制）；轻点空闲刘海小幅弹一下；有活动时长按展开详情（空闲长按只轻微回弹，不再弹出计时面板）；上滑收起；侧滑隐藏 / 右向左恢复；外向滑拆出多任务圆点（最多 3 活动），拖圆点回胶囊收回。\n\n手电筒打开时半岛会自动向下伸长，在面板上左右/上下拖动即可无级调节亮度，关闭手电筒自动收回。插上电源时刘海短暂显示充电提示约 4 秒后自动收回待机，不常驻。\n\n锁屏时刘海左侧显示完整小锁，解锁后播放开锁动画并回到待机。\n\n注意：本页修改后需要点「应用」或「应用设置」才会写入；应用会自动保存到 /var/mobile/Library/Preferences 并通知桌面立即重载，无需注销。";
    f.textAlignment = NSTextAlignmentLeft;
    [self.scroll addSubview:f];
    self.y += 200.0;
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
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dpEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    return YES;
}
- (void)dpEnterBackground {
    // 离开 App 时若还有未应用的修改，自动应用一次，避免忘记点「应用」
    if (gDirty) dpApplyPrefs();
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([DPAppDelegate class]));
    }
}
