// DynamicPeninsula (灵动半岛) v2.1.0 — Dynamic-Island style notch / peninsula for iOS 12 (iPhone 6)
// Injected into SpringBoard. All private APIs are resolved dynamically and guarded.

#import "DIIsland.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <CallKit/CallKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <notify.h>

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
    DPActivityLowBattery,
    DPActivityRecording,
    DPActivityFlashlight,
    DPActivityRinger,
    DPActivityNotice
};

// idle styles
enum {
    DPIdleStyleNotch13 = 0,   // 13 mini style small notch (default)
    DPIdleStyleNotch12 = 1,   // wider notch
    DPIdleStyleCapsule = 2,   // floating capsule
    DPIdleStyleNone = 3       // nothing when idle
};

typedef NS_ENUM(NSInteger, DPGlyph) {
    DPGlyphPlay = 0,
    DPGlyphPause,
    DPGlyphNext,
    DPGlyphBolt,
    DPGlyphLockClosed,
    DPGlyphLockOpen,
    DPGlyphPrev,
    DPGlyphBell,
    DPGlyphBellSlash,
    DPGlyphSpeaker,
    DPGlyphTorch
};

// ---------------------------------------------------------------- prefs helpers
// The desktop app writes straight to /var/mobile/Library/Preferences (a standalone app's
// CFPreferences domain lives in its own container, so CFPreferences alone never reached
// SpringBoard). Read that plist file directly first, then fall back to CFPreferences
// (which is where the Settings bundle writes).
static NSString *const DPPrefsPlistPath = @"/var/mobile/Library/Preferences/com.qwenwork.dynamicpeninsula.plist";

static id dpRawPref(NSDictionary *pd, NSString *key) {
    // If the global plist exists it is authoritative (all writers, incl. the Settings bundle,
    // persist the whole domain there); otherwise fall back to CFPreferences.
    if (pd) return pd[key];
    return (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)DP_DOMAIN);
}

static BOOL dpBoolIn(NSDictionary *pd, NSString *key, BOOL def) {
    id v = dpRawPref(pd, key);
    if (!v) return def;
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return def;
}

static CGFloat dpDoubleIn(NSDictionary *pd, NSString *key, CGFloat def) {
    id v = dpRawPref(pd, key);
    if (!v) return def;
    if ([v respondsToSelector:@selector(doubleValue)]) return (CGFloat)[v doubleValue];
    return def;
}

static NSString *dpStringIn(NSDictionary *pd, NSString *key, NSString *def) {
    id v = dpRawPref(pd, key);
    if (!v) return def;
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    return def;
}

static NSArray *dpArrayIn(NSDictionary *pd, NSString *key) {
    id v = dpRawPref(pd, key);
    if ([v isKindOfClass:[NSArray class]]) return (NSArray *)v;
    return nil;
}

static CGFloat dpClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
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
        case DPGlyphLockClosed:
        case DPGlyphLockOpen: {
            CGRect r = CGRectInset(b, 1.0, 1.0);
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(r.origin.x + r.size.width * 0.14, r.origin.y + r.size.height * 0.46, r.size.width * 0.72, r.size.height * 0.50) cornerRadius:r.size.width * 0.14] fill];
            UIBezierPath *sh = [UIBezierPath bezierPath];
            if (self.glyph == DPGlyphLockClosed) {
                [sh moveToPoint:CGPointMake(r.origin.x + r.size.width * 0.30, r.origin.y + r.size.height * 0.48)];
                [sh addLineToPoint:CGPointMake(r.origin.x + r.size.width * 0.30, r.origin.y + r.size.height * 0.30)];
                [sh addArcWithCenter:CGPointMake(r.origin.x + r.size.width * 0.50, r.origin.y + r.size.height * 0.30) radius:r.size.width * 0.20 startAngle:M_PI endAngle:0 clockwise:YES];
                [sh addLineToPoint:CGPointMake(r.origin.x + r.size.width * 0.70, r.origin.y + r.size.height * 0.48)];
            } else {
                [sh moveToPoint:CGPointMake(r.origin.x + r.size.width * 0.30, r.origin.y + r.size.height * 0.48)];
                [sh addLineToPoint:CGPointMake(r.origin.x + r.size.width * 0.30, r.origin.y + r.size.height * 0.22)];
                [sh addQuadCurveToPoint:CGPointMake(r.origin.x + r.size.width * 0.72, r.origin.y + r.size.height * 0.26) controlPoint:CGPointMake(r.origin.x + r.size.width * 0.54, r.origin.y + r.size.height * 0.02)];
            }
            [c setStroke];
            sh.lineWidth = MAX(1.6, r.size.width * 0.12);
            sh.lineCapStyle = kCGLineCapRound;
            sh.lineJoinStyle = kCGLineJoinRound;
            [sh stroke];
            break;
        }
        case DPGlyphTorch: {
            // head (top) + handle (bottom) + a tiny light ray
            UIBezierPath *head = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.18, h * 0.08, w * 0.64, h * 0.28) cornerRadius:w * 0.10];
            [head fill];
            UIBezierPath *neck = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.36, h * 0.32, w * 0.28, h * 0.18) cornerRadius:w * 0.05];
            [neck fill];
            UIBezierPath *grip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.36, h * 0.58, w * 0.28, h * 0.34) cornerRadius:w * 0.08];
            [grip fill];
            break;
        }
        case DPGlyphPrev: {
            p = [UIBezierPath bezierPath];
            [p moveToPoint:CGPointMake(w * 0.80, h * 0.18)];
            [p addLineToPoint:CGPointMake(w * 0.80, h * 0.82)];
            [p addLineToPoint:CGPointMake(w * 0.40, h * 0.50)];
            [p closePath];
            [p fill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.22, h * 0.18, w * 0.14, h * 0.64) cornerRadius:2.0] fill];
            break;
        }
        case DPGlyphBell:
        case DPGlyphBellSlash: {
            UIBezierPath *bell = [UIBezierPath bezierPath];
            [bell moveToPoint:CGPointMake(w * 0.18, h * 0.70)];
            [bell addCurveToPoint:CGPointMake(w * 0.50, h * 0.12) controlPoint1:CGPointMake(w * 0.20, h * 0.34) controlPoint2:CGPointMake(w * 0.34, h * 0.12)];
            [bell addCurveToPoint:CGPointMake(w * 0.82, h * 0.70) controlPoint1:CGPointMake(w * 0.66, h * 0.12) controlPoint2:CGPointMake(w * 0.80, h * 0.34)];
            [bell addCurveToPoint:CGPointMake(w * 0.88, h * 0.78) controlPoint1:CGPointMake(w * 0.84, h * 0.74) controlPoint2:CGPointMake(w * 0.86, h * 0.78)];
            [bell addLineToPoint:CGPointMake(w * 0.12, h * 0.78)];
            [bell addCurveToPoint:CGPointMake(w * 0.18, h * 0.70) controlPoint1:CGPointMake(w * 0.14, h * 0.78) controlPoint2:CGPointMake(w * 0.16, h * 0.74)];
            [bell closePath];
            [bell fill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.41, h * 0.82, w * 0.18, h * 0.14)] fill];
            if (self.glyph == DPGlyphBellSlash) {
                [[UIColor blackColor] setStroke];
                UIBezierPath *sl = [UIBezierPath bezierPath];
                [sl moveToPoint:CGPointMake(w * 0.14, h * 0.12)];
                [sl addLineToPoint:CGPointMake(w * 0.86, h * 0.88)];
                sl.lineWidth = MAX(1.6, w * 0.12);
                sl.lineCapStyle = kCGLineCapRound;
                [sl stroke];
            }
            break;
        }
        case DPGlyphSpeaker: {
            UIBezierPath *sp = [UIBezierPath bezierPath];
            [sp moveToPoint:CGPointMake(w * 0.12, h * 0.38)];
            [sp addLineToPoint:CGPointMake(w * 0.30, h * 0.38)];
            [sp addLineToPoint:CGPointMake(w * 0.54, h * 0.18)];
            [sp addLineToPoint:CGPointMake(w * 0.54, h * 0.82)];
            [sp addLineToPoint:CGPointMake(w * 0.30, h * 0.62)];
            [sp addLineToPoint:CGPointMake(w * 0.12, h * 0.62)];
            [sp closePath];
            [sp fill];
            UIBezierPath *a1 = [UIBezierPath bezierPathWithArcCenter:CGPointMake(w * 0.56, h * 0.50) radius:w * 0.18 startAngle:-M_PI_4 endAngle:M_PI_4 clockwise:YES];
            a1.lineWidth = MAX(1.3, w * 0.09);
            a1.lineCapStyle = kCGLineCapRound;
            [c setStroke];
            [a1 stroke];
            UIBezierPath *a2 = [UIBezierPath bezierPathWithArcCenter:CGPointMake(w * 0.56, h * 0.50) radius:w * 0.34 startAngle:-M_PI_4 endAngle:M_PI_4 clockwise:YES];
            a2.lineWidth = MAX(1.3, w * 0.09);
            a2.lineCapStyle = kCGLineCapRound;
            [a2 stroke];
            break;
        }
    }
}
@end

// ---------------------------------------------------------------- equalizer view (GPU-cheap: transform scaleY only, single-hue gradient)
@interface DPEqualizerView : UIView
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, strong) UIColor *baseColor;
@property (nonatomic, strong) NSMutableArray *bars;
@property (nonatomic, assign) NSUInteger phase;
- (void)setBaseColor:(UIColor *)baseColor;
- (void)advance;
@end

@implementation DPEqualizerView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.bars = [NSMutableArray arrayWithCapacity:4];
        for (int i = 0; i < 4; i++) {
            UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(i * 5.0, (frame.size.height - 12.0) / 2.0, 3.0, 12.0)];
            bar.backgroundColor = [UIColor whiteColor];
            bar.layer.cornerRadius = 1.5;
            [self addSubview:bar];
            [self.bars addObject:bar];
        }
    }
    return self;
}
- (void)setBaseColor:(UIColor *)baseColor {
    _baseColor = baseColor;
    UIColor *base = baseColor ?: [UIColor whiteColor];
    CGFloat h = 0, s = 0, b = 0, a = 1;
    if (![base getHue:&h saturation:&s brightness:&b alpha:&a]) {
        h = 0; s = 0; b = 1; a = 1;
    }
    for (NSUInteger i = 0; i < self.bars.count; i++) {
        UIView *bar = self.bars[i];
        // single-hue gradient: slight hue drift + brightness ramp across the 4 bars, top lighter than bottom
        CGFloat drift = ((CGFloat)i - 1.5) * 0.022;
        CGFloat hi = fmod(h + drift + 1.0, 1.0);
        CGFloat bTop = MIN(1.0, b + 0.22);
        CGFloat bBot = MAX(0.35, b - 0.08);
        bar.backgroundColor = [UIColor colorWithHue:hi saturation:s brightness:bBot alpha:a];
        bar.layer.masksToBounds = YES;
        CAGradientLayer *gl = (CAGradientLayer *)[bar.layer valueForKey:@"dpGrad"];
        if (![gl isKindOfClass:[CAGradientLayer class]]) {
            gl = [CAGradientLayer layer];
            gl.frame = bar.bounds;
            gl.startPoint = CGPointMake(0.5, 0.0);
            gl.endPoint = CGPointMake(0.5, 1.0);
            [bar.layer addSublayer:gl];
            [bar.layer setValue:gl forKey:@"dpGrad"];
        }
        gl.colors = @[(id)[UIColor colorWithHue:hi saturation:s brightness:bTop alpha:a].CGColor,
                      (id)[UIColor colorWithHue:hi saturation:s brightness:bBot alpha:a].CGColor];
    }
}
- (void)advance {
    static const CGFloat table[4][8] = {
        { 0.35, 0.95, 0.55, 0.80, 0.45, 1.00, 0.65, 0.50 },
        { 0.85, 0.45, 1.00, 0.55, 0.90, 0.50, 0.75, 0.60 },
        { 0.55, 0.75, 0.40, 0.95, 0.60, 0.85, 0.45, 0.90 },
        { 0.95, 0.55, 0.85, 0.40, 1.00, 0.60, 0.80, 0.45 }
    };
    self.phase++;
    for (NSUInteger i = 0; i < self.bars.count; i++) {
        UIView *bar = self.bars[i];
        CGFloat f = self.playing ? table[i][self.phase % 8] : 0.30;
        CGAffineTransform tr = CGAffineTransformMakeScale(1.0, f);
        [UIView animateWithDuration:0.26 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveLinear | UIViewAnimationOptionAllowUserInteraction animations:^{
            bar.transform = tr;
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
// iOS 18 style squishy press: quick scale-down, spring bounce back
- (void)dpPressDown {
    [UIView animateWithDuration:0.10 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = CGAffineTransformMakeScale(0.84, 0.84);
        self.alpha = 0.9;
    } completion:nil];
}
- (void)dpPressUp {
    [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.50 initialSpringVelocity:1.0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = CGAffineTransformIdentity;
        self.alpha = 1.0;
    } completion:nil];
}
@end

// ---------------------------------------------------------------- passthrough window
@class DIIsland;
@interface DIIsland (DPHitTesting)
- (BOOL)isInteractiveAtPoint:(CGPoint)point;
- (void)rootViewDidLayout;
@end

@interface DPRootViewController : UIViewController
@property (nonatomic, weak) DIIsland *owner;
@end

@implementation DPRootViewController
- (BOOL)shouldAutorotate {
    return NO;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    UIInterfaceOrientation o = [[UIApplication sharedApplication] statusBarOrientation];
    return (UIInterfaceOrientationMask)(1 << o);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    DIIsland *o = self.owner;
    if (o) [o rootViewDidLayout];
}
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
static NSString *dpMRKeyElapsed = nil;
static NSString *dpMRKeyDuration = nil;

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
    dpMRKeyElapsed = dpMRString(h, "kMRMediaRemoteNowPlayingInfoElapsedTime");
    dpMRKeyDuration = dpMRString(h, "kMRMediaRemoteNowPlayingInfoDuration");
}

static void dpDarwinNotify(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[DIIsland shared] refreshMedia];
    });
}

// ---------------------------------------------------------------- App Library view (interface early so DIIsland can alloc it)
@interface DPAppLibraryView : UIView <UITextFieldDelegate>
@property (nonatomic, copy) UIImage *(^iconProvider)(NSString *bid);
@property (nonatomic, copy) void (^onLaunch)(NSString *bid);
@property (nonatomic, strong) NSArray *entries;
@property (nonatomic, strong) UIVisualEffectView *blur;
@property (nonatomic, strong) UIView *dim;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *doneButton;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIView *content;
@property (nonatomic, strong) NSMutableArray *cards;
@property (nonatomic, strong) UIScrollView *resultsScroll;
@property (nonatomic, strong) UIView *detailView;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) UILabel *detailTitleLabel;
@property (nonatomic, strong) UIScrollView *detailScroll;
@property (nonatomic, copy) NSString *detailCategory;
@property (nonatomic, strong) NSArray *detailApps;
@property (nonatomic, assign) BOOL built;
@property (nonatomic, assign) CGAffineTransform baseTransform;
- (instancetype)initWithFrame:(CGRect)frame iconProvider:(UIImage *(^)(NSString *bid))provider onLaunch:(void (^)(NSString *bid))onLaunch;
- (void)showAnimated;
- (void)dismissAnimated;
- (void)relayout;
@end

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
@property (nonatomic, strong) UILabel *recLabel;
@property (nonatomic, strong) DPEqualizerView *eqView;
@property (nonatomic, strong) DPBatteryView *battView;

// multi-activity (up to 3: center capsule + right dot + left dot) & hidden state
@property (nonatomic, assign) BOOL activityHidden;
@property (nonatomic, assign) NSInteger splitCount;
@property (nonatomic, strong) UIView *dotLeft;
@property (nonatomic, strong) UIView *dotRight;
@property (nonatomic, assign) DPActivity dotLeftKind;
@property (nonatomic, assign) DPActivity dotRightKind;

// prefs
@property (nonatomic, assign) BOOL prefEnabled;
@property (nonatomic, assign) NSInteger prefIdleStyle;
@property (nonatomic, assign) BOOL prefMusic;
@property (nonatomic, assign) BOOL prefNotif;
@property (nonatomic, assign) BOOL prefNotifAllApps;
@property (nonatomic, strong) NSArray *prefNotifApps;
@property (nonatomic, assign) BOOL prefCall;
@property (nonatomic, assign) BOOL prefBattery;
@property (nonatomic, assign) BOOL prefTimer;
@property (nonatomic, assign) BOOL prefRecording;
@property (nonatomic, assign) BOOL prefFlyIn;
@property (nonatomic, assign) BOOL prefFlashlight;
@property (nonatomic, assign) BOOL prefRinger;
@property (nonatomic, assign) BOOL prefVolumeHUD;
@property (nonatomic, assign) BOOL prefLyrics;
@property (nonatomic, copy) NSString *prefEqColor;
@property (nonatomic, assign) CGFloat prefCompactWidth;
@property (nonatomic, assign) CGFloat prefAutoCollapse;
@property (nonatomic, assign) CGFloat prefIdleWidth;
@property (nonatomic, assign) CGFloat prefIdleHeight;

// music
@property (nonatomic, assign) BOOL mediaSetup;
@property (nonatomic, copy) NSString *musicTitle;
@property (nonatomic, copy) NSString *musicArtist;
@property (nonatomic, strong) UIImage *musicArt;
@property (nonatomic, assign) NSUInteger musicArtHash;
@property (nonatomic, assign) BOOL musicPlaying;
@property (nonatomic, copy) NSString *musicBundleID;
@property (nonatomic, assign) NSTimeInterval musicElapsed;
@property (nonatomic, assign) NSTimeInterval musicDuration;
@property (nonatomic, assign) NSTimeInterval musicInfoStamp;
@property (nonatomic, strong) NSArray *lyricsLines;
@property (nonatomic, copy) NSString *lyricsKey;
@property (nonatomic, assign) BOOL lyricsFetching;
@property (nonatomic, strong) UILabel *lyricsLabel;
@property (nonatomic, strong) NSMutableDictionary *lyricsCache;
@property (nonatomic, assign) NSTimeInterval musicEmptySince;
@property (nonatomic, assign) BOOL mediaRefreshScheduled;
// in-place update refs (avoid tearing down the music UI on every metadata refresh)
@property (nonatomic, weak) UIImageView *musicArtView;
@property (nonatomic, weak) UILabel *musicTitleLabel;
@property (nonatomic, weak) UILabel *musicArtistLabel;
@property (nonatomic, weak) DPGlyphView *musicPlayGlyph;

// timer (built-in quick timer)
@property (nonatomic, assign) NSInteger timerState; // 0 none, 1 running, 2 finished
@property (nonatomic, strong) NSDate *timerEndDate;
@property (nonatomic, assign) NSTimeInterval timerTotal;

// system timer (Clock app, via MobileTimer)
@property (nonatomic, strong) id sysTimerManager;
@property (nonatomic, strong) dispatch_queue_t sysTimerQueue;
@property (nonatomic, strong) dispatch_source_t sysTimerSource;
@property (nonatomic, assign) BOOL sysTimerActive;
@property (nonatomic, assign) NSTimeInterval sysTimerFireDate;
@property (nonatomic, assign) NSTimeInterval sysTimerIgnoreUntil;

// screen recording (ReplayKit)
@property (nonatomic, assign) BOOL screenRecording;
@property (nonatomic, assign) NSTimeInterval recStartTime;
@property (nonatomic, assign) NSTimeInterval recCountdownUntil;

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
@property (nonatomic, assign) BOOL batteryStateInitialized;
@property (nonatomic, assign) NSTimeInterval chargingPeekUntil;

// notification peek
@property (nonatomic, strong) NSDictionary *peek;
@property (nonatomic, strong) NSDate *peekUntil;

// fly-in
@property (nonatomic, assign) NSTimeInterval flyInUntil;

// screen recording sync (countdown starts when the system countdown starts)
@property (nonatomic, assign) BOOL recPending;

// transient notice pill (low power mode / low battery prompts)
@property (nonatomic, strong) NSString *noticeText;
@property (nonatomic, assign) DPGlyph noticeGlyph;
@property (nonatomic, strong) UIColor *noticeColor;
@property (nonatomic, assign) NSTimeInterval noticeUntil;
@property (nonatomic, assign) BOOL lowPowerModeOn;

// app library overlay + home-screen delete prompt
@property (nonatomic, strong) UIView *appLibHotZone;
@property (nonatomic, strong) DPAppLibraryView *appLibrary;
@property (nonatomic, assign) BOOL appLibraryBuilt;
@property (nonatomic, strong) NSArray *appLibEntries;
@property (nonatomic, copy) NSString *lastBulletinSection;
@property (nonatomic, strong) UIPanGestureRecognizer *appLibHomePan;
@property (nonatomic, weak) UIScrollView *homeScrollView;
@property (nonatomic, assign) BOOL homePanAtLastPage;

// v2.0 additions
@property (nonatomic, assign) int lowPowerNotifyToken;
@property (nonatomic, assign) BOOL lowPowerNotifyValid;
@property (nonatomic, copy) NSString *musicPausedBid;
@property (nonatomic, assign) NSTimeInterval musicPausedLeaveAt;
@property (nonatomic, copy) NSString *musicSuppressedTitle;
@property (nonatomic, assign) NSTimeInterval musicSuppressedUntil;
@property (nonatomic, assign) NSInteger diagSbLevel;
@property (nonatomic, assign) CGFloat diagFlashLevel;
@property (nonatomic, assign) BOOL diagTorchClassOK;
@property (nonatomic, assign) BOOL diagCaptureActive;

// root / layout (manual rotation: fixed portrait window + rotated stage view -> no black blocks)
@property (nonatomic, strong) DPRootViewController *rootVC;
@property (nonatomic, strong) UIView *rootView;
@property (nonatomic, strong) UIView *stage;
@property (nonatomic, strong) UIView *islandShadow;
@property (nonatomic, assign) CGSize layoutSize;
@property (nonatomic, assign) BOOL isLandscape;
@property (nonatomic, assign) CGFloat landscapeAngle;

// Siri marquee glow
@property (nonatomic, assign) BOOL prefSiri;
@property (nonatomic, assign) BOOL prefAppLibrary;
@property (nonatomic, assign) BOOL prefDeletePrompt;
@property (nonatomic, assign) BOOL prefIconPress;
@property (nonatomic, assign) BOOL siriActive;
@property (nonatomic, strong) UIView *siriGlow;
@property (nonatomic, strong) CAGradientLayer *siriGradient;
@property (nonatomic, strong) NSMutableArray *siriBlobs;
@property (nonatomic, strong) CAGradientLayer *siriRim;
@property (nonatomic, strong) CAGradientLayer *siriRimGlow;
@property (nonatomic, strong) CAGradientLayer *siriRimGlowOuter;
@property (nonatomic, strong) NSArray *siriRings;

// flashlight (torch)
@property (nonatomic, assign) BOOL torchOn;
@property (nonatomic, assign) CGFloat torchLevel;
@property (nonatomic, assign) CGFloat torchStartLevel;
@property (nonatomic, assign) BOOL torchDragging;
@property (nonatomic, assign) NSTimeInterval lastTorchApply;
@property (nonatomic, strong) UIView *levelTrack;
@property (nonatomic, strong) UIView *levelFill;
@property (nonatomic, strong) UIView *levelKnob;
@property (nonatomic, strong) AVCaptureDevice *torchDevice;

// ringer switch
@property (nonatomic, assign) BOOL ringerInitialized;
@property (nonatomic, assign) BOOL ringerMuted;
@property (nonatomic, assign) NSTimeInterval ringerUntil;

// lock screen padlock
@property (nonatomic, assign) BOOL deviceLocked;
@property (nonatomic, assign) BOOL lockAnimOpen;
@property (nonatomic, assign) NSTimeInterval lockAnimUntil;

// volume HUD (iOS 16 style vertical pill)
@property (nonatomic, strong) UIView *volumeHUD;
@property (nonatomic, strong) UIView *volumeTrack;
@property (nonatomic, strong) UIView *volumeFill;
@property (nonatomic, strong) DPGlyphView *volumeIcon;
@property (nonatomic, assign) BOOL volumeShown;
@property (nonatomic, assign) CGFloat volumeLevel;
@property (nonatomic, assign) NSTimeInterval volumeHideDate;

// recording stop suppression
@property (nonatomic, assign) NSTimeInterval recSuppressUntil;

- (void)setupAll;
- (void)orientationChanged;
- (void)updateStageOrientation;
- (void)setupSiriGlow;
- (void)layoutSiriGlow;
- (void)buildSiriGlowLayers;
- (void)startSiriGlowAnimations;
- (void)handleSiriActiveChanged:(BOOL)active;
- (void)pollSiriState;
- (void)pulseIslandSmall;
- (void)playIslandScaleBounceFrom:(CGFloat)from peak:(CGFloat)peak settle:(CGFloat)settle duration:(NSTimeInterval)duration;
- (void)setupLockObserver;
- (void)handleLockStateChanged:(BOOL)locked;
- (CGFloat)layoutWidth;
- (CGFloat)compactHeight;
- (UIColor *)eqColorForName:(NSString *)name;
- (void)pollTorchAndRinger;
- (void)pollTorchState;
- (AVCaptureDevice *)torchDevice;
- (BOOL)applyTorchViaCapture:(CGFloat)level;
- (void)applyTorchViaSystemLevel:(CGFloat)level;
- (unsigned long long)currentFlashlightLevel;
- (CGFloat)fractionForTorchLevel:(unsigned long long)level;
- (unsigned long long)torchLevelForFraction:(CGFloat)fraction;
- (BOOL)readRingerMutedState:(BOOL *)outMuted;
- (void)triggerRingerFeedbackMuted:(BOOL)muted;
- (void)applyTorchLevel:(CGFloat)level;
- (void)setupVolumeHUD;
- (void)updateVolumeHUDFromEvent:(CGFloat)level;
- (void)updateVolumeFill;
- (void)hideVolumeHUDAnimated;
- (NSTimeInterval)musicCurrentElapsed;
- (void)fetchLyricsForTitle:(NSString *)title artist:(NSString *)artist;
- (void)updateLyricsDisplay;
- (void)mediaPrevious;
- (void)onIslandPan:(UIPanGestureRecognizer *)recognizer;
- (void)updateTorchBar;
- (void)buildCompactFlashlightWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedFlashlightWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildCompactRingerWidth:(CGFloat)w height:(CGFloat)h muted:(BOOL)muted;
- (void)buildExpandedRingerWidth:(CGFloat)w height:(CGFloat)h muted:(BOOL)muted;
- (void)setupWindow;
- (void)setupDots;
- (void)setupSystemTimer;
- (void)setupMedia;
- (void)fetchNowPlayingInfo;
- (BOOL)updateCompactMusicInPlace;
- (BOOL)updateExpandedMusicInPlace;
- (void)openMusicApp;
- (void)setupBattery;
- (void)setupCalls;
- (void)loadPrefs;
- (BOOL)isNotchStyle;
- (CGFloat)compactActivityWidth;
- (CGFloat)cornerRadiusForActivity:(DPActivity)activity expanded:(BOOL)expanded;
- (CACornerMask)maskedCornersForActivity:(DPActivity)activity expanded:(BOOL)expanded;
- (BOOL)islandHiddenForActivity:(DPActivity)activity expanded:(BOOL)expanded;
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
- (void)playIdleBounce;
- (void)playFlyInAnimation;
- (DPActivity)primaryAvailableActivity;
- (DPActivity)currentActivity;
- (BOOL)musicAvailable;
- (BOOL)callActive;
- (BOOL)lowBattery;
- (BOOL)timerActive;
- (NSTimeInterval)timerRemaining;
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
- (void)buildCompactRecordingWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedMusicWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedTimerWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedCallWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedBatteryCharging:(BOOL)charging width:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedNotificationWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedHubWidth:(CGFloat)w height:(CGFloat)h;
- (void)buildExpandedRecordingWidth:(CGFloat)w height:(CGFloat)h;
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
- (void)fetchSystemTimer;
- (void)stopSystemTimer;
- (id)replayRecorder;
- (BOOL)recordingIndicatorWindowVisible;
- (void)pollScreenRecording;
- (void)stopScreenRecording;
- (NSString *)recordingString;
- (void)mediaPlayPause;
- (void)mediaNext;
- (void)bumpExpandTime;
- (void)openTimerPreset:(DPControlButton *)sender;
- (NSString *)appNameForBundleID:(NSString *)bundleID;
- (UIImage *)appIconForBundleID:(NSString *)bundleID;
- (UIImageView *)iconViewWithImage:(UIImage *)image frame:(CGRect)frame radius:(CGFloat)radius fallback:(NSString *)fallback fontSize:(CGFloat)fontSize;
// v1.9 additions
- (BOOL)readFlashlightOn:(BOOL *)outOn fraction:(CGFloat *)outFrac;
- (void)showNoticeText:(NSString *)text glyph:(DPGlyph)glyph color:(UIColor *)color duration:(NSTimeInterval)duration;
- (void)handleLowPowerModeIfChanged;
- (void)pollLowPowerMode;
- (void)handleRecordingRequested;
- (void)handleRecordingStopped;
- (void)buildCompactNoticeWidth:(CGFloat)w height:(CGFloat)h;
- (void)openAppWithBundleID:(NSString *)bid;
- (void)repositionSystemBanners;
- (void)setupAppLibrary;
- (void)showAppLibrary;
- (void)hideAppLibraryAnimated;
- (void)relayoutAppLibrary;
- (BOOL)interceptDeleteAlertItem:(id)item;
- (void)presentDeleteChoiceForApp:(NSString *)name bundleID:(NSString *)bid icon:(id)icon;
- (void)uninstallAppWithBundleID:(NSString *)bid icon:(id)icon;
- (BOOL)removeIconFromHomeScreen:(id)icon bundleID:(NSString *)bid;
- (void)removeIconFromHomeScreenForAlert:(id)icon bundleID:(NSString *)bid;
- (void)onAppLibEdgePan:(UIScreenEdgePanGestureRecognizer *)recognizer;
- (void)clearMusicState;
- (void)handleAppDidBecomeForeground:(NSString *)bundleID;
- (void)handleAppTerminated:(NSString *)bundleID;
- (void)decorateDeleteAlertController:(id)controller;
- (UIInterfaceOrientation)currentInterfaceOrientation;
- (void)layoutAppLibraryForOrientation;
- (CGAffineTransform)volumeBaseTransform;
- (void)setupHomeScrollHook;
- (UIScrollView *)findHomeScrollView;
- (UIScrollView *)findIconScrollIn:(UIView *)v depth:(int)depth;
- (void)onHomeScreenPan:(UIPanGestureRecognizer *)recognizer;
- (void)setupCachesAndObservers;
- (void)dumpIconsToCache;
- (void)writeDiagFile;
- (void)layoutVolumeHUD;
- (void)dpIconPressDown:(UIView *)iconView;
- (void)dpIconPressUp:(UIView *)iconView;
@end

// ReplayKit.framework 在 SpringBoard 里是延迟加载的（首次用到录屏时才加载），静态 Logos hook 可能挂不上，
// 所以在拿到 RPScreenRecorder 后用 runtime 动态替换 start/stop 方法的 IMP。
static void (*dpOrigRecStartWin)(id, SEL, BOOL, id, BOOL, id) = NULL;
static void (*dpOrigRecStartH)(id, SEL, id) = NULL;
static void (*dpOrigRecStartMicH)(id, SEL, BOOL, id) = NULL;
static void (*dpOrigRecStart5)(id, SEL, BOOL, BOOL, BOOL, BOOL, id) = NULL;
static void (*dpOrigRecStopH)(id, SEL, id) = NULL;
static void (*dpOrigRecStopSys)(id, SEL, id) = NULL;
static void (*dpOrigRecStopSave)(id, SEL, id) = NULL;

static void dpHookRecStartWin(id self_, SEL _cmd, BOOL mic, id win, BOOL sys, id handler) {
    if (dpOrigRecStartWin) dpOrigRecStartWin(self_, _cmd, mic, win, sys, handler);
    [[DIIsland shared] handleRecordingRequested];
}
static void dpHookRecStartH(id self_, SEL _cmd, id handler) {
    if (dpOrigRecStartH) dpOrigRecStartH(self_, _cmd, handler);
    [[DIIsland shared] handleRecordingRequested];
}
static void dpHookRecStartMicH(id self_, SEL _cmd, BOOL mic, id handler) {
    if (dpOrigRecStartMicH) dpOrigRecStartMicH(self_, _cmd, mic, handler);
    [[DIIsland shared] handleRecordingRequested];
}
static void dpHookRecStart5(id self_, SEL _cmd, BOOL mic, BOOL cam, BOOL stream, BOOL capture, id handler) {
    if (dpOrigRecStart5) dpOrigRecStart5(self_, _cmd, mic, cam, stream, capture, handler);
    [[DIIsland shared] handleRecordingRequested];
}
static void dpHookRecStopH(id self_, SEL _cmd, id handler) {
    if (dpOrigRecStopH) dpOrigRecStopH(self_, _cmd, handler);
    [[DIIsland shared] handleRecordingStopped];
}
static void dpHookRecStopSys(id self_, SEL _cmd, id handler) {
    if (dpOrigRecStopSys) dpOrigRecStopSys(self_, _cmd, handler);
    [[DIIsland shared] handleRecordingStopped];
}
static void dpHookRecStopSave(id self_, SEL _cmd, id handler) {
    if (dpOrigRecStopSave) dpOrigRecStopSave(self_, _cmd, handler);
    [[DIIsland shared] handleRecordingStopped];
}

static void dpInstallRecorderHooks(id rec) {
    static BOOL installed = NO;
    if (installed || !rec) return;
    installed = YES;
    Class cls = object_getClass(rec);
    Method m;
    if ((m = class_getInstanceMethod(cls, sel_registerName("startRecordingWithMicrophoneEnabled:windowToRecord:systemRecording:handler:")))) {
        dpOrigRecStartWin = (void *)method_setImplementation(m, (IMP)dpHookRecStartWin);
    }
    if ((m = class_getInstanceMethod(cls, sel_registerName("startRecordingWithHandler:")))) {
        dpOrigRecStartH = (void *)method_setImplementation(m, (IMP)dpHookRecStartH);
    }
    if ((m = class_getInstanceMethod(cls, sel_registerName("startRecordingWithMicrophoneEnabled:handler:")))) {
        dpOrigRecStartMicH = (void *)method_setImplementation(m, (IMP)dpHookRecStartMicH);
    }
    if ((m = class_getInstanceMethod(cls, sel_registerName("startRecordingWithMicrophoneEnabled:cameraEnabled:streamingEnabled:captureEnabled:handler:")))) {
        dpOrigRecStart5 = (void *)method_setImplementation(m, (IMP)dpHookRecStart5);
    }
    if ((m = class_getInstanceMethod(cls, sel_registerName("stopRecordingWithHandler:")))) {
        dpOrigRecStopH = (void *)method_setImplementation(m, (IMP)dpHookRecStopH);
    }
    if ((m = class_getInstanceMethod(cls, sel_registerName("stopSystemRecording:")))) {
        dpOrigRecStopSys = (void *)method_setImplementation(m, (IMP)dpHookRecStopSys);
    }
    if ((m = class_getInstanceMethod(cls, sel_registerName("stopRecordingAndSaveToCameraRoll:")))) {
        dpOrigRecStopSave = (void *)method_setImplementation(m, (IMP)dpHookRecStopSave);
    }
}

// ---------------------------------------------------------------- v2.0 runtime hooks
static Method dpOwnMethod(Class c, const char *name) {
    if (!c) return NULL;
    unsigned int n = 0;
    Method *list = class_copyMethodList(c, &n);
    Method found = NULL;
    SEL want = sel_registerName(name);
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(list[i]) == want || sel_isEqual(method_getName(list[i]), want)) { found = list[i]; break; }
    }
    if (list) free(list);
    return found;
}

// flashlight (SBUIFlashlightController in SpringBoardUI) — attach even if Logos missed the class
static void (*dpOrigT_On)(id, SEL) = NULL;
static void (*dpOrigT_Off)(id, SEL) = NULL;
static void (*dpOrigT_OnR)(id, SEL, id) = NULL;
static void (*dpOrigT_OffR)(id, SEL, id) = NULL;
static void (*dpOrigT_Level)(id, SEL, unsigned long long) = NULL;
static void dpHookT_On(id s, SEL c) { if (dpOrigT_On) dpOrigT_On(s, c); [[DIIsland shared] handleTorchPowerChanged:YES]; }
static void dpHookT_Off(id s, SEL c) { if (dpOrigT_Off) dpOrigT_Off(s, c); [[DIIsland shared] handleTorchPowerChanged:NO]; }
static void dpHookT_OnR(id s, SEL c, id r) { if (dpOrigT_OnR) dpOrigT_OnR(s, c, r); [[DIIsland shared] handleTorchPowerChanged:YES]; }
static void dpHookT_OffR(id s, SEL c, id r) { if (dpOrigT_OffR) dpOrigT_OffR(s, c, r); [[DIIsland shared] handleTorchPowerChanged:NO]; }
static void dpHookT_Level(id s, SEL c, unsigned long long lv) { if (dpOrigT_Level) dpOrigT_Level(s, c, lv); [[DIIsland shared] handleTorchLevelChanged:lv]; }
static void dpInstallTorchHooks(void) {
    static BOOL done = NO;
    if (done) return;
    Class c = NSClassFromString(@"SBUIFlashlightController");
    if (!c) {
        dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI", RTLD_LAZY);
        c = NSClassFromString(@"SBUIFlashlightController");
    }
    if (!c) return;
    done = YES;
    Method m;
    if ((m = dpOwnMethod(c, "_turnPowerOn"))) dpOrigT_On = (void *)method_setImplementation(m, (IMP)dpHookT_On);
    if ((m = dpOwnMethod(c, "_turnPowerOff"))) dpOrigT_Off = (void *)method_setImplementation(m, (IMP)dpHookT_Off);
    if ((m = dpOwnMethod(c, "turnFlashlightOnForReason:"))) dpOrigT_OnR = (void *)method_setImplementation(m, (IMP)dpHookT_OnR);
    if ((m = dpOwnMethod(c, "turnFlashlightOffForReason:"))) dpOrigT_OffR = (void *)method_setImplementation(m, (IMP)dpHookT_OffR);
    if ((m = dpOwnMethod(c, "setLevel:"))) dpOrigT_Level = (void *)method_setImplementation(m, (IMP)dpHookT_Level);
}

// delete-app alert (_SBAlertController in SpringBoardUI): add our "从主屏幕移除" action next to system delete
static void (*dpOrigAlertAddAction)(id, SEL, id) = NULL;
static void dpHookAlertAddAction(id s, SEL c, id action) {
    if (dpOrigAlertAddAction) dpOrigAlertAddAction(s, c, action);
    [[DIIsland shared] decorateDeleteAlertController:s];
}
static void dpInstallAlertHooks(void) {
    static BOOL done = NO;
    if (done) return;
    Class c = NSClassFromString(@"_SBAlertController");
    if (!c) {
        dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI", RTLD_LAZY);
        c = NSClassFromString(@"_SBAlertController");
    }
    if (!c) return;
    done = YES;
    Method m = dpOwnMethod(c, "addAction:");
    if (m) dpOrigAlertAddAction = (void *)method_setImplementation(m, (IMP)dpHookAlertAddAction);
}

// iOS 18-style squishy press on home screen / folder / dock icons (SBIconView touches)
static void (*dpOrigIconTB)(id, SEL, id, id) = NULL;
static void (*dpOrigIconTE)(id, SEL, id, id) = NULL;
static void (*dpOrigIconTC)(id, SEL, id, id) = NULL;
static void dpHookIconTB(id s, SEL c, id t, id e) { if (dpOrigIconTB) dpOrigIconTB(s, c, t, e); [[DIIsland shared] iconViewPressDown:s]; }
static void dpHookIconTE(id s, SEL c, id t, id e) { if (dpOrigIconTE) dpOrigIconTE(s, c, t, e); [[DIIsland shared] iconViewPressUp:s]; }
static void dpHookIconTC(id s, SEL c, id t, id e) { if (dpOrigIconTC) dpOrigIconTC(s, c, t, e); [[DIIsland shared] iconViewPressUp:s]; }
static void dpInstallIconPressHooks(void) {
    static BOOL done = NO;
    if (done) return;
    Class c = NSClassFromString(@"SBIconView");
    if (!c) return;
    done = YES;
    Method m;
    if ((m = dpOwnMethod(c, "touchesBegan:withEvent:"))) dpOrigIconTB = (void *)method_setImplementation(m, (IMP)dpHookIconTB);
    if ((m = dpOwnMethod(c, "touchesEnded:withEvent:"))) dpOrigIconTE = (void *)method_setImplementation(m, (IMP)dpHookIconTE);
    if ((m = dpOwnMethod(c, "touchesCancelled:withEvent:"))) dpOrigIconTC = (void *)method_setImplementation(m, (IMP)dpHookIconTC);
}

static void dpEnumerateInstalledApps(void (^block)(NSString *bid, NSString *name, NSString *category));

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
        _prefIdleWidth = 162.0;
        _prefIdleHeight = 32.0;
        _prefEqColor = @"pink";
        _prefAppLibrary = YES;
        _prefDeletePrompt = YES;
        _prefIconPress = YES;
        _noticeGlyph = DPGlyphBolt;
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
    [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
    [self loadPrefs];
    [self setupWindow];
    [self setupMedia];
    [self setupBattery];
    [self setupCalls];
    [self setupSystemTimer];
    [self setupLockObserver];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(orientationChanged) name:UIApplicationDidChangeStatusBarOrientationNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(orientationChanged) name:UIDeviceOrientationDidChangeNotification object:nil];
    static int prefsToken = 0;
    notify_register_dispatch("com.qwenwork.dynamicpeninsula.prefschanged", &prefsToken, dispatch_get_main_queue(), ^(int t) {
        [[DIIsland shared] loadPrefs];
        [[DIIsland shared] renderAnimated:YES];
    });
    self.ticker = [NSTimer timerWithTimeInterval:0.3 target:self selector:@selector(onTick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.ticker forMode:NSRunLoopCommonModes];
    dpInstallTorchHooks();
    dpInstallAlertHooks();
    dpInstallIconPressHooks();
    [self setupHomeScrollHook];
    [self setupCachesAndObservers];
    [self updateStageOrientation];
    self.needsRender = YES;
    [self renderAnimated:NO];
}

// 缓存目录 + App 图标导出请求 + 低电量模式 Darwin 状态
- (void)setupCachesAndObservers {
    NSString *cache = @"/var/mobile/Library/Caches/DynamicPeninsula";
    [[NSFileManager defaultManager] createDirectoryAtPath:[cache stringByAppendingPathComponent:@"Icons"] withIntermediateDirectories:YES attributes:nil error:nil];
    static int dumpToken = 0;
    notify_register_dispatch("com.qwenwork.dynamicpeninsula.dumpicons", &dumpToken, dispatch_get_main_queue(), ^(int t) {
        [[DIIsland shared] dumpIconsToCache];
    });
    static int lpToken = 0;
    int tok = 0;
    if (notify_register_dispatch("com.apple.system.lowpowermode", &tok, dispatch_get_main_queue(), ^(int t) {
        [[DIIsland shared] handleLowPowerModeIfChanged];
    }) == NOTIFY_STATUS_OK) {
        self.lowPowerNotifyToken = tok;
        self.lowPowerNotifyValid = YES;
    }
    (void)lpToken;
}

// ---------------------------------------------------------------- prefs
- (void)loadPrefs {
    // Read the global preferences plist straight from disk so changes made by the desktop
    // app (which writes the file directly) are always picked up, even if cfprefsd cached
    // an older copy. CFPreferences remains as fallback for the Settings bundle.
    NSDictionary *pd = [NSDictionary dictionaryWithContentsOfFile:DPPrefsPlistPath];
    if (![pd isKindOfClass:[NSDictionary class]]) pd = nil;

    BOOL en = dpBoolIn(pd, @"enabled", YES);
    BOOL mu = dpBoolIn(pd, @"music", YES);
    BOOL no = dpBoolIn(pd, @"notifications", YES);
    BOOL na = dpBoolIn(pd, @"notifAllApps", YES);
    NSArray *naList = dpArrayIn(pd, @"notifApps") ?: @[];
    BOOL ca = dpBoolIn(pd, @"calls", YES);
    BOOL ba = dpBoolIn(pd, @"battery", YES);
    BOOL ti = dpBoolIn(pd, @"timer", YES);
    BOOL rc = dpBoolIn(pd, @"recording", YES);
    BOOL fi = dpBoolIn(pd, @"flyin", YES);
    BOOL fl = dpBoolIn(pd, @"flashlight", YES);
    BOOL ri = dpBoolIn(pd, @"ringer", YES);
    BOOL vh = dpBoolIn(pd, @"volumeHUD", YES);
    BOOL ly = dpBoolIn(pd, @"lyrics", YES);
    BOOL si = dpBoolIn(pd, @"siri", YES);
    BOOL al = dpBoolIn(pd, @"appLibrary", YES);
    BOOL dp = dpBoolIn(pd, @"deletePrompt", YES);
    BOOL ip = dpBoolIn(pd, @"iconPress", YES);
    NSString *eq = dpStringIn(pd, @"eqColor", @"pink");
    NSString *st = dpStringIn(pd, @"idleStyle", @"notch13");
    NSInteger style = DPIdleStyleNotch13;
    if ([st isEqualToString:@"notch12"]) style = DPIdleStyleNotch12;
    else if ([st isEqualToString:@"capsule"]) style = DPIdleStyleCapsule;
    else if ([st isEqualToString:@"none"]) style = DPIdleStyleNone;

    CGFloat legacyCapsuleW = dpClamp(dpDoubleIn(pd, @"compactWidth", 126.0), 104.0, 200.0);
    CGFloat cw = legacyCapsuleW;
    // 半岛长度（宽）：新键 islandLength 优先；未设置时沿用各样式默认值 / 旧 compactWidth
    if (dpRawPref(pd, @"islandLength") != nil) {
        cw = dpDoubleIn(pd, @"islandLength", 162.0);
    } else if (style == DPIdleStyleCapsule) {
        cw = legacyCapsuleW;
    } else if (style == DPIdleStyleNotch12) {
        cw = 204.0;
    } else {
        cw = 162.0;
    }
    cw = dpClamp(cw, 110.0, 320.0);
    // 半岛厚度（高）
    CGFloat defaultH = (style == DPIdleStyleNotch12) ? 33.0 : ((style == DPIdleStyleCapsule) ? 34.0 : 32.0);
    CGFloat ih = dpClamp(dpDoubleIn(pd, @"islandHeight", defaultH), 22.0, 52.0);
    CGFloat ac = dpClamp(dpDoubleIn(pd, @"autoCollapse", 6.0), 2.0, 15.0);

    BOOL changed = (en != self.prefEnabled) || (style != self.prefIdleStyle) ||
                   (mu != self.prefMusic) || (no != self.prefNotif) || (ca != self.prefCall) ||
                   (ba != self.prefBattery) || (ti != self.prefTimer) || (rc != self.prefRecording) ||
                   (fi != self.prefFlyIn) || (fl != self.prefFlashlight) || (ri != self.prefRinger) ||
                   (vh != self.prefVolumeHUD) || (ly != self.prefLyrics) || (si != self.prefSiri) ||
                   (al != self.prefAppLibrary) || (dp != self.prefDeletePrompt) || (ip != self.prefIconPress) ||
                   ![eq isEqualToString:self.prefEqColor ?: @""] ||
                   (legacyCapsuleW != self.prefCompactWidth) || (ac != self.prefAutoCollapse) ||
                   (cw != self.prefIdleWidth) || (ih != self.prefIdleHeight);
    self.prefEnabled = en;
    self.prefIdleStyle = style;
    self.prefMusic = mu;
    self.prefNotif = no;
    self.prefNotifAllApps = na;
    self.prefNotifApps = naList;
    self.prefCall = ca;
    self.prefBattery = ba;
    self.prefTimer = ti;
    self.prefRecording = rc;
    self.prefFlyIn = fi;
    self.prefFlashlight = fl;
    self.prefRinger = ri;
    self.prefVolumeHUD = vh;
    self.prefLyrics = ly;
    self.prefSiri = si;
    self.prefAppLibrary = al;
    self.prefDeletePrompt = dp;
    self.prefIconPress = ip;
    self.prefEqColor = eq;
    self.prefCompactWidth = legacyCapsuleW;
    self.prefAutoCollapse = ac;
    self.prefIdleWidth = cw;
    self.prefIdleHeight = ih;
    if (changed) self.needsRender = YES;
    if (!si && self.siriActive) [self handleSiriActiveChanged:NO];
    if (self.appLibHotZone) self.appLibHotZone.hidden = !al;
    if (!al && self.appLibrary && !self.appLibrary.hidden) [self hideAppLibraryAnimated];
}

// ---------------------------------------------------------------- window
- (void)setupWindow {
    if (self.window) return;
    self.rootVC = [[DPRootViewController alloc] init];
    self.rootVC.owner = self;
    self.rootVC.view.backgroundColor = [UIColor clearColor];
    self.rootView = self.rootVC.view;

    self.window = [[DPWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.windowLevel = 100000.0;
    self.window.backgroundColor = [UIColor clearColor];
    self.window.rootViewController = self.rootVC;
    self.window.owner = self;
    self.window.hidden = YES;

    CGSize sz = [UIScreen mainScreen].bounds.size;
    self.layoutSize = sz;
    self.stage = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sz.width, sz.height)];
    self.stage.backgroundColor = [UIColor clearColor];
    [self.rootView addSubview:self.stage];

    // 展开时的投影层：放在岛的正下方（同 frame），岛本身保持 clipsToBounds 裁剪圆角内容
    self.islandShadow = [[UIView alloc] initWithFrame:CGRectMake((sz.width - 162.0) / 2.0, 0.0, 162.0, 32.0)];
    self.islandShadow.backgroundColor = [UIColor blackColor];
    self.islandShadow.userInteractionEnabled = NO;
    self.islandShadow.alpha = 0.0;
    self.islandShadow.hidden = YES;
    self.islandShadow.layer.cornerRadius = 16.0;
    self.islandShadow.layer.shadowColor = [UIColor blackColor].CGColor;
    self.islandShadow.layer.shadowOpacity = 0.55;
    self.islandShadow.layer.shadowRadius = 20.0;
    self.islandShadow.layer.shadowOffset = CGSizeMake(0.0, 12.0);
    [self.stage addSubview:self.islandShadow];

    self.island = [[UIView alloc] initWithFrame:CGRectMake((sz.width - 162.0) / 2.0, 0.0, 162.0, 32.0)];
    self.island.backgroundColor = [UIColor blackColor];
    self.island.layer.cornerRadius = 16.0;
    self.island.clipsToBounds = YES;
    self.island.userInteractionEnabled = YES;
    [self.stage addSubview:self.island];
    [self setupDots];
    [self setupVolumeHUD];
    [self setupSiriGlow];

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

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onIslandPan:)];
    pan.delegate = self;
    pan.cancelsTouchesInView = NO;
    pan.maximumNumberOfTouches = 1;
    [self.island addGestureRecognizer:pan];
    // 拖动不需要等待长按失败：手电筒面板上按下即可立即拖动调亮度
    [swUp requireGestureRecognizerToFail:press];

    [self setupAppLibrary];
}

- (void)rootViewDidLayout {
    if (!self.window) return;
    [self orientationChanged];
}

- (void)orientationChanged {
    if ([NSThread isMainThread]) {
        [self updateStageOrientation];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateStageOrientation];
        });
    }
}

// 横竖屏检测：SpringBoard 进程里 statusBarOrientation 可能一直返回竖屏，
// 因此同时参考已开启通知的 UIDevice.orientation，任一为横屏即进入横屏状态。
- (UIInterfaceOrientation)currentInterfaceOrientation {
    UIInterfaceOrientation o = [[UIApplication sharedApplication] statusBarOrientation];
    UIDeviceOrientation d = [[UIDevice currentDevice] orientation];
    UIInterfaceOrientation devO = (UIInterfaceOrientation)0;
    if (d == UIDeviceOrientationLandscapeLeft) devO = UIInterfaceOrientationLandscapeRight;
    else if (d == UIDeviceOrientationLandscapeRight) devO = UIInterfaceOrientationLandscapeLeft;
    else if (d == UIDeviceOrientationPortrait) devO = UIInterfaceOrientationPortrait;
    else if (d == UIDeviceOrientationPortraitUpsideDown) devO = UIInterfaceOrientationPortraitUpsideDown;
    if (o == UIInterfaceOrientationLandscapeLeft || o == UIInterfaceOrientationLandscapeRight) return o;
    if (devO == UIInterfaceOrientationLandscapeLeft || devO == UIInterfaceOrientationLandscapeRight) return devO;
    if (devO != (UIInterfaceOrientation)0) return devO;
    return o;
}

// 横屏适配：岛本体始终固定在物理屏幕顶部中央（物理坐标不旋转）——
// 横屏时看起来就是贴在侧边（原位置）竖着的一条半岛；只有 App 资源库 / 音量条跟随横屏方向旋转以保持正向可读。
- (void)updateStageOrientation {
    if (!self.stage) return;
    UIInterfaceOrientation o = [self currentInterfaceOrientation];
    BOOL land = (o == UIInterfaceOrientationLandscapeLeft || o == UIInterfaceOrientationLandscapeRight);
    CGFloat angle = 0.0;
    if (o == UIInterfaceOrientationLandscapeLeft) angle = M_PI_2;
    else if (o == UIInterfaceOrientationLandscapeRight) angle = -M_PI_2;
    else if (o == UIInterfaceOrientationPortraitUpsideDown) angle = M_PI;
    CGSize screen = [UIScreen mainScreen].bounds.size;
    BOOL stageWrong = (fabs(self.stage.bounds.size.width - screen.width) > 0.5) || (fabs(self.stage.bounds.size.height - screen.height) > 0.5);
    if (stageWrong) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.stage.transform = CGAffineTransformIdentity;
        self.stage.bounds = CGRectMake(0.0, 0.0, screen.width, screen.height);
        self.stage.center = CGPointMake(screen.width / 2.0, screen.height / 2.0);
        [CATransaction commit];
        self.layoutSize = screen;
    }
    BOOL changed = stageWrong || (land != self.isLandscape) || (fabs(angle - self.landscapeAngle) > 0.01);
    self.isLandscape = land;
    self.landscapeAngle = angle;
    if (!changed) return;
    // 岛本体保持物理顶部居中不旋转；资源库/音量条/热区按横屏状态重新布局
    [self layoutAppLibraryForOrientation];
    [self layoutVolumeHUD];
    if (self.appLibHotZone) {
        self.appLibHotZone.frame = CGRectMake(screen.width - 28.0, 70.0, 28.0, MAX(80.0, screen.height - 180.0));
    }
    self.renderKey = nil;
    self.needsRender = YES;
    [self renderAnimated:YES];
}

- (CGFloat)layoutWidth {
    if (self.stage && self.stage.bounds.size.width > 50.0) return self.stage.bounds.size.width;
    return [UIScreen mainScreen].bounds.size.width;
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
    if (!self.window || self.window.hidden || !self.stage) return NO;
    // 正在显示我们自己的弹框（删除选择）或 App 资源库：整屏可交互
    if (self.rootVC.presentedViewController) return YES;
    if (self.appLibrary && !self.appLibrary.hidden) return YES;
    CGPoint p = [self.rootView convertPoint:point toView:self.stage];
    if (self.appLibHotZone && !self.appLibHotZone.hidden && CGRectContainsPoint(self.appLibHotZone.frame, p)) return YES;
    if (!self.island.hidden && CGRectContainsPoint(self.island.frame, p)) return YES;
    if (self.dotRight && !self.dotRight.hidden && CGRectContainsPoint(self.dotRight.frame, p)) return YES;
    if (self.dotLeft && !self.dotLeft.hidden && CGRectContainsPoint(self.dotLeft.frame, p)) return YES;
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    // 桌面图标滚动视图上的 App 资源库横滑手势：始终接收触摸（不能被子视图过滤）
    if (gestureRecognizer == self.appLibHomePan) return YES;
    // 子视图自己的点击手势（如展开面板里的歌曲封面）始终可响应
    if (gestureRecognizer.view != self.island && [gestureRecognizer isKindOfClass:[UITapGestureRecognizer class]]) return YES;
    UIView *v = touch.view;
    while (v) {
        if ([v isKindOfClass:[UIControl class]]) return NO;
        if (v.tag == 9001) return NO; // 专辑封面：交给它自己的点击（进入播放软件）
        v = v.superview;
    }
    return YES;
}

// ---------------------------------------------------------------- geometry helpers
- (BOOL)isNotchStyle {
    return (self.prefIdleStyle == DPIdleStyleNotch13 || self.prefIdleStyle == DPIdleStyleNotch12);
}

- (CGFloat)compactHeight {
    // activity pills are 2pt taller than the idle notch in notch styles; same height in capsule style
    if ([self isNotchStyle]) return self.prefIdleHeight + 2.0;
    return self.prefIdleHeight;
}

- (CGFloat)compactActivityWidth {
    // base activity width for the default idle widths, scaled with the user's 半岛长度
    if (self.prefIdleStyle == DPIdleStyleCapsule) {
        return self.prefIdleWidth + 64.0;
    }
    CGFloat baseIdle = (self.prefIdleStyle == DPIdleStyleNotch12) ? 204.0 : 162.0;
    CGFloat baseAct = (self.prefIdleStyle == DPIdleStyleNotch12) ? 214.0 : 200.0;
    CGFloat scale = self.prefIdleWidth / baseIdle;
    return round(baseAct * scale);
}

- (CGFloat)cornerRadiusForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    if (expanded) {
        if (activity == DPActivityFlashlight) return 38.0;
        if (activity == DPActivityNotification) return 28.0;
        return 30.0;
    }
    if (activity == DPActivityNone) {
        return self.prefIdleHeight / 2.0;
    }
    return [self compactHeight] / 2.0;
}

- (CACornerMask)maskedCornersForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    // expanded drawers are attached to the top edge (bottom corners rounded);
    // floating capsule style keeps all four corners rounded
    if (expanded) {
        if (activity == DPActivityNotification) {
            // 悬浮通知卡片：四角圆角，位于刘海下方
            return kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
        }
        if (activity == DPActivityFlashlight && ![self isNotchStyle]) {
            return kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
        }
        return kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    }
    if ([self isNotchStyle]) return kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    return kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
}

- (BOOL)islandHiddenForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    return (!expanded && activity == DPActivityNone && self.prefIdleStyle == DPIdleStyleNone);
}

// ---------------------------------------------------------------- activity resolution
- (BOOL)musicAvailable {
    // keep the music pill while paused: any current now-playing info keeps it on the island
    return (self.musicTitle.length > 0);
}

- (BOOL)callActive {
    return self.activeCallUUID != nil;
}

- (BOOL)lowBattery {
    if (self.charging) return NO;
    if (self.batteryLevel < 0.0f) return NO;
    return (self.batteryLevel <= 0.20f);
}

- (BOOL)timerActive {
    return (self.timerState != 0) || self.sysTimerActive;
}

- (NSTimeInterval)timerRemaining {
    if (self.timerState == 1 && self.timerEndDate) {
        NSTimeInterval r = [self.timerEndDate timeIntervalSinceNow];
        return r > 0 ? r : 0;
    }
    if (self.timerState == 2 && !self.sysTimerActive) return 0;
    if (self.sysTimerActive) {
        NSTimeInterval r = self.sysTimerFireDate - [NSDate timeIntervalSinceReferenceDate];
        return r > 0 ? r : 0;
    }
    return 0;
}

- (NSArray *)activeActivities {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:5];
    if (!self.prefEnabled) return arr;
    if (self.prefCall && [self callActive]) [arr addObject:@(DPActivityCall)];
    if (self.prefRecording && self.screenRecording) [arr addObject:@(DPActivityRecording)];
    if (self.prefTimer && [self timerActive]) [arr addObject:@(DPActivityTimer)];
    if (self.prefFlashlight && self.torchOn) [arr addObject:@(DPActivityFlashlight)];
    if (self.prefMusic && self.musicTitle.length > 0) [arr addObject:@(DPActivityMusic)];
    // 充电不再作为常驻活动：改为插电瞬间的短暂提示（见 currentActivity / batteryChanged）
    if (self.prefBattery && !self.charging && [self lowBattery]) [arr addObject:@(DPActivityLowBattery)];
    return arr;
}

- (DPActivity)primaryAvailableActivity {
    NSArray *acts = [self activeActivities];
    if (acts.count == 0) return DPActivityNone;
    return (DPActivity)[acts[0] integerValue];
}

- (DPActivity)currentActivity {
    if (!self.prefEnabled) return DPActivityNone;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.prefRinger && self.ringerUntil > now) return DPActivityRinger;
    if (self.noticeText.length > 0 && self.noticeUntil > now) return DPActivityNotice;
    if (self.prefNotif && self.peek) return DPActivityNotification;
    // 充电提示：插电后短暂出现几秒，随后自动消失，不再常驻
    if (self.prefBattery && self.charging && self.chargingPeekUntil > now) return DPActivityCharging;
    if (self.activityHidden) return DPActivityNone;
    return [self primaryAvailableActivity];
}

- (CGRect)frameForActivity:(DPActivity)activity expanded:(BOOL)expanded {
    CGFloat screenW = [self layoutWidth];
    if (screenW < 100.0) screenW = 375.0;
    if (expanded) {
        if (activity == DPActivityNotification) {
            // 通知：悬浮卡片整体下移，出现在刘海正下方一点（不贴顶、不遮状态栏）
            CGFloat nw = MIN(screenW - 20.0, 440.0);
            CGFloat nh = 98.0;
            CGFloat ny = self.prefIdleHeight + 6.0;
            return CGRectMake((screenW - nw) / 2.0, ny, nw, nh);
        }
        if (activity == DPActivityFlashlight) {
            // 手电筒：半岛从顶部向下伸长的竖向面板（居中，比全宽抽屉窄）
            CGFloat pw = MIN(screenW - 72.0, 300.0);
            if (pw < 200.0) pw = MAX(180.0, screenW - 40.0);
            CGFloat ph = 152.0;
            CGFloat py = [self isNotchStyle] ? 0.0 : DP_TOP_Y;
            return CGRectMake((screenW - pw) / 2.0, py, pw, ph);
        }
        // notch style: attached to the top edge, full width (covers status bar so time/signal/battery disappear)
        CGFloat h = 86.0;
        switch (activity) {
            case DPActivityNotification: h = 98.0; break;
            case DPActivityNone: h = 112.0; break;
            case DPActivityCharging:
            case DPActivityLowBattery: h = 80.0; break;
            default: h = 86.0; break;
        }
        return CGRectMake(0.0, 0.0, screenW, h);
    }
    if (activity == DPActivityNone) {
        // 锁屏时刘海明显变长（有锁/开锁动画期间），解锁动画结束后恢复原长
        CGFloat lockBump = (self.deviceLocked || self.lockAnimOpen) ? 64.0 : 0.0;
        if (self.prefIdleStyle == DPIdleStyleNone) {
            CGFloat w = self.prefIdleWidth + lockBump;
            if (w > screenW - 24.0) w = screenW - 24.0;
            return CGRectMake((screenW - w) / 2.0, DP_TOP_Y, w, self.prefIdleHeight);
        }
        if ([self isNotchStyle]) {
            CGFloat w = self.prefIdleWidth + lockBump;
            if (w > screenW - 24.0) w = screenW - 24.0;
            CGFloat h = self.prefIdleHeight;
            return CGRectMake((screenW - w) / 2.0, 0.0, w, h);
        }
        CGFloat w = self.prefIdleWidth + lockBump;
        if (w > screenW - 24.0) w = screenW - 24.0;
        CGFloat h = self.prefIdleHeight;
        return CGRectMake((screenW - w) / 2.0, DP_TOP_Y, w, h);
    }
    CGFloat ch = [self compactHeight];
    if (activity == DPActivityRinger) {
        // slightly enlarged pill (not expanded): bell on the left, state text on the right
        CGFloat rw = dpClamp(self.prefIdleWidth + 14.0, 150.0, 240.0);
        if (rw > screenW - 60.0) rw = screenW - 60.0;
        CGFloat ry = [self isNotchStyle] ? 0.0 : DP_TOP_Y;
        return CGRectMake((screenW - rw) / 2.0, ry, rw, ch);
    }
    CGFloat w = [self compactActivityWidth];
    NSInteger avail = MAX(0, (NSInteger)[self activeActivities].count - 1);
    NSInteger dots = MIN(self.splitCount, MIN(2, avail));
    if (dots > 0) {
        CGFloat budget = (screenW - DP_EXPANDED_EAR * 2.0) - (CGFloat)dots * 34.0;
        if (w > budget) w = budget;
        if (w < 140.0) w = 140.0;
    }
    if (w > screenW - 60.0) w = screenW - 60.0;
    CGFloat y = [self isNotchStyle] ? 0.0 : DP_TOP_Y;
    return CGRectMake((screenW - w) / 2.0, y, w, ch);
}

- (NSString *)signatureForActivity:(DPActivity)activity {
    NSString *m = self.expanded ? @"e" : @"c";
    NSString *base = @"none";
    switch (activity) {
        case DPActivityNone:
            if (self.expanded) base = @"e-none";
            else base = [NSString stringWithFormat:@"c-none-%d-%d-%d", (int)round(self.prefIdleWidth), (int)round(self.prefIdleHeight), (int)self.prefIdleStyle];
            break;
        case DPActivityMusic:
            base = [NSString stringWithFormat:@"%@-music-%lu-%@-%@-%d", m, (unsigned long)self.musicArtHash, self.musicTitle ?: @"", self.musicArtist ?: @"", (int)self.musicPlaying];
            break;
        case DPActivityTimer:
            base = [NSString stringWithFormat:@"%@-timer-%ld-%d", m, (long)self.timerState, (int)self.sysTimerActive];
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
        case DPActivityRecording:
            base = [NSString stringWithFormat:@"%@-rec", m];
            break;
        case DPActivityFlashlight:
            base = [NSString stringWithFormat:@"%@-torch", m];
            break;
        case DPActivityRinger:
            base = [NSString stringWithFormat:@"%@-ringer-%d", m, (int)self.ringerMuted];
            break;
        case DPActivityNotice:
            base = [NSString stringWithFormat:@"%@-notice-%d-%@", m, (int)self.noticeGlyph, self.noticeText ?: @""];
            break;
    }
    // base (activity + content hash) comes first, separated by \x1f from the layout/state prefix,
    // so renderAnimated: can tell "same music capsule, only content changed" and update in place.
    return [NSString stringWithFormat:@"%@\x1f%d|%d|%d|%d|%d|%ld|%ld|%ld|%d|%d|%@",
            base, (int)self.prefIdleStyle, (int)round(self.prefIdleWidth), (int)round(self.prefIdleHeight),
            (int)self.activityHidden, (int)self.prefCompactWidth,
            (long)self.splitCount, (long)self.dotRightKind, (long)self.dotLeftKind,
            (int)self.deviceLocked, (int)self.lockAnimOpen,
            self.prefEqColor ?: @""];
}

static NSString *dpSigBase(NSString *sig) {
    if (!sig) return @"";
    NSRange r = [sig rangeOfString:@"\x1f"];
    return r.location == NSNotFound ? sig : [sig substringToIndex:r.location];
}

static NSString *dpSigPrefix(NSString *sig) {
    if (!sig) return @"";
    NSRange r = [sig rangeOfString:@"\x1f"];
    return r.location == NSNotFound ? @"" : [sig substringFromIndex:r.location + 1];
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
        if (self.expandedActivity == DPActivityTimer && (!self.prefTimer || ![self timerActive])) invalid = YES;
        if (self.expandedActivity == DPActivityNotification && (!self.prefNotif || !self.peek)) invalid = YES;
        if (self.expandedActivity == DPActivityCharging && (!self.prefBattery || !self.charging)) invalid = YES;
        if (self.expandedActivity == DPActivityLowBattery && (!self.prefBattery || self.charging || ![self lowBattery])) invalid = YES;
        if (self.expandedActivity == DPActivityRecording && (!self.prefRecording || !self.screenRecording)) invalid = YES;
        if (self.expandedActivity == DPActivityFlashlight && (!self.prefFlashlight || !self.torchOn)) invalid = YES;
        if (self.expandedActivity == DPActivityRinger && (!self.prefRinger || self.ringerUntil <= [NSDate timeIntervalSinceReferenceDate])) invalid = YES;
        if (self.expandedActivity == DPActivityNotice) invalid = YES;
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
    NSString *prevSig = self.renderKey;
    BOOL changed = ![prevSig isEqualToString:sig];
    BOOL wasIdle = (prevSig == nil) || [prevSig rangeOfString:@"-none"].location != NSNotFound;
    BOOL hidden = [self islandHiddenForActivity:act expanded:self.expanded];
    CGRect f = [self frameForActivity:act expanded:self.expanded];

    // 同一首音乐胶囊/展开面板只是内容变化（歌名/封面/播放状态）时原地更新，不重建视图、不改 alpha，
    // 这样刷新歌词、切歌、元数据推送都不会闪烁或缩一下。
    BOOL inPlace = NO;
    if (changed && prevSig) {
        NSString *newBase = dpSigBase(sig);
        NSString *prevBase = dpSigBase(prevSig);
        if ([dpSigPrefix(prevSig) isEqualToString:dpSigPrefix(sig)]) {
            if ([newBase hasPrefix:@"c-music-"] && [prevBase hasPrefix:@"c-music-"]) {
                inPlace = [self updateCompactMusicInPlace];
            } else if ([newBase hasPrefix:@"e-music-"] && [prevBase hasPrefix:@"e-music-"]) {
                inPlace = [self updateExpandedMusicInPlace];
            }
        }
    }
    if (changed) {
        self.renderKey = sig;
        if (!inPlace) {
            [self rebuildContentForActivity:act finalFrame:f];
        }
    }

    BOOL pop = changed && !self.expanded && wasIdle && (act != DPActivityNone) && !hidden;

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

    void (^apply)(void) = ^{
        self.island.hidden = hidden;
        CGFloat radius = [self cornerRadiusForActivity:act expanded:self.expanded];
        CACornerMask masked = [self maskedCornersForActivity:act expanded:self.expanded];
        if (!hidden) {
            // Never assign a frame while the view carries a non-identity transform
            // (UIKit would derive the wrong bounds and the island ends up resized / offset).
            self.island.transform = CGAffineTransformIdentity;
            self.island.frame = f;
            self.island.layer.cornerRadius = radius;
            self.island.layer.maskedCorners = masked;
        }
        if (self.islandShadow) {
            // 展开时在岛下方加柔和投影（独立阴影层放在岛后面，岛本身仍裁剪圆角）
            self.islandShadow.hidden = hidden;
            if (!hidden) {
                self.islandShadow.transform = CGAffineTransformIdentity;
                self.islandShadow.frame = f;
                self.islandShadow.layer.cornerRadius = radius;
                self.islandShadow.layer.maskedCorners = masked;
                self.islandShadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.islandShadow.bounds cornerRadius:radius].CGPath;
            }
            self.islandShadow.alpha = (self.expanded && !hidden) ? 1.0 : 0.0;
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
    };

    if (animated) {
        [UIView animateWithDuration:0.36 delay:0 usingSpringWithDamping:0.84 initialSpringVelocity:0.45 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:apply completion:nil];
        if (pop && !hidden) {
            // presentation-only pop: animates the layer's scale, the model frame stays untouched
            [self playIslandScaleBounceFrom:0.92 peak:1.045 settle:0.985 duration:0.52];
        }
    } else {
        apply();
    }
}

// Layer-only bounce. Never touches island.frame / island.transform (model values stay put),
// so it can never fight with layout updates from renderAnimated:.
- (void)playIslandScaleBounceFrom:(CGFloat)from peak:(CGFloat)peak settle:(CGFloat)settle duration:(NSTimeInterval)duration {
    if (!self.island || self.island.hidden) return;
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    a.values = @[@(from), @(peak), @(settle), @(1.0)];
    a.keyTimes = @[@0.0, @0.40, @0.74, @1.0];
    a.timingFunctions = @[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                          [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
                          [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    a.duration = duration;
    a.fillMode = kCAFillModeBackwards;
    [self.island.layer removeAnimationForKey:@"dpBounce"];
    [self.island.layer addAnimation:a forKey:@"dpBounce"];
}

- (void)rebuildContentForActivity:(DPActivity)activity finalFrame:(CGRect)f {
    [self.island.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    self.tickLabel = nil;
    self.battLabel = nil;
    self.recLabel = nil;
    self.eqView = nil;
    self.battView = nil;
    self.levelTrack = nil;
    self.levelFill = nil;
    self.levelKnob = nil;
    self.lyricsLabel = nil;
    self.musicArtView = nil;
    self.musicTitleLabel = nil;
    self.musicArtistLabel = nil;
    self.musicPlayGlyph = nil;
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
            case DPActivityRecording: [self buildCompactRecordingWidth:w height:h]; break;
            case DPActivityFlashlight: [self buildCompactFlashlightWidth:w height:h]; break;
            case DPActivityRinger: [self buildCompactRingerWidth:w height:h muted:self.ringerMuted]; break;
            case DPActivityNotice: [self buildCompactNoticeWidth:w height:h]; break;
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
        case DPActivityRecording: [self buildExpandedRecordingWidth:w height:h]; break;
        case DPActivityFlashlight: [self buildExpandedFlashlightWidth:w height:h]; break;
        case DPActivityRinger: [self buildExpandedRingerWidth:w height:h muted:self.ringerMuted]; break;
        case DPActivityNotice: [self buildCompactNoticeWidth:w height:h]; break;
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
    // 待机纯黑刘海（无摄像头/听筒装饰）；锁屏时左侧出现小锁（带弹出动画），
    // 解锁时播放开锁动画，动画结束后小锁消失、刘海缩短回原样
    if (!(self.deviceLocked || self.lockAnimOpen)) return;
    CGFloat lh = MIN(20.0, h - 8.0);
    if (lh < 12.0) lh = 12.0;
    CGFloat ls = round(lh * 0.8);
    DPGlyphView *lock = [[DPGlyphView alloc] initWithFrame:CGRectMake(20.0, round((h - lh) / 2.0), ls, lh)];
    lock.backgroundColor = [UIColor clearColor];
    BOOL unlocking = (!self.deviceLocked && self.lockAnimOpen);
    lock.glyph = self.deviceLocked ? DPGlyphLockClosed : DPGlyphLockOpen;
    lock.tint = [UIColor colorWithWhite:0.96 alpha:1.0];
    [self.island addSubview:lock];

    if (unlocking) {
        // 解锁：锁梁打开 + 向上轻跳 + 放大再落回 + 轻微旋转，停留片刻后消失
        CAKeyframeAnimation *sc = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        sc.values = @[@0.88, @1.28, @0.94, @1.06, @1.0];
        sc.keyTimes = @[@0.0, @0.34, @0.62, @0.84, @1.0];
        sc.duration = 0.80;
        sc.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [lock.layer addAnimation:sc forKey:@"dpLockUnlock"];
        CAKeyframeAnimation *ty = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.y"];
        ty.values = @[@0.0, @-5.0, @0.0, @-1.5, @0.0];
        ty.keyTimes = sc.keyTimes;
        ty.duration = 0.80;
        [lock.layer addAnimation:ty forKey:@"dpLockHop"];
        CABasicAnimation *rot = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        rot.fromValue = @0.0;
        rot.toValue = @(-0.34);
        rot.duration = 0.36;
        rot.autoreverses = YES;
        rot.repeatCount = 1;
        [lock.layer addAnimation:rot forKey:@"dpLockRot"];
    } else {
        // 上锁：小锁从上方落下 + 弹性放大出现 + 淡入
        lock.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, -8.0), 0.2, 0.2);
        lock.alpha = 0.0;
        [UIView animateWithDuration:0.52 delay:0.04 usingSpringWithDamping:0.56 initialSpringVelocity:0.9 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
            lock.transform = CGAffineTransformIdentity;
            lock.alpha = 1.0;
        } completion:nil];
    }
}

// 临时提示胶囊（低电量模式开/关、电量低于 20% 等）
- (void)buildCompactNoticeWidth:(CGFloat)w height:(CGFloat)h {
    UIColor *tint = self.noticeColor ?: dpOrange();
    CGFloat gs = 18.0;
    DPGlyphView *g = [[DPGlyphView alloc] initWithFrame:CGRectMake(14.0, (h - gs) / 2.0, gs, gs)];
    g.glyph = self.noticeGlyph;
    g.tint = tint;
    g.backgroundColor = [UIColor clearColor];
    [self.island addSubview:g];
    UILabel *t = dpLabel([UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold], [UIColor whiteColor]);
    t.frame = CGRectMake(38.0, 0, w - 38.0 - 12.0, h);
    t.center = CGPointMake(t.center.x, h / 2.0);
    t.text = self.noticeText ?: @"";
    [self.island addSubview:t];
}

- (void)showNoticeText:(NSString *)text glyph:(DPGlyph)glyph color:(UIColor *)color duration:(NSTimeInterval)duration {
    if (text.length == 0) return;
    void (^work)(void) = ^{
        if (!self.prefEnabled) return;
        self.noticeText = text;
        self.noticeGlyph = glyph;
        self.noticeColor = color;
        self.noticeUntil = [NSDate timeIntervalSinceReferenceDate] + MAX(1.0, duration);
        self.activityHidden = NO;
        if (self.expanded && self.expandedActivity == DPActivityNotice) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
        self.needsRender = YES;
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)buildCompactMusicWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat artSize = 24.0;
    UIImageView *art = [self iconViewWithImage:self.musicArt frame:CGRectMake(10.0, (h - artSize) / 2.0, artSize, artSize) radius:6.0 fallback:@"♪" fontSize:13.0];
    [self.island addSubview:art];
    self.musicArtView = art;
    UILabel *title = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], [UIColor whiteColor]);
    title.frame = CGRectMake(40.0, 0, w - 40.0 - 36.0, h);
    title.center = CGPointMake(title.center.x, h / 2.0);
    title.text = self.musicTitle;
    [self.island addSubview:title];
    self.musicTitleLabel = title;
    DPEqualizerView *eq = [[DPEqualizerView alloc] initWithFrame:CGRectMake(w - 28.0, (h - 14.0) / 2.0, 18.0, 14.0)];
    eq.playing = self.musicPlaying;
    [eq setBaseColor:[self eqColorForName:self.prefEqColor]];
    [self.island addSubview:eq];
    [eq advance];
    self.eqView = eq;
}

// 原地刷新紧凑音乐胶囊（标题/封面/播放状态），不重建子视图
- (BOOL)updateCompactMusicInPlace {
    if (!self.musicTitleLabel || !self.musicArtView) return NO;
    if (![self.musicTitleLabel.text isEqualToString:self.musicTitle ?: @""]) {
        self.musicTitleLabel.text = self.musicTitle;
    }
    if (self.musicArt) {
        self.musicArtView.image = self.musicArt;
        for (UIView *v in self.musicArtView.subviews) v.hidden = YES;
    }
    if (self.eqView) self.eqView.playing = self.musicPlaying;
    return YES;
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

- (void)buildCompactRecordingWidth:(CGFloat)w height:(CGFloat)h {
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(14.0, (h - 8.0) / 2.0, 8.0, 8.0)];
    dot.backgroundColor = dpRed();
    dot.layer.cornerRadius = 4.0;
    [self.island addSubview:dot];
    UILabel *tag = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold], dpRed());
    tag.text = ([NSDate timeIntervalSinceReferenceDate] < self.recCountdownUntil) ? @"准备录制" : @"录制中";
    tag.frame = CGRectMake(28.0, 0, 62.0, h);
    tag.center = CGPointMake(tag.center.x, h / 2.0);
    [self.island addSubview:tag];
    self.recLabel = tag;
    UILabel *t = dpLabel(dpMono(14.0, UIFontWeightSemibold), dpRed());
    t.textAlignment = NSTextAlignmentRight;
    t.frame = CGRectMake(w - 96.0, 0, 82.0, h);
    t.center = CGPointMake(t.center.x, h / 2.0);
    t.text = [self recordingString];
    [self.island addSubview:t];
    self.tickLabel = t;
}

// ---------------------------------------------------------------- expanded builders (full-width notch drawer)
- (void)buildExpandedMusicWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat artSize = 50.0;
    UIImageView *art = [self iconViewWithImage:self.musicArt frame:CGRectMake(16.0, (h - artSize) / 2.0, artSize, artSize) radius:12.0 fallback:@"♪" fontSize:24.0];
    // 封面可点击 → 进入正在播放的软件（tag 9001 让岛的点击手势放行给封面自己的点击手势）
    art.userInteractionEnabled = YES;
    art.tag = 9001;
    UITapGestureRecognizer *artTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openMusicApp)];
    artTap.cancelsTouchesInView = NO;
    [art addGestureRecognizer:artTap];
    [self.island addSubview:art];
    self.musicArtView = art;

    CGFloat textW = w - 80.0 - 160.0;
    if (textW < 90.0) textW = 90.0;

    UILabel *title = dpLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(80.0, 9.0, textW, 20.0);
    title.text = self.musicTitle.length ? self.musicTitle : @"未知歌曲";
    [self.island addSubview:title];
    self.musicTitleLabel = title;

    UILabel *artist = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular], dpGrayText());
    artist.frame = CGRectMake(80.0, 29.0, textW, 16.0);
    artist.text = self.musicArtist.length ? self.musicArtist : @"未知艺术家";
    [self.island addSubview:artist];
    self.musicArtistLabel = artist;

    UILabel *lyric = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.92 alpha:0.95]);
    lyric.numberOfLines = 2;
    lyric.lineBreakMode = NSLineBreakByTruncatingTail;
    lyric.frame = CGRectMake(80.0, 46.0, textW, 33.0);
    lyric.text = @"正在播放";
    [self.island addSubview:lyric];
    self.lyricsLabel = lyric;

    DPControlButton *prev = [DPControlButton glyphButton:DPGlyphPrev background:dpFill() foreground:[UIColor whiteColor] diameter:34.0];
    prev.center = CGPointMake(w - 126.0, h / 2.0);
    [prev addTarget:self action:@selector(mediaPrevious) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:prev];

    DPControlButton *play = [DPControlButton glyphButton:(self.musicPlaying ? DPGlyphPause : DPGlyphPlay) background:dpFill() foreground:[UIColor whiteColor] diameter:34.0];
    play.center = CGPointMake(w - 74.0, h / 2.0);
    [play addTarget:self action:@selector(mediaPlayPause) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:play];
    for (UIView *sv in play.subviews) {
        if ([sv isKindOfClass:[DPGlyphView class]]) { self.musicPlayGlyph = (DPGlyphView *)sv; break; }
    }

    DPControlButton *next = [DPControlButton glyphButton:DPGlyphNext background:dpFill() foreground:[UIColor whiteColor] diameter:34.0];
    next.center = CGPointMake(w - 22.0, h / 2.0);
    [next addTarget:self action:@selector(mediaNext) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:next];

    [self updateLyricsDisplay];
}

// 原地刷新展开音乐面板（歌名/歌手/封面/播放按钮图标），避免切歌或播放状态变化时整块重建闪烁
- (BOOL)updateExpandedMusicInPlace {
    if (!self.musicTitleLabel || !self.musicArtView) return NO;
    NSString *t = self.musicTitle.length ? self.musicTitle : @"未知歌曲";
    if (![self.musicTitleLabel.text isEqualToString:t]) self.musicTitleLabel.text = t;
    if (self.musicArtistLabel) {
        NSString *a = self.musicArtist.length ? self.musicArtist : @"未知艺术家";
        if (![self.musicArtistLabel.text isEqualToString:a]) self.musicArtistLabel.text = a;
    }
    if (self.musicArt) {
        self.musicArtView.image = self.musicArt;
        for (UIView *v in self.musicArtView.subviews) v.hidden = YES;
    }
    if (self.musicPlayGlyph) {
        DPGlyph g = self.musicPlaying ? DPGlyphPause : DPGlyphPlay;
        if (self.musicPlayGlyph.glyph != g) self.musicPlayGlyph.glyph = g;
    }
    [self updateLyricsDisplay];
    return YES;
}

// 点击展开面板里的歌曲封面：跳到当前正在播放音乐的 App
- (void)openMusicApp {
    NSString *bid = self.musicBundleID;
    if (bid.length == 0) return;
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    [self openAppWithBundleID:bid];
    // 跳转后收起面板，避免展开抽屉遮挡目标 App 顶部
    self.expanded = NO;
    self.expandedActivity = DPActivityNone;
    self.needsRender = YES;
    [self renderAnimated:YES];
}

// 通过 LSApplicationWorkspace 打开任意 App（失败回退 SBApplication launch）
- (void)openAppWithBundleID:(NSString *)bid {
    if (bid.length == 0) return;
    BOOL opened = NO;
    @try {
        Class ws = NSClassFromString(@"LSApplicationWorkspace");
        if (!ws) {
            dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
            ws = NSClassFromString(@"LSApplicationWorkspace");
        }
        SEL defSel = sel_registerName("defaultWorkspace");
        SEL openSel = sel_registerName("openApplicationWithBundleID:");
        if (ws && [ws respondsToSelector:defSel]) {
            id workspace = ((id (*)(id, SEL))objc_msgSend)((id)ws, defSel);
            if (workspace && [workspace respondsToSelector:openSel]) {
                ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, openSel, bid);
                opened = YES;
            }
        }
    } @catch (NSException *exception) {
        opened = NO;
    }
    if (!opened) {
        @try {
            Class ac = NSClassFromString(@"SBApplicationController");
            SEL sh = sel_registerName("sharedInstance");
            SEL appSel = sel_registerName("applicationWithBundleIdentifier:");
            SEL launchSel = sel_registerName("launch");
            if (ac && [ac respondsToSelector:sh]) {
                id inst = ((id (*)(id, SEL))objc_msgSend)((id)ac, sh);
                if (inst && [inst respondsToSelector:appSel]) {
                    id app = ((id (*)(id, SEL, id))objc_msgSend)(inst, appSel, bid);
                    if (app && [app respondsToSelector:launchSel]) {
                        ((void (*)(id, SEL))objc_msgSend)(app, launchSel);
                    }
                }
            }
        } @catch (NSException *exception) {
        }
    }
}

- (void)buildExpandedTimerWidth:(CGFloat)w height:(CGFloat)h {
    if (self.timerState == 2 && !self.sysTimerActive) {
        UILabel *title = dpLabel([UIFont systemFontOfSize:20.0 weight:UIFontWeightBold], [UIColor whiteColor]);
        title.frame = CGRectMake(18.0, 18.0, 160.0, 26.0);
        title.text = @"计时结束";
        [self.island addSubview:title];

        UILabel *sub = dpLabel([UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium], dpOrange());
        sub.frame = CGRectMake(18.0, 50.0, 160.0, 18.0);
        sub.text = @"时间到";
        [self.island addSubview:sub];

        DPControlButton *again = [DPControlButton textButton:@"再来一次" background:dpFill() foreground:dpOrange() size:CGSizeMake(74.0, 32.0) fontSize:13.0];
        again.center = CGPointMake(w - 120.0, h / 2.0);
        [again addTarget:self action:@selector(timerRestart) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:again];

        DPControlButton *close = [DPControlButton textButton:@"关闭" background:dpFill() foreground:[UIColor whiteColor] size:CGSizeMake(58.0, 32.0) fontSize:13.0];
        close.center = CGPointMake(w - 40.0, h / 2.0);
        [close addTarget:self action:@selector(timerCancel) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:close];
        return;
    }

    UILabel *t = dpLabel(dpMono(32.0, UIFontWeightSemibold), [UIColor whiteColor]);
    t.frame = CGRectMake(18.0, 12.0, 190.0, 40.0);
    t.text = [self timerString];
    [self.island addSubview:t];
    self.tickLabel = t;

    UILabel *sub = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], dpOrange());
    sub.frame = CGRectMake(18.0, 54.0, 200.0, 18.0);
    sub.text = self.sysTimerActive ? @"系统计时器（时钟 App）" : @"计时中";
    [self.island addSubview:sub];

    if (!self.sysTimerActive) {
        DPControlButton *add = [DPControlButton textButton:@"+1 分" background:dpFill() foreground:dpOrange() size:CGSizeMake(64.0, 32.0) fontSize:13.0];
        add.center = CGPointMake(w - 120.0, h / 2.0);
        [add addTarget:self action:@selector(timerAddMinute) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:add];
    }

    DPControlButton *stop = [DPControlButton textButton:@"结束" background:[UIColor colorWithRed:0.24 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(58.0, 32.0) fontSize:13.0];
    stop.center = CGPointMake(w - 40.0, h / 2.0);
    [stop addTarget:self action:@selector(timerCancel) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:stop];
}

- (void)buildExpandedCallWidth:(CGFloat)w height:(CGFloat)h {
    UILabel *title = dpLabel([UIFont systemFontOfSize:19.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(18.0, 16.0, w - 190.0, 25.0);
    title.text = self.activeCallConnected ? @"通话中" : (self.activeCallIncoming ? @"来电" : @"正在呼叫");
    [self.island addSubview:title];

    UILabel *sub = dpLabel([UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium], dpGrayText());
    sub.frame = CGRectMake(18.0, 46.0, w - 170.0, 20.0);
    if (self.activeCallConnected) {
        sub.font = dpMono(16.0, UIFontWeightMedium);
        sub.text = [self callElapsedString];
        self.tickLabel = sub;
    } else if (self.activeCallIncoming) {
        sub.text = @"灵动半岛来电提醒";
    } else {
        sub.text = @"等待对方接听…";
    }
    [self.island addSubview:sub];

    if (self.activeCallIncoming && !self.activeCallConnected) {
        DPControlButton *decline = [DPControlButton textButton:@"拒绝" background:[UIColor colorWithRed:0.25 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(58.0, 32.0) fontSize:13.0];
        decline.center = CGPointMake(w - 110.0, h / 2.0);
        [decline addTarget:self action:@selector(declineCall) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:decline];

        DPControlButton *answer = [DPControlButton textButton:@"接听" background:[UIColor colorWithRed:0.11 green:0.26 blue:0.16 alpha:1.0] foreground:dpGreen() size:CGSizeMake(58.0, 32.0) fontSize:13.0];
        answer.center = CGPointMake(w - 42.0, h / 2.0);
        [answer addTarget:self action:@selector(answerCall) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:answer];
    } else {
        DPControlButton *end = [DPControlButton textButton:@"挂断" background:[UIColor colorWithRed:0.25 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(62.0, 32.0) fontSize:13.0];
        end.center = CGPointMake(w - 44.0, h / 2.0);
        [end addTarget:self action:@selector(endCall) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:end];
    }
}

- (void)buildExpandedBatteryCharging:(BOOL)charging width:(CGFloat)w height:(CGFloat)h {
    UIColor *tint = charging ? dpGreen() : dpRed();
    DPBatteryView *bv = [[DPBatteryView alloc] initWithFrame:CGRectMake(18.0, (h - 24.0) / 2.0, 44.0, 24.0)];
    bv.backgroundColor = [UIColor clearColor];
    bv.tint = tint;
    bv.level = self.batteryLevel;
    bv.charging = charging;
    [self.island addSubview:bv];
    self.battView = bv;

    int pct = (int)roundf((self.batteryLevel < 0 ? 0.0f : self.batteryLevel) * 100.0f);
    UILabel *big = dpLabel(dpMono(30.0, UIFontWeightBold), tint);
    big.frame = CGRectMake(76.0, 14.0, 120.0, 36.0);
    big.text = [NSString stringWithFormat:@"%d%%", pct];
    [self.island addSubview:big];
    self.tickLabel = big;

    UILabel *sub = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], dpGrayText());
    sub.frame = CGRectMake(76.0, 50.0, w - 92.0, 17.0);
    sub.text = charging ? @"正在充电" : @"电量不足，请及时充电";
    [self.island addSubview:sub];
}

- (void)buildExpandedNotificationWidth:(CGFloat)w height:(CGFloat)h {
    NSString *section = [self.peek objectForKey:@"section"];
    NSString *titleText = [self.peek objectForKey:@"title"];
    NSString *message = [self.peek objectForKey:@"message"];
    UIImage *icon = [self appIconForBundleID:section];
    UIImageView *iv = [self iconViewWithImage:icon frame:CGRectMake(16.0, 26.0, 46.0, 46.0) radius:11.0 fallback:titleText fontSize:21.0];
    [self.island addSubview:iv];

    UILabel *now = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.52 alpha:1.0]);
    now.textAlignment = NSTextAlignmentRight;
    now.text = @"现在";
    now.frame = CGRectMake(w - 62.0, 20.0, 46.0, 16.0);
    [self.island addSubview:now];

    UILabel *title = dpLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(76.0, 18.0, w - 76.0 - 74.0, 20.0);
    title.text = titleText;
    [self.island addSubview:title];

    UILabel *msg = dpLabel([UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular], [UIColor colorWithRed:0.78 green:0.78 blue:0.80 alpha:1.0]);
    msg.numberOfLines = 2;
    msg.lineBreakMode = NSLineBreakByTruncatingTail;
    msg.frame = CGRectMake(76.0, 40.0, w - 76.0 - 16.0, 36.0);
    msg.text = message.length ? message : @" ";
    [self.island addSubview:msg];

    UILabel *app = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.52 alpha:1.0]);
    app.frame = CGRectMake(76.0, 80.0, w - 96.0, 14.0);
    app.text = [self appNameForBundleID:section];
    [self.island addSubview:app];
}

- (void)buildExpandedRecordingWidth:(CGFloat)w height:(CGFloat)h {
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(20.0, 8.0 + (h - 8.0) / 2.0 - 26.0, 10.0, 10.0)];
    dot.backgroundColor = dpRed();
    dot.layer.cornerRadius = 5.0;
    [self.island addSubview:dot];

    UILabel *title = dpLabel([UIFont systemFontOfSize:17.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(38.0, 18.0, w - 38.0 - 120.0, 22.0);
    title.text = @"正在录制屏幕";
    [self.island addSubview:title];

    UILabel *sub = dpLabel(dpMono(16.0, UIFontWeightMedium), dpRed());
    sub.frame = CGRectMake(38.0, 46.0, w - 38.0 - 120.0, 22.0);
    sub.text = [self recordingString];
    [self.island addSubview:sub];
    self.tickLabel = sub;

    DPControlButton *stop = [DPControlButton textButton:@"停止录制" background:[UIColor colorWithRed:0.27 green:0.12 blue:0.12 alpha:1.0] foreground:dpRed() size:CGSizeMake(88.0, 32.0) fontSize:13.0];
    stop.center = CGPointMake(w - 64.0, h / 2.0);
    [stop addTarget:self action:@selector(stopScreenRecording) forControlEvents:UIControlEventTouchUpInside];
    [self.island addSubview:stop];
}

- (void)buildCompactFlashlightWidth:(CGFloat)w height:(CGFloat)h {
    UIColor *yellow = [UIColor colorWithRed:1.0 green:0.84 blue:0.04 alpha:1.0];
    UILabel *tag = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold], yellow);
    tag.text = @"手电筒";
    tag.frame = CGRectMake(14.0, 0, 56.0, h);
    tag.center = CGPointMake(tag.center.x, h / 2.0);
    [self.island addSubview:tag];
    UILabel *t = dpLabel(dpMono(14.0, UIFontWeightSemibold), yellow);
    t.textAlignment = NSTextAlignmentRight;
    t.frame = CGRectMake(w - 64.0, 0, 52.0, h);
    t.center = CGPointMake(t.center.x, h / 2.0);
    t.text = [NSString stringWithFormat:@"%d%%", (int)roundf(MAX(0.0, MIN(1.0, self.torchLevel)) * 100.0)];
    [self.island addSubview:t];
    self.tickLabel = t;
}

- (void)buildExpandedFlashlightWidth:(CGFloat)w height:(CGFloat)h {
    // 手电筒面板：半岛向下伸长，顶部为图标/标题/百分比，中间为可拖动的亮度滑条
    UIColor *yellow = [UIColor colorWithRed:1.0 green:0.84 blue:0.04 alpha:1.0];
    UIView *badge = [[UIView alloc] initWithFrame:CGRectMake(22.0, 22.0, 38.0, 38.0)];
    badge.backgroundColor = [UIColor colorWithRed:0.24 green:0.20 blue:0.05 alpha:1.0];
    badge.layer.cornerRadius = 19.0;
    [self.island addSubview:badge];
    DPGlyphView *icon = [[DPGlyphView alloc] initWithFrame:CGRectMake(8.0, 8.0, 22.0, 22.0)];
    icon.glyph = DPGlyphTorch;
    icon.tint = yellow;
    icon.backgroundColor = [UIColor clearColor];
    [badge addSubview:icon];

    UILabel *title = dpLabel([UIFont systemFontOfSize:17.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(70.0, 21.0, w - 70.0 - 92.0, 22.0);
    title.text = @"手电筒";
    [self.island addSubview:title];

    UILabel *sub = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], dpGrayText());
    sub.frame = CGRectMake(70.0, 43.0, w - 70.0 - 88.0, 16.0);
    sub.text = @"已开启 · 拖动调亮度";
    [self.island addSubview:sub];

    UILabel *pct = dpLabel(dpMono(27.0, UIFontWeightBold), yellow);
    pct.textAlignment = NSTextAlignmentRight;
    pct.frame = CGRectMake(w - 96.0, 20.0, 74.0, 34.0);
    pct.text = [NSString stringWithFormat:@"%d%%", (int)roundf(MAX(0.0, MIN(1.0, self.torchLevel)) * 100.0)];
    [self.island addSubview:pct];
    self.tickLabel = pct;

    CGFloat trackW = w - 44.0;
    CGFloat trackH = 20.0;
    UIView *track = [[UIView alloc] initWithFrame:CGRectMake(22.0, 86.0, trackW, trackH)];
    track.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.11 alpha:1.0];
    track.layer.cornerRadius = trackH / 2.0;
    track.clipsToBounds = YES;
    [self.island addSubview:track];
    self.levelTrack = track;

    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(3.0, 3.0, 20.0, trackH - 6.0)];
    fill.backgroundColor = yellow;
    fill.layer.cornerRadius = (trackH - 6.0) / 2.0;
    [track addSubview:fill];
    self.levelFill = fill;

    UIView *knob = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 26.0, 26.0)];
    knob.backgroundColor = [UIColor whiteColor];
    knob.layer.cornerRadius = 13.0;
    knob.layer.borderWidth = 3.0;
    knob.layer.borderColor = yellow.CGColor;
    knob.layer.shadowColor = yellow.CGColor;
    knob.layer.shadowOpacity = 0.55;
    knob.layer.shadowRadius = 5.0;
    knob.layer.shadowOffset = CGSizeZero;
    [self.island addSubview:knob];
    self.levelKnob = knob;

    UILabel *hint = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.52 alpha:1.0]);
    hint.textAlignment = NSTextAlignmentCenter;
    hint.frame = CGRectMake(16.0, h - 34.0, w - 32.0, 18.0);
    hint.text = @"在半岛上左右或上下拖动，调节亮度";
    [self.island addSubview:hint];

    [self updateTorchBar];
}

- (void)updateTorchBar {
    if (!self.levelTrack || !self.levelFill) return;
    CGFloat trackW = self.levelTrack.bounds.size.width;
    CGFloat trackH = self.levelTrack.bounds.size.height;
    CGFloat lv = MAX(0.05, MIN(1.0, self.torchLevel));
    CGFloat knobCX = 13.0 + (trackW - 26.0) * lv;
    CGRect fr = self.levelFill.frame;
    fr.size.width = MAX(8.0, knobCX - 3.0);
    self.levelFill.frame = fr;
    if (self.levelKnob) {
        CGFloat kcx = [self.levelTrack convertPoint:CGPointMake(knobCX, trackH / 2.0) toView:self.island].x;
        CGFloat kcy = [self.levelTrack convertPoint:CGPointMake(knobCX, trackH / 2.0) toView:self.island].y;
        self.levelKnob.center = CGPointMake(kcx, kcy);
    }
    NSString *s = [NSString stringWithFormat:@"%d%%", (int)roundf(lv * 100.0)];
    if (self.tickLabel && ![self.tickLabel.text isEqualToString:s]) self.tickLabel.text = s;
}

- (void)buildCompactRingerWidth:(CGFloat)w height:(CGFloat)h muted:(BOOL)muted {
    UIColor *tint = muted ? dpOrange() : dpGreen();
    DPGlyphView *bell = [[DPGlyphView alloc] initWithFrame:CGRectMake(16.0, (h - 16.0) / 2.0, 16.0, 16.0)];
    bell.glyph = muted ? DPGlyphBellSlash : DPGlyphBell;
    bell.tint = tint;
    bell.backgroundColor = [UIColor clearColor];
    [self.island addSubview:bell];
    UILabel *tag = dpLabel([UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold], [UIColor whiteColor]);
    tag.text = muted ? @"静音模式" : @"响铃模式";
    tag.frame = CGRectMake(40.0, 0, w - 40.0 - 12.0, h);
    tag.center = CGPointMake(tag.center.x, h / 2.0);
    [self.island addSubview:tag];
}

- (void)buildExpandedRingerWidth:(CGFloat)w height:(CGFloat)h muted:(BOOL)muted {
    UIColor *tint = muted ? dpOrange() : dpGreen();
    UILabel *badge = dpLabel([UIFont systemFontOfSize:20.0 weight:UIFontWeightBold], tint);
    badge.text = muted ? @"静" : @"铃";
    badge.textAlignment = NSTextAlignmentCenter;
    badge.frame = CGRectMake(18.0, 0, 44.0, h);
    badge.center = CGPointMake(badge.center.x, h / 2.0);
    [self.island addSubview:badge];

    UILabel *title = dpLabel([UIFont systemFontOfSize:19.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(74.0, 18.0, w - 90.0, 25.0);
    title.text = muted ? @"静音模式已开启" : @"静音模式已关闭";
    [self.island addSubview:title];

    UILabel *sub = dpLabel([UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium], dpGrayText());
    sub.frame = CGRectMake(74.0, 46.0, w - 90.0, 18.0);
    sub.text = muted ? @"静音拨片已拨到静音" : @"静音拨片已拨回响铃";
    [self.island addSubview:sub];
}

- (void)buildExpandedHubWidth:(CGFloat)w height:(CGFloat)h {
    UILabel *title = dpLabel([UIFont systemFontOfSize:18.0 weight:UIFontWeightBold], [UIColor whiteColor]);
    title.frame = CGRectMake(18.0, 14.0, 160.0, 22.0);
    title.text = @"灵动半岛";
    [self.island addSubview:title];

    UILabel *hint = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.48 alpha:1.0]);
    hint.textAlignment = NSTextAlignmentRight;
    hint.frame = CGRectMake(w - 190.0, 17.0, 174.0, 16.0);
    hint.text = @"点按空白处收起";
    [self.island addSubview:hint];

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    [df setDateFormat:@"M月d日 EEEE"];
    UILabel *date = dpLabel([UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], dpGrayText());
    date.frame = CGRectMake(18.0, 40.0, w - 36.0, 17.0);
    date.text = [NSString stringWithFormat:@"%@ · 点下方开始计时", [df stringFromDate:[NSDate date]]];
    [self.island addSubview:date];

    NSArray *titles = @[@"1 分钟", @"3 分钟", @"5 分钟", @"10 分钟", @"15 分钟"];
    NSArray *minutes = @[@1.0, @3.0, @5.0, @10.0, @15.0];
    CGFloat startX = 18.0, gap = 8.0;
    CGFloat btnW = (w - startX * 2.0 - gap * 4.0) / 5.0;
    CGFloat y = 70.0;
    for (NSUInteger i = 0; i < titles.count; i++) {
        DPControlButton *b = [DPControlButton textButton:titles[i] background:dpFill() foreground:dpOrange() size:CGSizeMake(btnW, 34.0) fontSize:12.0];
        b.frame = CGRectMake(startX + (CGFloat)i * (btnW + gap), y, btnW, 34.0);
        b.tag = (NSInteger)i;
        objc_setAssociatedObject(b, "dpMinutes", minutes[i], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [b addTarget:self action:@selector(openTimerPreset:) forControlEvents:UIControlEventTouchUpInside];
        [self.island addSubview:b];
    }
}

// ---------------------------------------------------------------- interactions
- (void)timerPresetTapped:(DPControlButton *)sender {
    id m = objc_getAssociatedObject(sender, "dpMinutes");
    if ([m respondsToSelector:@selector(doubleValue)]) {
        [self startTimerMinutes:[m doubleValue]];
    }
}

- (void)openTimerPreset:(DPControlButton *)sender {
    [self timerPresetTapped:sender];
}

- (UIColor *)eqColorForName:(NSString *)name {
    if ([name isEqualToString:@"orange"]) return [UIColor colorWithRed:1.00 green:0.62 blue:0.04 alpha:1.0];
    if ([name isEqualToString:@"green"]) return [UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:1.0];
    if ([name isEqualToString:@"blue"]) return [UIColor colorWithRed:0.04 green:0.52 blue:1.00 alpha:1.0];
    if ([name isEqualToString:@"purple"]) return [UIColor colorWithRed:0.75 green:0.35 blue:0.95 alpha:1.0];
    if ([name isEqualToString:@"red"]) return [UIColor colorWithRed:1.00 green:0.27 blue:0.23 alpha:1.0];
    if ([name isEqualToString:@"white"]) return [UIColor whiteColor];
    if ([name isEqualToString:@"mint"]) return [UIColor colorWithRed:0.39 green:0.90 blue:0.89 alpha:1.0];
    return [UIColor colorWithRed:1.00 green:0.22 blue:0.37 alpha:1.0]; // pink (default)
}

// 手电筒展开时：在刘海上左右或上下拖动调节亮度
- (void)onIslandPan:(UIPanGestureRecognizer *)recognizer {
    if (!self.prefEnabled || !self.expanded || self.expandedActivity != DPActivityFlashlight) return;
    CGPoint tr = [recognizer translationInView:self.island];
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.torchStartLevel = self.torchLevel;
        self.torchDragging = YES;
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        CGFloat w = MAX(120.0, self.layoutWidth);
        CGFloat delta = (fabs(tr.x) >= fabs(tr.y)) ? tr.x : (-tr.y);
        CGFloat lv = self.torchStartLevel + delta / (w * 0.72);
        if (lv < 0.05) lv = 0.05;
        if (lv > 1.0) lv = 1.0;
        self.torchLevel = lv;
        [self updateTorchBar];
        [self applyTorchLevel:lv];
    } else if (recognizer.state == UIGestureRecognizerStateEnded || recognizer.state == UIGestureRecognizerStateCancelled) {
        self.torchDragging = NO;
        self.expandTime = [NSDate timeIntervalSinceReferenceDate];
        self.lastTorchApply = 0.0;
        [self applyTorchLevel:self.torchLevel];
    }
}

// 轻点：有活动 → 直接展开（录屏时也展开，在面板里点「停止录制」结束）；空闲 → 稍微变大弹一下；已展开 → 收起
- (void)onIslandTap:(UITapGestureRecognizer *)recognizer {
    if (!self.prefEnabled) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.expanded) {
        DPActivity exAct = self.expandedActivity;
        NSString *section = self.lastBulletinSection;
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
        self.expandTime = now;
        if (exAct == DPActivityNotification && section.length > 0) {
            // 点已展开的通知卡片 → 打开对应 App 并清掉通知
            [self clearPeek];
            [self openAppWithBundleID:section];
        }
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
    if (cur == DPActivityNone) {
        [self playIdleBounce];
        return;
    }
    if (cur == DPActivityRinger || cur == DPActivityNotice) return;
    // 录屏：轻点胶囊不再直接停止，而是展开面板，在面板里点「停止录制」结束
    self.expanded = YES;
    self.expandedActivity = cur;
    self.expandTime = now;
    [self renderAnimated:YES];
}

// 空闲时轻点：稍微变大弹一下（图层缩放弹簧，不展开面板、不改动 frame，避免与布局动画打架）
- (void)playIdleBounce {
    if (!self.island || self.island.hidden) return;
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    [self playIslandScaleBounceFrom:1.0 peak:1.065 settle:0.985 duration:0.52];
}

// 长按：有活动时展开该活动详情；空闲长按不再弹出计时面板（只给一个轻微回弹反馈）
- (void)onIslandLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    if (!self.prefEnabled) return;
    if (self.expanded) return;
    DPActivity prim = [self currentActivity];
    if (prim == DPActivityNone || prim == DPActivityRinger || prim == DPActivityNotification || prim == DPActivityNotice) {
        if (prim == DPActivityNone) [self playIdleBounce];
        return;
    }
    self.activityHidden = NO;
    self.expanded = YES;
    self.expandedActivity = prim;
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    [self renderAnimated:YES];
}

// 向上滑动：收起已展开的详情
- (void)onIslandSwipeUp:(UISwipeGestureRecognizer *)recognizer {
    if (!self.prefEnabled) return;
    if (self.expanded && self.expandedActivity == DPActivityFlashlight) return;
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
        case DPActivityRecording: {
            UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 11.0, 11.0)];
            v.backgroundColor = dpRed();
            v.layer.cornerRadius = 5.5;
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

// ---------------------------------------------------------------- fly-in (app disappears to island)
// 清空音乐状态（暂停后关闭音乐 App / 长时间无媒体信息时调用）
- (void)clearMusicState {
    void (^work)(void) = ^{
        BOOL had = (self.musicTitle.length > 0) || (self.musicArt != nil) || self.musicPlaying;
        if (self.musicTitle.length > 0) {
            // 抑制这条旧歌的暂停信息重新出现（除非再次开始播放或重新打开音乐 App）
            self.musicSuppressedTitle = self.musicTitle;
            self.musicSuppressedUntil = [NSDate timeIntervalSinceReferenceDate] + 3600.0;
        }
        self.musicTitle = @"";
        self.musicArtist = @"";
        self.musicArt = nil;
        self.musicArtHash = 0;
        self.musicPlaying = NO;
        self.musicEmptySince = 0.0;
        self.musicPausedLeaveAt = 0.0;
        self.musicPausedBid = nil;
        self.lyricsLines = nil;
        self.lyricsKey = nil;
        self.lyricsFetching = NO;
        if (self.expanded && self.expandedActivity == DPActivityMusic) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
        if (had) {
            self.needsRender = YES;
            if ([NSThread isMainThread]) [self renderAnimated:YES];
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)handleAppDidBecomeForeground:(NSString *)bundleID {
    if (!self.started) return;
    if (bundleID.length == 0) return;
    if (self.musicBundleID.length > 0 && ![bundleID isEqualToString:self.musicBundleID]) return;
    // 回到音乐 App：取消“暂停离开后清理”的待执行操作，解除对这首歌的抑制并重新拉取信息
    self.musicPausedLeaveAt = 0.0;
    self.musicPausedBid = nil;
    self.musicSuppressedTitle = nil;
    self.musicSuppressedUntil = 0.0;
    [self refreshMedia];
}

// 音乐 App 进程结束（被上滑杀掉）：暂停状态立即清掉岛上暂停胶囊；播放中清掉后 MediaRemote 也会停
- (void)handleAppTerminated:(NSString *)bundleID {
    if (!self.started || bundleID.length == 0) return;
    if (self.musicBundleID.length == 0 || ![bundleID isEqualToString:self.musicBundleID]) return;
    if (!self.musicPlaying) {
        [self clearMusicState];
    }
}

- (void)handleAppDidEnterBackground:(NSString *)bundleID {
    if (!self.started) return;
    void (^work)(void) = ^{
        if (!self.prefEnabled || !self.prefMusic) return;
        if (self.musicTitle.length == 0) return;
        BOOL isMusicApp = (self.musicBundleID.length > 0 && bundleID.length > 0 && [bundleID isEqualToString:self.musicBundleID]);
        if (!isMusicApp) return;
        if (!self.musicPlaying) {
            // 暂停状态下离开音乐 App：等 1.2 秒，如果仍暂停且没有回到 App，就清掉暂停的歌曲胶囊（修复“暂停后关闭软件岛上还在显示”）
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            self.musicPausedLeaveAt = now;
            self.musicPausedBid = bundleID;
            __weak DIIsland *ws = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                DIIsland *ss = ws;
                if (!ss) return;
                if (ss.musicPlaying) return;
                if (ss.musicPausedLeaveAt <= 0.0) return;
                if (ss.musicTitle.length == 0) return;
                // 若此时已恢复播放 / 已回到音乐 App（musicPausedLeaveAt 被清零）则保留
                [ss clearMusicState];
            });
            return;
        }
        if (!self.prefFlyIn) return;
        if (self.activityHidden || self.expanded) return;
        [self playFlyInAnimation];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

// 播放软件上滑退出到桌面：App 卡片被“吸入刘海”，刘海闪一下回弹，然后显示播放中的音乐胶囊
- (void)playFlyInAnimation {
    if (!self.island || self.island.hidden || !self.window || self.window.hidden) return;
    self.flyInUntil = [NSDate timeIntervalSinceReferenceDate] + 1.3;
    self.needsRender = YES;
    [self renderAnimated:YES];

    UIView *stage = self.stage;
    if (!stage) return;
    CGSize sz = stage.bounds.size;
    CGRect islandF = self.island.frame;
    CGPoint notchCenter = CGPointMake(CGRectGetMidX(islandF), CGRectGetMidY(islandF));

    // 代表 App 的圆角小卡片（歌曲封面，没有则用 App 图标）从屏幕中下部飞向刘海、缩小并淡出
    CGFloat tileSide = 62.0;
    UIView *tile = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, tileSide, tileSide)];
    tile.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1.0];
    tile.layer.cornerRadius = 15.0;
    tile.layer.borderWidth = 1.0;
    tile.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    tile.clipsToBounds = YES;
    tile.userInteractionEnabled = NO;
    UIImage *img = self.musicArt ?: [self appIconForBundleID:self.musicBundleID];
    UIImageView *tileIcon = [[UIImageView alloc] initWithFrame:tile.bounds];
    tileIcon.contentMode = UIViewContentModeScaleAspectFill;
    if (img) {
        tileIcon.image = img;
    } else {
        UILabel *fl = dpLabel([UIFont systemFontOfSize:28.0 weight:UIFontWeightBold], [UIColor colorWithWhite:0.9 alpha:1.0]);
        fl.textAlignment = NSTextAlignmentCenter;
        fl.text = @"♪";
        fl.frame = tileIcon.bounds;
        [tileIcon addSubview:fl];
    }
    [tile addSubview:tileIcon];
    tile.center = CGPointMake(sz.width / 2.0, sz.height * 0.56);
    [stage addSubview:tile];

    __weak DIIsland *weakSelf = self;
    [UIView animateWithDuration:0.36 delay:0.02 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        tile.center = notchCenter;
        tile.transform = CGAffineTransformMakeScale(0.10, 0.10);
        tile.alpha = 0.0;
    } completion:^(BOOL finished) {
        [tile removeFromSuperview];
        DIIsland *ss = weakSelf;
        if (!ss || !ss.island) return;
        // 刘海“吞入”后的弹性回弹
        [ss playIslandScaleBounceFrom:1.0 peak:1.16 settle:0.96 duration:0.58];
        // 刘海表面闪一下高光
        UIView *flash = [[UIView alloc] initWithFrame:ss.island.frame];
        flash.backgroundColor = [UIColor whiteColor];
        flash.alpha = 0.0;
        flash.userInteractionEnabled = NO;
        flash.layer.cornerRadius = ss.island.layer.cornerRadius;
        flash.layer.maskedCorners = ss.island.layer.maskedCorners;
        [ss.stage insertSubview:flash aboveSubview:ss.island];
        [UIView animateWithDuration:0.13 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            flash.alpha = 0.32;
        } completion:^(BOOL f2) {
            [UIView animateWithDuration:0.34 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction animations:^{
                flash.alpha = 0.0;
            } completion:^(BOOL f3) {
                [flash removeFromSuperview];
            }];
        }];
    }];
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

static UIImage *dpMakeSquareThumb(UIImage *img, CGFloat side) {
    if (!img) return nil;
    CGImageRef cg = img.CGImage;
    if (!cg) return img;
    size_t pw = CGImageGetWidth(cg), ph = CGImageGetHeight(cg);
    if (pw == 0 || ph == 0) return img;
    size_t s = pw < ph ? pw : ph;
    CGImageRef cropped = CGImageCreateWithImageInRect(cg, CGRectMake((pw - s) / 2.0, (ph - s) / 2.0, s, s));
    if (!cropped) return img;
    UIImage *sq = [UIImage imageWithCGImage:cropped scale:img.scale orientation:img.imageOrientation];
    CGImageRelease(cropped);
    if (!sq) return img;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 1.0);
    [sq drawInRect:CGRectMake(0, 0, side, side)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ?: sq;
}

// 合并短时间内的多次刷新请求（Darwin 通知 + NSNotification 常成对/成串到达），避免卡顿
- (void)refreshMedia {
    if (!dpMRGetInfo) return;
    if (self.mediaRefreshScheduled) return;
    self.mediaRefreshScheduled = YES;
    __weak DIIsland *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DIIsland *s0 = weakSelf;
        if (!s0) return;
        s0.mediaRefreshScheduled = NO;
        [s0 fetchNowPlayingInfo];
    });
}

- (void)fetchNowPlayingInfo {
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
        double elapsed = -1.0;
        double duration = 0.0;
        if ([d isKindOfClass:[NSDictionary class]]) {
            id t = dpMRKeyTitle ? d[dpMRKeyTitle] : nil;
            if ([t isKindOfClass:[NSString class]]) title = t;
            id a = dpMRKeyArtist ? d[dpMRKeyArtist] : nil;
            if ([a isKindOfClass:[NSString class]]) artist = a;
            id ad = dpMRKeyArtwork ? d[dpMRKeyArtwork] : nil;
            if ([ad isKindOfClass:[NSData class]]) art = ad;
            id r = dpMRKeyRate ? d[dpMRKeyRate] : nil;
            if ([r respondsToSelector:@selector(doubleValue)]) rate = [r doubleValue];
            id el = dpMRKeyElapsed ? d[dpMRKeyElapsed] : nil;
            if ([el respondsToSelector:@selector(doubleValue)]) elapsed = [el doubleValue];
            id du = dpMRKeyDuration ? d[dpMRKeyDuration] : nil;
            if ([du respondsToSelector:@selector(doubleValue)]) duration = [du doubleValue];
            id b1 = dpMRKeyBundleID ? d[dpMRKeyBundleID] : nil;
            if ([b1 isKindOfClass:[NSString class]]) {
                ss.musicBundleID = b1;
            } else {
                id b2 = dpMRKeyBundleID2 ? d[dpMRKeyBundleID2] : nil;
                if ([b2 isKindOfClass:[NSString class]]) ss.musicBundleID = b2;
            }
        }
        __block BOOL changed = NO;
        BOOL trackChanged = NO;
        NSTimeInterval nowT = [NSDate timeIntervalSinceReferenceDate];

        // 元数据短暂为空（切歌 / 刷新瞬间 / 个别 App 间歇性不上报标题）：4 秒内保留上一首，
        // 避免灵动岛瞬间缩回待机小刘海（变小）或内容清空再出现（闪烁）。
        if (title.length == 0 && ss.musicTitle.length > 0) {
            if (ss.musicEmptySince <= 0.0) ss.musicEmptySince = nowT;
            if ((nowT - ss.musicEmptySince) < 4.0) {
                title = ss.musicTitle;
                artist = ss.musicArtist ?: @"";
            } else {
                ss.musicEmptySince = 0.0;
            }
        } else if (title.length > 0) {
            ss.musicEmptySince = 0.0;
        }
        title = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        artist = [artist stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        // 暂停后已关闭音乐 App：抑制这条旧歌的暂停信息再次出现（除非恢复播放或重新打开 App）
        NSString *suppTitle = nil;
        NSString *suppArtist = nil;
        if (title.length > 0 && ss.musicSuppressedTitle.length > 0 &&
            [title isEqualToString:ss.musicSuppressedTitle] && nowT < ss.musicSuppressedUntil) {
            suppTitle = title;
            suppArtist = artist ?: @"";
            title = @"";
            artist = @"";
            art = nil;
        }
        BOOL clearing = (title.length == 0);

        if (![title isEqualToString:ss.musicTitle ?: @""] || ![artist isEqualToString:ss.musicArtist ?: @""]) {
            ss.musicTitle = title;
            ss.musicArtist = artist;
            changed = YES;
            trackChanged = YES;
        }
        if (elapsed >= 0.0) {
            ss.musicElapsed = elapsed;
            ss.musicInfoStamp = nowT;
        }
        if (duration > 0.0) ss.musicDuration = duration;
        if (trackChanged && title.length > 0 && ss.prefLyrics) {
            [ss fetchLyricsForTitle:title artist:artist];
        }
        if (clearing) {
            ss.lyricsLines = nil;
            ss.lyricsKey = nil;
            ss.lyricsFetching = NO;
        }
        // 封面：同一首歌里封面暂时缺失时保留旧封面，不把 hash 清零，避免反复重建导致闪烁
        NSUInteger nh = ss.musicArtHash;
        if (art.length > 0) nh = (NSUInteger)(art.length * 131 + 7);
        else if (clearing) nh = 0;
        if (nh != ss.musicArtHash) {
            ss.musicArtHash = nh;
            changed = YES;
            if (art.length == 0) {
                ss.musicArt = nil;
            } else {
                // decode + downscale off the main thread to avoid stutter
                __weak DIIsland *w2 = weakSelf;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    UIImage *img = [UIImage imageWithData:art];
                    UIImage *thumb = dpMakeSquareThumb(img, 120.0);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        DIIsland *s3 = w2;
                        if (!s3) return;
                        if (s3.musicArtHash == nh) {
                            s3.musicArt = thumb;
                            // 直接刷新可见封面，不必等下一次签名变化重建
                            UIImageView *av = s3.musicArtView;
                            if (av && thumb) {
                                av.image = thumb;
                                for (UIView *sv in av.subviews) sv.hidden = YES;
                            }
                            s3.needsRender = YES;
                        }
                    });
                });
            }
        }
        void (^apply)(BOOL) = ^(BOOL playing) {
            DIIsland *s2 = weakSelf;
            if (!s2) return;
            if (playing && suppTitle.length > 0) {
                // 同一首歌再次播放（如控制中心点播放）：解除抑制并恢复显示
                s2.musicSuppressedTitle = nil;
                s2.musicSuppressedUntil = 0.0;
                s2.musicEmptySince = 0.0;
                s2.musicTitle = suppTitle;
                s2.musicArtist = suppArtist ?: @"";
                if (s2.prefLyrics) [s2 fetchLyricsForTitle:suppTitle artist:suppArtist ?: @""];
                changed = YES;
            }
            BOOL p = playing && (s2.musicTitle.length > 0);
            if (p != s2.musicPlaying) {
                s2.musicPlaying = p;
                s2.musicInfoStamp = [NSDate timeIntervalSinceReferenceDate];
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

- (void)mediaPrevious {
    if (dpMRSend) dpMRSend(5, NULL);
    [self bumpExpandTime];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[DIIsland shared] refreshMedia];
    });
}

- (NSTimeInterval)musicCurrentElapsed {
    NSTimeInterval el = self.musicElapsed;
    if (self.musicPlaying) el += MAX(0.0, [NSDate timeIntervalSinceReferenceDate] - self.musicInfoStamp);
    if (el < 0.0) el = 0.0;
    if (self.musicDuration > 1.0 && el > self.musicDuration) el = self.musicDuration;
    return el;
}

static NSArray *dpParseLRC(NSString *lrc) {
    if (![lrc isKindOfClass:[NSString class]] || lrc.length == 0) return nil;
    NSMutableArray *out = [NSMutableArray array];
    NSArray *rawLines = [lrc componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *raw in rawLines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![line hasPrefix:@"["]) continue;
        NSRange close = [line rangeOfString:@"]"];
        if (close.location == NSNotFound) continue;
        NSString *tag = [line substringWithRange:NSMakeRange(1, close.location - 1)];
        NSArray *parts = [tag componentsSeparatedByString:@":"];
        if (parts.count < 2) continue;
        double t = [[parts objectAtIndex:0] doubleValue] * 60.0 + [[parts objectAtIndex:1] doubleValue];
        if (t <= 0.0 || t > 7200.0) continue;
        NSString *text = [[line substringFromIndex:close.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (text.length == 0) continue;
        [out addObject:@{ @"t": @(t), @"s": text }];
    }
    [out sortUsingComparator:^NSComparisonResult(id a, id b) {
        double ta = [a[@"t"] doubleValue], tb = [b[@"t"] doubleValue];
        if (ta < tb) return NSOrderedAscending;
        if (ta > tb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return out.count ? out : nil;
}

- (void)fetchLyricsForTitle:(NSString *)title artist:(NSString *)artist {
    if (title.length == 0) return;
    if (!self.lyricsCache) self.lyricsCache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@|%@", title, artist ?: @""];
    if ([key isEqualToString:self.lyricsKey ?: @""] && !self.lyricsFetching) {
        if (self.lyricsLines.count > 0) return;
    }
    self.lyricsKey = key;
    self.lyricsLines = nil;
    self.lyricsFetching = YES;
    id cached = self.lyricsCache[key];
    if (cached) {
        self.lyricsFetching = NO;
        if ([cached isKindOfClass:[NSArray class]] && [(NSArray *)cached count] > 0) {
            self.lyricsLines = cached;
        }
        self.needsRender = YES;
        return;
    }
    __weak DIIsland *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *q = [NSString stringWithFormat:@"%@ %@", title, artist ?: @""];
        NSString *enc = [q stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        NSURL *u1 = [NSURL URLWithString:[NSString stringWithFormat:@"https://music.163.com/api/search/get?s=%@&type=1&limit=1", enc]];
        NSURLSession *session = [NSURLSession sharedSession];
        if (!u1) return;
        NSURLSessionDataTask *t1 = [session dataTaskWithURL:u1 completionHandler:^(NSData *d1, NSURLResponse *r1, NSError *e1) {
            NSNumber *songID = nil;
            if (d1) {
                id j = [NSJSONSerialization JSONObjectWithData:d1 options:0 error:nil];
                if ([j isKindOfClass:[NSDictionary class]]) {
                    id res = j[@"result"];
                    if ([res isKindOfClass:[NSDictionary class]]) {
                        id songs = res[@"songs"];
                        if ([songs isKindOfClass:[NSArray class]] && [songs count] > 0) {
                            id s0 = songs[0];
                            if ([s0 isKindOfClass:[NSDictionary class]] && [s0[@"id"] respondsToSelector:@selector(longLongValue)]) {
                                songID = @([s0[@"id"] longLongValue]);
                            }
                        }
                    }
                }
            }
            if (!songID) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    DIIsland *ss = weakSelf;
                    if (!ss) return;
                    ss.lyricsCache[key] = @[];
                    if ([ss.lyricsKey isEqualToString:key]) {
                        ss.lyricsFetching = NO;
                        ss.lyricsLines = nil;
                        ss.needsRender = YES;
                    }
                });
                return;
            }
            NSURL *u2 = [NSURL URLWithString:[NSString stringWithFormat:@"https://music.163.com/api/song/lyric?id=%@&lv=1&kv=1&tv=-1", songID]];
            NSURLSessionDataTask *t2 = [session dataTaskWithURL:u2 completionHandler:^(NSData *d2, NSURLResponse *r2, NSError *e2) {
                NSString *lrc = nil;
                if (d2) {
                    id j2 = [NSJSONSerialization JSONObjectWithData:d2 options:0 error:nil];
                    if ([j2 isKindOfClass:[NSDictionary class]]) {
                        id l = j2[@"lrc"];
                        if ([l isKindOfClass:[NSDictionary class]] && [l[@"lyric"] isKindOfClass:[NSString class]]) lrc = l[@"lyric"];
                    }
                }
                NSArray *lines = dpParseLRC(lrc);
                dispatch_async(dispatch_get_main_queue(), ^{
                    DIIsland *ss = weakSelf;
                    if (!ss) return;
                    ss.lyricsCache[key] = lines ?: @[];
                    if ([ss.lyricsKey isEqualToString:key]) {
                        ss.lyricsFetching = NO;
                        ss.lyricsLines = lines;
                        ss.needsRender = YES;
                    }
                });
            }];
            [t2 resume];
        }];
        [t1 resume];
    });
}

- (void)updateLyricsDisplay {
    if (!self.lyricsLabel) return;
    NSString *text = nil;
    if (self.lyricsLines.count > 0) {
        NSTimeInterval t = [self musicCurrentElapsed];
        NSString *cur = nil;
        for (NSDictionary *ln in self.lyricsLines) {
            if ([ln[@"t"] doubleValue] <= t + 0.25) cur = ln[@"s"];
            else break;
        }
        text = cur.length ? cur : @"♪";
    } else if (self.lyricsFetching) {
        text = @"正在加载歌词…";
    } else {
        text = self.musicPlaying ? @"正在播放" : @"已暂停";
    }
    if (![self.lyricsLabel.text isEqualToString:text]) self.lyricsLabel.text = text;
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

// ---------------------------------------------------------------- timer (built-in + system Clock timer)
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
    if (self.sysTimerActive) {
        [self stopSystemTimer];
        self.sysTimerActive = NO;
        self.sysTimerIgnoreUntil = [NSDate timeIntervalSinceReferenceDate] + 2.5;
    }
    self.timerState = 0;
    self.timerEndDate = nil;
    self.timerTotal = 0.0;
    if (self.expanded && self.expandedActivity == DPActivityTimer) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
    }
    self.needsRender = YES;
    [self renderAnimated:YES];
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
    if (self.timerState == 2 && !self.sysTimerActive) return @"00:00";
    if ([self timerActive]) return [self formatSeconds:(NSInteger)ceil([self timerRemaining])];
    return [self formatSeconds:(NSInteger)self.timerTotal];
}

// system timer via MobileTimer.framework (Clock app)
- (void)setupSystemTimer {
    if (self.sysTimerManager) return;
    Class cls = NSClassFromString(@"MTTimerManager");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer", RTLD_LAZY);
        cls = NSClassFromString(@"MTTimerManager");
    }
    if (!cls) return;
    @try {
        self.sysTimerManager = [[cls alloc] init];
    } @catch (NSException *exception) {
        self.sysTimerManager = nil;
    }
    if (!self.sysTimerManager) return;
    self.sysTimerQueue = dispatch_queue_create("com.qwenwork.dynamicpeninsula.systimer", DISPATCH_QUEUE_SERIAL);
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.sysTimerQueue);
    dispatch_source_set_timer(src, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), (uint64_t)(1.0 * NSEC_PER_SEC), (uint64_t)(0.2 * NSEC_PER_SEC));
    __weak DIIsland *weakSelf = self;
    dispatch_source_set_event_handler(src, ^{
        [weakSelf fetchSystemTimer];
    });
    self.sysTimerSource = src;
    dispatch_resume(src);
}

- (void)fetchSystemTimer {
    id mgr = self.sysTimerManager;
    if (!mgr) return;
    @try {
        SEL s = sel_registerName("timersSync");
        if (![mgr respondsToSelector:s]) return;
        id res = ((id (*)(id, SEL))objc_msgSend)(mgr, s);
        NSArray *timers = nil;
        if ([res isKindOfClass:[NSArray class]]) {
            timers = res;
        } else if (res && [res respondsToSelector:sel_registerName("timers")]) {
            id t = ((id (*)(id, SEL))objc_msgSend)(res, sel_registerName("timers"));
            if ([t isKindOfClass:[NSArray class]]) timers = t;
        }
        double bestRemain = 0.0;
        BOOL found = NO;
        for (id t in timers) {
            @try {
                // MTTimerState: 2 = stopped, 3 = running, 4 = paused. Only running timers count.
                unsigned long long st = 0;
                BOOL hasState = NO;
                SEL stSel = sel_registerName("state");
                if ([t respondsToSelector:stSel]) {
                    st = ((unsigned long long (*)(id, SEL))objc_msgSend)(t, stSel);
                    hasState = YES;
                }
                if (hasState && st != 3) continue;
                double remain = 0.0;
                SEL remSel = sel_registerName("remainingTime");
                if ([t respondsToSelector:remSel]) remain = ((double (*)(id, SEL))objc_msgSend)(t, remSel);
                NSDate *fire = nil;
                SEL fireSel = sel_registerName("fireDate");
                if ([t respondsToSelector:fireSel]) fire = ((id (*)(id, SEL))objc_msgSend)(t, fireSel);
                double fr = remain;
                if ([fire isKindOfClass:[NSDate class]]) {
                    double ff = [fire timeIntervalSinceNow];
                    if (ff <= 0.5) continue;
                    fr = ff;
                }
                if (fr > 0.5 && fr > bestRemain) {
                    bestRemain = fr;
                    found = YES;
                }
            } @catch (NSException *exception) {
            }
        }
        NSTimeInterval until = found ? ([NSDate timeIntervalSinceReferenceDate] + bestRemain) : 0.0;
        __weak DIIsland *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            DIIsland *ss = weakSelf;
            if (!ss) return;
            BOOL on = found && ([NSDate timeIntervalSinceReferenceDate] >= ss.sysTimerIgnoreUntil);
            if (on != ss.sysTimerActive) {
                ss.sysTimerActive = on;
                if (on) ss.activityHidden = NO;
                ss.needsRender = YES;
            }
            ss.sysTimerFireDate = until;
        });
    } @catch (NSException *exception) {
    }
}

- (void)stopSystemTimer {
    id mgr = self.sysTimerManager;
    if (!mgr || !self.sysTimerQueue) return;
    dispatch_async(self.sysTimerQueue, ^{
        @try {
            SEL s = sel_registerName("stopCurrentTimer");
            if ([mgr respondsToSelector:s]) {
                ((id (*)(id, SEL))objc_msgSend)(mgr, s);
            } else {
                SEL s2 = sel_registerName("stopCurrentTimerSync");
                if ([mgr respondsToSelector:s2]) ((BOOL (*)(id, SEL))objc_msgSend)(mgr, s2);
            }
        } @catch (NSException *exception) {
        }
    });
}

// ---------------------------------------------------------------- screen recording (ReplayKit)

- (id)replayRecorder {
    static id rec = nil;
    static BOOL tried = NO;
    if (tried) return rec;
    tried = YES;
    @try {
        Class c = NSClassFromString(@"RPScreenRecorder");
        if (!c) {
            dlopen("/System/Library/Frameworks/ReplayKit.framework/ReplayKit", RTLD_LAZY);
            c = NSClassFromString(@"RPScreenRecorder");
        }
        SEL s = sel_registerName("sharedRecorder");
        if (c && [c respondsToSelector:s]) {
            rec = ((id (*)(id, SEL))objc_msgSend)((id)c, s);
            if (rec) dpInstallRecorderHooks(rec);
        }
    } @catch (NSException *exception) {
        rec = nil;
    }
    return rec;
}

// 系统开始录屏（先出现 3-2-1 倒计时）：岛上同步开始倒计时，与系统倒计时对齐
- (void)handleRecordingRequested {
    if (!self.started) return;
    void (^work)(void) = ^{
        if (!self.prefEnabled || !self.prefRecording) return;
        if (self.screenRecording) return;
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now < self.recSuppressUntil) return;
        self.recPending = YES;
        self.screenRecording = YES;
        self.recStartTime = now + 3.0;
        self.recCountdownUntil = now + 3.0;
        self.activityHidden = NO;
        if (!(self.expanded && self.expandedActivity == DPActivityCall)) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
        self.needsRender = YES;
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)handleRecordingStopped {
    if (!self.started) return;
    void (^work)(void) = ^{
        BOOL had = self.screenRecording || self.recPending;
        self.recPending = NO;
        self.screenRecording = NO;
        self.recSuppressUntil = [NSDate timeIntervalSinceReferenceDate] + 3.0;
        if (self.expanded && self.expandedActivity == DPActivityRecording) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
        if (had) {
            self.needsRender = YES;
            [self renderAnimated:YES];
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (BOOL)recordingIndicatorWindowVisible {
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        for (UIWindow *w in app.windows) {
            if (!w || w.hidden || w.alpha < 0.01) continue;
            NSString *cn = NSStringFromClass([w class]);
            if ([cn rangeOfString:@"RecordingIndicator"].location != NSNotFound) return YES;
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

- (void)pollScreenRecording {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!self.prefRecording) {
        if (self.screenRecording) {
            self.recPending = NO;
            self.screenRecording = NO;
            self.needsRender = YES;
        }
        return;
    }
    id rec = [self replayRecorder];
    BOOL recSays = NO;
    if (rec) {
        @try {
            SEL s1 = sel_registerName("isRecording");
            if ([rec respondsToSelector:s1]) recSays = ((BOOL (*)(id, SEL))objc_msgSend)(rec, s1);
        } @catch (NSException *exception) {
            recSays = NO;
        }
    }
    BOOL winSays = [self recordingIndicatorWindowVisible];
    BOOL realOn = (recSays || winSays) && (now >= self.recSuppressUntil);

    // 倒计时阶段（已收到 start hook，系统正在 3-2-1）：以岛上倒计时为准，等 isRecording 真变 YES 时对齐到 00:00
    if (self.recPending && self.screenRecording && now < self.recCountdownUntil - 0.05) {
        if (recSays && now >= self.recSuppressUntil) {
            self.recPending = NO;
            self.recStartTime = now;
            self.recCountdownUntil = now;
            self.needsRender = YES;
        }
        return;
    }

    if (realOn) {
        if (!self.screenRecording) {
            // 没收到 start hook（其它入口开始录制）：直接从 00:00 计时，不再补一个落后的倒计时
            self.recPending = NO;
            self.screenRecording = YES;
            self.recStartTime = now;
            self.recCountdownUntil = now;
            self.activityHidden = NO;
            if (!(self.expanded && self.expandedActivity == DPActivityCall)) {
                self.expanded = NO;
                self.expandedActivity = DPActivityNone;
            }
            self.needsRender = YES;
        } else if (self.recPending) {
            // 倒计时刚结束、真正开始录制：计时起点对齐此刻
            self.recPending = NO;
            self.recStartTime = now;
            self.recCountdownUntil = now;
            self.needsRender = YES;
        }
    } else if (self.screenRecording) {
        if (self.recPending && now < self.recCountdownUntil + 2.5) return; // 系统倒计时中，继续等待
        self.recPending = NO;
        self.screenRecording = NO;
        if (self.expanded && self.expandedActivity == DPActivityRecording) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
        self.needsRender = YES;
    }
}

- (void)stopScreenRecording {
    id rec = [self replayRecorder];
    self.expandTime = [NSDate timeIntervalSinceReferenceDate];
    if (rec) {
        @try {
            SEL s1 = sel_registerName("stopSystemRecording:");
            SEL s2 = sel_registerName("stopRecordingWithHandler:");
            SEL s3 = sel_registerName("stopRecordingAndSaveToCameraRoll:");
            void (^done)(id) = ^(id arg) {
            };
            if ([rec respondsToSelector:s1]) {
                ((void (*)(id, SEL, id))objc_msgSend)(rec, s1, done);
            } else if ([rec respondsToSelector:s2]) {
                ((void (*)(id, SEL, id))objc_msgSend)(rec, s2, done);
            } else if ([rec respondsToSelector:s3]) {
                ((void (*)(id, SEL, id))objc_msgSend)(rec, s3, done);
            }
        } @catch (NSException *exception) {
        }
    }
    // optimistic UI; poll will re-sync within a second, but suppress stale "still recording" for a short while
    self.recSuppressUntil = [NSDate timeIntervalSinceReferenceDate] + 4.0;
    self.recPending = NO;
    self.screenRecording = NO;
    if (self.expanded && self.expandedActivity == DPActivityRecording) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
    }
    self.needsRender = YES;
    [self renderAnimated:YES];
}

- (NSString *)recordingString {
    if (!self.screenRecording) return @"";
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now < self.recCountdownUntil) {
        NSInteger n = (NSInteger)ceil(self.recCountdownUntil - now);
        if (n < 1) n = 1;
        return [NSString stringWithFormat:@"%ld", (long)n];
    }
    NSInteger secs = (NSInteger)(now - self.recStartTime);
    if (secs < 0) secs = 0;
    return [self formatSeconds:secs];
}

// ---------------------------------------------------------------- flashlight (torch) + ringer switch + volume HUD
- (unsigned long long)currentFlashlightLevel {
    unsigned long long lv = 1;
    @try {
        Class c = NSClassFromString(@"SBUIFlashlightController");
        if (!c) {
            dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI", RTLD_LAZY);
            c = NSClassFromString(@"SBUIFlashlightController");
        }
        SEL sh = sel_registerName("sharedInstance");
        if (c && [c respondsToSelector:sh]) {
            id inst = ((id (*)(id, SEL))objc_msgSend)((id)c, sh);
            SEL ls = sel_registerName("level");
            if (inst && [inst respondsToSelector:ls]) lv = ((unsigned long long (*)(id, SEL))objc_msgSend)(inst, ls);
        }
    } @catch (NSException *exception) {
    }
    return lv == 0 ? 1 : lv;
}

// iOS 12 的 SBUIFlashlightController 没有 isOn：level == 0 表示关闭，1/2/3 表示低/中/高
- (CGFloat)fractionForTorchLevel:(unsigned long long)level {
    if (level == 0) return 1.0;
    return dpClamp((CGFloat)level / 3.0, 0.34, 1.0);
}

- (unsigned long long)torchLevelForFraction:(CGFloat)fraction {
    int l = (int)ceil(MAX(0.0, MIN(1.0, fraction)) * 3.0);
    if (l < 1) l = 1;
    if (l > 3) l = 3;
    return (unsigned long long)l;
}

// 综合读取手电筒状态：1) SBUIFlashlightController(level + 私有 flashlight 的 AVFlashlight.flashlightLevel)
// 2) 独立 AVFlashlight 3) AVCaptureDevice 兜底。任一来源可用即返回 YES。
- (BOOL)readFlashlightOn:(BOOL *)outOn fraction:(CGFloat *)outFrac {
    BOOL on = NO;
    CGFloat frac = 0.0;
    BOOL have = NO;
    self.diagSbLevel = 0;
    self.diagFlashLevel = 0.0;

    @try {
        Class c = NSClassFromString(@"SBUIFlashlightController");
        if (!c) {
            dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI", RTLD_LAZY);
            c = NSClassFromString(@"SBUIFlashlightController");
        }
        self.diagTorchClassOK = (c != nil);
        SEL sh = sel_registerName("sharedInstance");
        if (c && [c respondsToSelector:sh]) {
            id inst = ((id (*)(id, SEL))objc_msgSend)((id)c, sh);
            if (inst) {
                unsigned long long lv = 0;
                BOOL gotLevel = NO;
                SEL lvSel = sel_registerName("level");
                if ([inst respondsToSelector:lvSel]) {
                    lv = ((unsigned long long (*)(id, SEL))objc_msgSend)(inst, lvSel);
                    gotLevel = YES;
                } else {
                    @try {
                        id v = [inst valueForKey:@"level"];
                        if ([v respondsToSelector:@selector(unsignedLongLongValue)]) { lv = [v unsignedLongLongValue]; gotLevel = YES; }
                    } @catch (NSException *e) { gotLevel = NO; }
                }
                if (gotLevel) {
                    have = YES;
                    self.diagSbLevel = (NSInteger)lv;
                    if (lv > 0) {
                        on = YES;
                        frac = [self fractionForTorchLevel:lv];
                    }
                }
                // 真实亮度（AVFlashlight.flashlightLevel，0..1 连续值）
                id af = nil;
                @try { af = [inst valueForKey:@"flashlight"]; } @catch (NSException *e) { af = nil; }
                if (af) {
                    SEL flSel = sel_registerName("flashlightLevel");
                    if ([af respondsToSelector:flSel]) {
                        float fl = ((float (*)(id, SEL))objc_msgSend)(af, flSel);
                        have = YES;
                        self.diagFlashLevel = (CGFloat)fl;
                        if (fl > 0.01f) {
                            on = YES;
                            frac = dpClamp((CGFloat)fl, 0.05, 1.0);
                        }
                    }
                }
            }
        }
    } @catch (NSException *exception) {
    }

    // 独立 AVFlashlight 兜底（如果 SB 控制器不可用）
    if (!have) {
        @try {
            static id avFlash = nil;
            static BOOL triedAV = NO;
            if (!triedAV) {
                triedAV = YES;
                Class fc = NSClassFromString(@"AVFlashlight");
                if (!fc) {
                    dlopen("/System/Library/PrivateFrameworks/Celestial.framework/Celestial", RTLD_LAZY);
                    fc = NSClassFromString(@"AVFlashlight");
                }
                if (fc) avFlash = ((id (*)(id, SEL))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)((id)fc, sel_registerName("alloc")), sel_registerName("init"));
            }
            SEL flSel = sel_registerName("flashlightLevel");
            if (avFlash && [avFlash respondsToSelector:flSel]) {
                float fl = ((float (*)(id, SEL))objc_msgSend)(avFlash, flSel);
                have = YES;
                self.diagFlashLevel = (CGFloat)fl;
                if (fl > 0.01f) {
                    on = YES;
                    frac = dpClamp((CGFloat)fl, 0.05, 1.0);
                }
            }
        } @catch (NSException *exception) {
        }
    }

    // AVCaptureDevice 兜底 / 补充
    self.diagCaptureActive = NO;
    @try {
        AVCaptureDevice *dev = [self torchDevice];
        if (dev && [dev hasTorch] && dev.torchActive) {
            self.diagCaptureActive = YES;
            on = YES;
            have = YES;
            float tl = dev.torchLevel;
            if (tl > 0.0f) frac = dpClamp((CGFloat)tl, 0.05, 1.0);
        }
    } @catch (NSException *exception) {
    }

    if (outOn) *outOn = on;
    if (outFrac) *outFrac = frac;
    return have;
}

- (void)handleTorchPowerChanged:(BOOL)on {
    void (^work)(void) = ^{
        if (!self.prefEnabled) return;
        if (on) {
            if (self.torchOn) return;
            self.torchOn = YES;
            self.torchDragging = NO;
            if (self.torchLevel <= 0.01) {
                self.torchLevel = [self fractionForTorchLevel:[self currentFlashlightLevel]];
            }
            if (self.torchLevel <= 0.01) self.torchLevel = 1.0;
            if (!self.prefFlashlight) {
                self.needsRender = YES;
                return;
            }
            self.activityHidden = NO;
            if (!(self.expanded && self.expandedActivity == DPActivityCall)) {
                // 打开手电筒：半岛向下伸长成手电筒亮度面板
                self.expanded = YES;
                self.expandedActivity = DPActivityFlashlight;
            }
            self.expandTime = [NSDate timeIntervalSinceReferenceDate];
            self.needsRender = YES;
            [self renderAnimated:YES];
        } else {
            if (!self.torchOn) return;
            self.torchOn = NO;
            self.torchDragging = NO;
            self.torchLevel = 0.0;
            if (self.expanded && self.expandedActivity == DPActivityFlashlight) {
                self.expanded = NO;
                self.expandedActivity = DPActivityNone;
            }
            self.needsRender = YES;
            [self renderAnimated:YES];
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)handleTorchLevelChanged:(unsigned long long)level {
    void (^work)(void) = ^{
        if (!self.torchOn) return;
        if (level == 0) return; // 0 视为关闭，交给 _turnPowerOff / 轮询处理
        self.torchLevel = [self fractionForTorchLevel:level];
        if (self.torchDragging) return;
        if (self.expanded && self.expandedActivity == DPActivityFlashlight) {
            [self updateTorchBar];
        } else {
            self.needsRender = YES;
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (AVCaptureDevice *)torchDevice {
    if (!_torchDevice) {
        @try {
            _torchDevice = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
        } @catch (NSException *exception) {
            _torchDevice = nil;
        }
    }
    return _torchDevice;
}

// Continuous torch brightness through AVCaptureDevice (works while SpringBoard's flashlight is on)
- (BOOL)applyTorchViaCapture:(CGFloat)level {
    AVCaptureDevice *dev = [self torchDevice];
    if (!dev || ![dev hasTorch] || ![dev isTorchAvailable]) return NO;
    NSError *err = nil;
    if (![dev lockForConfiguration:&err]) return NO;
    BOOL ok = NO;
    @try {
        if (level <= 0.01) {
            if (dev.torchActive) [dev setTorchMode:AVCaptureTorchModeOff];
            ok = YES;
        } else {
            float lv = (float)MAX(0.03, MIN(1.0, level));
            ok = [dev setTorchModeOnWithLevel:lv error:&err];
            if (!ok) ok = [dev setTorchModeOnWithLevel:AVCaptureMaxAvailableTorchLevel error:&err];
        }
    } @catch (NSException *exception) {
        ok = NO;
    }
    @try {
        [dev unlockForConfiguration];
    } @catch (NSException *exception) {
    }
    return ok;
}

- (void)applyTorchViaSystemLevel:(CGFloat)level {
    unsigned long long target = [self torchLevelForFraction:level];
    @try {
        Class c = NSClassFromString(@"SBUIFlashlightController");
        SEL sh = sel_registerName("sharedInstance");
        if (c && [c respondsToSelector:sh]) {
            id inst = ((id (*)(id, SEL))objc_msgSend)((id)c, sh);
            SEL sl = sel_registerName("setLevel:");
            if (inst && [inst respondsToSelector:sl]) {
                ((void (*)(id, SEL, unsigned long long))objc_msgSend)(inst, sl, target);
            }
        }
    } @catch (NSException *exception) {
    }
}

// 调亮度：优先用 iOS 12 SBUIFlashlightController 的私有 _setFlashlightLevel:(float)（连续无级，直接驱动 AVFlashlight），
// 其次 AVFlashlight 的 setFlashlightLevel:error: / setFlashlightLevel:，再退到离散 setLevel: 与 AVCaptureDevice
- (void)applyTorchLevel:(CGFloat)level {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastTorchApply < 0.06) return;
    self.lastTorchApply = now;
    level = MAX(0.05, MIN(1.0, level));
    BOOL ok = NO;
    @try {
        Class c = NSClassFromString(@"SBUIFlashlightController");
        if (!c) {
            dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI", RTLD_LAZY);
            c = NSClassFromString(@"SBUIFlashlightController");
        }
        SEL sh = sel_registerName("sharedInstance");
        id inst = (c && [c respondsToSelector:sh]) ? ((id (*)(id, SEL))objc_msgSend)((id)c, sh) : nil;
        if (inst) {
            SEL sf = sel_registerName("_setFlashlightLevel:");
            if ([inst respondsToSelector:sf]) {
                ((void (*)(id, SEL, float))objc_msgSend)(inst, sf, (float)level);
                ok = YES;
            }
            if (!ok) {
                id af = nil;
                @try { af = [inst valueForKey:@"flashlight"]; } @catch (NSException *e) { af = nil; }
                SEL a1 = sel_registerName("setFlashlightLevel:error:");
                SEL a2 = sel_registerName("setFlashlightLevel:");
                if (af && [af respondsToSelector:a1]) {
                    ((BOOL (*)(id, SEL, float, id *))objc_msgSend)(af, a1, (float)level, NULL);
                    ok = YES;
                } else if (af && [af respondsToSelector:a2]) {
                    ((BOOL (*)(id, SEL, float))objc_msgSend)(af, a2, (float)level);
                    ok = YES;
                }
            }
            if (!ok) {
                SEL sl = sel_registerName("setLevel:");
                if ([inst respondsToSelector:sl]) {
                    unsigned long long l = [self torchLevelForFraction:level];
                    ((void (*)(id, SEL, unsigned long long))objc_msgSend)(inst, sl, l);
                    ok = YES;
                }
            }
        }
    } @catch (NSException *exception) {
        ok = NO;
    }
    if (!ok) ok = [self applyTorchViaCapture:level];
    if (!ok) [self applyTorchViaSystemLevel:level];
    self.torchLevel = level;
    [self updateTorchBar];
}

// 轮询手电筒状态：不依赖 hook 是否命中，锁屏按钮 / 控制中心 / 任何入口打开都能检测到
- (void)pollTorchState {
    if (!self.prefEnabled) return;
    BOOL on = NO;
    CGFloat frac = 0.0;
    if (![self readFlashlightOn:&on fraction:&frac]) return;
    if (on != self.torchOn) {
        if (on) self.torchLevel = MAX(0.05, MIN(1.0, frac > 0.0 ? frac : 1.0));
        [self handleTorchPowerChanged:on];
        return;
    }
    if (on && !self.torchDragging && frac > 0.0 && fabs(frac - self.torchLevel) > 0.06) {
        self.torchLevel = MAX(0.05, MIN(1.0, frac));
        if (self.expanded && self.expandedActivity == DPActivityFlashlight) {
            [self updateTorchBar];
        } else {
            self.needsRender = YES;
        }
    }
}

- (BOOL)readRingerMutedState:(BOOL *)outMuted {
    BOOL ok = NO;
    BOOL muted = NO;
    @try {
        Class mc = NSClassFromString(@"SBMediaController");
        SEL sh = sel_registerName("sharedInstance");
        if (mc && [mc respondsToSelector:sh]) {
            id inst = ((id (*)(id, SEL))objc_msgSend)((id)mc, sh);
            SEL ms = sel_registerName("isRingerMuted");
            if (inst && [inst respondsToSelector:ms]) {
                muted = ((BOOL (*)(id, SEL))objc_msgSend)(inst, ms);
                ok = YES;
            }
        }
    } @catch (NSException *exception) {
        ok = NO;
    }
    if (outMuted) *outMuted = muted;
    return ok;
}

- (void)triggerRingerFeedbackMuted:(BOOL)muted {
    if (!self.prefEnabled || !self.prefRinger) return;
    self.ringerMuted = muted;
    self.ringerUntil = [NSDate timeIntervalSinceReferenceDate] + 1.35;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    self.activityHidden = NO;
    // never expands: shows as a slightly enlarged compact pill with bell + state text
    if (self.expanded && self.expandedActivity == DPActivityRinger) {
        self.expanded = NO;
        self.expandedActivity = DPActivityNone;
    }
    self.needsRender = YES;
}

- (void)handleRingerHUDActivate:(int)mode {
    void (^work)(void) = ^{
        if (!self.prefEnabled || !self.prefRinger) return;
        BOOL muted = (mode != 0);
        BOOL ok = [self readRingerMutedState:&muted];
        [self triggerRingerFeedbackMuted:muted];
        if (ok) {
            __weak DIIsland *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                DIIsland *ss = weakSelf;
                if (!ss) return;
                BOOL m2 = muted;
                if ([ss readRingerMutedState:&m2] && m2 != ss.ringerMuted) {
                    ss.ringerMuted = m2;
                    ss.needsRender = YES;
                }
            });
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)pollTorchAndRinger {
    if (!self.prefRinger) {
        self.ringerInitialized = YES;
        return;
    }
    BOOL muted = NO;
    if (![self readRingerMutedState:&muted]) return;
    if (!self.ringerInitialized) {
        self.ringerInitialized = YES;
        self.ringerMuted = muted;
        return;
    }
    if (muted != self.ringerMuted) {
        [self triggerRingerFeedbackMuted:muted];
    }
}

// ---------------------------------------------------------------- volume HUD (iOS 16 style vertical pill)
- (BOOL)volumeHUDEnabled {
    return (self.prefEnabled && self.prefVolumeHUD);
}

- (void)setupVolumeHUD {
    if (self.volumeHUD) return;
    CGFloat w = 56.0, h = 206.0;
    UIView *hud = [[UIView alloc] initWithFrame:CGRectMake(16.0, 100.0, w, h)];
    hud.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.80];
    hud.layer.cornerRadius = 28.0;
    hud.layer.borderWidth = 0.8;
    hud.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
    hud.clipsToBounds = YES;
    hud.userInteractionEnabled = NO;
    hud.alpha = 0.0;
    hud.hidden = YES;

    // 逻辑填充区域（只用于尺寸计算，不显示）
    UIView *track = [[UIView alloc] initWithFrame:CGRectMake(5.0, 5.0, w - 10.0, h - 45.0)];
    track.hidden = YES;
    track.userInteractionEnabled = NO;
    [hud addSubview:track];
    self.volumeTrack = track;

    // iOS 18 风格：白色圆角填充条从底部向上生长
    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(5.0, h - 45.0, w - 10.0, 0.0)];
    fill.backgroundColor = [UIColor colorWithWhite:0.98 alpha:1.0];
    fill.layer.cornerRadius = (w - 10.0) / 2.0;
    fill.userInteractionEnabled = NO;
    [hud addSubview:fill];
    self.volumeFill = fill;

    // 底部小喇叭图标
    DPGlyphView *icon = [[DPGlyphView alloc] initWithFrame:CGRectMake((w - 18.0) / 2.0, h - 30.0, 18.0, 18.0)];
    icon.glyph = DPGlyphSpeaker;
    icon.tint = [UIColor colorWithWhite:0.96 alpha:1.0];
    icon.backgroundColor = [UIColor clearColor];
    [hud addSubview:icon];
    self.volumeIcon = icon;

    [self.stage addSubview:hud];
    self.volumeHUD = hud;
    [self layoutVolumeHUD];
}

- (CGAffineTransform)volumeBaseTransform {
    if (self.isLandscape) return CGAffineTransformMakeRotation(self.landscapeAngle);
    if (fabs(self.landscapeAngle - M_PI) < 0.01) return CGAffineTransformMakeRotation(M_PI);
    return CGAffineTransformIdentity;
}

- (void)layoutVolumeHUD {
    if (!self.volumeHUD || !self.stage) return;
    CGFloat W = 56.0, H = 206.0;
    CGSize phys = self.stage.bounds.size;
    CGAffineTransform base = [self volumeBaseTransform];
    self.volumeHUD.transform = CGAffineTransformIdentity;
    self.volumeHUD.bounds = CGRectMake(0.0, 0.0, W, H);
    self.volumeTrack.frame = CGRectMake(5.0, 5.0, W - 10.0, H - 5.0 - 40.0);
    self.volumeIcon.frame = CGRectMake((W - 18.0) / 2.0, H - 30.0, 18.0, 18.0);
    if (self.isLandscape) {
        // 横屏逻辑坐标（phys.height × phys.width）里放在左侧 16pt、垂直居中，再旋转到物理坐标
        CGSize logical = CGSizeMake(phys.height, phys.width);
        CGPoint lp = CGPointMake(16.0 + W / 2.0, round((logical.height - H) / 2.0) + H / 2.0);
        CGPoint rel = CGPointMake(lp.x - logical.width / 2.0, lp.y - logical.height / 2.0);
        CGFloat c = cos(self.landscapeAngle), s = sin(self.landscapeAngle);
        CGPoint pc = CGPointMake(phys.width / 2.0 + rel.x * c - rel.y * s, phys.height / 2.0 + rel.x * s + rel.y * c);
        self.volumeHUD.center = pc;
        self.volumeHUD.transform = base;
    } else {
        CGFloat sy = round((phys.height - H) / 2.0);
        if (sy < 24.0) sy = 24.0;
        self.volumeHUD.center = CGPointMake(16.0 + W / 2.0, sy + H / 2.0);
        self.volumeHUD.transform = base;
    }
    [self updateVolumeFill];
}

- (void)updateVolumeFill {
    if (!self.volumeHUD || !self.volumeFill) return;
    CGFloat H = self.volumeHUD.bounds.size.height;
    CGFloat areaX = 5.0, areaY = 5.0, areaW = self.volumeHUD.bounds.size.width - 10.0, areaH = H - 5.0 - 40.0;
    CGFloat lv = MAX(0.0, MIN(1.0, self.volumeLevel));
    CGFloat fh = MAX(0.0, round(areaH * lv));
    CGRect fr = CGRectMake(areaX, areaY + (areaH - fh), areaW, fh);
    self.volumeFill.hidden = (fh < 1.0);
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.6 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.volumeFill.frame = fr;
        self.volumeFill.layer.cornerRadius = MIN(areaW / 2.0, MAX(fh, 1.0) / 2.0);
    } completion:nil];
    self.volumeIcon.tint = (lv <= 0.001 ? [UIColor colorWithWhite:0.45 alpha:1.0] : [UIColor colorWithWhite:0.96 alpha:1.0]);
}

- (void)updateVolumeHUDFromEvent:(CGFloat)level {
    self.volumeLevel = MAX(0.0, MIN(1.0, level));
    self.volumeHideDate = [NSDate timeIntervalSinceReferenceDate] + 1.5;
    if (!self.volumeHUD) return;
    if (!self.volumeShown) {
        self.volumeShown = YES;
        [self layoutVolumeHUD];
        self.volumeHUD.hidden = NO;
        self.volumeHUD.transform = CGAffineTransformScale([self volumeBaseTransform], 0.86, 0.86);
        [UIView animateWithDuration:0.40 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.volumeHUD.alpha = 1.0;
            self.volumeHUD.transform = [self volumeBaseTransform];
        } completion:nil];
    }
    [self updateVolumeFill];
}

- (void)hideVolumeHUDAnimated {
    if (!self.volumeHUD || !self.volumeShown) return;
    self.volumeShown = NO;
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.volumeHUD.alpha = 0.0;
        self.volumeHUD.transform = CGAffineTransformScale([self volumeBaseTransform], 0.92, 0.92);
    } completion:^(BOOL finished) {
        if (!self.volumeShown) {
            self.volumeHUD.hidden = YES;
            self.volumeHUD.transform = [self volumeBaseTransform];
        }
    }];
}

- (void)handleVolumeHUDWithMode:(int)mode volume:(float)volume {
    void (^work)(void) = ^{
        if (!self.prefEnabled) return;
        BOOL wasShown = self.volumeShown;
        [self updateVolumeHUDFromEvent:(CGFloat)volume];
        if (!wasShown && !self.expanded && self.island && !self.island.hidden) {
            [self pulseIslandSmall];
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)updateVolumeFromSystem:(float)volume {
    void (^work)(void) = ^{
        if (!self.volumeShown) return;
        self.volumeLevel = MAX(0.0, MIN(1.0, (CGFloat)volume));
        self.volumeHideDate = [NSDate timeIntervalSinceReferenceDate] + 1.5;
        [self updateVolumeFill];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)forceHideVolumeHUD {
    void (^work)(void) = ^{
        [self hideVolumeHUDAnimated];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

// ---------------------------------------------------------------- lock screen state (padlock on the notch)
- (void)setupLockObserver {
    static int token = 0;
    static BOOL registered = NO;
    if (registered) return;
    registered = YES;
    notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(int t) {
        uint64_t state = 0;
        notify_get_state(t, &state);
        [[DIIsland shared] handleLockStateChanged:(state == 1)];
    });
    uint64_t st = 0;
    if (notify_get_state(token, &st) == NOTIFY_STATUS_OK) {
        self.deviceLocked = (st == 1);
    }
}

- (void)handleLockStateChanged:(BOOL)locked {
    void (^work)(void) = ^{
        BOOL was = self.deviceLocked;
        self.deviceLocked = locked;
        if (was && !locked) {
            self.lockAnimOpen = YES;
            self.lockAnimUntil = [NSDate timeIntervalSinceReferenceDate] + 1.6;
        } else if (!locked) {
            self.lockAnimOpen = NO;
        }
        self.needsRender = YES;
        [self renderAnimated:YES];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

// ---------------------------------------------------------------- Siri glow v2 (轻量渐变光环)
// 低开销方案：只有 4 个静态 conic 渐变环图层（柔光宽环 A/B + 亮线细环 A/B）。
// 所有动画都是 rotate transform 与 opacity 交叉淡化（GPU 合成，不重绘渐变）：
// A/B 两套错位色卡互相淡入淡出，屏幕四周一圈颜色持续在青/蓝/紫/粉/橙/薄荷之间渐变流动。
static NSArray *dpSiriColors(void) {
    static NSArray *arr = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        arr = @[
            [UIColor colorWithRed:0.16 green:0.84 blue:1.00 alpha:1.0], // 青
            [UIColor colorWithRed:0.22 green:0.46 blue:1.00 alpha:1.0], // 蓝
            [UIColor colorWithRed:0.56 green:0.34 blue:1.00 alpha:1.0], // 紫
            [UIColor colorWithRed:1.00 green:0.28 blue:0.66 alpha:1.0], // 粉
            [UIColor colorWithRed:1.00 green:0.45 blue:0.34 alpha:1.0], // 珊瑚
            [UIColor colorWithRed:1.00 green:0.72 blue:0.26 alpha:1.0], // 琥珀
            [UIColor colorWithRed:0.26 green:0.95 blue:0.78 alpha:1.0], // 薄荷
        ];
    });
    return arr;
}

static UIBezierPath *dpSiriRingPath(CGRect b, CGFloat inset, CGFloat radius) {
    return [UIBezierPath bezierPathWithRoundedRect:CGRectInset(b, inset, inset) cornerRadius:MAX(8.0, radius)];
}

- (void)setupSiriGlow {
    if (self.siriGlow || !self.stage) return;
    UIView *g = [[UIView alloc] initWithFrame:self.stage.bounds];
    g.backgroundColor = [UIColor clearColor];
    g.userInteractionEnabled = NO;
    g.hidden = YES;
    g.alpha = 0.0;
    self.siriGlow = g;
    [self.stage insertSubview:g atIndex:0];
    [self buildSiriGlowLayers];
}

- (void)buildSiriGlowLayers {
    UIView *g = self.siriGlow;
    if (!g || !self.stage) return;
    CGRect b = self.stage.bounds;
    if (b.size.width < 50.0 || b.size.height < 50.0) return;
    g.frame = b;
    [g.layer removeAllAnimations];
    [g.layer.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    self.siriRings = nil;
    self.siriRim = nil;
    self.siriRimGlow = nil;
    self.siriRimGlowOuter = nil;

    BOOL portrait = (b.size.height >= b.size.width);
    CGFloat cornerR = portrait ? 46.0 : 34.0;
    NSArray *palette = dpSiriColors();
    NSUInteger n = palette.count;
    NSMutableArray *colorsA = [NSMutableArray array];
    NSMutableArray *colorsB = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        [colorsA addObject:(id)((UIColor *)palette[i]).CGColor];
        [colorsB addObject:(id)((UIColor *)palette[(i + n / 2) % n]).CGColor];
    }
    [colorsA addObject:(id)((UIColor *)palette[0]).CGColor];
    [colorsB addObject:(id)((UIColor *)palette[n / 2]).CGColor];

    NSMutableArray *rings = [NSMutableArray array];
    void (^addRing)(CGFloat, CGFloat, CGFloat, BOOL) = ^(CGFloat inset, CGFloat lineWidth, CGFloat cornerOffset, BOOL shiftedPalette) {
        CAGradientLayer *ring = [CAGradientLayer layer];
        ring.type = kCAGradientLayerConic;
        ring.frame = b;
        ring.startPoint = CGPointMake(0.5, 0.5);
        ring.endPoint = CGPointMake(0.5, 0.0);
        ring.colors = shiftedPalette ? colorsB : colorsA;
        ring.opacity = 0.0;
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.frame = b;
        mask.path = dpSiriRingPath(b, inset, cornerR - cornerOffset).CGPath;
        mask.fillColor = [UIColor clearColor].CGColor;
        mask.strokeColor = [UIColor whiteColor].CGColor;
        mask.lineWidth = lineWidth;
        ring.mask = mask;
        [g.layer addSublayer:ring];
        [rings addObject:ring];
    };
    // 顺序固定：0 柔光A 1 柔光B 2 亮线A 3 亮线B
    addRing(8.0, 22.0, 6.0, NO);
    addRing(8.0, 22.0, 6.0, YES);
    addRing(2.8, 4.0, 1.0, NO);
    addRing(2.8, 4.0, 1.0, YES);
    self.siriRings = rings;
    if (self.siriActive) [self startSiriGlowAnimations];
}

- (void)layoutSiriGlow {
    UIView *g = self.siriGlow;
    if (!g || !self.stage) return;
    CGRect b = self.stage.bounds;
    if (b.size.width < 50.0 || b.size.height < 50.0) return;
    [self buildSiriGlowLayers];
}

- (void)startSiriGlowAnimations {
    UIView *g = self.siriGlow;
    NSArray *rings = self.siriRings;
    if (!g || rings.count < 4) return;
    NSTimeInterval fadeDur = 2.4;
    for (NSUInteger i = 0; i < rings.count; i++) {
        CAGradientLayer *ring = rings[i];
        if (![ring isKindOfClass:[CAGradientLayer class]]) continue;
        BOOL isB = ((i % 2) == 1);
        BOOL isSoft = (i < 2);
        float base = isSoft ? 0.46f : 1.0f;

        // 旋转：只动 transform，不重绘渐变
        [ring removeAnimationForKey:@"dpSiriSpin"];
        CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        spin.fromValue = @0.0;
        spin.toValue = @(M_PI * 2.0);
        spin.duration = isSoft ? 9.0 : 6.0;
        spin.repeatCount = HUGE_VALF;
        spin.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [ring addAnimation:spin forKey:@"dpSiriSpin"];

        // A/B 两套色卡交叉淡化（autoreverse）：A 从 base→0 的同时 B 从 0→base
        [ring removeAnimationForKey:@"dpSiriFade"];
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(isB ? 0.0 : base);
        fade.toValue = @(isB ? base : 0.0);
        fade.duration = fadeDur;
        fade.autoreverses = YES;
        fade.repeatCount = HUGE_VALF;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [ring addAnimation:fade forKey:@"dpSiriFade"];
    }
}

- (void)handleSiriActiveChanged:(BOOL)active {
    void (^work)(void) = ^{
        BOOL want = (active && self.prefSiri);
        if (want == self.siriActive) return;
        self.siriActive = want;
        UIView *g = self.siriGlow;
        if (!g) return;
        if (want) {
            if (self.siriRings.count < 4) [self buildSiriGlowLayers];
            g.hidden = NO;
            [self startSiriGlowAnimations];
            g.transform = CGAffineTransformMakeScale(1.02, 1.02);
            [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0.5 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
                g.alpha = 1.0;
                g.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            [UIView animateWithDuration:0.4 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
                g.alpha = 0.0;
                g.transform = CGAffineTransformMakeScale(1.02, 1.02);
            } completion:^(BOOL finished) {
                if (!self.siriActive) {
                    g.hidden = YES;
                    g.transform = CGAffineTransformIdentity;
                    for (CALayer *l in g.layer.sublayers) [l removeAllAnimations];
                }
            }];
        }
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)pollSiriState {
    if (!self.prefSiri) {
        if (self.siriActive) [self handleSiriActiveChanged:NO];
        return;
    }
    BOOL active = NO;
    @try {
        Class c = NSClassFromString(@"SBAssistantController");
        SEL s = sel_registerName("isAssistantVisible");
        if (c) {
            if ([c respondsToSelector:s]) {
                active = ((BOOL (*)(id, SEL))objc_msgSend)((id)c, s);
            }
            if (!active) {
                SEL sh = sel_registerName("sharedInstance");
                if ([c respondsToSelector:sh]) {
                    id inst = ((id (*)(id, SEL))objc_msgSend)((id)c, sh);
                    if (inst && [inst respondsToSelector:s]) {
                        active = ((BOOL (*)(id, SEL))objc_msgSend)(inst, s);
                    }
                }
            }
        }
    } @catch (NSException *exception) {
        active = NO;
    }
    if (active != self.siriActive) [self handleSiriActiveChanged:active];
}

- (void)pulseIslandSmall {
    if (!self.island || self.island.hidden) return;
    [self playIslandScaleBounceFrom:1.0 peak:1.05 settle:0.99 duration:0.46];
}

// ---------------------------------------------------------------- battery
- (void)setupBattery {
    UIDevice *d = [UIDevice currentDevice];
    d.batteryMonitoringEnabled = YES;
    [self readBatteryState];
    self.batteryStateInitialized = (d.batteryState != UIDeviceBatteryStateUnknown);
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(batteryChanged) name:UIDeviceBatteryStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(batteryChanged) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
    // 低电量模式开启 / 关闭提示
    self.lowPowerModeOn = [NSProcessInfo processInfo].lowPowerModeEnabled;
    @try {
        [nc addObserver:self selector:@selector(handleLowPowerModeIfChanged) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    } @catch (NSException *exception) {
    }
}

- (void)handleLowPowerModeIfChanged {
    if (!self.started) return;
    void (^work)(void) = ^{
        BOOL now = [NSProcessInfo processInfo].lowPowerModeEnabled;
        uint64_t dst = 0;
        if (self.lowPowerNotifyValid && notify_get_state(self.lowPowerNotifyToken, &dst) == NOTIFY_STATUS_OK && dst != 0) {
            now = YES;
        }
        if (now == self.lowPowerModeOn) return;
        self.lowPowerModeOn = now;
        if (!self.prefEnabled) return;
        UIColor *yellow = [UIColor colorWithRed:1.0 green:0.84 blue:0.04 alpha:1.0];
        UIColor *green = [UIColor colorWithRed:0.20 green:0.86 blue:0.44 alpha:1.0];
        [self showNoticeText:(now ? @"低电量模式已开启" : @"低电量模式已关闭")
                       glyph:DPGlyphBolt
                       color:(now ? yellow : green)
                    duration:2.6];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

- (void)pollLowPowerMode {
    // 低电量模式兜底轮询：同时读 NSProcessInfo 与 Darwin 状态 com.apple.system.lowpowermode
    if (!self.started) return;
    BOOL now = [NSProcessInfo processInfo].lowPowerModeEnabled;
    uint64_t dst = 0;
    if (self.lowPowerNotifyValid && notify_get_state(self.lowPowerNotifyToken, &dst) == NOTIFY_STATUS_OK && dst != 0) {
        now = YES;
    }
    if (now != self.lowPowerModeOn) [self handleLowPowerModeIfChanged];
}

- (void)readBatteryState {
    UIDevice *d = [UIDevice currentDevice];
    self.batteryLevel = d.batteryLevel;
    UIDeviceBatteryState st = d.batteryState;
    self.charging = (st == UIDeviceBatteryStateCharging || st == UIDeviceBatteryStateFull);
}

- (void)batteryChanged {
    BOOL wasCharging = self.charging;
    BOOL wasInit = self.batteryStateInitialized;
    float oldLevel = self.batteryLevel;
    [self readBatteryState];
    UIDeviceBatteryState st = [UIDevice currentDevice].batteryState;
    if (st != UIDeviceBatteryStateUnknown) self.batteryStateInitialized = YES;
    if (wasInit && !wasCharging && self.charging) {
        // 插上电源：充电提示上岛停留约 4 秒后自动收回待机，不再常驻
        self.chargingPeekUntil = [NSDate timeIntervalSinceReferenceDate] + 4.0;
        self.activityHidden = NO;
    } else if (wasCharging != self.charging) {
        self.activityHidden = NO;
    }
    // 电量跌破 / 回升超过 20% 时给一个短暂提示（与常驻低电量胶囊区分，进入和退出都有提示）
    BOOL wasLow = wasInit && !wasCharging && oldLevel >= 0.0f && oldLevel <= 0.205f;
    BOOL isLow = !self.charging && self.batteryLevel >= 0.0f && self.batteryLevel <= 0.205f;
    if (wasInit && self.prefEnabled && self.prefBattery && wasLow != isLow) {
        if (isLow) {
            [self showNoticeText:@"电量低于 20%，请及时充电" glyph:DPGlyphBolt color:dpRed() duration:3.0];
        } else if (!self.charging) {
            [self showNoticeText:@"电量已恢复正常" glyph:DPGlyphBolt color:dpGreen() duration:2.2];
        }
    }
    if (!self.charging) {
        self.chargingPeekUntil = 0.0;
        if (self.expanded && self.expandedActivity == DPActivityCharging) {
            self.expanded = NO;
            self.expandedActivity = DPActivityNone;
        }
    }
    self.needsRender = YES;
}

// ---------------------------------------------------------------- notifications
// 返回 YES 表示这条通知由灵动半岛接管显示（刘海下方悬浮卡片，Tweak 会跳过系统横幅，避免顶部重复遮挡）
- (BOOL)handleBulletinTitle:(NSString *)title message:(NSString *)message sectionID:(NSString *)sectionID {
    if (!self.started) return NO;
    if (!self.prefEnabled || !self.prefNotif) return NO;
    // 按应用开启通知上岛：关闭「允许所有应用」后，只有勾选过的 App 通知才会上岛
    if (!self.prefNotifAllApps) {
        if (sectionID.length == 0) return NO;
        if (![self.prefNotifApps containsObject:sectionID]) return NO;
    }
    self.lastBulletinSection = sectionID ?: @"";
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
    return YES;
}

// 未由岛上接管的系统横幅：把横幅窗口/视图整体下移到刘海下方（运行时探测，找不到则什么都不做）
- (void)repositionSystemBanners {
    if (!self.prefEnabled) return;
    CGFloat offset = self.prefIdleHeight + 6.0;
    @try {
        NSArray *wins = [UIApplication sharedApplication].windows;
        for (UIWindow *w in wins) {
            if (!w || w == self.window || w.hidden || w.alpha < 0.01) continue;
            NSString *cn = NSStringFromClass([w class]) ?: @"";
            UIViewController *rvc = w.rootViewController;
            NSString *rcn = rvc ? (NSStringFromClass([rvc class]) ?: @"") : @"";
            BOOL bannerWin = ([cn rangeOfString:@"Banner" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                             ([rcn rangeOfString:@"Banner" options:NSCaseInsensitiveSearch].location != NSNotFound);
            if (!bannerWin) {
                // 也检查窗口内是否有 Banner 视图，有则移动它的根视图
                BOOL hasBannerView = NO;
                for (UIView *v in w.subviews) {
                    NSString *vn = NSStringFromClass([v class]) ?: @"";
                    if ([vn rangeOfString:@"Banner" options:NSCaseInsensitiveSearch].location != NSNotFound) { hasBannerView = YES; break; }
                }
                if (!hasBannerView) continue;
            }
            UIView *target = rvc.view ?: w;
            if (!target || target.hidden) continue;
            if (fabs(target.transform.ty - offset) > 0.5) {
                target.transform = CGAffineTransformMakeTranslation(0.0, offset);
            }
        }
    } @catch (NSException *exception) {
    }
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
    if (self.started) {
        // 手电筒与录屏每个 tick（0.3s）检测一次：需要尽快响应并同步倒计时
        [self pollTorchState];
        [self pollScreenRecording];
    }
    if (self.started && (self.tickCount % 2) == 0) {
        // Siri / 静音 / 低电量模式每 0.6s 一次（hook / 系统通知负责即时响应）
        [self pollSiriState];
        [self pollTorchAndRinger];
        [self pollLowPowerMode];
    }
    if (self.started && (self.tickCount % 4) == 0) {
        [self repositionSystemBanners];
    }
    if (self.started && (self.tickCount % 10) == 0) {
        [self writeDiagFile];
        [self updateStageOrientation];
    }
    if (self.started && (self.tickCount % 20) == 0) {
        // 偏好文件兜底轮询降到 6s（Darwin 通知仍是即时生效的主通道）
        [self loadPrefs];
        [self setupHomeScrollHook];
    }
    if (self.prefEnabled) {
        NSTimeInterval tickNow = [NSDate timeIntervalSinceReferenceDate];
        if (self.ringerUntil > 0.0 && tickNow >= self.ringerUntil) {
            self.ringerUntil = 0.0;
            if (self.expanded && self.expandedActivity == DPActivityRinger) {
                self.expanded = NO;
                self.expandedActivity = DPActivityNone;
            }
            self.needsRender = YES;
        }
        if (self.lockAnimOpen && tickNow >= self.lockAnimUntil) {
            self.lockAnimOpen = NO;
            self.needsRender = YES;
        }
        if (self.noticeText.length > 0 && tickNow >= self.noticeUntil) {
            // 提示胶囊到期：清除并回到之前的活动/待机
            self.noticeText = nil;
            self.noticeColor = nil;
            self.noticeUntil = 0.0;
            self.needsRender = YES;
        }
        if (self.volumeShown && tickNow >= self.volumeHideDate) {
            [self hideVolumeHUDAnimated];
        }
        if (self.chargingPeekUntil > 0.0 && tickNow >= self.chargingPeekUntil) {
            // 充电提示到期：收起并回到待机（若用户已手动展开充电详情，则交给自动收起时间处理）
            self.chargingPeekUntil = 0.0;
            self.needsRender = YES;
        }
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
        if (self.expanded && self.prefAutoCollapse > 0.0 && self.expandedActivity != DPActivityFlashlight) {
            // 手电筒面板不自动收起：只要灯还亮着就保持伸长状态，轻点可收成小胶囊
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
        if (self.tickLabel) {
            NSString *s = [self timerString];
            if (![self.tickLabel.text isEqualToString:s]) self.tickLabel.text = s;
        }
    } else if (act == DPActivityCall) {
        if (self.tickLabel) {
            NSString *s = self.activeCallConnected ? [self callElapsedString] : @"";
            if (![self.tickLabel.text isEqualToString:s]) self.tickLabel.text = s;
        }
    } else if (act == DPActivityRecording) {
        if (self.tickLabel) {
            NSString *s = [self recordingString];
            if (![self.tickLabel.text isEqualToString:s]) self.tickLabel.text = s;
        }
        if (self.recLabel) {
            NSString *rs = ([NSDate timeIntervalSinceReferenceDate] < self.recCountdownUntil) ? @"准备录制" : @"录制中";
            if (![self.recLabel.text isEqualToString:rs]) self.recLabel.text = rs;
        }
    } else if (act == DPActivityMusic) {
        if (self.eqView) [self.eqView advance];
        [self updateLyricsDisplay];
    } else if (act == DPActivityFlashlight) {
        if (!self.torchDragging) [self updateTorchBar];
    } else if (act == DPActivityCharging || act == DPActivityLowBattery) {
        CGFloat lv = self.batteryLevel < 0.0f ? 0.0 : (CGFloat)self.batteryLevel;
        if (self.battView) {
            self.battView.level = lv;
            self.battView.charging = (act == DPActivityCharging);
            [self.battView setNeedsDisplay];
        }
        NSString *pct = [NSString stringWithFormat:@"%d%%", (int)roundf((float)lv * 100.0f)];
        if (self.battLabel && ![self.battLabel.text isEqualToString:pct]) self.battLabel.text = pct;
        if (self.tickLabel && ![self.tickLabel.text isEqualToString:pct]) self.tickLabel.text = pct;
    }
}

// ---------------------------------------------------------------- v2.0: home screen swipe-left at last page → App Library (like Today View on the left)
- (UIScrollView *)findHomeScrollView {
    @try {
        Class icc = NSClassFromString(@"SBIconController");
        SEL sh = sel_registerName("sharedInstance");
        if (!icc || ![icc respondsToSelector:sh]) return nil;
        id ic = ((id (*)(id, SEL))objc_msgSend)((id)icc, sh);
        UIView *cv = nil;
        SEL cvs = sel_registerName("contentView");
        if (ic && [ic respondsToSelector:cvs]) cv = ((id (*)(id, SEL))objc_msgSend)(ic, cvs);
        if (!cv) return nil;
        return [self findIconScrollIn:cv depth:0];
    } @catch (NSException *exception) {
        return nil;
    }
}

- (UIScrollView *)findIconScrollIn:(UIView *)v depth:(int)depth {
    if (!v || depth > 6) return nil;
    if ([v isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)v;
        NSString *cn = NSStringFromClass([sv class]) ?: @"";
        if ([cn rangeOfString:@"IconScrollView" options:NSCaseInsensitiveSearch].location != NSNotFound) return sv;
        if (sv.pagingEnabled && sv.bounds.size.width > 100.0 && sv.contentSize.width > sv.bounds.size.width + 10.0) return sv;
    }
    for (UIView *s in v.subviews) {
        UIScrollView *r = [self findIconScrollIn:s depth:depth + 1];
        if (r) return r;
    }
    return nil;
}

- (void)setupHomeScrollHook {
    if (!self.stage) return;
    UIScrollView *sv = [self findHomeScrollView];
    if (!sv) return;
    if (self.appLibHomePan && self.appLibHomePan.view == sv) {
        self.homeScrollView = sv;
        return;
    }
    if (self.appLibHomePan && self.appLibHomePan.view) {
        [self.appLibHomePan.view removeGestureRecognizer:self.appLibHomePan];
    }
    UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onHomeScreenPan:)];
    p.delegate = self;
    p.cancelsTouchesInView = NO;
    p.maximumNumberOfTouches = 1;
    [sv addGestureRecognizer:p];
    self.appLibHomePan = p;
    self.homeScrollView = sv;
}

- (void)onHomeScreenPan:(UIPanGestureRecognizer *)recognizer {
    if (!self.prefEnabled || !self.prefAppLibrary) return;
    if (self.appLibrary && !self.appLibrary.hidden) return;
    UIScrollView *sv = self.homeScrollView;
    if (!sv) return;
    CGFloat maxX = MAX(0.0, sv.contentSize.width - sv.bounds.size.width);
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        // 只有手势开始时就已经在最右页（含回弹越界）才算“滑到桌面最右边继续左滑”
        self.homePanAtLastPage = (sv.contentOffset.x >= maxX - 8.0);
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        if (!self.homePanAtLastPage) return;
        CGPoint tr = [recognizer translationInView:sv];
        if (tr.x < -55.0 && fabs(tr.y) < 90.0) {
            [self showAppLibrary];
        }
    } else if (recognizer.state == UIGestureRecognizerStateEnded || recognizer.state == UIGestureRecognizerStateCancelled) {
        self.homePanAtLastPage = NO;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer == self.appLibHomePan || otherGestureRecognizer == self.appLibHomePan) return YES;
    return NO;
}

// ---------------------------------------------------------------- v1.9: App Library control + delete prompt
- (void)setupAppLibrary {
    if (self.appLibraryBuilt || !self.stage) return;
    CGSize sz = self.stage.bounds.size;
    // 右边缘 28pt 热区：从右向左滑打开 App 资源库（避开顶部控制中心区域）
    UIView *hz = [[UIView alloc] initWithFrame:CGRectMake(sz.width - 28.0, 70.0, 28.0, MAX(80.0, sz.height - 180.0))];
    hz.backgroundColor = [UIColor clearColor];
    hz.userInteractionEnabled = YES;
    hz.hidden = !self.prefAppLibrary;
    UIScreenEdgePanGestureRecognizer *ep = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(onAppLibEdgePan:)];
    ep.edges = UIRectEdgeRight;
    [hz addGestureRecognizer:ep];
    [self.stage insertSubview:hz atIndex:0];
    self.appLibHotZone = hz;

    __weak DIIsland *ws = self;
    DPAppLibraryView *lib = [[DPAppLibraryView alloc] initWithFrame:self.stage.bounds iconProvider:^UIImage *(NSString *bid) {
        DIIsland *ss = ws;
        return ss ? [ss appIconForBundleID:bid] : nil;
    } onLaunch:^(NSString *bid) {
        DIIsland *ss = ws;
        [ss openAppWithBundleID:bid];
    }];
    lib.hidden = YES;
    [self.stage addSubview:lib];
    self.appLibrary = lib;
    self.appLibraryBuilt = YES;
    [self layoutAppLibraryForOrientation];
}

// App 资源库：竖屏铺满物理屏幕；横屏时按横屏逻辑尺寸（667×375）旋转到正向显示
- (void)layoutAppLibraryForOrientation {
    DPAppLibraryView *lib = self.appLibrary;
    if (!lib || !self.stage) return;
    CGSize phys = self.stage.bounds.size;
    if (phys.width < 50.0 || phys.height < 50.0) return;
    CGPoint center = CGPointMake(phys.width / 2.0, phys.height / 2.0);
    if (self.isLandscape) {
        lib.transform = CGAffineTransformIdentity;
        lib.bounds = CGRectMake(0.0, 0.0, phys.height, phys.width);
        lib.center = center;
        lib.baseTransform = CGAffineTransformMakeRotation(self.landscapeAngle);
        lib.transform = lib.baseTransform;
    } else {
        lib.transform = CGAffineTransformIdentity;
        lib.bounds = CGRectMake(0.0, 0.0, phys.width, phys.height);
        lib.center = center;
        lib.baseTransform = (fabs(self.landscapeAngle - M_PI) < 0.01) ? CGAffineTransformMakeRotation(M_PI) : CGAffineTransformIdentity;
        lib.transform = lib.baseTransform;
    }
    if (!lib.hidden) [lib relayout];
}

- (void)onAppLibEdgePan:(UIScreenEdgePanGestureRecognizer *)recognizer {
    if (!self.prefEnabled || !self.prefAppLibrary) return;
    if (recognizer.state == UIGestureRecognizerStateEnded) {
        CGPoint tr = [recognizer translationInView:self.stage];
        if (tr.x < -30.0) [self showAppLibrary];
    }
}

- (void)showAppLibrary {
    if (!self.prefEnabled || !self.prefAppLibrary || !self.appLibrary) return;
    [self layoutAppLibraryForOrientation];
    [self.appLibrary showAnimated];
}

- (void)hideAppLibraryAnimated {
    if (self.appLibrary) [self.appLibrary dismissAnimated];
}

- (void)relayoutAppLibrary {
    [self layoutAppLibraryForOrientation];
}

// 首页点「×」删除 App 时拦截系统的确认弹框，换成 iOS 14 风格三选一：从主屏幕移除 / 删除 App / 取消
- (BOOL)interceptDeleteAlertItem:(id)item {
    if (!self.started || !self.prefEnabled || !self.prefDeletePrompt) return NO;
    if (!item) return NO;
    NSString *cn = NSStringFromClass([item class]) ?: @"";
    if ([cn rangeOfString:@"DeleteIcon" options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [cn rangeOfString:@"Uninstall" options:NSCaseInsensitiveSearch].location == NSNotFound) return NO;
    id icon = nil;
    @try {
        SEL s = sel_registerName("icon");
        if ([item respondsToSelector:s]) icon = ((id (*)(id, SEL))objc_msgSend)(item, s);
        if (!icon) icon = [item valueForKey:@"icon"];
    } @catch (NSException *exception) {
        icon = nil;
    }
    NSString *bid = nil;
    @try {
        NSArray *sels = @[@"applicationBundleID", @"bundleIdentifier", @"displayIdentifier", @"leafIdentifier"];
        for (NSString *sn in sels) {
            SEL s = NSSelectorFromString(sn);
            if (icon && [icon respondsToSelector:s]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(icon, s);
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) { bid = v; break; }
            }
        }
    } @catch (NSException *exception) {
        bid = nil;
    }
    if (bid.length == 0) return NO;
    NSString *name = nil;
    @try {
        SEL s = sel_registerName("displayName");
        if (icon && [icon respondsToSelector:s]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(icon, s);
            if ([v isKindOfClass:[NSString class]]) name = v;
        }
    } @catch (NSException *exception) {
        name = nil;
    }
    if (name.length == 0) name = [self appNameForBundleID:bid];

    __weak DIIsland *ws = self;
    id iconRef = icon;
    NSString *bidCopy = [bid copy];
    NSString *nameCopy = [name copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        DIIsland *ss = ws;
        if (ss) [ss presentDeleteChoiceForApp:nameCopy bundleID:bidCopy icon:iconRef];
    });
    return YES;
}

- (void)presentDeleteChoiceForApp:(NSString *)name bundleID:(NSString *)bid icon:(id)icon {
    UIViewController *vc = self.rootVC;
    if (!vc || vc.presentedViewController) return;
    NSString *title = [NSString stringWithFormat:@"删除“%@”？", name.length ? name : bid];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                              message:@"你可以只从主屏幕移除（App 仍保留在 App 资源库中），或彻底删除 App 及其所有数据。"
                                                       preferredStyle:UIAlertControllerStyleAlert];
    __weak DIIsland *ws = self;
    id iconRef = icon;
    [ac addAction:[UIAlertAction actionWithTitle:@"从主屏幕移除" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        DIIsland *ss = ws;
        if (!ss) return;
        BOOL ok = [ss removeIconFromHomeScreen:iconRef bundleID:bid];
        if (!ok) [ss showNoticeText:@"无法从主屏幕移除该应用" glyph:DPGlyphBolt color:dpOrange() duration:2.4];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"删除 App" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        DIIsland *ss = ws;
        if (!ss) return;
        [ss uninstallAppWithBundleID:bid icon:iconRef];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:ac animated:YES completion:nil];
}

- (BOOL)removeIconFromHomeScreen:(id)icon bundleID:(NSString *)bid {
    Class icc = NSClassFromString(@"SBIconController");
    SEL sh = sel_registerName("sharedInstance");
    id ic = (icc && [icc respondsToSelector:sh]) ? ((id (*)(id, SEL))objc_msgSend)((id)icc, sh) : nil;
    id model = nil;
    @try {
        if (ic) model = [ic valueForKey:@"model"];
    } @catch (NSException *exception) {
        model = nil;
    }
    if (!icon && model) {
        @try {
            SEL s = sel_registerName("applicationIconForBundleIdentifier:");
            if ([model respondsToSelector:s]) icon = ((id (*)(id, SEL, id))objc_msgSend)(model, s, bid);
            if (!icon) {
                SEL s2 = sel_registerName("leafIconForIdentifier:");
                if ([model respondsToSelector:s2]) icon = ((id (*)(id, SEL, id))objc_msgSend)(model, s2, bid);
            }
        } @catch (NSException *exception) {
            icon = nil;
        }
    }
    @try {
        if (ic && icon) {
            SEL s1 = sel_registerName("removeIcon:compactFolder:");
            if ([ic respondsToSelector:s1]) {
                ((void (*)(id, SEL, id, BOOL))objc_msgSend)(ic, s1, icon, YES);
                return YES;
            }
            SEL s2 = sel_registerName("removeIcon:");
            if ([ic respondsToSelector:s2]) {
                ((void (*)(id, SEL, id))objc_msgSend)(ic, s2, icon);
                return YES;
            }
        }
        if (model) {
            SEL s3 = sel_registerName("removeIcon:");
            if (icon && [model respondsToSelector:s3]) {
                ((void (*)(id, SEL, id))objc_msgSend)(model, s3, icon);
                return YES;
            }
            SEL s4 = sel_registerName("removeIconForIdentifier:");
            if (bid.length > 0 && [model respondsToSelector:s4]) {
                ((void (*)(id, SEL, id))objc_msgSend)(model, s4, bid);
                return YES;
            }
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

- (void)uninstallAppWithBundleID:(NSString *)bid icon:(id)icon {
    if (bid.length == 0) return;
    BOOL ok = NO;
    @try {
        Class ws = NSClassFromString(@"LSApplicationWorkspace");
        if (!ws) {
            dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
            ws = NSClassFromString(@"LSApplicationWorkspace");
        }
        SEL def = sel_registerName("defaultWorkspace");
        id w = (ws && [ws respondsToSelector:def]) ? ((id (*)(id, SEL))objc_msgSend)((id)ws, def) : nil;
        SEL s1 = sel_registerName("uninstallApplication:withOptions:");
        SEL s2 = sel_registerName("uninstallApplication:completionHandler:");
        if (w && [w respondsToSelector:s1]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(w, s1, bid, nil);
            ok = YES;
        } else if (w && [w respondsToSelector:s2]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(w, s2, bid, ^(id a, id b) {
            });
            ok = YES;
        }
    } @catch (NSException *exception) {
        ok = NO;
    }
    if (!ok) {
        @try {
            Class icc = NSClassFromString(@"SBIconController");
            SEL sh = sel_registerName("sharedInstance");
            id ic = (icc && [icc respondsToSelector:sh]) ? ((id (*)(id, SEL))objc_msgSend)((id)icc, sh) : nil;
            if (ic && icon) {
                SEL u1 = sel_registerName("uninstallIcon:animate:");
                SEL u2 = sel_registerName("uninstallIcon:");
                if ([ic respondsToSelector:u1]) {
                    ((void (*)(id, SEL, id, BOOL))objc_msgSend)(ic, u1, icon, YES);
                    ok = YES;
                } else if ([ic respondsToSelector:u2]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(ic, u2, icon);
                    ok = YES;
                }
            }
        } @catch (NSException *exception) {
        }
    }
    if (!ok) [self showNoticeText:@"删除 App 失败，请重试" glyph:DPGlyphBolt color:dpRed() duration:2.4];
}

// 桌面删除弹框：hook _SBAlertController addAction:，为删除 App 弹框追加「从主屏幕移除」选项（优先于删除 App）
- (void)decorateDeleteAlertController:(id)controller {
    if (!self.prefEnabled || !self.prefDeletePrompt || !controller) return;
    if (objc_getAssociatedObject(controller, "dpDeleteDecorated")) return;
    id item = nil;
    @try {
        SEL s = sel_registerName("alertItem");
        if ([controller respondsToSelector:s]) item = ((id (*)(id, SEL))objc_msgSend)(controller, s);
        if (!item) item = [controller valueForKey:@"alertItem"];
    } @catch (NSException *exception) {
        item = nil;
    }
    if (!item) return;
    NSString *cn = NSStringFromClass([item class]) ?: @"";
    if ([cn rangeOfString:@"DeleteIcon" options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [cn rangeOfString:@"Uninstall" options:NSCaseInsensitiveSearch].location == NSNotFound) return;
    id icon = nil;
    @try {
        SEL s = sel_registerName("icon");
        if ([item respondsToSelector:s]) icon = ((id (*)(id, SEL))objc_msgSend)(item, s);
        if (!icon) icon = [item valueForKey:@"icon"];
    } @catch (NSException *exception) {
        icon = nil;
    }
    NSString *bid = nil;
    @try {
        NSArray *sels = @[@"applicationBundleID", @"bundleIdentifier", @"displayIdentifier", @"leafIdentifier"];
        for (NSString *sn in sels) {
            SEL s = NSSelectorFromString(sn);
            if (icon && [icon respondsToSelector:s]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(icon, s);
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) { bid = v; break; }
            }
        }
    } @catch (NSException *exception) {
        bid = nil;
    }
    if (bid.length == 0) return;
    objc_setAssociatedObject(controller, "dpDeleteDecorated", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak DIIsland *ws = self;
    id iconRef = icon;
    NSString *bidCopy = [bid copy];
    UIAlertAction *removeAct = [UIAlertAction actionWithTitle:@"从主屏幕移除（保留在 App 资源库）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        DIIsland *ss = ws;
        if (ss) [ss removeIconFromHomeScreenForAlert:iconRef bundleID:bidCopy];
    }];
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, sel_registerName("addAction:"), removeAct);
    } @catch (NSException *exception) {
    }
}

- (void)removeIconFromHomeScreenForAlert:(id)icon bundleID:(NSString *)bid {
    void (^work)(void) = ^{
        BOOL ok = [self removeIconFromHomeScreen:icon bundleID:bid];
        if (!ok) [self showNoticeText:@"无法从主屏幕移除该应用" glyph:DPGlyphBolt color:dpOrange() duration:2.4];
    };
    if ([NSThread isMainThread]) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

// 导出所有已安装 App 的图标到 /var/mobile/Library/Caches/DynamicPeninsula/Icons/<bid>.png（供桌面设置 App 选择器显示真实图标）
- (void)dumpIconsToCache {
    NSString *dir = @"/var/mobile/Library/Caches/DynamicPeninsula/Icons";
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray *bids = [NSMutableArray array];
    dpEnumerateInstalledApps(^(NSString *bid, NSString *name, NSString *category) {
        if (bid.length) [bids addObject:bid];
    });
    NSMutableArray *pairs = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *bid in bids) {
        NSString *path = [dir stringByAppendingPathComponent:[bid stringByAppendingString:@".png"]];
        if ([fm fileExistsAtPath:path]) continue;
        UIImage *img = [self appIconForBundleID:bid];
        if (img) [pairs addObject:@[bid, img]];
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        for (NSArray *pair in pairs) {
            @autoreleasepool {
                NSData *png = UIImagePNGRepresentation(pair[1]);
                if (png) [png writeToFile:[dir stringByAppendingPathComponent:[(NSString *)pair[0] stringByAppendingString:@".png"]] atomically:YES];
            }
        }
        notify_post("com.qwenwork.dynamicpeninsula.iconsready");
    });
    [self writeDiagFile];
}

- (void)writeDiagFile {
    NSString *dir = @"/var/mobile/Library/Caches/DynamicPeninsula";
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *d = @{
        @"torchOn": @(self.torchOn),
        @"torchLevel": @(self.torchLevel),
        @"sbLevel": @(self.diagSbLevel),
        @"flashLevel": @(self.diagFlashLevel),
        @"torchClassOK": @(self.diagTorchClassOK),
        @"captureActive": @(self.diagCaptureActive),
        @"lowPower": @(self.lowPowerModeOn),
        @"recording": @(self.screenRecording),
        @"recPending": @(self.recPending),
        @"musicTitle": self.musicTitle ?: @"",
        @"musicPlaying": @(self.musicPlaying),
        @"updated": @([[NSDate date] timeIntervalSince1970])
    };
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (data) [data writeToFile:[dir stringByAppendingPathComponent:@"diag.plist"] atomically:YES];
}

// iOS 18 风格桌面图标按压动画（纯图层缩放，不改 model transform）
- (void)dpIconPressDown:(UIView *)iconView {
    if (!self.prefEnabled || !self.prefIconPress || !iconView) return;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    a.fromValue = @1.0;
    a.toValue = @(0.88);
    a.duration = 0.14;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    a.fillMode = kCAFillModeForwards;
    a.removedOnCompletion = NO;
    [iconView.layer removeAnimationForKey:@"dpIconPress"];
    [iconView.layer addAnimation:a forKey:@"dpIconPress"];
}

- (void)dpIconPressUp:(UIView *)iconView {
    if (!self.prefEnabled || !self.prefIconPress || !iconView) return;
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    a.values = @[@0.90, @1.06, @0.98, @1.0];
    a.keyTimes = @[@0.0, @0.36, @0.70, @1.0];
    a.timingFunctions = @[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                          [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
                          [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    a.duration = 0.46;
    [iconView.layer removeAnimationForKey:@"dpIconPress"];
    [iconView.layer addAnimation:a forKey:@"dpIconPress"];
}

- (void)iconViewPressDown:(id)iconView {
    if ([iconView isKindOfClass:[UIView class]]) [self dpIconPressDown:(UIView *)iconView];
}

- (void)iconViewPressUp:(id)iconView {
    if ([iconView isKindOfClass:[UIView class]]) [self dpIconPressUp:(UIView *)iconView];
}

@end

// ================================================================ App Library (应用资源库) UI
static NSDictionary *dpCategoryNameMap(void) {
    static NSDictionary *map = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"games": @"游戏", @"social-networking": @"社交", @"entertainment": @"娱乐",
            @"utilities": @"工具", @"productivity": @"效率", @"photo-and-video": @"摄影与录像",
            @"music": @"音乐", @"shopping": @"购物", @"lifestyle": @"生活", @"education": @"教育",
            @"finance": @"财务", @"travel": @"旅行", @"news": @"新闻", @"health-and-fitness": @"健康健美",
            @"food-and-drink": @"美食佳饮", @"navigation": @"导航", @"business": @"商务",
            @"medical": @"医疗", @"reference": @"参考", @"sports": @"体育", @"weather": @"天气",
            @"stickers": @"贴纸", @"books": @"图书", @"magazines-and-newspapers": @"报刊杂志",
            @"graphics-and-design": @"图形与设计", @"developer-tools": @"开发者工具"
        };
    });
    return map;
}

static NSString *dpCategoryDisplayName(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) return @"其他";
    NSString *k = raw.lowercaseString;
    NSRange r = [k rangeOfString:@"public.app-category."];
    if (r.location != NSNotFound) k = [k substringFromIndex:NSMaxRange(r)];
    NSString *v = dpCategoryNameMap()[k];
    return v ?: @"其他";
}

static NSArray *dpCategoryOrder(void) {
    static NSArray *arr = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        arr = @[@"社交", @"娱乐", @"游戏", @"摄影与录像", @"音乐", @"购物", @"生活", @"工具", @"效率", @"教育", @"财务", @"旅行", @"美食佳饮", @"新闻", @"健康健美", @"导航", @"天气", @"商务", @"其他"];
    });
    return arr;
}

static NSString *dpProxyString(id p, NSArray *sels) {
    for (NSString *n in sels) {
        @try {
            SEL s = NSSelectorFromString(n);
            if (p && [p respondsToSelector:s]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(p, s);
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return v;
            }
        } @catch (NSException *exception) {
        }
    }
    return nil;
}

static void dpEnumerateInstalledApps(void (^block)(NSString *bid, NSString *name, NSString *category)) {
    if (!block) return;
    @try {
        Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
        if (!wsCls) {
            dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
            wsCls = NSClassFromString(@"LSApplicationWorkspace");
        }
        SEL defSel = sel_registerName("defaultWorkspace");
        if (!wsCls || ![wsCls respondsToSelector:defSel]) return;
        id ws = ((id (*)(id, SEL))objc_msgSend)((id)wsCls, defSel);
        SEL allSel = sel_registerName("allInstalledApplications");
        if (![ws respondsToSelector:allSel]) allSel = sel_registerName("allApplications");
        if (![ws respondsToSelector:allSel]) return;
        id list = ((id (*)(id, SEL))objc_msgSend)(ws, allSel);
        if (![list isKindOfClass:[NSArray class]]) return;
        for (id p in (NSArray *)list) {
            @try {
                NSString *bid = dpProxyString(p, @[@"bundleIdentifier"]);
                if (bid.length == 0) continue;
                if ([bid isEqualToString:@"com.qwenwork.dynamicpeninsula.prefsapp"]) continue;
                NSString *type = dpProxyString(p, @[@"applicationType"]);
                if (type && ![type isEqualToString:@"User"] && ![type isEqualToString:@"System"]) continue;
                NSString *name = dpProxyString(p, @[@"localizedShortName", @"localizedName", @"displayName"]);
                if (name.length == 0) name = bid;
                NSString *cat = nil;
                @try {
                    NSURL *url = nil;
                    SEL bSel = sel_registerName("bundleURL");
                    if ([p respondsToSelector:bSel]) {
                        id v = ((id (*)(id, SEL))objc_msgSend)(p, bSel);
                        if ([v isKindOfClass:[NSURL class]]) url = v;
                    }
                    if (url) {
                        NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"Info.plist"]];
                        id ct = info[@"LSApplicationCategoryType"];
                        if ([ct isKindOfClass:[NSString class]]) cat = ct;
                    }
                } @catch (NSException *exception) {
                    cat = nil;
                }
                block(bid, name, dpCategoryDisplayName(cat));
            } @catch (NSException *exception) {
            }
        }
    } @catch (NSException *exception) {
    }
}

@interface DPAppLibIconControl : UIControl
@property (nonatomic, copy) NSString *bid;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, assign) CGFloat iconSide;
- (void)configureWithName:(NSString *)name image:(UIImage *)image side:(CGFloat)side;
@end

@implementation DPAppLibIconControl
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.layer.cornerRadius = 14.0;
        _iconView.layer.masksToBounds = YES;
        _iconView.backgroundColor = [UIColor colorWithWhite:0.24 alpha:1.0];
        _iconView.userInteractionEnabled = NO;
        [self addSubview:_iconView];
        [self addTarget:self action:@selector(pDown) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(pUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
    return self;
}
- (void)pDown {
    [UIView animateWithDuration:0.09 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = CGAffineTransformMakeScale(0.86, 0.86);
    } completion:nil];
}
- (void)pUp {
    [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.55 initialSpringVelocity:1.0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}
- (void)configureWithName:(NSString *)name image:(UIImage *)image side:(CGFloat)side {
    for (UIView *v in self.subviews) {
        if (v != self.iconView) [v removeFromSuperview];
    }
    [self.iconView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    self.iconSide = side;
    CGFloat w = self.bounds.size.width;
    self.iconView.frame = CGRectMake((w - side) / 2.0, 0.0, side, side);
    self.iconView.layer.cornerRadius = side * 0.235;
    self.iconView.hidden = NO;
    if ([image isKindOfClass:[UIImage class]]) {
        self.iconView.image = image;
        self.iconView.backgroundColor = [UIColor colorWithWhite:0.24 alpha:1.0];
    } else {
        self.iconView.image = nil;
        static NSArray *palette = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            palette = @[[UIColor colorWithRed:0.16 green:0.55 blue:0.95 alpha:1.0],
                        [UIColor colorWithRed:0.22 green:0.72 blue:0.40 alpha:1.0],
                        [UIColor colorWithRed:0.96 green:0.52 blue:0.16 alpha:1.0],
                        [UIColor colorWithRed:0.86 green:0.28 blue:0.42 alpha:1.0],
                        [UIColor colorWithRed:0.54 green:0.36 blue:0.92 alpha:1.0],
                        [UIColor colorWithRed:0.12 green:0.68 blue:0.72 alpha:1.0]];
        });
        NSUInteger h = [(self.bid ?: name ?: @"?") hash];
        self.iconView.backgroundColor = palette[h % palette.count];
        UILabel *fl = dpLabel([UIFont systemFontOfSize:side * 0.42 weight:UIFontWeightSemibold], [UIColor whiteColor]);
        fl.textAlignment = NSTextAlignmentCenter;
        fl.text = name.length ? [[name substringToIndex:1] uppercaseString] : @"?";
        fl.frame = CGRectMake(0.0, 0.0, side, side);
        [self.iconView addSubview:fl];
    }
    UILabel *l = dpLabel([UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.96 alpha:1.0]);
    l.textAlignment = NSTextAlignmentCenter;
    l.frame = CGRectMake(-6.0, side + 5.0, w + 12.0, 15.0);
    l.text = name;
    [self addSubview:l];
}
@end

@interface DPAppLibCard : UIControl
@property (nonatomic, copy) NSString *category;
@property (nonatomic, strong) UILabel *titleLabel;
- (void)configureWithCategory:(NSString *)cat apps:(NSArray *)apps icons:(NSArray *)icons;
@end

@implementation DPAppLibCard
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
        self.layer.cornerRadius = 26.0;
        self.layer.borderWidth = 0.6;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.clipsToBounds = YES;
        _titleLabel = dpLabel([UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold], [UIColor whiteColor]);
        [self addSubview:_titleLabel];
        [self addTarget:self action:@selector(pDown) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(pUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
    return self;
}
- (void)pDown {
    [UIView animateWithDuration:0.10 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = CGAffineTransformMakeScale(0.955, 0.955);
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    } completion:nil];
}
- (void)pUp {
    [UIView animateWithDuration:0.36 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.6 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = CGAffineTransformIdentity;
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
    } completion:nil];
}
- (void)configureWithCategory:(NSString *)cat apps:(NSArray *)apps icons:(NSArray *)icons {
    for (UIView *v in self.subviews) {
        if (v != self.titleLabel) [v removeFromSuperview];
    }
    self.category = cat;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    self.titleLabel.frame = CGRectMake(16.0, h - 30.0, w - 32.0, 20.0);
    self.titleLabel.text = cat;
    CGFloat mini = 30.0, gap = 7.0, x0 = 14.0, y0 = 12.0;
    NSInteger maxN = MIN((NSInteger)apps.count, 9);
    for (NSInteger i = 0; i < maxN; i++) {
        NSInteger col = i % 3, row = i / 3;
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(x0 + col * (mini + gap), y0 + row * (mini + gap), mini, mini)];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.layer.cornerRadius = 7.5;
        iv.clipsToBounds = YES;
        iv.backgroundColor = [UIColor colorWithWhite:0.24 alpha:1.0];
        id img = (i < (NSInteger)icons.count) ? icons[(NSUInteger)i] : nil;
        if ([img isKindOfClass:[UIImage class]]) {
            iv.image = (UIImage *)img;
        } else {
            NSDictionary *app = apps[(NSUInteger)i];
            UILabel *fl = dpLabel([UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold], [UIColor whiteColor]);
            fl.textAlignment = NSTextAlignmentCenter;
            NSString *nm = app[@"name"] ?: @"?";
            fl.text = nm.length ? [[nm substringToIndex:1] uppercaseString] : @"?";
            fl.frame = CGRectMake(0.0, 0.0, mini, mini);
            [iv addSubview:fl];
        }
        [self addSubview:iv];
    }
    if (apps.count > 9) {
        UILabel *more = dpLabel([UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold], [UIColor colorWithWhite:0.75 alpha:1.0]);
        more.textAlignment = NSTextAlignmentRight;
        more.frame = CGRectMake(w - 86.0, h - 27.0, 70.0, 16.0);
        more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(apps.count - 9)];
        [self addSubview:more];
    }
}
@end

@implementation DPAppLibraryView
- (instancetype)initWithFrame:(CGRect)frame iconProvider:(UIImage *(^)(NSString *))provider onLaunch:(void (^)(NSString *))onLaunch {
    self = [super initWithFrame:frame];
    if (self) {
        self.iconProvider = provider;
        self.onLaunch = onLaunch;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;
        self.cards = [NSMutableArray array];

        self.blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        self.blur.userInteractionEnabled = NO;
        [self addSubview:self.blur];
        self.dim = [[UIView alloc] initWithFrame:CGRectZero];
        self.dim.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.42];
        self.dim.userInteractionEnabled = NO;
        [self addSubview:self.dim];

        self.titleLabel = dpLabel([UIFont systemFontOfSize:30.0 weight:UIFontWeightBold], [UIColor whiteColor]);
        self.titleLabel.text = @"App 资源库";
        [self addSubview:self.titleLabel];

        self.doneButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.doneButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
        self.doneButton.layer.cornerRadius = 15.0;
        self.doneButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        [self.doneButton setTitle:@"完成" forState:UIControlStateNormal];
        [self.doneButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [self.doneButton addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:self.doneButton];

        self.searchField = [[UITextField alloc] initWithFrame:CGRectZero];
        self.searchField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
        self.searchField.layer.cornerRadius = 12.0;
        self.searchField.textColor = [UIColor whiteColor];
        self.searchField.tintColor = [UIColor whiteColor];
        self.searchField.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        self.searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索 App" attributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.55] }];
        self.searchField.returnKeyType = UIReturnKeySearch;
        self.searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
        self.searchField.delegate = self;
        UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 14.0, 38.0)];
        self.searchField.leftView = pad;
        self.searchField.leftViewMode = UITextFieldViewModeAlways;
        [self.searchField addTarget:self action:@selector(searchChanged:) forControlEvents:UIControlEventEditingChanged];
        [self addSubview:self.searchField];

        self.scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
        self.scroll.alwaysBounceVertical = YES;
        self.scroll.showsVerticalScrollIndicator = YES;
        self.scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        [self addSubview:self.scroll];
        self.content = [[UIView alloc] initWithFrame:CGRectZero];
        [self.scroll addSubview:self.content];

        self.resultsScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
        self.resultsScroll.alwaysBounceVertical = YES;
        self.resultsScroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        self.resultsScroll.hidden = YES;
        [self addSubview:self.resultsScroll];

        self.detailView = [[UIView alloc] initWithFrame:CGRectZero];
        self.detailView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.95];
        self.detailView.hidden = YES;
        [self addSubview:self.detailView];
        self.backButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.backButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
        self.backButton.layer.cornerRadius = 17.0;
        self.backButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        [self.backButton setTitle:@"‹ 返回" forState:UIControlStateNormal];
        [self.backButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [self.backButton addTarget:self action:@selector(backFromDetail) forControlEvents:UIControlEventTouchUpInside];
        [self.detailView addSubview:self.backButton];
        self.detailTitleLabel = dpLabel([UIFont systemFontOfSize:24.0 weight:UIFontWeightBold], [UIColor whiteColor]);
        [self.detailView addSubview:self.detailTitleLabel];
        self.detailScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
        self.detailScroll.alwaysBounceVertical = YES;
        self.detailScroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        [self.detailView addSubview:self.detailScroll];

        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeRightClose)];
        sw.direction = UISwipeGestureRecognizerDirectionRight;
        sw.cancelsTouchesInView = NO;
        [self addGestureRecognizer:sw];
        [self loadAppsIfNeeded];
    }
    return self;
}

- (void)loadAppsIfNeeded {
    if (self.built) return;
    self.built = YES;
    NSMutableArray *arr = [NSMutableArray array];
    __weak DPAppLibraryView *ws = self;
    dpEnumerateInstalledApps(^(NSString *bid, NSString *name, NSString *category) {
        DPAppLibraryView *ss = ws;
        if (!ss) return;
        UIImage *icon = ss.iconProvider ? ss.iconProvider(bid) : nil;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        d[@"id"] = bid;
        d[@"name"] = name;
        d[@"cat"] = category ?: @"其他";
        if (icon) d[@"icon"] = icon;
        [arr addObject:d];
    });
    [arr sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    self.entries = arr;
}

- (NSArray *)groupedCategories {
    NSMutableDictionary *by = [NSMutableDictionary dictionary];
    for (NSDictionary *e in self.entries) {
        NSString *c = e[@"cat"] ?: @"其他";
        NSMutableArray *a = by[c];
        if (!a) {
            a = [NSMutableArray array];
            by[c] = a;
        }
        [a addObject:e];
    }
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    for (NSString *c in dpCategoryOrder()) {
        NSArray *a = by[c];
        if (a.count == 0) continue;
        [out addObject:@{ @"cat": c, @"apps": a }];
        [used addObject:c];
    }
    for (NSString *c in by) {
        if ([used containsObject:c]) continue;
        [out addObject:@{ @"cat": c, @"apps": by[c] }];
    }
    return out;
}

- (void)layoutCards {
    CGFloat W = self.bounds.size.width;
    CGFloat margin = 14.0, gap = 12.0;
    CGFloat colW = floor((W - margin * 2.0 - gap) / 2.0);
    CGFloat cardH = 158.0;
    CGFloat colY[2] = { 0.0, 0.0 };
    for (DPAppLibCard *card in self.cards) {
        NSInteger col = (colY[0] <= colY[1]) ? 0 : 1;
        card.frame = CGRectMake(margin + col * (colW + gap), colY[col], colW, cardH);
        NSArray *apps = objc_getAssociatedObject(card, "dpApps") ?: @[];
        NSMutableArray *icons = [NSMutableArray array];
        for (NSDictionary *e in apps) {
            id ic = e[@"icon"];
            [icons addObject:(ic ? ic : [NSNull null])];
        }
        [card configureWithCategory:card.category apps:apps icons:icons];
        colY[col] += cardH + gap;
    }
    CGFloat maxY = MAX(colY[0], colY[1]);
    self.content.frame = CGRectMake(0.0, 0.0, W, maxY + 24.0);
    self.scroll.contentSize = CGSizeMake(W, maxY + 24.0);
}

- (void)rebuildCards {
    for (UIView *v in self.cards) [v removeFromSuperview];
    self.cards = [NSMutableArray array];
    for (NSDictionary *g in [self groupedCategories]) {
        DPAppLibCard *card = [[DPAppLibCard alloc] initWithFrame:CGRectZero];
        card.category = g[@"cat"];
        objc_setAssociatedObject(card, "dpApps", g[@"apps"], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [card addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.content addSubview:card];
        [self.cards addObject:card];
    }
    [self layoutCards];
}

- (void)layoutDetail {
    if (self.detailView.hidden) return;
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    self.detailView.frame = self.bounds;
    self.backButton.frame = CGRectMake(14.0, 20.0, 78.0, 34.0);
    self.detailTitleLabel.frame = CGRectMake(102.0, 20.0, W - 116.0, 34.0);
    self.detailScroll.frame = CGRectMake(0.0, 62.0, W, H - 62.0);
}

- (void)layoutForCurrentSize {
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    self.blur.frame = self.bounds;
    self.dim.frame = self.bounds;
    BOOL land = (W > H);
    CGFloat topPad = land ? 10.0 : 22.0;
    self.titleLabel.frame = CGRectMake(20.0, topPad, W - 120.0, 38.0);
    self.doneButton.frame = CGRectMake(W - 20.0 - 58.0, topPad + 5.0, 58.0, 30.0);
    self.searchField.frame = CGRectMake(16.0, topPad + 46.0, W - 32.0, 38.0);
    CGFloat listTop = topPad + 46.0 + 38.0 + 8.0;
    self.scroll.frame = CGRectMake(0.0, listTop, W, H - listTop);
    self.resultsScroll.frame = self.scroll.frame;
    [self layoutCards];
    [self layoutDetail];
}

- (void)relayout {
    [self layoutForCurrentSize];
    if (!self.detailView.hidden && self.detailApps) [self buildGridInScroll:self.detailScroll apps:self.detailApps];
}

- (void)showAnimated {
    [self loadAppsIfNeeded];
    self.hidden = NO;
    self.searchField.text = @"";
    self.resultsScroll.hidden = YES;
    self.detailView.hidden = YES;
    self.scroll.hidden = NO;
    [self layoutForCurrentSize];
    [self rebuildCards];
    self.scroll.contentOffset = CGPointMake(0.0, 0.0);
    self.alpha = 0.0;
    self.transform = CGAffineTransformScale(self.baseTransform, 1.06, 1.06);
    self.blur.alpha = 0.0;
    self.dim.alpha = 0.0;
    [UIView animateWithDuration:0.30 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.alpha = 1.0;
        self.blur.alpha = 0.92;
        self.dim.alpha = 1.0;
        self.transform = self.baseTransform;
    } completion:nil];
    NSInteger idx = 0;
    for (DPAppLibCard *card in self.cards) {
        card.alpha = 0.0;
        card.transform = CGAffineTransformMakeScale(0.86, 0.86);
        [UIView animateWithDuration:0.46 delay:0.03 + idx * 0.025 usingSpringWithDamping:0.72 initialSpringVelocity:0.6 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
            card.alpha = 1.0;
            card.transform = CGAffineTransformIdentity;
        } completion:nil];
        idx++;
    }
}

- (void)dismissAnimated {
    if (self.hidden) return;
    [self endEditing:YES];
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.alpha = 0.0;
        self.transform = CGAffineTransformScale(self.baseTransform, 1.05, 1.05);
    } completion:^(BOOL finished) {
        self.hidden = YES;
        self.alpha = 1.0;
        self.transform = self.baseTransform;
        self.detailView.hidden = YES;
        self.resultsScroll.hidden = YES;
        self.scroll.hidden = NO;
    }];
}

- (void)doneTapped {
    [self dismissAnimated];
}

- (void)swipeRightClose {
    if (!self.detailView.hidden) {
        [self backFromDetail];
    } else {
        [self dismissAnimated];
    }
}

- (void)cardTapped:(DPAppLibCard *)card {
    if (card.category.length == 0) return;
    self.detailCategory = card.category;
    NSArray *apps = objc_getAssociatedObject(card, "dpApps") ?: @[];
    self.detailApps = apps;
    self.detailTitleLabel.text = card.category;
    self.detailView.hidden = NO;
    [self layoutDetail];
    [self buildGridInScroll:self.detailScroll apps:apps];
    self.detailScroll.contentOffset = CGPointZero;
    self.detailView.alpha = 0.0;
    self.detailView.transform = CGAffineTransformMakeTranslation(self.bounds.size.width * 0.25, 0.0);
    [UIView animateWithDuration:0.30 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.5 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.detailView.alpha = 1.0;
        self.detailView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)backFromDetail {
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.detailView.alpha = 0.0;
        self.detailView.transform = CGAffineTransformMakeTranslation(self.bounds.size.width * 0.22, 0.0);
    } completion:^(BOOL finished) {
        self.detailView.hidden = YES;
        self.detailView.transform = CGAffineTransformIdentity;
        self.detailView.alpha = 1.0;
    }];
}

- (void)searchChanged:(UITextField *)tf {
    NSString *q = [tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (q.length == 0) {
        self.resultsScroll.hidden = YES;
        self.scroll.hidden = NO;
        return;
    }
    NSMutableArray *hits = [NSMutableArray array];
    for (NSDictionary *e in self.entries) {
        NSString *nm = [e[@"name"] lowercaseString] ?: @"";
        NSString *bid = [e[@"id"] lowercaseString] ?: @"";
        if ([nm rangeOfString:q].location != NSNotFound || [bid rangeOfString:q].location != NSNotFound) {
            [hits addObject:e];
        }
    }
    self.scroll.hidden = YES;
    self.resultsScroll.hidden = NO;
    [self buildGridInScroll:self.resultsScroll apps:hits];
    self.resultsScroll.contentOffset = CGPointZero;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)buildGridInScroll:(UIScrollView *)sv apps:(NSArray *)apps {
    for (UIView *v in sv.subviews) [v removeFromSuperview];
    CGFloat W = sv.bounds.size.width;
    if (apps.count == 0) {
        UILabel *empty = dpLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:0.7 alpha:1.0]);
        empty.textAlignment = NSTextAlignmentCenter;
        empty.text = @"没有找到 App";
        empty.frame = CGRectMake(0.0, 70.0, W, 24.0);
        [sv addSubview:empty];
        sv.contentSize = CGSizeMake(W, sv.bounds.size.height + 1.0);
        return;
    }
    NSInteger cols = (W > 520.0) ? 7 : ((W > 400.0) ? 5 : 4);
    CGFloat margin = 14.0, gap = 10.0;
    CGFloat cellW = floor((W - margin * 2.0 - gap * (cols - 1)) / cols);
    CGFloat side = MIN(60.0, cellW - 6.0);
    CGFloat cellH = side + 24.0;
    for (NSUInteger i = 0; i < apps.count; i++) {
        NSDictionary *e = apps[i];
        NSInteger col = (NSInteger)(i % (NSUInteger)cols);
        NSInteger row = (NSInteger)(i / (NSUInteger)cols);
        CGFloat y = 10.0 + row * (cellH + 10.0);
        DPAppLibIconControl *ctl = [[DPAppLibIconControl alloc] initWithFrame:CGRectMake(margin + col * (cellW + gap), y, cellW, cellH)];
        ctl.bid = e[@"id"];
        [ctl configureWithName:e[@"name"] image:e[@"icon"] side:side];
        objc_setAssociatedObject(ctl, "dpEntry", e, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [ctl addTarget:self action:@selector(iconTapped:) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:ctl];
    }
    NSInteger rows = (NSInteger)((apps.count + (NSUInteger)cols - 1) / (NSUInteger)cols);
    CGFloat cy = 10.0 + rows * (cellH + 10.0) + 20.0;
    sv.contentSize = CGSizeMake(W, MAX(cy, sv.bounds.size.height + 1.0));
}

- (void)iconTapped:(DPAppLibIconControl *)ctl {
    NSDictionary *e = objc_getAssociatedObject(ctl, "dpEntry");
    if (!e) return;
    NSString *bid = e[@"id"];
    if (bid.length == 0) return;
    CGRect iconRect = ctl.iconView ? [ctl.iconView convertRect:ctl.iconView.bounds toView:self] : [ctl convertRect:ctl.bounds toView:self];
    UIImageView *zoom = [[UIImageView alloc] initWithFrame:iconRect];
    zoom.image = ctl.iconView.image;
    zoom.backgroundColor = ctl.iconView.backgroundColor;
    zoom.contentMode = UIViewContentModeScaleAspectFill;
    zoom.layer.cornerRadius = ctl.iconView.layer.cornerRadius;
    zoom.layer.masksToBounds = YES;
    [self addSubview:zoom];
    if (ctl.iconView) ctl.iconView.hidden = YES;
    CGPoint center = CGPointMake(self.bounds.size.width / 2.0, self.bounds.size.height / 2.0);
    __weak DPAppLibraryView *ws = self;
    [UIView animateWithDuration:0.36 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionAllowUserInteraction animations:^{
        zoom.center = center;
        zoom.transform = CGAffineTransformMakeScale(7.5, 7.5);
        zoom.alpha = 0.0;
        self.alpha = 0.0;
    } completion:^(BOOL finished) {
        [zoom removeFromSuperview];
        DPAppLibraryView *ss = ws;
        if (!ss) return;
        ss.hidden = YES;
        ss.alpha = 1.0;
        ss.transform = ss.baseTransform;
        ss.detailView.hidden = YES;
        ss.resultsScroll.hidden = YES;
        ss.scroll.hidden = NO;
        if (ctl.iconView) ctl.iconView.hidden = NO;
        if (ss.onLaunch) ss.onLaunch(bid);
    }];
}
@end
