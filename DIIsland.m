// DynamicPeninsula (灵动半岛) v1.1 — Dynamic-Island style notch / peninsula for iOS 12 (iPhone 6)
// Injected into SpringBoard. All private APIs are resolved dynamically and guarded.

#import "DIIsland.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <CallKit/CallKit.h>
#import <AudioToolbox/AudioToolbox.h>

#define DP_DOMAIN @"com.qwenwork.dynamicpeninsula"
#define DP_TOP_Y 2.0
#define DP_COMPACT_H 34.0
#define DP_EXPANDED_EAR 70.0

typedef NS_ENUM(NSInteger, DPActivity) {
    DPActivityNone = 0,
    DPActivityMusic,
    DPActivityTimer,
    DPActivityCall,
    DPActivityNotification,
    DPActivityCharging,
    DPActivityLowBattery
};

// idle styles
enum {
    DPIdleStyleNotch13 = 0,   // 13 mini style small notch (default)
    DPIdleStyleNotch12 = 1,   // wider notch
    DPIdleStyleCapsule = 2,   // floating capsule (dynamic island pill)
    DPIdleStyleNone = 3       // nothing when idle
};

typedef NS_ENUM(NSInteger, DPGlyph) {
    DPGlyphPlay = 0,
    DPGlyphPause,
    DPGlyphNext,
    DPGlyphBolt
};

// ---------------------------------------------------------------- prefs helpers
static BOOL dpBool(NSString *key, BOOL def) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)DP_DOMAIN);
    if (!v) return def;
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return def;
}

static CGFloat dpDouble(NSString *key, CGFloat def) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)DP_DOMAIN);
    if (!v) return def;
    if ([v respondsToSelector:@selector(doubleValue)]) return (CGFloat)[v doubleValue];
    return def;
}

static NSString *dpString(NSString *key, NSString *def) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)DP_DOMAIN);
    if (!v) return def;
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    return def;
}

// ---------------------------------------------------------------- colors / fonts
static UIColor *dpGreen(void) { return [UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:1.0]; }
static UIColor *dpRed(void) { return [UIColor colorWithRed:1.00 green:0.27 blue:0.23 alpha:1.0]; }
static UIColor *dpOrange(void) { return [UIColor colorWithRed:1.00 green:0.62 blue:0.04 alpha:1.0]; }
static UIColor *dpGrayText(void) { return [UIColor colorWithRed:0.63 green:0.63 blue:0.65 alpha:1.0]; }
static UIColor *dpFill(void) { return [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0]; }

static UIFont *dpMono(CGFloat size, UIFontWeight weight) {
    return [UIFont monospacedDigitSystemFontOfSize:size weight:weight];
}

static UILabel *dpLabel(UIFont *font, UIColor *color) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = font;
    l.textColor = color;
    l.backgroundColor = [UIColor clearColor];
    l.numberOfLines = 1;
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
}

// ---------------------------------------------------------------- glyph view
@interface DPGlyphView : UIView
@property (nonatomic, assign) DPGlyph glyph;
@property (nonatomic, strong) UIColor *tint;
@end

@implementation DPGlyphView
@synthesize glyph = _glyph;
@synthesize tint = _tint;
- (void)setGlyph:(DPGlyph)glyph {
    _glyph = glyph;
    [self setNeedsDisplay];
}
- (void)setTint:(UIColor *)tint {
    _tint = tint;
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
    CGRect b = self.bounds;
    CGFloat w = b.size.width, h = b.size.height;
    UIColor *c = self.tint ?: [UIColor whiteColor];
    [c setFill];
    UIBezierPath *p = nil;
    switch (self.glyph) {
        case DPGlyphPlay: {
            p = [UIBezierPath bezierPath];
            [p moveToPoint:CGPointMake(w * 0.30, h * 0.16)];
            [p addLineToPoint:CGPointMake(w * 0.30, h * 0.84)];
            [p addLineToPoint:CGPointMake(w * 0.82, h * 0.50)];
            [p closePath];
            [p fill];
            break;
        }
        case DPGlyphPause: {
            CGFloat bw = w * 0.20, bh = h * 0.64, y0 = h * 0.18, r = bw * 0.35;
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.24, y0, bw, bh) cornerRadius:r] fill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.56, y0, bw, bh) cornerRadius:r] fill];
            break;
        }
        case DPGlyphNext: {
            p = [UIBezierPath bezierPath];
            [p moveToPoint:CGPointMake(w * 0.20, h * 0.18)];
            [p addLineToPoint:CGPointMake(w * 0.20, h * 0.82)];
            [p addLineToPoint:CGPointMake(w * 0.60, h * 0.50)];
            [p closePath];
            [p fill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.64, h * 0.18, w * 0.14, h * 0.64) cornerRadius:2.0] fill];
            break;
        }
        case DPGlyphBolt: {
            p = [UIBezierPath bezierPath];
            [p moveToPoint:CGPointMake(w * 0.58, h * 0.06)];
            [p addLineToPoint:CGPointMake(w * 0.20, h * 0.56)];
            [p addLineToPoint:CGPointMake(w * 0.46, h * 0.56)];
            [p addLineToPoint:CGPointMake(w * 0.38, h * 0.94)];
            [p addLineToPoint:CGPointMake(w * 0.80, h * 0.42)];
            [p addLineToPoint:CGPointMake(w * 0.52, h * 0.42)];
            [p closePath];
            [p fill];
            break;
        }
    }
}
@end

// ---------------------------------------------------------------- equalizer view
@interface DPEqualizerView : UIView
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, strong) NSMutableArray *bars;
@property (nonatomic, assign) NSUInteger phase;
- (void)advance;
@end

@implementation DPEqualizerView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.bars = [NSMutableArray arrayWithCapacity:4];
        for (int i = 0; i < 4; i++) {
            UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(i * 5.0, frame.size.height - 4.0, 3.0, 4.0)];
            bar.backgroundColor = [UIColor whiteColor];
            bar.layer.cornerRadius = 1.5;
            [self addSubview:bar];
            [self.bars addObject:bar];
        }
    }
    return self;
}
- (void)advance {
    static const CGFloat table[4][8] = {
        { 0.35, 0.95, 0.55, 0.80, 0.45, 1.00, 0.65, 0.50 },
        { 0.85, 0.45, 1.00, 0.55, 0.90, 0.50, 0.75, 0.60 },
        { 0.55, 0.75, 0.40, 0.95, 0.60, 0.85, 0.45, 0.90 },
        { 0.95, 0.55, 0.85, 0.40, 1.00, 0.60, 0.80, 0.45 }
    };
    self.phase++;
    CGFloat h = self.bounds.size.height;
    for (NSUInteger i = 0; i < self.bars.count; i++) {
        UIView *bar = self.bars[i];
        CGFloat f = self.playing ? table[i][self.phase % 8] : 0.25;
        CGFloat bh = MAX(3.0, h * f);
        CGRect target = CGRectMake((CGFloat)i * 5.0, (h - bh) / 2.0, 3.0, bh);
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveLinear animations:^{
            bar.frame = target;
        } completion:nil];
    }
}
@end

// ---------------------------------------------------------------- battery view
@interface DPBatteryView : UIView
@property (nonatomic, assign) CGFloat level;
@property (nonatomic, assign) BOOL charging;
@property (nonatomic, strong) UIColor *tint;
@end

@implementation DPBatteryView
- (void)drawRect:(CGRect)rect {
    CGRect b = self.bounds;
    CGFloat w = b.size.width, h = b.size.height;
    UIColor *c = self.tint ?: [UIColor whiteColor];
    CGFloat capW = 2.0;
    CGRect body = CGRectMake(0.8, 0.8, w - capW - 1.6, h - 1.6);
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:3.2];
    [c setStroke];
    outline.lineWidth = 1.3;
    [outline stroke];
    CGRect cap = CGRectMake(CGRectGetMaxX(body) + 0.8, h * 0.32, capW, h * 0.36);
    [[UIBezierPath bezierPathWithRoundedRect:cap cornerRadius:1.0] fill];
    CGFloat lv = self.level;
    if (lv < 0) lv = 0;
    if (lv > 1) lv = 1;
    CGRect inner = CGRectInset(body, 2.0, 2.0);
    CGFloat fw = inner.size.width * lv;
    if (fw > 0.5) {
        CGRect fill = CGRectMake(inner.origin.x, inner.origin.y, fw, inner.size.height);
        [[UIBezierPath bezierPathWithRoundedRect:fill cornerRadius:1.6] fill];
    }
    if (self.charging) {
        CGFloat bw = inner.size.width * 0.62, bh = inner.size.height * 1.05;
        CGFloat ox = inner.origin.x + (inner.size.width - bw) / 2.0;
        CGFloat oy = inner.origin.y + (inner.size.height - bh) / 2.0;
        [[UIColor whiteColor] setFill];
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(ox + bw * 0.58, oy)];
        [p addLineToPoint:CGPointMake(ox + bw * 0.16, oy + bh * 0.55)];
        [p addLineToPoint:CGPointMake(ox + bw * 0.44, oy + bh * 0.55)];
        [p addLineToPoint:CGPointMake(ox + bw * 0.36, oy + bh)];
        [p addLineToPoint:CGPointMake(ox + bw * 0.84, oy + bh * 0.42)];
        [p addLineToPoint:CGPointMake(ox + bw * 0.54, oy + bh * 0.42)];
        [p closePath];
        [p fill];
    }
}
@end

// ---------------------------------------------------------------- control button
typedef NS_ENUM(NSInteger, DPButtonKind) {
    DPButtonKindGlyph = 0,
    DPButtonKindText
};

@interface DPControlButton : UIControl
@property (nonatomic, assign) DPButtonKind kind;
- (void)commonInit;
+ (instancetype)glyphButton:(DPGlyph)glyph background:(UIColor *)bg foreground:(UIColor *)fg diameter:(CGFloat)diameter;
+ (instancetype)textButton:(NSString *)text background:(UIColor *)bg foreground:(UIColor *)fg size:(CGSize)size fontSize:(CGFloat)fontSize;
@end

@implementation DPControlButton
+ (instancetype)glyphButton:(DPGlyph)glyph background:(UIColor *)bg foreground:(UIColor *)fg diameter:(CGFloat)diameter {
    DPControlButton *b = [[DPControlButton alloc] initWithFrame:CGRectMake(0, 0, diameter, diameter)];
    b.kind = DPButtonKindGlyph;
    b.backgroundColor = bg;
    b.layer.cornerRadius = diameter / 2.0;
    b.clipsToBounds = YES;
    CGFloat pad = diameter * 0.28;
    DPGlyphView *g = [[DPGlyphView alloc] initWithFrame:CGRectMake(pad, pad, diameter - pad * 2.0, diameter - pad * 2.0)];
    g.glyph = glyph;
    g.tint = fg;
    g.userInteractionEnabled = NO;
    g.backgroundColor = [UIColor clearColor];
    [b addSubview:g];
    [b commonInit];
    return b;
}
+ (instancetype)textButton:(NSString *)text background:(UIColor *)bg foreground:(UIColor *)fg size:(CGSize)size fontSize:(CGFloat)fontSize {
    DPControlButton *b = [[DPControlButton alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    b.kind = DPButtonKindText;
    b.backgroundColor = bg;
    b.layer.cornerRadius = size.height / 2.0;
    b.clipsToBounds = YES;
    UILabel *l = dpLabel([UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold], fg);
    l.textAlignment = NSTextAlignmentCenter;
    l.text = text;
    l.frame = b.bounds;
    l.userInteractionEnabled = NO;
    [b addSubview:l];
    [b commonInit];
    return b;
}
- (void)commonInit {
    [self addTarget:self action:@selector(dpPressDown) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(dpPressUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
}
- (void)dpPressDown {
    self.alpha = 0.55;
}
- (void)dpPressUp {
    self.alpha = 1.0;
}
@end

// ---------------------------------------------------------------- passthrough window
@class DIIsland;
@interface DIIsland (DPHitTesting)
- (BOOL)isInteractiveAtPoint:(CGPoint)point;
@end

@interface DPWindow : UIWindow
@property (nonatomic, weak) DIIsland *owner;
@end

@implementation DPWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    DIIsland *o = self.owner;
    if (!o || ![o isInteractiveAtPoint:point]) return nil;
    return [super hitTest:point withEvent:event];
}
@end

// ---------------------------------------------------------------- MediaRemote
typedef void (*DPRGetInfoFn)(dispatch_queue_t queue, void (^completion)(CFDictionaryRef info));
typedef void (*DPRRegisterFn)(dispatch_queue_t queue);
typedef Boolean (*DPRSendFn)(unsigned int command, CFDictionaryRef options);
typedef void (*DPRIsPlayingFn)(dispatch_queue_t queue, void (^completion)(Boolean isPlaying));

static DPRGetInfoFn dpMRGetInfo = NULL;
static DPRRegisterFn dpMRRegister = NULL;
static DPRSendFn dpMRSend = NULL;
static DPRIsPlayingFn dpMRIsPlaying = NULL;
static NSString *dpMRKeyTitle = nil;
static NSString *dpMRKeyArtist = nil;
static NSString *dpMRKeyArtwork = nil;
static NSString *dpMRKeyRate = nil;
static NSString *dpMRKeyBundleID = nil;
static NSString *dpMRKeyBundleID2 = nil;

static NSString *dpMRString(void *handle, const char *symbol) {
    CFStringRef *p = handle ? (CFStringRef *)dlsym(handle, symbol) : NULL;
    if (p && *p) return (__bridge NSString *)(*p);
    return nil;
}

static void dpLoadMediaRemote(void) {
    static BOOL tried = NO;
    if (tried) return;
    tried = YES;
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!h) return;
    dpMRGetInfo = (DPRGetInfoFn)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    dpMRRegister = (DPRRegisterFn)dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    dpMRSend = (DPRSendFn)dlsym(h, "MRMediaRemoteSendCommand");
    dpMRIsPlaying = (DPRIsPlayingFn)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    dpMRKeyTitle = dpMRString(h, "kMRMediaRemoteNowPlayingInfoTitle");
    dpMRKeyArtist = dpMRString(h, "kMRMediaRemoteNowPlayingInfoArtist");
    dpMRKeyArtwork = dpMRString(h, "kMRMediaRemoteNowPlayingInfoArtworkData");
    dpMRKeyRate = dpMRString(h, "kMRMediaRemoteNowPlayingInfoPlaybackRate");
    dpMRKeyBundleID = dpMRString(h, "kMRMediaRemoteNowPlayingInfoBundleIdentifier");
    dpMRKeyBundleID2 = dpMRString(h, "kMRMediaRemoteNowPlayingApplicationBundleIdentifier");
}

static void dpDarwinNotify(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[DIIsland shared] refreshMedia];
    });
}

// ---------------------------------------------------------------- DIIsland
@interface DIIsland () <CXCallObserverDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) DPWindow *window;
@property (nonatomic, strong) UIView *island;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL expanded;
@property (nonatomic, assign) DPActivity expandedActivity;
@property (nonatomic, copy) NSString *renderKey;
@property (nonatomic, assign) NSTimeInterval expandTime;
@property (nonatomic, assign) BOOL needsRender;
@property (nonatomic, assign) NSUInteger tickCount;
@property (nonatomic, strong) NSTimer *ticker;

// live label refs
@property (nonatomic, strong) UILabel *tickLabel;
@property (nonatomic, strong) UILabel *battLabel;
@property (nonatomic, strong) DPEqualizerView *eqView;
@property (nonatomic, strong) DPBatteryView *battView;

// status-bar time chip (shown in the left ear whenever the island covers the stock centered clock)
@property (nonatomic, strong) UIView *timeChip;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, copy) NSString *timeText;
@property (nonatomic, assign) CGFloat timeTextWidth;

// multi-activity (up to 3: center capsule + right dot + left dot) & hidden state
@property (nonatomic, assign) BOOL activityHidden;
@property (nonatomic, assign) NSInteger splitCount;
@property (nonatomic, strong) UIView *dotLeft;
@property (nonatomic, strong) UIView *dotRight;
@property (nonatomic, assign) DPActivity dotLeftKind;
@property (nonatomic, assign) DPActivity dotRightKind;

// prefs
@property (nonatomic, assign) BOOL prefEnabled;
@property (nonatomic, assign) BOOL prefLens;
@property (nonatomic, assign) NSInteger prefIdleStyle;
@property (nonatomic, assign) BOOL prefTimeChip;
@property (nonatomic, assign) BOOL prefMusic;
@property (nonatomic, assign) BOOL prefNotif;
@property (nonatomic, assign) BOOL prefCall;
@property (nonatomic, assign) BOOL prefBattery;
@property (nonatomic, assign) BOOL prefTimer;
@property (nonatomic, assign) CGFloat prefCompactWidth;
@property (nonatomic, assign) CGFloat prefAutoCollapse;

// music
@property (nonatomic, assign) BOOL mediaSetup;
@property (nonatomic, copy) NSString *musicTitle;
@property (nonatomic, copy) NSString *musicArtist;
@property (nonatomic, strong) UIImage *musicArt;
@property (nonatomic, assign) NSUInteger musicArtHash;
@property (nonatomic, assign) BOOL musicPlaying;
@property (nonatomic, copy) NSString *musicBundleID;

// timer
@property (nonatomic, assign) NSInteger timerState; // 0 none, 1 running, 2 finished
@property (nonatomic, strong) NSDate *timerEndDate;
@property (nonatomic, assign) NSTimeInterval timerTotal;

// call
@property (nonatomic, strong) CXCallObserver *callObserver;
@property (nonatomic, strong) NSUUID *activeCallUUID;
@property (nonatomic, assign) BOOL activeCallIncoming;
@property (nonatomic, assign) BOOL activeCallConnected;
@property (nonatomic, assign) BOOL activeCallOutgoing;
@property (nonatomic, strong) NSDate *callConnectedDate;
@property (nonatomic, copy) NSString *callStateKey;

// battery
@property (nonatomic, assign) BOOL charging;
@property (nonatomic, assign) float batteryLevel;

// notification peek
@property (nonatomic, strong) NSDictionary *peek;
@property (nonatomic, strong) NSDate *peekUntil;

- (void)setupAll;
- (void)setupWindow;
- (void)setupTimeChip;
- (void)setupDots;
- (NSArray *)activeActivities;
- (BOOL)isInteractiveAtPoint:(CGPoint)point;
- (UIView *)dotContentViewForActivity:(DPActivity)activity;
- (void)configureDot:(UIView *)dot activity:(DPActivity)activity frame:(CGRect)frame;
- (void)onIslandLongPress:(UILongPressGestureRecognizer *)recognizer;
- (void)onIslandSwipeLeft:(UISwipeGestureRecognizer *)recognizer;
- (void)onIslandSwipeRight:(UISwipeGestureRecognizer *)recognizer;
- (void)onIslandSwipeUp:(UISwipeGestureRecognizer *)recognizer;
- (void)onDotTap:(UITapGestureRecognizer *)recognizer;
- (void)onDotPan:(UIPanGestureRecognizer *)recognizer;
- (void)openAppForActivity:(DPActivity)activity;
- (void)openBundleID:(NSString *)bundleID;
- (DPActivity)primaryAvailableActivity;
- (void)setupMedia;
- (void)setupBattery;
- (void)setupCalls;
- (void)loadPrefs;
- (BOOL)isNotchStyle;
- (CGFloat)compactActivityWidth;
- (CGFloat)cornerRadiusForActivity:(DPActivity)activity expanded:(BOOL)expanded;
- (CACornerMask)maskedCornersForActivity:(DPActivity)activity expanded:(BOOL)expanded;
- (BOOL)islandHiddenForActivity:(DPActivity)activity expanded:(BOOL)expanded;
- (void)updateClockText;
- (DPActivity)currentActivity;
- (BOOL)musicAvailable;
- (BOOL)callActive;
- (BOOL)lowBattery;
- (CGRect)frameForActivity:(DPActivity)activity expanded:(BOOL)expanded;
- (NSString *)signatureForActivity:(DPActivity)activity;
- (void)renderAnimated:(BOOL)animated;
- (void)rebuildContentForActivity:(DPActivity)activity finalFrame:(CGRect)f;
- (void)buildCompactEmptyWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildCompactMusicWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildCompactTimerWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildCompactCallWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildCompactBatteryCharging:(BOOL)charging width:(CGFloat)w height:(CGFloat)h;
- (void)buildCompactNotificationWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedMusicWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedTimerWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedCallWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedBatteryCharging:(BOOL)charging width:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedNotificationWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedHubWidth:(CGFloat)w height:(CGFloat)h;
- (void)onIslandTap:(UITapGestureRecognizer *)recognizer;
- (void)onTick;
- (void)updateLiveLabels;
- (void)clearPeek;
- (void)batteryChanged;
- (void)readBatteryState;
- (void)recomputeActiveCall;
- (void)answerCall;
- (void)declineCall;
- (void)endCall;
- (void)requestCallAction:(CXAction *)action;
- (void)startTimerMinutes:(double)minutes;
- (void)timerAddMinute;
- (void)timerCancel;
- (void)timerRestart;
- (void)timerFinish;
- (void)timerPresetTapped:(DPControlButton *)sender;
- (NSString *)timerString;
- (NSString *)formatSeconds:(NSInteger)seconds;
- (NSString *)callElapsedString;
- (void)mediaPlayPause;
- (void)mediaNext;
- (void)bumpExpandTime;
- (void)openTimerPreset:(DPControlButton *)sender;
- (NSString *)appNameForBundleID:(NSString *)bundleID;
- (UIImage *)appIconForBundleID:(NSString *)bundleID;
- (UIImageView *)iconViewWithImage:(UIImage *)image frame:(CGRect)frame radius:(CGFloat)radius fallback:(NSString *)fallback fontSize:(CGFloat)fontSize;
@end

@implementation DIIsland

+ (instancetype)shared {
    static DIIsland *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[DIIsland alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _prefCompactWidth = 126.0;
        _prefAutoCollapse = 6.0;
        _prefIdleStyle = -1;
        _prefTimeChip = NO;
        _timerState = 0;
        _batteryLevel = -1.0f;
    }
    return self;
}

- (void)start {
    if (self.started) return;
    if ([NSThread isMainThread]) {
        [self setupAll];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setupAll];
        });
    }
}

- (void)setupAll {
    if (self.started) return;
    self.started = YES;
    [self loadPrefs];
    [self setupWindow];
    [self setupMedia];
    [self setupBattery];
    [self setupCalls];
    self.ticker = [NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(onTick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.ticker forMode:NSRunLoopCommonModes];
    self.needsRender = YES;
    [self renderAnimated:NO];
}

// ---------------------------------------------------------------- prefs
- (void)loadPrefs {
    BOOL en = dpBool(@"enabled", YES);
    BOOL lens = dpBool(@"lens", YES);
    BOOL tc = dpBool(@"timeChip", YES);
    BOOL mu = dpBool(@"music", YES);
    BOOL no = dpBool(@"notifications", YES);
    BOOL ca = dpBool(@"calls", YES);
    BOOL ba = dpBool(@"battery", YES);
    BOOL ti = dpBool(@"timer", YES);
    NSString *st = dpString(@"idleStyle", @"notch13");
    NSInteger style = DPIdleStyleNotch13;
    if ([st isEqualToString:@"notch12"]) style = DPIdleStyleNotch12;
    else if ([st isEqualToString:@"capsule"]) style = DPIdleStyleCapsule;
    else if ([st isEqualToString:@"none"]) style = DPIdleStyleNone;
    CGFloat cw = dpDouble(@"compactWidth", 126.0);
    if (cw < 104.0) cw = 104.0;
    if (cw > 170.0) cw = 170.0;
    CGFloat ac = dpDouble(@"autoCollapse", 6.0);
    if (ac < 2.0) ac = 2.0;
    if (ac > 15.0) ac = 15.0;

    BOOL changed = (en != self.prefEnabled) || (lens != self.prefLens) || (tc != self.prefTimeChip) ||
                   (style != self.prefIdleStyle) || (mu != self.prefMusic) ||
                   (no != self.prefNotif) || (ca != self.prefCall) || (ba != self.prefBattery) ||
                   (ti != self.prefTimer) || (cw != self.prefCompactWidth) || (ac != self.prefAutoCollapse);
    self.prefEnabled = en;
    self.prefLens = lens;
    self.prefTimeChip = tc;
    self.prefIdleStyle = style;
    self.prefMusic = mu;
    self.prefNotif = no;
    self.prefCall = ca;
    self.prefBattery = ba;
    self.prefTimer = ti;
    self.prefCompactWidth = cw;
    self.prefAutoCollapse = ac;
    if (changed) self.needsRender = YES;
}

// ---------------------------------------------------------------- window
- (void)setupWindow {
    if (self.window) return;
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    if (screenW < 100.0) screenW = 375.0;
    self.window = [[DPWindow alloc] initWithFrame:CGRectMake(0, 0, screenW, 190.0)];
    self.window.windowLevel = 100000.0;
    self.window.backgroundColor = [UIColor clearColor];
    self.window.hidden = YES;

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.frame = self.window.bounds;
    self.window.rootViewController = root;

    self.island = [[UIView alloc] initWithFrame:CGRectMake((screenW - 162.0) / 2.0, 0.0, 162.0, 32.0)];
    self.island.backgroundColor = [UIColor blackColor];
    self.island.layer.cornerRadius = 16.0;
    self.island.clipsToBounds = YES;
    self.island.userInteractionEnabled = YES;
    [root.view addSubview:self.island];
    self.window.owner = self;
    [self setupTimeChip];
    [self setupDots];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onIslandTap:)];
    tap.delegate = self;
    tap.cancelsTouchesInView = NO;
    [self.island addGestureRecognizer:tap];

    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onIslandLongPress:)];
    press.minimumPressDuration = 0.35;
    press.allowableMovement = 14.0;
    press.delegate = self;
    press.cancelsTouchesInView = NO;
    [self.island addGestureRecognizer:press];
    [tap requireGestureRecognizerToFail:press];

    UISwipeGestureRecognizer *swUp = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(onIslandSwipeUp:)];
    swUp.direction = UISwipeGestureRecognizerDirectionUp;
    swUp.delegate = self;
    swUp.cancelsTouchesInView = NO;
    [self.island addGestureRecognizer:swUp];

    UISwipeGestureRecognizer *swLeft = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(onIslandSwipeLeft:)];
    swLeft.direction = UISwipeGestureRecognizerDirectionLeft;
    swLeft.delegate = self;
    swLeft.cancelsTouchesInView = NO;
    [self.island addGestureRecognizer:swLeft];

    UISwipeGestureRecognizer *swRight = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(onIslandSwipeRight:)];
    swRight.direction = UISwipeGestureRecognizerDirectionRight;
    swRight.delegate = self;
    swRight.cancelsTouchesInView = NO;
    [self.island addGestureRecognizer:swRight];
}

- (void)setupDots {
    if (self.dotRight) return;
    self.dotRight = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
    self.dotRight.hidden = YES;
    self.dotRight.userInteractionEnabled = YES;
    [self.island.superview addSubview:self.dotRight];

    self.dotLeft = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
    self.dotLeft.hidden = YES;
    self.dotLeft.userInteractionEnabled = YES;
    [self.island.superview addSubview:self.dotLeft];

    for (UIView *dot in @[self.dotRight, self.dotLeft]) {
        UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDotTap:)];
        [dot addGestureRecognizer:t];
        UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onDotPan:)];
        [dot addGestureRecognizer:p];
    }
}

- (BOOL)isInteractiveAtPoint:(CGPoint)point {
    if (!self.window || self.window.hidden) return NO;
    if (!self.island.hidden && CGRectContainsPoint(self.island.frame, point)) return YES;
    if (self.dotRight && !self.dotRight.hidden && CGRectContainsPoint(self.dotRight.frame, point)) return YES;
    if (self.dotLeft && !self.dotLeft.hidden && CGRectContainsPoint(self.dotLeft.frame, point)) return YES;
    return NO;
}

- (void)setupTimeChip {
    if (self.timeChip) return;
    self.timeChip = [[UIView alloc] initWithFrame:CGRectMake(0, 1, 44, 20)];
    self.timeChip.backgroundColor = [UIColor blackColor];
    self.timeChip.layer.cornerRadius = 10.0;
    self.timeChip.clipsToBounds = YES;
    self.timeChip.userInteractionEnabled = NO;
    self.timeChip.alpha = 0.0;
    self.timeLabel = dpLabel([UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold], [UIColor whiteColor]);
    self.timeLabel.textAlignment = NSTextAlignmentCenter;
    self.timeLabel.frame = self.timeChip.bounds;
    self.timeLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.timeChip addSubview:self.timeLabel];
    [self.island.superview insertSubview:self.timeChip belowSubview:self.island];
    [self updateClockText];
}

- (void)updateClockText {
    NSDate *now = [NSDate date];
    NSString *s = [NSDateFormatter localizedStringFromDate:now dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle];
    if (s.length > 5) {
        NSRange cr = [s rangeOfString:@":"];
        if (cr.location != NSNotFound) {
            NSUInteger start = (cr.location >= 2) ? (cr.location - 2) : 0;
            if (cr.location == 1) start = 0;
            NSUInteger len = MIN((NSUInteger)5, s.length - start);
            s = [s substringWithRange:NSMakeRange(start, len)];
        }
    }
    if (s.length == 0) s = @"--:--";
    if (![s isEqualToString:self.timeText ?: @""]) {
        self.timeText = s;
        if (self.timeLabel) {
            self.timeLabel.text = s;
            CGSize sz = [self.timeLabel sizeThatFits:CGSizeMake(180.0, 18.0)];
            self.timeTextWidth = sz.width;
        }
        self.needsRender = YES;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *v = touch.view;
    while (v) {
        if ([v isKindOfClass:[UIControl class]]) return NO;
        v = [v superview];
    }
    return YES;
}

// ---------------------------------------------------------------- geometry helpers
- (BOOL)isNotchStyle {
    return (self.prefIdleStyle == DPIdleStyleNotch13 || self.prefIdleStyle == DPIdleStyleNotch12);
}

- (CGFloat)compactActivityWidth {
    if (self.prefIdleStyle == DPIdleStyleNotch13) return 200.0;
    if (self.prefIdleStyle == DPIdleStyleNotch12) return 214.0;
    CGFloat w = self.prefCompactWidth + 64.0;
    if (w < 190.0) w = 190.0;
    return w;
}

- (CGFloat)cornerRadiusForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    if (expanded) return 28.0;
    if (activity == DPActivityNone) {
        if (self.prefIdleStyle == DPIdleStyleNotch13 || self.prefIdleStyle == DPIdleStyleNotch12) return 16.0;
        return DP_COMPACT_H / 2.0;
    }
    return 17.0;
}

- (CACornerMask)maskedCornersForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    if (!expanded && [self isNotchStyle]) return kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    return kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
}

- (BOOL)islandHiddenForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    return (!expanded && activity == DPActivityNone && self.prefIdleStyle == DPIdleStyleNone);
}

// ---------------------------------------------------------------- activity resolution
- (BOOL)musicAvailable {
    if (self.musicTitle.length == 0) return NO;
    if (self.musicPlaying) return YES;
    return (self.expanded && self.expandedActivity == DPActivityMusic);
}

- (BOOL)callActive {
    return self.activeCallUUID != nil;
}

- (BOOL)lowBattery {
    if (self.charging) return NO;
    if (self.batteryLevel < 0.0f) return NO;
    return (self.batteryLevel <= 0.20f);
}

- (NSArray *)activeActivities {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:4];
    if (!self.prefEnabled) return arr;
    if (self.prefCall && [self callActive]) [arr addObject:@(DPActivityCall)];
    if (self.prefTimer && self.timerState != 0) [arr addObject:@(DPActivityTimer)];
    if (self.prefMusic && self.musicPlaying && self.musicTitle.length > 0) [arr addObject:@(DPActivityMusic)];
    if (self.prefBattery) {
        if (self.charging) [arr addObject:@(DPActivityCharging)];
        else if ([self lowBattery]) [arr addObject:@(DPActivityLowBattery)];
    }
    return arr;
}

- (DPActivity)primaryAvailableActivity {
    NSArray *acts = [self activeActivities];
    if (acts.count == 0) return DPActivityNone;
    return (DPActivity)[acts[0] integerValue];
}

- (DPActivity)currentActivity {
    if (!self.prefEnabled) return DPActivityNone;
    if (self.prefNotif && self.peek) return DPActivityNotification;
    if (self.activityHidden) return DPActivityNone;
    return [self primaryAvailableActivity];
}

- (CGRect)frameForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    if (screenW < 100.0) screenW = 375.0;
    if (expanded) {
        CGFloat w = screenW - DP_EXPANDED_EAR * 2.0;   // keep left/right ears free for time chip & battery
        if (w < 220.0) w = screenW - 16.0;
        CGFloat h = 84.0;
        switch (activity) {
            case DPActivityNotification: h = 92.0; break;
            case DPActivityNone: h = 100.0; break;
            case DPActivityCharging:
            case DPActivityLowBattery: h = 74.0; break;
            default: h = 84.0; break;
        }
        return CGRectMake((screenW - w) / 2.0, DP_TOP_Y, w, h);
    }
    if (activity == DPActivityNone) {
        if (self.prefIdleStyle == DPIdleStyleNotch13) {
            return CGRectMake((screenW - 162.0) / 2.0, 0.0, 162.0, 32.0);
        }
        if (self.prefIdleStyle == DPIdleStyleNotch12) {
            return CGRectMake((screenW - 204.0) / 2.0, 0.0, 204.0, 33.0);
        }
        CGFloat w = self.prefCompactWidth;
        return CGRectMake((screenW - w) / 2.0, DP_TOP_Y, w, DP_COMPACT_H);
    }
    CGFloat w = [self compactActivityWidth];
    if ([self isNotchStyle] && w > 236.0) w = 236.0;
    NSInteger avail = MAX(0, (NSInteger)[self activeActivities].count - 1);
    NSInteger dots = MIN(self.splitCount, MIN(2, avail));
    if (dots > 0) {
        CGFloat budget = (screenW - DP_EXPANDED_EAR * 2.0) - (CGFloat)dots * 34.0; // 30pt dot + 4pt gap each
        if (w > budget) w = budget;
        if (w < 140.0) w = 140.0;
    }
    if (w > screenW - 60.0) w = screenW - 60.0;
    CGFloat y = [self isNotchStyle] ? 0.0 : DP_TOP_Y;
    return CGRectMake((screenW - w) / 2.0, y, w, DP_COMPACT_H);
}

- (NSString *)signatureForActivity:(DPActivity)activity {
    NSString *m = self.expanded ? @"e" : @"c";
    NSString *base = @"none";
    switch (activity) {
        case DPActivityNone:
            if (self.expanded) base = @"e-none";
            else base = [NSString stringWithFormat:@"c-none-%d-%d-%d", (int)self.prefCompactWidth, (int)self.prefLens, (int)self.prefIdleStyle];
            break;
        case DPActivityMusic:
            base = [NSString stringWithFormat:@"%@-music-%lu-%@-%@-%d", m, (unsigned long)self.musicArtHash, self.musicTitle ?: @"", self.musicArtist ?: @"", (int)self.musicPlaying];
            break;
        case DPActivityTimer:
            base = [NSString stringWithFormat:@"%@-timer-%ld", m, (long)self.timerState];
            break;
        case DPActivityCall:
            base = [NSString stringWithFormat:@"%@-call-%d-%d-%d", m, (int)self.activeCallIncoming, (int)self.activeCallConnected, (int)self.activeCallOutgoing];
            break;
        case DPActivityNotification:
            base = [NSString stringWithFormat:@"%@-notif-%@-%@", m, [self.peek objectForKey:@"title"] ?: @"", [self.peek objectForKey:@"section"] ?: @""];
            break;
        case DPActivityCharging:
            base = [NSString stringWithFormat:@"%@-chg", m];
            break;
        case DPActivityLowBattery:
            base = [NSString stringWithFormat:@"%@-low", m];
            break;
    }
    return [NSString stringWithFormat:@"%@|%d|%d|%d|%ld|%ld|%ld|%@", self.timeText ?: @"", (int)self.prefIdleStyle, (int)self.prefTimeChip, (int)self.activityHidden, (long)self.splitCount, (long)self.dotRightKind, (long)self.dotLeftKind, base];
}

// ---------------------------------------------------------------- render
- (void)renderAnimated:(BOOL)animated {
    if (!self.started || !self.window) return;
    self.window.hidden = !self.prefEnabled;
    if (!self.prefEnabled) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
        return;
    }

    if (self.expanded) {
        BOOL invalid = NO;
        if (self.expandedActivity == DPActivityMusic && (!self.prefMusic || ![self musicAvailable])) invalid = YES;
        if (self.expandedActivity == DPActivityCall && (!self.prefCall || ![self callActive])) invalid = YES;
        if (self.expandedActivity == DPActivityTimer && (!self.prefTimer || self.timerState == 0)) invalid = YES;
        if (self.expandedActivity == DPActivityNotification && (!self.prefNotif || !self.peek)) invalid = YES;
        if ((self.expandedActivity == DPActivityCharging || self.expandedActivity == DPActivityLowBattery) && !self.prefBattery) invalid = YES;
        if (invalid) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
    }

    NSArray *acts = [self activeActivities];
    NSInteger avail = MAX(0, (NSInteger)acts.count - 1);
    NSInteger effSplit = MIN(self.splitCount, MIN(2, avail));
    if (effSplit != self.splitCount) self.splitCount = effSplit;
    self.dotRightKind = (effSplit >= 1) ? (DPActivity)[acts[1] integerValue] : DPActivityNone;
    self.dotLeftKind = (effSplit >= 2) ? (DPActivity)[acts[2] integerValue] : DPActivityNone;

    DPActivity act = self.expanded ? self.expandedActivity : [self currentActivity];
    NSString *sig = [self signatureForActivity:act];
    BOOL changed = ![self.renderKey isEqualToString:sig];
    BOOL wasIdle = (self.renderKey == nil) || [self.renderKey rangeOfString:@"-none"].location != NSNotFound;
    BOOL hidden = [self islandHiddenForActivity:act expanded:self.expanded];
    CGRect f = [self frameForActivity:act expanded:self.expanded];

    if (changed) {
        self.renderKey = sig;
        [self rebuildContentForActivity:act finalFrame:f];
        for (UIView *v in self.island.subviews) v.alpha = 0.0;
    }

    BOOL pop = changed && !self.expanded && wasIdle && (act != DPActivityNone) && !hidden;
    if (pop) self.island.transform = CGAffineTransformMakeScale(0.92, 0.92);

    // side dots: right = 2nd activity, left = 3rd activity
    BOOL showDots = (!hidden && !self.expanded && act != DPActivityNone && act != DPActivityNotification);
    CGRect rDotFrame = CGRectMake(CGRectGetMaxX(f) + 4.0, f.origin.y + (f.size.height - 30.0) / 2.0, 30.0, 30.0);
    CGRect lDotFrame = CGRectMake(f.origin.x - 34.0, f.origin.y + (f.size.height - 30.0) / 2.0, 30.0, 30.0);
    BOOL showR = showDots && (self.dotRightKind != DPActivityNone);
    BOOL showL = showDots && (self.dotLeftKind != DPActivityNone);
    if (showR) {
        [self configureDot:self.dotRight activity:self.dotRightKind frame:rDotFrame];
        self.dotRight.hidden = NO;
        self.dotRight.alpha = 0.0;
        self.dotRight.transform = CGAffineTransformMakeScale(0.4, 0.4);
    }
    if (showL) {
        [self configureDot:self.dotLeft activity:self.dotLeftKind frame:lDotFrame];
        self.dotLeft.hidden = NO;
        self.dotLeft.alpha = 0.0;
        self.dotLeft.transform = CGAffineTransformMakeScale(0.4, 0.4);
    }

    // status-bar time chip: sits left of the left-most island element, slides left as the island widens
    BOOL chipVisible = (!hidden && self.prefTimeChip);
    CGFloat chipAnchorX = showL ? lDotFrame.origin.x : f.origin.x;
    CGFloat chipMaxX = chipAnchorX - 8.0;
    if (chipMaxX < 34.0) chipMaxX = 34.0;
    CGFloat chipW = MAX(40.0, self.timeTextWidth + 14.0);
    if (chipW > chipMaxX - 2.0) chipW = MAX(30.0, chipMaxX - 2.0);
    CGRect chipFrame = CGRectMake(chipMaxX - chipW, 1.0, chipW, 20.0);

    void (^apply)(void) = ^{
        self.island.hidden = hidden;
        if (!hidden) {
            self.island.frame = f;
            self.island.layer.cornerRadius = [self cornerRadiusForActivity:act expanded:self.expanded];
            self.island.layer.maskedCorners = [self maskedCornersForActivity:act expanded:self.expanded];
        }
        if (pop) self.island.transform = CGAffineTransformIdentity;
        if (changed) {
            for (UIView *v in self.island.subviews) v.alpha = 1.0;
        }
        if (showR) {
            self.dotRight.frame = rDotFrame;
            self.dotRight.alpha = 1.0;
            self.dotRight.transform = CGAffineTransformIdentity;
        } else if (self.dotRight && !self.dotRight.hidden) {
            self.dotRight.hidden = YES;
        }
        if (showL) {
            self.dotLeft.frame = lDotFrame;
            self.dotLeft.alpha = 1.0;
            self.dotLeft.transform = CGAffineTransformIdentity;
        } else if (self.dotLeft && !self.dotLeft.hidden) {
            self.dotLeft.hidden = YES;
        }
        if (self.timeChip) {
            if (chipVisible) self.timeChip.frame = chipFrame;
            self.timeChip.alpha = chipVisible ? 1.0 : 0.0;
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.44 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.5 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:apply completion:nil];
    } else {
        apply();
    }
}

- (void)rebuildContentForActivity:(DPActivity)activity finalFrame:(CGRect)f {
    [self.island.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    self.tickLabel = nil;
    self.battLabel = nil;
    self.eqView = nil;
    self.battView = nil;
    CGFloat w = f.size.width, h = f.size.height;
    if (!self.expanded) {
        switch (activity) {
            case DPActivityNone: [self buildCompactEmptyWidth:w height:h]; break;
            case DPActivityMusic: [self buildCompactMusicWidth:w height:h]; break;
            case DPActivityTimer: [self buildCompactTimerWidth:w height:h]; break;
            case DPActivityCall: [self buildCompactCallWidth:w height:h]; break;
            case DPActivityCharging: [self buildCompactBatteryCharging:YES width:w height:h]; break;
            case DPActivityLowBattery: [self buildCompactBatteryCharging:NO width:w height:h]; break;
            case DPActivityNotification: [self buildCompactNotificationWidth:w height:h]; break;
        }
        return;
    }
    switch (activity) {
        case DPActivityMusic: [self buildExpandedMusicWidth:w height:h]; break;
        case DPActivityTimer: [self buildExpandedTimerWidth:w height:h]; break;
        case DPActivityCall: [self buildExpandedCallWidth:w height:h]; break;
        case DPActivityCharging: [self buildExpandedBatteryCharging:YES width:w height:h]; break;
        case DPActivityLowBattery: [self buildExpandedBatteryCharging:NO width:w height:h]; break;
        case DPActivityNotification: [self buildExpandedNotificationWidth:w height:h]; break;
        case DPActivityNone:
        default: [self buildExpandedHubWidth:w height:h]; break;
    }
}

// ---------------------------------------------------------------- icon helpers
- (UIImageView *)iconViewWithImage:(UIImage *)image frame:(CGRect)frame radius:(CGFloat)radius fallback:(NSString *)fallback fontSize:(CGFloat)fontSize {
    UIImageView *iv = [[UIImageView alloc] initWithFrame:frame];
    iv.backgroundColor = dpFill();
    iv.layer.cornerRadius = radius;
    iv.clipsToBounds = YES;
    iv.contentMode = UIViewContentModeScaleAspectFill;
    if (image) {
        iv.image = image;
    } else {
        UILabel *l = dpLabel([UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold], [UIColor colorWithWhite:0.85 alpha:1.0]);
        l.textAlignment = NSTextAlignmentCenter;
        l.text = fallback.length ? [fallback substringToIndex:1] : @"♪";
        l.frame = iv.bounds;
        [iv addSubview:l];
    }
    return iv;
}

// ---------------------------------------------------------------- compact builders
- (void)buildCompactEmptyWidth:(CGFloat)w height:(CGFloat)h {
    if ([self isNotchStyle]) {
        CGFloat sw = (self.prefIdleStyle == DPIdleStyleNotch13) ? 54.0 : 62.0;
        UIView *slot = [[UIView alloc] initWithFrame:CGRectMake((w - sw) / 2.0, 10.0, sw, 6.0)];
        slot.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];
        slot.layer.cornerRadius = 3.0;
        [self.island addSubview:slot];

        UIView *lens = [[UIView alloc] initWithFrame:CGRectMake(w - 36.0, (h - 11.0) / 2.0, 11.0, 11.0)];
        lens.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.11 alpha:1.0];
        lens.layer.cornerRadius = 5.5;
        lens.layer.borderWidth = 1.0;
        lens.layer.borderColor = [UIColor colorWithWhite:0.16 alpha:1.0].CGColor;
        [self.island addSubview:lens];

        UIView *glint = [[UIView alloc] initWithFrame:CGRectMake(2.5, 2.5, 3.5, 3.5)];
        glint.backgroundColor = [UIColor colorWithWhite:0.26 alpha:1.0];
        glint.layer.cornerRadius = 1.75;
        [lens addSubview:glint];
        return;
    }
    if (!self.prefLens) return;
    UIView *lens = [[UIView alloc] initWithFrame:CGRectMake(w - 24.0, (h - 13.0) / 2.0, 13.0, 13.0)];
    lens.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];
    lens.layer.cornerRadius = 6.5;
    lens.layer.borderWidth = 1.0;
    lens.layer.borderColor = [UIColor colorWithWhite:0.17 alpha:1.0].CGColor;
    [self.island addSubview:lens];
    UIView *glint = [[UIView alloc] initWithFrame:CGRectMake(3.0, 3.0, 4.0, 4.0)];
    glint.backgroundColor = [UIColor colorWithWhite:0.30 alpha:1.0];
    glint.layer.cornerRadius = 2.0;
    [lens addSubview:glint];
}

- (void)buildCompactMusicWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat artSize = 24.0;
    UIImageView *art = [self iconViewWithImage:self.musicArt frame:CGRectMake(10.0, (h - artSize) / 2.0, artSize, artSize) radius:6.0 fallback:@"♪" fontSize:13.0];
    [self.island addSubview:art];
    UILabel *title = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], [UIColor whiteColor]);
    title.frame = CGRectMake(40.0, 0, w - 40.0 - 36.0, h);
    title.center = CGPointMake(title.center.x, h / 2.0);
    title.text = self.musicTitle;
    [self.island addSubview:title];
    DPEqualizerView *eq = [[DPEqualizerView alloc] initWithFrame:CGRectMake(w - 28.0, (h - 14.0) / 2.0, 18.0, 14.0)];
    eq.playing = self.musicPlaying;
    [self.island addSubview:eq];
    [eq advance];
    self.eqView = eq;
}

- (void)buildCompactTimerWidth:(CGFloat)w height:(CGFloat)h {
    UILabel *tag = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold], dpOrange());
    tag.text = @"计时";
    tag.frame = CGRectMake(14.0, 0, 34.0, h);
    tag.center = CGPointMake(tag.center.x, h / 2.0);
    [self.island addSubview:tag];
    UILabel *t = dpLabel(dpMono(15.0, UIFontWeightSemibold), [UIColor whiteColor]);
    t.textAlignment = NSTextAlignmentRight;
    t.frame = CGRectMake(w - 104.0, 0, 90.0, h);
    t.center = CGPointMake(t.center.x, h / 2.0);
    t.text = [self timerString];
    [self.island addSubview:t];
    self.tickLabel = t;
}

- (void)buildCompactCallWidth:(CGFloat)w height:(CGFloat)h {
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(14.0, (h - 8.0) / 2.0, 8.0, 8.0)];
    dot.backgroundColor = dpGreen();
    dot.layer.cornerRadius = 4.0;
    [self.island addSubview:dot];
    UILabel *tag = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold], [UIColor whiteColor]);
    tag.text = self.activeCallConnected ? @"通话中" : (self.activeCallIncoming ? @"来电" : @"呼叫中");
    tag.frame = CGRectMake(28.0, 0, 64.0, h);
    tag.center = CGPointMake(tag.center.x, h / 2.0);
    [self.island addSubview:tag];
    UILabel *t = dpLabel(dpMono(14.0, UIFontWeightMedium), dpGrayText());
    t.textAlignment = NSTextAlignmentRight;
    t.frame = CGRectMake(w - 96.0, 0, 82.0, h);
    t.center = CGPointMake(t.center.x, h / 2.0);
    t.text = self.activeCallConnected ? [self callElapsedString] : @"";
    [self.island addSubview:t];
    self.tickLabel = t;
}

- (void)buildCompactBatteryCharging:(BOOL)charging width:(CGFloat)w height:(CGFloat)h {
    UIColor *tint = charging ? dpGreen() : dpRed();
    DPBatteryView *bv = [[DPBatteryView alloc] initWithFrame:CGRectMake(12.0, (h - 13.0) / 2.0, 24.0, 13.0)];
    bv.backgroundColor = [UIColor clearColor];
    bv.tint = tint;
    bv.level = self.batteryLevel;
    bv.charging = charging;
    [self.island addSubview:bv];
    self.battView = bv;
    UILabel *t = dpLabel(dpMono(14.0, UIFontWeightSemibold), tint);
    t.textAlignment = NSTextAlignmentRight;
    t.frame = CGRectMake(w - 62.0, 0, 50.0, h);
    t.center = CGPointMake(t.center.x, h / 2.0);
    int pct = (int)roundf((self.batteryLevel < 0 ? 0.0f : self.batteryLevel) * 100.0f);
    t.text = [NSString stringWithFormat:@"%d%%", pct];
    [self.island addSubview:t];
    self.battLabel = t;
}

- (void)buildCompactNotificationWidth:(CGFloat)w height:(CGFloat)h {
    NSString *section = [self.peek objectForKey:@"section"];
    UIImage *icon = [self appIconForBundleID:section];
    NSString *title = [self.peek objectForKey:@"title"];
    UIImageView *iv = [self iconViewWithImage:icon frame:CGRectMake(10.0, (h - 24.0) / 2.0, 24.0, 24.0) radius:6.0 fallback:title fontSize:13.0];
    [self.island addSubview:iv];
    UILabel *l = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], [UIColor whiteColor]);
    l.frame = CGRectMake(40.0, 0, w - 40.0 - 14.0, h);
    l.center = CGPointMake(l.center.x, h / 2.0);
    l.text = title;
    [self.island addSubview:l];
}

// ---------------------------------------------------------------- expanded builders (compact 235pt wide layout)
- (void)buildExpandedMusicWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat artSize = 42.0;
    UIImageView *art = [self iconViewWithImage:self.musicArt frame:CGRectMake(10.0, (h - artSize) / 2.0, artSize, artSize) radius:11.0 fallback:@"♪" fontSize:22.0];
    [self.island addSubview:art];

    UILabel *title = dpLabel([UIFont systemFontOfSize:14.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(60.0, 14.0, w - 60.0 - 78.0, 19.0);
    title.text = self.musicTitle.length ? self.musicTitle : @"未知歌曲";
    [self.island addSubview:title];

    UILabel *artist = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular], dpGrayText());
    artist.frame = CGRectMake(60.0, 34.0, w - 60.0 - 78.0, 15.0);
    artist.text = self.musicArtist.length ? self.musicArtist : @"未知艺术家";
    [self.island addSubview:artist];

    UILabel *status = dpLabel([UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.52 alpha:1.0]);
    status.frame = CGRectMake(60.0, 51.0, 100.0, 13.0);
    status.text = self.musicPlaying ? @"正在播放" : @"已暂停";
    [self.island addSubview:status];

    DPControlButton *play = [DPControlButton glyphButton:(self.musicPlaying ? DPGlyphPause : DPGlyphPlay) background:dpFill() foreground:[UIColor whiteColor] diameter:30.0];
    play.center = CGPointMake(w - 56.0, h / 2.0);
    [play addTarget:self action:@selector(mediaPlayPause) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:play];

    DPControlButton *next = [DPControlButton glyphButton:DPGlyphNext background:dpFill() foreground:[UIColor whiteColor] diameter:30.0];
    next.center = CGPointMake(w - 22.0, h / 2.0);
    [next addTarget:self action:@selector(mediaNext) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:next];
}

- (void)buildExpandedTimerWidth:(CGFloat)w height:(CGFloat)h {
    if (self.timerState == 2) {
        UILabel *title = dpLabel([UIFont systemFontOfSize:18.0 weight:UIFontWeightBold], [UIColor whiteColor]);
        title.frame = CGRectMake(12.0, 16.0, 100.0, 24.0);
        title.text = @"计时结束";
        [self.island addSubview:title];

        UILabel *sub = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], dpOrange());
        sub.frame = CGRectMake(12.0, 42.0, 100.0, 16.0);
        sub.text = @"时间到";
        [self.island addSubview:sub];

        DPControlButton *again = [DPControlButton textButton:@"再来一次" background:dpFill() foreground:dpOrange() size:CGSizeMake(64.0, 30.0) fontSize:12.0];
        again.center = CGPointMake(w - 102.0, h / 2.0);
        [again addTarget:self action:@selector(timerRestart) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:again];

        DPControlButton *close = [DPControlButton textButton:@"关闭" background:dpFill() foreground:[UIColor whiteColor] size:CGSizeMake(48.0, 30.0) fontSize:12.0];
        close.center = CGPointMake(w - 30.0, h / 2.0);
        [close addTarget:self action:@selector(timerCancel) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:close];
        return;
    }

    UILabel *t = dpLabel(dpMono(30.0, UIFontWeightSemibold), [UIColor whiteColor]);
    t.frame = CGRectMake(12.0, 10.0, 140.0, 38.0);
    t.text = [self timerString];
    [self.island addSubview:t];
    self.tickLabel = t;

    UILabel *sub = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium], dpOrange());
    sub.frame = CGRectMake(12.0, 50.0, 100.0, 16.0);
    sub.text = @"计时中";
    [self.island addSubview:sub];

    DPControlButton *add = [DPControlButton textButton:@"+1分" background:dpFill() foreground:dpOrange() size:CGSizeMake(46.0, 30.0) fontSize:12.0];
    add.center = CGPointMake(w - 88.0, h / 2.0);
    [add addTarget:self action:@selector(timerAddMinute) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:add];

    DPControlButton *stop = [DPControlButton textButton:@"结束" background:[UIColor colorWithRed:0.24 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(44.0, 30.0) fontSize:12.0];
    stop.center = CGPointMake(w - 28.0, h / 2.0);
    [stop addTarget:self action:@selector(timerCancel) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:stop];
}

- (void)buildExpandedCallWidth:(CGFloat)w height:(CGFloat)h {
    UILabel *title = dpLabel([UIFont systemFontOfSize:17.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(14.0, 14.0, w - 130.0, 22.0);
    title.text = self.activeCallConnected ? @"通话中" : (self.activeCallIncoming ? @"来电" : @"正在呼叫");
    [self.island addSubview:title];

    UILabel *sub = dpLabel([UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium], dpGrayText());
    sub.frame = CGRectMake(14.0, 40.0, w - 120.0, 18.0);
    if (self.activeCallConnected) {
        sub.font = dpMono(15.0, UIFontWeightMedium);
        sub.text = [self callElapsedString];
        self.tickLabel = sub;
    } else if (self.activeCallIncoming) {
        sub.text = @"灵动半岛来电提醒";
    } else {
        sub.text = @"等待对方接听…";
    }
    [self.island addSubview:sub];

    if (self.activeCallIncoming && !self.activeCallConnected) {
        DPControlButton *decline = [DPControlButton textButton:@"拒绝" background:[UIColor colorWithRed:0.25 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(48.0, 30.0) fontSize:12.0];
        decline.center = CGPointMake(w - 88.0, h / 2.0);
        [decline addTarget:self action:@selector(declineCall) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:decline];

        DPControlButton *answer = [DPControlButton textButton:@"接听" background:[UIColor colorWithRed:0.11 green:0.26 blue:0.16 alpha:1.0] foreground:dpGreen() size:CGSizeMake(48.0, 30.0) fontSize:12.0];
        answer.center = CGPointMake(w - 28.0, h / 2.0);
        [answer addTarget:self action:@selector(answerCall) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:answer];
    } else {
        DPControlButton *end = [DPControlButton textButton:@"挂断" background:[UIColor colorWithRed:0.25 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(54.0, 30.0) fontSize:12.0];
        end.center = CGPointMake(w - 34.0, h / 2.0);
        [end addTarget:self action:@selector(endCall) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:end];
    }
}

- (void)buildExpandedBatteryCharging:(BOOL)charging width:(CGFloat)w height:(CGFloat)h {
    UIColor *tint = charging ? dpGreen() : dpRed();
    DPBatteryView *bv = [[DPBatteryView alloc] initWithFrame:CGRectMake(14.0, (h - 22.0) / 2.0, 40.0, 22.0)];
    bv.backgroundColor = [UIColor clearColor];
    bv.tint = tint;
    bv.level = self.batteryLevel;
    bv.charging = charging;
    [self.island addSubview:bv];
    self.battView = bv;

    int pct = (int)roundf((self.batteryLevel < 0 ? 0.0f : self.batteryLevel) * 100.0f);
    UILabel *big = dpLabel(dpMono(28.0, UIFontWeightBold), tint);
    big.frame = CGRectMake(62.0, 10.0, 100.0, 34.0);
    big.text = [NSString stringWithFormat:@"%d%%", pct];
    [self.island addSubview:big];
    self.tickLabel = big;

    UILabel *sub = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], dpGrayText());
    sub.frame = CGRectMake(62.0, 44.0, w - 72.0, 16.0);
    sub.text = charging ? @"正在充电" : @"电量不足，请及时充电";
    [self.island addSubview:sub];
}

- (void)buildExpandedNotificationWidth:(CGFloat)w height:(CGFloat)h {
    NSString *section = [self.peek objectForKey:@"section"];
    NSString *titleText = [self.peek objectForKey:@"title"];
    NSString *message = [self.peek objectForKey:@"message"];
    UIImage *icon = [self appIconForBundleID:section];
    UIImageView *iv = [self iconViewWithImage:icon frame:CGRectMake(10.0, 26.0, 40.0, 40.0) radius:10.0 fallback:titleText fontSize:19.0];
    [self.island addSubview:iv];

    UILabel *now = dpLabel([UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.52 alpha:1.0]);
    now.textAlignment = NSTextAlignmentRight;
    now.text = @"现在";
    now.frame = CGRectMake(w - 52.0, 15.0, 42.0, 14.0);
    [self.island addSubview:now];

    UILabel *title = dpLabel([UIFont systemFontOfSize:14.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(58.0, 14.0, w - 58.0 - 46.0, 19.0);
    title.text = titleText;
    [self.island addSubview:title];

    UILabel *msg = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular], [UIColor colorWithRed:0.78 green:0.78 blue:0.80 alpha:1.0]);
    msg.numberOfLines = 2;
    msg.lineBreakMode = NSLineBreakByTruncatingTail;
    msg.frame = CGRectMake(58.0, 34.0, w - 58.0 - 10.0, 34.0);
    msg.text = message.length ? message : @" ";
    [self.island addSubview:msg];

    UILabel *app = dpLabel([UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.52 alpha:1.0]);
    app.frame = CGRectMake(58.0, 70.0, 150.0, 13.0);
    app.text = [self appNameForBundleID:section];
    [self.island addSubview:app];
}

- (void)buildExpandedHubWidth:(CGFloat)w height:(CGFloat)h {
    UILabel *title = dpLabel([UIFont systemFontOfSize:16.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(14.0, 10.0, 140.0, 20.0);
    title.text = @"灵动半岛";
    [self.island addSubview:title];

    UILabel *hint = dpLabel([UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.48 alpha:1.0]);
    hint.textAlignment = NSTextAlignmentRight;
    hint.frame = CGRectMake(w - 140.0, 12.0, 128.0, 14.0);
    hint.text = @"点按空白处收起";
    [self.island addSubview:hint];

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    [df setDateFormat:@"M月d日 EEEE"];
    UILabel *date = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], dpGrayText());
    date.frame = CGRectMake(14.0, 32.0, w - 28.0, 16.0);
    date.text = [NSString stringWithFormat:@"%@ · 点下方开始计时", [df stringFromDate:[NSDate date]]];
    [self.island addSubview:date];

    NSArray *titles = @[@"1分", @"3分", @"5分", @"10分", @"15分"];
    NSArray *minutes = @[@1.0, @3.0, @5.0, @10.0, @15.0];
    CGFloat startX = 10.0, gap = 4.0;
    CGFloat btnW = (w - startX * 2.0 - gap * 4.0) / 5.0;
    CGFloat y = 56.0;
    for (NSUInteger i = 0; i < titles.count; i++) {
        DPControlButton *b = [DPControlButton textButton:titles[i] background:dpFill() foreground:dpOrange() size:CGSizeMake(btnW, 30.0) fontSize:11.0];
        b.frame = CGRectMake(startX + (CGFloat)i * (btnW + gap), y, btnW, 30.0);
        b.tag = (NSInteger)i;
        objc_setAssociatedObject(b, "dpMinutes", minutes[i], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [b addTarget:self action:@selector(openTimerPreset:) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:b];
    }
}

// ---------------------------------------------------------------- interactions
// 轻点：有活动 → 打开对应 App；空闲 → 展开快速面板；已展开 / 已隐藏 → 收起或恢复
- (void)onIslandTap:(UITapGestureRecognizer *)recognizer {
    if (!self.prefEnabled) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.expanded) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
        self.expandTime = now;
        [self renderAnimated:YES];
        return;
    }
    if (self.activityHidden) {
        self.activityHidden = NO;
        self.expandTime = now;
        self.needsRender = YES;
        [self renderAnimated:YES];
        return;
    }
    DPActivity cur = [self currentActivity];
    if (cur != DPActivityNone) {
        self.expandTime = now;
        [self openAppForActivity:cur];
    } else {
        self.expanded = YES;
        self.expandedActivity = DPActivityNone;
        self.expandTime = now;
        [self renderAnimated:YES];
    }
}

// 长按：展开活动详情
- (void)onIslandLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    if (!self.prefEnabled) return;
    self.activityHidden = NO;
    if (!self.expanded) {
        DPActivity prim = [self currentActivity];
        if (prim == DPActivityNone) prim = [self primaryAvailableActivity];
        self.expanded = YES;
        self.expandedActivity = prim;
    }
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    [self renderAnimated:YES];
}

// 向上滑动：收起已展开的详情
- (void)onIslandSwipeUp:(UISwipeGestureRecognizer *)recognizer {
    if (!self.prefEnabled) return;
    if (self.expanded) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
        self.expandTime = [NSDate timeIntervalSinceReferenceDate];
        [self renderAnimated:YES];
    }
}

// 从右向左滑：隐藏后恢复显示；未隐藏且还有可拆出的活动时，向外滑出下一个圆点
- (void)onIslandSwipeLeft:(UISwipeGestureRecognizer *)recognizer {
    if (!self.prefEnabled || self.expanded) return;
    if (self.activityHidden) {
        self.activityHidden = NO;
        self.expandTime = [NSDate timeIntervalSinceReferenceDate];
        [self renderAnimated:YES];
        return;
    }
    DPActivity cur = [self currentActivity];
    if (cur == DPActivityNone) return;
    NSInteger avail = MAX(0, (NSInteger)[self activeActivities].count - 1);
    NSInteger maxSplit = MIN(2, avail);
    if (self.splitCount < maxSplit) {
        self.splitCount++;
        [self renderAnimated:YES];
        return;
    }
    self.activityHidden = YES;
    self.splitCount = 0;
    [self renderAnimated:YES];
}

// 从左向右滑：未拆分时先向外滑出右侧圆点；否则视为从左侧向内滑，暂时隐藏活动
- (void)onIslandSwipeRight:(UISwipeGestureRecognizer *)recognizer {
    if (!self.prefEnabled || self.expanded) return;
    if (self.activityHidden) return;
    DPActivity cur = [self currentActivity];
    if (cur == DPActivityNone) return;
    NSInteger avail = MAX(0, (NSInteger)[self activeActivities].count - 1);
    NSInteger maxSplit = MIN(2, avail);
    if (self.splitCount == 0 && maxSplit >= 1) {
        self.splitCount = 1;
        [self renderAnimated:YES];
        return;
    }
    self.activityHidden = YES;
    self.splitCount = 0;
    [self renderAnimated:YES];
}

// 轻点圆点：展开该活动详情
- (void)onDotTap:(UITapGestureRecognizer *)recognizer {
    if (!self.prefEnabled) return;
    NSNumber *kindNum = objc_getAssociatedObject(recognizer.view, "dpDotKind");
    DPActivity kind = kindNum ? (DPActivity)[kindNum integerValue] : DPActivityNone;
    if (kind == DPActivityNone) return;
    self.activityHidden = NO;
    self.expanded = YES;
    self.expandedActivity = kind;
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    [self renderAnimated:YES];
}

// 拖动圆点：拖到胶囊上（或胶囊附近）即收回胶囊
- (void)onDotPan:(UIPanGestureRecognizer *)recognizer {
    UIView *dot = recognizer.view;
    if (!self.prefEnabled) return;
    CGPoint tr = [recognizer translationInView:dot.superview];
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        dot.transform = CGAffineTransformIdentity;
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        dot.transform = CGAffineTransformMakeTranslation(tr.x, tr.y);
    } else if (recognizer.state == UIGestureRecognizerStateEnded || recognizer.state == UIGestureRecognizerStateCancelled) {
        CGPoint moved = CGPointMake(dot.center.x + tr.x, dot.center.y + tr.y);
        CGRect hit = CGRectInset(self.island.frame, -12.0, -12.0);
        if (CGRectContainsPoint(hit, moved) && self.splitCount > 0) {
            self.splitCount--;
            self.expandTime = [NSDate timeIntervalSinceReferenceDate];
        }
        dot.transform = CGAffineTransformIdentity;
        self.needsRender = YES;
        [self renderAnimated:YES];
    }
}

- (UIView *)dotContentViewForActivity:(DPActivity)activity {
    switch (activity) {
        case DPActivityMusic: {
            DPGlyphView *g = [[DPGlyphView alloc] initWithFrame:CGRectMake(0, 0, 16.0, 16.0)];
            g.glyph = DPGlyphPlay;
            g.tint = [UIColor whiteColor];
            g.backgroundColor = [UIColor clearColor];
            return g;
        }
        case DPActivityTimer: {
            UILabel *l = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightBold], dpOrange());
            l.text = @"计";
            l.textAlignment = NSTextAlignmentCenter;
            l.frame = CGRectMake(0, 0, 16.0, 16.0);
            return l;
        }
        case DPActivityCall: {
            UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12.0, 12.0)];
            v.backgroundColor = dpGreen();
            v.layer.cornerRadius = 6.0;
            return v;
        }
        case DPActivityCharging:
        case DPActivityLowBattery: {
            DPBatteryView *b = [[DPBatteryView alloc] initWithFrame:CGRectMake(0, 0, 18.0, 10.0)];
            b.backgroundColor = [UIColor clearColor];
            b.tint = (activity == DPActivityCharging) ? dpGreen() : dpRed();
            b.level = self.batteryLevel < 0 ? 0.0 : self.batteryLevel;
            b.charging = (activity == DPActivityCharging);
            return b;
        }
        default: {
            UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8.0, 8.0)];
            v.backgroundColor = [UIColor whiteColor];
            v.layer.cornerRadius = 4.0;
            return v;
        }
    }
}

- (void)configureDot:(UIView *)dot activity:(DPActivity)activity frame:(CGRect)frame {
    dot.frame = frame;
    dot.backgroundColor = [UIColor blackColor];
    dot.layer.cornerRadius = 15.0;
    dot.layer.borderWidth = 1.0;
    dot.layer.borderColor = [UIColor colorWithWhite:0.14 alpha:1.0].CGColor;
    dot.clipsToBounds = YES;
    NSNumber *old = objc_getAssociatedObject(dot, "dpDotKind");
    if (old && [old integerValue] == (NSInteger)activity && dot.subviews.count > 0) return;
    objc_setAssociatedObject(dot, "dpDotKind", @((NSInteger)activity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [dot.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    UIView *c = [self dotContentViewForActivity:activity];
    c.userInteractionEnabled = NO;
    c.center = CGPointMake(15.0, 15.0);
    [dot addSubview:c];
}

- (void)openAppForActivity:(DPActivity)activity {
    NSString *bid = nil;
    switch (activity) {
        case DPActivityMusic: bid = self.musicBundleID.length ? self.musicBundleID : @"com.apple.Music"; break;
        case DPActivityTimer: bid = @"com.apple.mobiletimer"; break;
        case DPActivityCall: bid = @"com.apple.mobilephone"; break;
        case DPActivityNotification: bid = [self.peek objectForKey:@"section"]; break;
        case DPActivityCharging:
        case DPActivityLowBattery: bid = @"com.apple.Preferences"; break;
        default: bid = nil; break;
    }
    if (bid.length) [self openBundleID:bid];
}

- (void)openBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;
    @try {
        Class ws = NSClassFromString(@"LSApplicationWorkspace");
        SEL defSel = sel_registerName("defaultWorkspace");
        SEL openSel = sel_registerName("openApplicationWithBundleID:");
        if (ws && [ws respondsToSelector:defSel]) {
            id w = ((id (*)(id, SEL))objc_msgSend)((id)ws, defSel);
            if (w && [w respondsToSelector:openSel]) {
                ((BOOL (*)(id, SEL, id))objc_msgSend)(w, openSel, bundleID);
                return;
            }
        }
        Class ctrl = NSClassFromString(@"SBApplicationController");
        SEL sharedSel = sel_registerName("sharedInstance");
        if (ctrl && [ctrl respondsToSelector:sharedSel]) {
            id inst = ((id (*)(id, SEL))objc_msgSend)((id)ctrl, sharedSel);
            SEL appSel = sel_registerName("applicationWithBundleIdentifier:");
            if (inst && [inst respondsToSelector:appSel]) {
                id app = ((id (*)(id, SEL, id))objc_msgSend)(inst, appSel, bundleID);
                SEL launchSel = sel_registerName("launch");
                if (app && [app respondsToSelector:launchSel]) {
                    ((void (*)(id, SEL))objc_msgSend)(app, launchSel);
                }
            }
        }
    } @catch (NSException *exception) {
    }
}

- (void)timerPresetTapped:(DPControlButton *)sender {
    id m = objc_getAssociatedObject(sender, "dpMinutes");
    if ([m respondsToSelector:@selector(doubleValue)]) {
        [self startTimerMinutes:[m doubleValue]];
    }
}

- (void)openTimerPreset:(DPControlButton *)sender {
    [self timerPresetTapped:sender];
}

// ---------------------------------------------------------------- media
- (void)setupMedia {
    if (self.mediaSetup) return;
    self.mediaSetup = YES;
    dpLoadMediaRemote();
    if (dpMRRegister) dpMRRegister(dispatch_get_main_queue());
    NSArray *names = @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                       @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                       @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *n in names) {
        [nc addObserver:self selector:@selector(refreshMedia) name:n object:nil];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self, dpDarwinNotify, (__bridge CFStringRef)n, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    [self refreshMedia];
}

- (void)refreshMedia {
    if (!dpMRGetInfo) return;
    __weak DIIsland *weakSelf = self;
    dpMRGetInfo(dispatch_get_main_queue(), ^(CFDictionaryRef info) {
        DIIsland *ss = weakSelf;
        if (!ss) return;
        NSDictionary *d = (__bridge NSDictionary *)info;
        NSString *title = @"";
        NSString *artist = @"";
        NSData *art = nil;
        double rate = 0.0;
        if ([d isKindOfClass:[NSDictionary class]]) {
            id t = dpMRKeyTitle ? d[dpMRKeyTitle] : nil;
            if ([t isKindOfClass:[NSString class]]) title = t;
            id a = dpMRKeyArtist ? d[dpMRKeyArtist] : nil;
            if ([a isKindOfClass:[NSString class]]) artist = a;
            id ad = dpMRKeyArtwork ? d[dpMRKeyArtwork] : nil;
            if ([ad isKindOfClass:[NSData class]]) art = ad;
            id r = dpMRKeyRate ? d[dpMRKeyRate] : nil;
            if ([r respondsToSelector:@selector(doubleValue)]) rate = [r doubleValue];
            id b1 = dpMRKeyBundleID ? d[dpMRKeyBundleID] : nil;
            if ([b1 isKindOfClass:[NSString class]]) {
                ss.musicBundleID = b1;
            } else {
                id b2 = dpMRKeyBundleID2 ? d[dpMRKeyBundleID2] : nil;
                if ([b2 isKindOfClass:[NSString class]]) ss.musicBundleID = b2;
            }
        }
        __block BOOL changed = NO;
        if (![title isEqualToString:ss.musicTitle ?: @""] || ![artist isEqualToString:ss.musicArtist ?: @""]) {
            ss.musicTitle = title;
            ss.musicArtist = artist;
            changed = YES;
        }
        NSUInteger nh = art.length ? (art.length * 131 + 7) : 0;
        if (nh != ss.musicArtHash) {
            ss.musicArtHash = nh;
            ss.musicArt = art.length ? [UIImage imageWithData:art] : nil;
            changed = YES;
        }
        void (^apply)(BOOL) = ^(BOOL playing) {
            DIIsland *s2 = weakSelf;
            if (!s2) return;
            BOOL p = playing && (s2.musicTitle.length > 0);
            if (p != s2.musicPlaying) {
                s2.musicPlaying = p;
                if (p) s2.activityHidden = NO;
                changed = YES;
            }
            if (changed) {
                s2.needsRender = YES;
                if (p && s2.expanded && s2.expandedActivity == DPActivityMusic) {
                    s2.expandTime = [NSDate timeIntervalSinceReferenceDate];
                }
            }
        };
        if (dpMRIsPlaying) {
            dpMRIsPlaying(dispatch_get_main_queue(), ^(Boolean p) {
                apply(p ? YES : NO);
            });
        } else {
            apply(rate > 0.0);
        }
    });
}

- (void)bumpExpandTime {
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
}

- (void)mediaPlayPause {
    if (dpMRSend) dpMRSend(2, NULL);
    [self bumpExpandTime];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[DIIsland shared] refreshMedia];
    });
}

- (void)mediaNext {
    if (dpMRSend) dpMRSend(4, NULL);
    [self bumpExpandTime];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[DIIsland shared] refreshMedia];
    });
}

// ---------------------------------------------------------------- call
- (void)setupCalls {
    if (self.callObserver) return;
    self.callObserver = [[CXCallObserver alloc] init];
    [self.callObserver setDelegate:self queue:dispatch_get_main_queue()];
}

- (void)callObserver:(CXCallObserver *)callObserver callChanged:(CXCall *)call {
    [self recomputeActiveCall];
    self.needsRender = YES;
}

- (void)recomputeActiveCall {
    CXCall *connected = nil, *incoming = nil, *outgoing = nil;
    for (CXCall *c in self.callObserver.calls) {
        if (c.hasEnded) continue;
        if (c.hasConnected) connected = c;
        else if (!c.isOutgoing) incoming = c;
        else outgoing = c;
    }
    CXCall *pick = connected ?: incoming ?: outgoing;
    if (!pick) {
        self.activeCallUUID = nil;
        self.activeCallConnected = NO;
        self.activeCallIncoming = NO;
        self.activeCallOutgoing = NO;
        self.callConnectedDate = nil;
        if (![self.callStateKey isEqualToString:@"none"]) {
            self.callStateKey = @"none";
            if (self.expanded && self.expandedActivity == DPActivityCall) {
                self.expanded = NO;
                self.expandedActivity = DPActivityNone;
            }
            self.needsRender = YES;
        }
        return;
    }
    BOOL isIncomingNow = (!pick.hasConnected && !pick.isOutgoing && !pick.hasEnded);
    self.activeCallUUID = pick.UUID;
    self.activeCallIncoming = isIncomingNow;
    self.activeCallConnected = pick.hasConnected;
    self.activeCallOutgoing = pick.isOutgoing && !pick.hasConnected;
    NSString *key = [NSString stringWithFormat:@"%@-%d-%d-%d", pick.UUID.UUIDString, (int)isIncomingNow, (int)pick.hasConnected, (int)pick.isOutgoing];
    if (![key isEqualToString:self.callStateKey ?: @""]) {
        self.callStateKey = key;
        self.activityHidden = NO;
        if (pick.hasConnected) {
            if (!self.callConnectedDate) self.callConnectedDate = [NSDate date];
        } else {
            self.callConnectedDate = nil;
        }
        if (self.prefEnabled && self.prefCall) {
            self.expanded = YES;
            self.expandedActivity = DPActivityCall;
            self.expandTime = [NSDate timeIntervalSinceReferenceDate];
        }
        self.needsRender = YES;
    }
}

- (void)requestCallAction:(CXAction *)action {
    CXCallController *controller = [[CXCallController alloc] init];
    CXTransaction *transaction = [[CXTransaction alloc] initWithAction:action];
    [controller requestTransaction:transaction completion:^(NSError *error) {
    }];
    [self bumpExpandTime];
}

- (void)answerCall {
    if (!self.activeCallUUID) return;
    [self requestCallAction:[[CXAnswerCallAction alloc] initWithCallUUID:self.activeCallUUID]];
}

- (void)declineCall {
    if (!self.activeCallUUID) return;
    [self requestCallAction:[[CXEndCallAction alloc] initWithCallUUID:self.activeCallUUID]];
}

- (void)endCall {
    if (!self.activeCallUUID) return;
    [self requestCallAction:[[CXEndCallAction alloc] initWithCallUUID:self.activeCallUUID]];
}

- (NSString *)callElapsedString {
    if (!self.callConnectedDate) return @"";
    NSInteger secs = (NSInteger)[[NSDate date] timeIntervalSinceDate:self.callConnectedDate];
    if (secs < 0) secs = 0;
    return [self formatSeconds:secs];
}

// ---------------------------------------------------------------- timer
- (void)startTimerMinutes:(double)minutes {
    if (minutes <= 0.0) return;
    self.timerTotal = minutes * 60.0;
    self.timerEndDate = [NSDate dateWithTimeIntervalSinceNow:self.timerTotal];
    self.timerState = 1;
    self.activityHidden = NO;
    if (self.prefEnabled && self.prefTimer) {
        self.expanded = YES;
        self.expandedActivity = DPActivityTimer;
    }
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    self.needsRender = YES;
    [self renderAnimated:YES];
}

- (void)timerAddMinute {
    if (self.timerState != 1 || !self.timerEndDate) return;
    self.timerEndDate = [self.timerEndDate dateByAddingTimeInterval:60.0];
    self.timerTotal += 60.0;
    [self bumpExpandTime];
}

- (void)timerCancel {
    self.timerState = 0;
    self.timerEndDate = nil;
    self.timerTotal = 0.0;
    if (self.expanded && self.expandedActivity == DPActivityTimer) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
    }
    self.needsRender = YES;
}

- (void)timerRestart {
    double m = self.timerTotal > 0.0 ? self.timerTotal / 60.0 : 5.0;
    [self startTimerMinutes:m];
}

- (void)timerFinish {
    self.timerState = 2;
    self.timerEndDate = nil;
    self.activityHidden = NO;
    AudioServicesPlaySystemSound(1005);
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    if (self.prefEnabled && self.prefTimer) {
        self.expanded = YES;
        self.expandedActivity = DPActivityTimer;
    }
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    self.needsRender = YES;
    [self renderAnimated:YES];
}

- (NSString *)formatSeconds:(NSInteger)seconds {
    if (seconds < 0) seconds = 0;
    NSInteger hh = seconds / 3600;
    NSInteger mm = (seconds % 3600) / 60;
    NSInteger ss = seconds % 60;
    if (hh > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hh, (long)mm, (long)ss];
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)mm, (long)ss];
}

- (NSString *)timerString {
    if (self.timerState == 1 && self.timerEndDate) {
        NSTimeInterval rem = [self.timerEndDate timeIntervalSinceNow];
        if (rem < 0) rem = 0;
        return [self formatSeconds:(NSInteger)ceil(rem)];
    }
    if (self.timerState == 2) return @"00:00";
    return [self formatSeconds:(NSInteger)self.timerTotal];
}

// ---------------------------------------------------------------- battery
- (void)setupBattery {
    UIDevice *d = [UIDevice currentDevice];
    d.batteryMonitoringEnabled = YES;
    [self readBatteryState];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(batteryChanged) name:UIDeviceBatteryStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(batteryChanged) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
}

- (void)readBatteryState {
    UIDevice *d = [UIDevice currentDevice];
    self.batteryLevel = d.batteryLevel;
    UIDeviceBatteryState st = d.batteryState;
    self.charging = (st == UIDeviceBatteryStateCharging || st == UIDeviceBatteryStateFull);
}

- (void)batteryChanged {
    BOOL wasCharging = self.charging;
    [self readBatteryState];
    if (wasCharging != self.charging) self.activityHidden = NO;
    self.needsRender = YES;
}

// ---------------------------------------------------------------- notifications
- (void)handleBulletinTitle:(NSString *)title message:(NSString *)message sectionID:(NSString *)sectionID {
    if (!self.started) return;
    void (^work)(void) = ^{
        if (!self.prefEnabled || !self.prefNotif) return;
        NSString *t = title.length ? title : [self appNameForBundleID:sectionID];
        if (t.length == 0) t = @"新通知";
        self.peek = @{ @"title": t, @"message": message ?: @"", @"section": sectionID ?: @"" };
        self.peekUntil = [NSDate dateWithTimeIntervalSinceNow:5.0];
        self.activityHidden = NO;
        if (!(self.expanded && self.expandedActivity == DPActivityCall)) {
            self.expanded = YES;
            self.expandedActivity = DPActivityNotification;
            self.expandTime = [NSDate timeIntervalSinceReferenceDate];
        }
        self.needsRender = YES;
        [self renderAnimated:YES];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)clearPeek {
    self.peek = nil;
    self.peekUntil = nil;
}

- (NSString *)appNameForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return @"应用通知";
    @try {
        Class ctrl = NSClassFromString(@"SBApplicationController");
        if (ctrl) {
            SEL sharedSel = sel_registerName("sharedInstance");
            if ([ctrl respondsToSelector:sharedSel]) {
                id inst = ((id (*)(id, SEL))objc_msgSend)((id)ctrl, sharedSel);
                SEL appSel = sel_registerName("applicationWithBundleIdentifier:");
                if (inst && [inst respondsToSelector:appSel]) {
                    id app = ((id (*)(id, SEL, id))objc_msgSend)(inst, appSel, bundleID);
                    SEL nameSel = sel_registerName("displayName");
                    if (app && [app respondsToSelector:nameSel]) {
                        id name = ((id (*)(id, SEL))objc_msgSend)(app, nameSel);
                        if ([name isKindOfClass:[NSString class]] && [(NSString *)name length] > 0) return name;
                    }
                }
            }
        }
    } @catch (NSException *exception) {
    }
    if ([bundleID isEqualToString:@"com.tencent.xin"]) return @"微信";
    if ([bundleID isEqualToString:@"com.apple.MobileSMS"]) return @"信息";
    if ([bundleID isEqualToString:@"com.tencent.mqq"]) return @"QQ";
    if ([bundleID isEqualToString:@"com.alibaba.wireless"]) return @"淘宝";
    if ([bundleID isEqualToString:@"com.alipay.iphoneclient"]) return @"支付宝";
    return @"应用通知";
}

- (UIImage *)appIconForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return nil;
    @try {
        SEL sel = sel_registerName("_applicationIconImageForBundleIdentifier:format:scale:");
        if ([(id)[UIImage class] respondsToSelector:sel]) {
            id img = ((id (*)(id, SEL, id, int, CGFloat))objc_msgSend)((id)[UIImage class], sel, bundleID, 0, 2.0);
            if ([img isKindOfClass:[UIImage class]]) return img;
        }
    } @catch (NSException *exception) {
    }
    return nil;
}

// ---------------------------------------------------------------- ticker
- (void)onTick {
    self.tickCount++;
    if ((self.tickCount % 4) == 0) {
        [self updateClockText];
    }
    if ((self.tickCount % 12) == 0) {
        [self loadPrefs];
    }
    if (self.prefEnabled) {
        if (self.timerState == 1 && self.timerEndDate && [self.timerEndDate timeIntervalSinceNow] <= 0.0) {
            [self timerFinish];
        }
        if (self.peek && self.peekUntil && [self.peekUntil timeIntervalSinceNow] <= 0.0) {
            BOOL wasNotif = (self.expanded && self.expandedActivity == DPActivityNotification);
            [self clearPeek];
            if (wasNotif) {
                self.expanded = NO;
                self.expandedActivity = DPActivityNone;
            }
            self.needsRender = YES;
        }
        if (self.expanded && self.prefAutoCollapse > 0.0) {
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if ((now - self.expandTime) > self.prefAutoCollapse) {
                self.expanded = NO;
                self.expandedActivity = DPActivityNone;
                self.needsRender = YES;
            }
        }
    }
    if (self.needsRender) {
        self.needsRender = NO;
        [self renderAnimated:YES];
    }
    [self updateLiveLabels];
}

- (void)updateLiveLabels {
    if (!self.started || !self.window || self.window.hidden) return;
    DPActivity act = self.expanded ? self.expandedActivity : [self currentActivity];
    if (act == DPActivityTimer) {
        if (self.tickLabel) self.tickLabel.text = [self timerString];
    } else if (act == DPActivityCall) {
        if (self.tickLabel) self.tickLabel.text = self.activeCallConnected ? [self callElapsedString] : @"";
    } else if (act == DPActivityMusic) {
        if (self.eqView) [self.eqView advance];
    } else if (act == DPActivityCharging || act == DPActivityLowBattery) {
        CGFloat lv = self.batteryLevel < 0.0f ? 0.0 : (CGFloat)self.batteryLevel;
        if (self.battView) {
            self.battView.level = lv;
            self.battView.charging = (act == DPActivityCharging);
            [self.battView setNeedsDisplay];
        }
        NSString *pct = [NSString stringWithFormat:@"%d%%", (int)roundf((float)lv * 100.0f)];
        if (self.battLabel) self.battLabel.text = pct;
        if (self.tickLabel) self.tickLabel.text = pct;
    }
}

@end
