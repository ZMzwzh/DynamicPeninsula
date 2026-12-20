#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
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
static UISwitch *gNotifAllSwitch = nil;
static UILabel *gPickAppsLabel = nil;

@interface DPAppPickerViewController : UITableViewController
@property (nonatomic, strong) NSArray *apps;
@property (nonatomic, strong) NSMutableSet *chosen;
@end

@interface DPCapabilitiesViewController : UITableViewController
@property (nonatomic, strong) NSArray *sections;
@property (nonatomic, strong) NSTimer *refreshTimer;
@end

@interface DPSettingsViewController : UIViewController
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, assign) CGFloat y;
@property (nonatomic, assign) CGFloat rowY;
- (void)applyTapped;
- (void)openAppPicker;
- (void)refreshNotifRows;
- (void)openCapabilities;
@end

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

// 真实应用图标：由 SpringBoard 中的插件导出到共享缓存目录 /var/mobile/Library/Caches/DynamicPeninsula/Icons
static NSString *const kDPIconDir = @"/var/mobile/Library/Caches/DynamicPeninsula/Icons";
static NSMutableDictionary *gIconCache = nil;
static UIImage *dpThumbFromImage(UIImage *src, CGFloat side) {
    if (!src) return nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:side * 0.225];
    [clip addClip];
    [src drawInRect:CGRectMake(0, 0, side, side)];
    UIImage *thumb = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return thumb;
}
static UIImage *dpCachedAppIcon(NSString *bid, CGFloat side) {
    if (bid.length == 0) return nil;
    if (!gIconCache) gIconCache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@_%.0f", bid, side];
    id cached = gIconCache[key];
    if (cached) return cached == [NSNull null] ? nil : cached;
    NSString *path = [kDPIconDir stringByAppendingPathComponent:[bid stringByAppendingString:@".png"]];
    NSData *data = [NSData dataWithContentsOfFile:path];
    UIImage *thumb = nil;
    if (data.length > 0) {
        UIImage *src = [[UIImage alloc] initWithData:data scale:2.0];
        thumb = dpThumbFromImage(src, side);
    }
    gIconCache[key] = thumb ?: [NSNull null];
    return thumb;
}

@implementation DPSettingsViewController

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshNotifRows];
}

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

- (UISwitch *)addSwitchRow:(NSString *)title key:(NSString *)key def:(BOOL)def {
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
    return sw;
}

// 可点击的跳转行（右侧带详情文字 + ›）
- (UILabel *)addDisclosureRow:(NSString *)title detail:(NSString *)detail action:(SEL)action {
    CGFloat h = 50.0;
    CGFloat w = self.card.bounds.size.width;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16.0, self.rowY + (h - 22.0) / 2.0, w - 32.0 - 34.0, 22.0)];
    l.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    l.text = title;
    [self.card addSubview:l];
    UILabel *d = [[UILabel alloc] initWithFrame:CGRectMake(w - 16.0 - 190.0, self.rowY + (h - 22.0) / 2.0, 156.0, 22.0)];
    d.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    d.textColor = [UIColor colorWithWhite:0.48 alpha:1.0];
    d.textAlignment = NSTextAlignmentRight;
    d.text = detail;
    [self.card addSubview:d];
    UILabel *chev = [[UILabel alloc] initWithFrame:CGRectMake(w - 30.0, self.rowY + (h - 22.0) / 2.0, 18.0, 22.0)];
    chev.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightRegular];
    chev.textColor = [UIColor colorWithWhite:0.70 alpha:1.0];
    chev.textAlignment = NSTextAlignmentRight;
    chev.text = @"›";
    [self.card addSubview:chev];
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(0.0, self.rowY, w, h);
    btn.backgroundColor = [UIColor clearColor];
    btn.tag = 88001;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:btn];
    self.rowY += h;
    [self addSeparator];
    return d;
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
    [self addDisclosureRow:@"查看所有可上岛内容" detail:@"一览 / 实时检测" action:@selector(openCapabilities)];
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
    [self addSwitchRow:@"退出播放软件时吸入灵动岛" key:@"flyin" def:YES];
    [self addSwitchRow:@"通知消息上岛（微信/短信等）" key:@"notifications" def:YES];
    gNotifAllSwitch = [self addSwitchRow:@"允许所有应用的通知上岛" key:@"notifAllApps" def:YES];
    gPickAppsLabel = [self addDisclosureRow:@"按应用开启通知上岛" detail:@"已选 0 个" action:@selector(openAppPicker)];
    [self addSwitchRow:@"来电与通话上岛" key:@"calls" def:YES];
    [self addSwitchRow:@"低电量与充电上岛" key:@"battery" def:YES];
    [self addSwitchRow:@"计时器上岛（含系统时钟）" key:@"timer" def:YES];
    [self addSwitchRow:@"录屏上岛（点击胶囊停止录制）" key:@"recording" def:YES];
    [self endCard];
}

- (void)buildExtras {
    [self addSectionTitle:@"特色效果"];
    [self beginCard];
    [self addSwitchRow:@"手电筒上岛（半岛竖直伸长，拖动调亮度）" key:@"flashlight" def:YES];
    [self addSwitchRow:@"静音拨片提示（铃铛 + 震动）" key:@"ringer" def:YES];
    [self addSwitchRow:@"音量条替换为 iOS 18 风格竖向胶囊" key:@"volumeHUD" def:YES];
    [self addSwitchRow:@"Siri 跑马灯渐变光环（低开销）" key:@"siri" def:YES];
    [self addSwitchRow:@"桌面图标按压缩放动画（iOS 18 风格）" key:@"iconPress" def:YES];
    [self addSwitchRow:@"App 资源库（桌面最右页继续左滑打开）" key:@"appLibrary" def:YES];
    [self addSwitchRow:@"桌面删除 App 时询问（移除/删除）" key:@"deletePrompt" def:YES];
    [self endCard];
}

- (void)openCapabilities {
    DPCapabilitiesViewController *vc = [[DPCapabilitiesViewController alloc] initWithStyle:UITableViewStyleGrouped];
    [self.navigationController pushViewController:vc animated:YES];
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

- (void)refreshNotifRows {
    if (gNotifAllSwitch) gNotifAllSwitch.on = dpBool(@"notifAllApps", YES);
    NSArray *arr = dpDiskValue(@"notifApps");
    NSUInteger cnt = [arr isKindOfClass:[NSArray class]] ? [(NSArray *)arr count] : 0;
    if (gPickAppsLabel) {
        gPickAppsLabel.text = [NSString stringWithFormat:@"已选 %lu 个", (unsigned long)cnt];
    }
}

- (void)openAppPicker {
    DPAppPickerViewController *vc = [[DPAppPickerViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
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
    UILabel *f = [[UILabel alloc] initWithFrame:CGRectMake(28.0, self.y, w - 56.0, 420.0)];
    f.numberOfLines = 0;
    f.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    f.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    f.text = @"手势：轻点活动直接展开（录屏中轻点=展开面板，在面板里点「停止录制」结束）；轻点空闲刘海小幅弹一下；有活动时长按展开详情；上滑收起；侧滑隐藏 / 右向左恢复；外向滑拆出多任务圆点。\n\n锁屏：刘海明显变长（+64pt，有弹性动画）并弹出小锁；解锁时播放开锁动画，结束后小锁消失、刘海缩短回原长。\n\n通知：岛接管时不再弹系统顶部横幅，改为刘海正下方悬浮卡片（带投影，约 5 秒收回，点卡片打开对应 App）；未接管的系统横幅也会被下移到刘海下方。\n\n音乐：暂停后关闭/离开音乐 App 会自动清掉暂停胶囊；展开面板后轻点歌曲封面即可进入正在播放的 App；播放中退出播放软件时封面会“吸入”刘海并闪一下。\n\n手电筒：检测到打开后半岛竖直伸长成亮度面板，左右/上下拖动无级调节亮度。低电量模式开启/关闭、电量跌破/回升 20% 都有短暂提示胶囊。\n\n录屏：与系统 3-2-1 倒计时同步，倒计时结束后从 00:00 计时；轻点刘海展开后点「停止录制」。\n\nApp 资源库：在桌面最右页继续向左滑（或屏幕右边缘向左滑）打开；模糊背景 + 分类卡片 + 搜索 + 打开 App 缩放动画；右上角「完成」或右滑关闭。桌面删除 App 时弹框会多出「从主屏幕移除（保留在 App 资源库）」，与「删除 App」二选一。\n\n注意：本页修改后需要点「应用」或「应用设置」才会写入；应用会自动保存到 /var/mobile/Library/Preferences 并通知桌面立即重载，无需注销。";
    f.textAlignment = NSTextAlignmentLeft;
    [self.scroll addSubview:f];
    self.y += 430.0;
}

@end

#pragma mark - 通知上岛应用选择器

static UIImage *dpAvatarForApp(NSString *name, NSString *bid) {
    CGFloat side = 40.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0.0);
    NSUInteger hv = [bid hash];
    CGFloat hue = (CGFloat)(hv % 360) / 360.0;
    UIColor *bg = [UIColor colorWithHue:hue saturation:0.55 brightness:0.78 alpha:1.0];
    [bg setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:9.0] fill];
    NSString *letter = name.length ? [[name substringToIndex:1] uppercaseString] : @"?";
    NSDictionary *attrs = @{ NSFontAttributeName: [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold],
                             NSForegroundColorAttributeName: [UIColor whiteColor] };
    CGSize ls = [letter sizeWithAttributes:attrs];
    [letter drawAtPoint:CGPointMake((side - ls.width) / 2.0, (side - ls.height) / 2.0) withAttributes:attrs];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// 通过 MobileCoreServices 的 LSApplicationWorkspace 枚举已安装应用（含系统应用）
static NSArray *dpLoadInstalledApps(void) {
    NSMutableArray *out = [NSMutableArray array];
    @try {
        Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
        if (!wsCls) return out;
        SEL defSel = sel_registerName("defaultWorkspace");
        if (![wsCls respondsToSelector:defSel]) return out;
        id ws = ((id (*)(id, SEL))objc_msgSend)((id)wsCls, defSel);
        if (!ws) return out;
        SEL allSel = sel_registerName("allInstalledApplications");
        if (![ws respondsToSelector:allSel]) allSel = sel_registerName("allApplications");
        if (![ws respondsToSelector:allSel]) return out;
        id list = ((id (*)(id, SEL))objc_msgSend)(ws, allSel);
        if (![list isKindOfClass:[NSArray class]]) return out;
        for (id p in (NSArray *)list) {
            @try {
                SEL bSel = sel_registerName("bundleIdentifier");
                if (![p respondsToSelector:bSel]) continue;
                id bv = ((id (*)(id, SEL))objc_msgSend)(p, bSel);
                if (![bv isKindOfClass:[NSString class]] || [(NSString *)bv length] == 0) continue;
                NSString *bid = bv;
                if ([bid isEqualToString:@"com.qwenwork.dynamicpeninsula.prefsapp"]) continue;
                NSString *type = nil;
                SEL tSel = sel_registerName("applicationType");
                if ([p respondsToSelector:tSel]) {
                    id tv = ((id (*)(id, SEL))objc_msgSend)(p, tSel);
                    if ([tv isKindOfClass:[NSString class]]) type = tv;
                }
                if (type && ![type isEqualToString:@"User"] && ![type isEqualToString:@"System"]) continue;
                NSString *name = nil;
                SEL shortSel = sel_registerName("localizedShortName");
                if ([p respondsToSelector:shortSel]) {
                    id v = ((id (*)(id, SEL))objc_msgSend)(p, shortSel);
                    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) name = v;
                }
                if (name.length == 0) {
                    SEL nSel = sel_registerName("localizedName");
                    if ([p respondsToSelector:nSel]) {
                        id v = ((id (*)(id, SEL))objc_msgSend)(p, nSel);
                        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) name = v;
                    }
                }
                if (name.length == 0) name = bid;
                [out addObject:@{ @"id": bid, @"name": name }];
            } @catch (NSException *exception) {
            }
        }
    } @catch (NSException *exception) {
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return out;
}

@implementation DPAppPickerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"通知上岛应用";
    dpReloadDisk();
    id arr = dpDiskValue(@"notifApps");
    self.chosen = [NSMutableSet set];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (id v in (NSArray *)arr) {
            if ([v isKindOfClass:[NSString class]]) [self.chosen addObject:v];
        }
    }
    self.apps = dpLoadInstalledApps();
    self.tableView.rowHeight = 64.0;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 72, 0, 0);
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    // 请求 SpringBoard 里的插件导出真实应用图标到共享缓存目录；导出完成后自动刷新列表
    notify_post("com.qwenwork.dynamicpeninsula.dumpicons");
    __weak DPAppPickerViewController *ws = self;
    static int readyToken = 0;
    notify_register_dispatch("com.qwenwork.dynamicpeninsula.iconsready", &readyToken, dispatch_get_main_queue(), ^(int t) {
        if (gIconCache) [gIconCache removeAllObjects];
        [ws.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    });
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.apps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"已选 %lu 个 · 开启任意应用会自动切到「仅所选应用上岛」", (unsigned long)self.chosen.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"「允许所有应用的通知上岛」打开时：所有应用通知都会上岛；关闭后：只有这里打开开关的应用，通知才会以灵动半岛卡片在刘海下方弹出。修改后回到上一页点「应用」生效。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"dpAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
        [sw addTarget:self action:@selector(appSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    }
    NSDictionary *app = self.apps[(NSUInteger)indexPath.row];
    NSString *bid = app[@"id"];
    NSString *name = app[@"name"];
    cell.textLabel.text = name;
    cell.detailTextLabel.text = bid;
    UIImage *realIcon = dpCachedAppIcon(bid, 46.0);
    cell.imageView.image = realIcon ?: dpAvatarForApp(name, bid);
    cell.imageView.layer.cornerRadius = realIcon ? 10.0 : 9.0;
    cell.imageView.layer.masksToBounds = YES;
    cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
    UISwitch *sw = (UISwitch *)cell.accessoryView;
    sw.on = [self.chosen containsObject:bid];
    objc_setAssociatedObject(sw, "dpBid", bid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return cell;
}

- (void)appSwitchChanged:(UISwitch *)sw {
    NSString *bid = objc_getAssociatedObject(sw, "dpBid");
    if (!bid) return;
    if (sw.isOn) {
        [self.chosen addObject:bid];
        // 开启具体应用时自动切到白名单模式，让该应用的通知立刻上岛
        if (dpBool(@"notifAllApps", YES)) dpSetPref(@"notifAllApps", @NO);
    } else {
        [self.chosen removeObject:bid];
    }
    NSArray *arr = [[self.chosen allObjects] sortedArrayUsingSelector:@selector(compare:)];
    dpSetPref(@"notifApps", arr);
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - 可上岛内容一览 / 实时检测

@implementation DPCapabilitiesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"可上岛内容";
    self.tableView.rowHeight = 70.0;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [self buildSections];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self buildSections];
    [self.tableView reloadData];
    notify_post("com.qwenwork.dynamicpeninsula.dumpicons");
    if (self.refreshTimer) [self.refreshTimer invalidate];
    __weak DPCapabilitiesViewController *ws = self;
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer *timer) {
        DPCapabilitiesViewController *ss = ws;
        if (!ss) return;
        [ss buildSections];
        [ss.tableView reloadData];
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
}

- (void)buildSections {
    dpReloadDisk();
    NSArray *items = @[
        @[@"音乐播放上岛", @"正在播放 / 暂停时显示歌曲胶囊、封面与律动条", @"music"],
        @[@"展开显示歌词", @"展开音乐面板显示歌词，点封面进入播放软件", @"lyrics"],
        @[@"退出播放软件吸入动画", @"播放中上滑退出 App 时封面飞入刘海并闪一下", @"flyin"],
        @[@"通知消息上岛", @"通知以刘海下方悬浮卡片弹出（点卡片打开对应 App）", @"notifications"],
        @[@"来电与通话上岛", @"CallKit 来电 / 通话中显示在岛上", @"calls"],
        @[@"充电提示", @"插电后短暂显示约 4 秒充电提示", @"battery"],
        @[@"低电量提示", @"电量 ≤20% 持续提示；跌破 / 回升 20% 弹出短暂提示胶囊", @"battery"],
        @[@"低电量模式提示", @"低电量模式开启 / 关闭时弹出提示胶囊", @"__always"],
        @[@"系统计时器上岛", @"系统时钟计时器运行时显示在岛上", @"timer"],
        @[@"录屏上岛", @"与系统 3-2-1 倒计时同步，轻点刘海展开后点「停止录制」", @"recording"],
        @[@"手电筒上岛", @"打开手电筒时半岛竖直伸长成亮度调节面板", @"flashlight"],
        @[@"静音拨片提示", @"拨动静音键时胶囊变大显示铃铛并震动", @"ringer"],
        @[@"iOS 18 风格音量条", @"按音量键时在屏幕左侧居中显示竖向胶囊音量条", @"volumeHUD"],
        @[@"按音量键岛回弹", @"音量条出现时刘海轻轻回弹一下", @"__always"],
        @[@"Siri 跑马灯渐变光环", @"唤出 Siri 时屏幕四周一圈颜色渐变流动（低开销）", @"siri"],
        @[@"桌面图标按压缩放动画", @"主屏幕 / 文件夹 / Dock 图标按下缩小、松手弹簧回弹", @"iconPress"],
        @[@"App 资源库", @"桌面最右页继续左滑打开分类资源库（搜索 / 分类 / 缩放打开动画）", @"appLibrary"],
        @[@"桌面删除 App 询问", @"删除 App 时提供「从主屏幕移除 / 删除 App」选择", @"deletePrompt"],
        @[@"锁屏刘海伸长与小锁动画", @"锁屏时刘海变长并弹出小锁，解锁动画结束后恢复原长", @"__always"],
        @[@"横屏适配", @"检测到横屏自动进入横屏状态：岛留在原位置（侧边）竖着显示，资源库/音量条随横屏旋转", @"__always"],
        @[@"半岛尺寸可调", @"桌面 App 内可调半岛长度与厚度", @"__always"],
        @[@"音乐封面点按跳转", @"展开音乐面板后点歌曲封面进入正在播放的软件", @"__always"]
    ];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *it in items) {
        NSString *key = it[2];
        BOOL always = [key isEqualToString:@"__always"];
        BOOL on = always ? YES : dpBool(key, YES);
        [rows addObject:@{ @"title": it[0], @"sub": it[1], @"status": (always ? @"始终开启" : (on ? @"已开启" : @"已关闭")), @"on": @(on) }];
    }

    NSMutableArray *notifRows = [NSMutableArray array];
    BOOL notifOn = dpBool(@"notifications", YES);
    BOOL all = dpBool(@"notifAllApps", YES);
    if (!notifOn) {
        [notifRows addObject:@{ @"title": @"通知上岛已关闭", @"sub": @"到「上岛内容」打开「通知消息上岛」", @"status": @"", @"on": @NO }];
    } else if (all) {
        [notifRows addObject:@{ @"title": @"所有应用", @"sub": @"任意 App 的通知都会上岛显示为刘海下方卡片", @"status": @"已开启", @"on": @YES }];
    } else {
        id appsObj = dpDiskValue(@"notifApps");
        NSArray *apps = [appsObj isKindOfClass:[NSArray class]] ? appsObj : @[];
        if (apps.count == 0) {
            [notifRows addObject:@{ @"title": @"未选择应用", @"sub": @"在「按应用开启通知上岛」里勾选要上岛的应用", @"status": @"", @"on": @NO }];
        } else {
            static NSDictionary *nameMap = nil;
            static dispatch_once_t nameOnce;
            dispatch_once(&nameOnce, ^{
                NSMutableDictionary *d = [NSMutableDictionary dictionary];
                for (NSDictionary *a in dpLoadInstalledApps()) {
                    if (a[@"id"] && a[@"name"]) d[a[@"id"]] = a[@"name"];
                }
                nameMap = [d copy];
            });
            for (NSString *bid in apps) {
                if (![bid isKindOfClass:[NSString class]]) continue;
                NSString *nm = nameMap[bid] ?: bid;
                [notifRows addObject:@{ @"title": nm, @"sub": bid, @"status": @"会上岛", @"on": @YES, @"bid": bid }];
            }
        }
    }

    NSDictionary *diag = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Caches/DynamicPeninsula/diag.plist"];
    NSString *torchDetail = @"暂无数据（插件未运行或尚未写入）";
    NSString *lpDetail = @"暂无数据";
    NSString *recDetail = @"暂无数据";
    NSString *musicDetail = @"暂无数据";
    if ([diag isKindOfClass:[NSDictionary class]]) {
        torchDetail = [NSString stringWithFormat:@"岛上=%@ · SB level=%@ · AVFlashlight=%@ · 类=%@ · AVCapture=%@",
                       [diag[@"torchOn"] boolValue] ? @"亮" : @"灭",
                       diag[@"sbLevel"] ?: @"?", diag[@"flashLevel"] ?: @"?",
                       [diag[@"torchClassOK"] boolValue] ? @"有" : @"无",
                       [diag[@"captureActive"] boolValue] ? @"是" : @"否"];
        lpDetail = [diag[@"lowPower"] boolValue] ? @"当前状态：低电量模式已开启" : @"当前状态：低电量模式未开启";
        BOOL rec = [diag[@"recording"] boolValue];
        BOOL pend = [diag[@"recPending"] boolValue];
        recDetail = rec ? (pend ? @"当前状态：录屏倒计时中" : @"当前状态：正在录屏") : @"当前状态：未在录屏";
        NSString *mt = diag[@"musicTitle"] ?: @"";
        BOOL mp = [diag[@"musicPlaying"] boolValue];
        if (mp) musicDetail = [NSString stringWithFormat:@"正在播放：%@", mt];
        else if (mt.length) musicDetail = [NSString stringWithFormat:@"已暂停：%@", mt];
        else musicDetail = @"当前没有音乐上岛";
    }
    NSArray *liveRows = @[
        @{ @"title": @"手电筒检测", @"sub": torchDetail, @"status": @"", @"on": @NO },
        @{ @"title": @"低电量模式", @"sub": lpDetail, @"status": @"", @"on": @NO },
        @{ @"title": @"录屏检测", @"sub": recDetail, @"status": @"", @"on": @NO },
        @{ @"title": @"音乐状态", @"sub": musicDetail, @"status": @"", @"on": @NO }
    ];
    self.sections = @[
        @{ @"title": @"可上岛内容一览（由上方开关控制）", @"rows": rows },
        @{ @"title": @"按应用通知上岛（当前名单）", @"rows": notifRows },
        @{ @"title": @"实时检测（每 3 秒刷新）", @"rows": liveRows }
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[self.sections[(NSUInteger)section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"title"];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"dpCapCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
        cell.detailTextLabel.numberOfLines = 2;
    }
    NSDictionary *row = self.sections[(NSUInteger)indexPath.section][@"rows"][(NSUInteger)indexPath.row];
    cell.textLabel.text = row[@"title"];
    cell.detailTextLabel.text = row[@"sub"];
    NSString *bid = row[@"bid"];
    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
        cell.imageView.image = dpCachedAppIcon(bid, 40.0) ?: dpAvatarForApp(row[@"title"] ?: bid, bid);
    } else {
        cell.imageView.image = nil;
    }
    NSString *status = row[@"status"];
    if (status.length > 0) {
        UILabel *l = [[UILabel alloc] init];
        l.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        l.text = status;
        [l sizeToFit];
        BOOL on = [row[@"on"] boolValue];
        l.textColor = on ? [UIColor colorWithRed:0.0 green:0.52 blue:0.25 alpha:1.0] : [UIColor colorWithWhite:0.62 alpha:1.0];
        cell.accessoryView = l;
    } else {
        cell.accessoryView = nil;
    }
    return cell;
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
