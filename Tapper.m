#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

@interface UITouch (P)
- (void)setWindow:(UIWindow *)w;
- (void)setView:(UIView *)v;
- (void)setTapCount:(NSUInteger)c;
- (void)setPhase:(UITouchPhase)p;
- (void)setTimestamp:(NSTimeInterval)t;
- (void)_setLocationInWindow:(CGPoint)p resetPrevious:(BOOL)r;
- (void)_setIsFirstTouchForView:(BOOL)f;
- (void)_setHidEvent:(CFTypeRef)e;
@end
@interface UIEvent (P)
- (void)_clearTouches;
- (void)_addTouch:(UITouch *)t forDelayedDelivery:(BOOL)d;
- (void)_setHIDEvent:(CFTypeRef)e;
@end
@interface UIApplication (P)
- (UIEvent *)_touchesEvent;
@end

typedef CFTypeRef (*HandFn)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t,
    double, double, double, double, double, Boolean, Boolean, uint32_t);
typedef CFTypeRef (*FingerFn)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
    double, double, double, double, double, double, double, double, double, double, Boolean, Boolean, uint32_t);
typedef void (*SetIntFn)(CFTypeRef, uint32_t, long);
typedef void (*AppendFn)(CFTypeRef, CFTypeRef, uint32_t);
static HandFn mkHand; static FingerFn mkFinger; static SetIntFn setInt; static AppendFn append;

static CFTypeRef MakeHID(CGPoint p, BOOL down) {
    uint64_t now = mach_absolute_time();
    CFTypeRef hand = mkHand(kCFAllocatorDefault, now, 3, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, down, 0);
    setInt(hand, 0xB0019, 1);
    CFTypeRef f = mkFinger(kCFAllocatorDefault, now, 1, 2, 3, p.x, p.y, 0, 0, 0, 5, 5, 1, 1, 1, down, down, 0);
    setInt(f, 0xB0019, 1);
    append(hand, f, 0);
    CFRelease(f);
    return hand;
}

static UIWindow *overlay;

static UIWindow *TargetWindow(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in [((UIWindowScene *)s).windows reverseObjectEnumerator])
            if (w != overlay && !w.hidden && w.windowLevel == UIWindowLevelNormal) return w;
    }
    return nil;
}

static void Send(UITouch *t, CGPoint p, UITouchPhase phase) {
    [t setPhase:phase];
    [t setTimestamp:NSProcessInfo.processInfo.systemUptime];
    CFTypeRef hid = MakeHID(p, phase == UITouchPhaseBegan);
    if ([t respondsToSelector:@selector(_setHidEvent:)]) [t _setHidEvent:hid];
    UIEvent *e = [UIApplication.sharedApplication _touchesEvent];
    [e _clearTouches];
    [e _setHIDEvent:hid];
    [e _addTouch:t forDelayedDelivery:NO];
    [UIApplication.sharedApplication sendEvent:e];
    CFRelease(hid);
}

@interface PassWindow : UIWindow @end
@implementation PassWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    return (v == self || v == self.rootViewController.view) ? nil : v;
}
@end

@interface Tapper : NSObject @end
@implementation Tapper {
    UIButton *_btn; UIView *_marker; UISlider *_slider; UILabel *_label;
    dispatch_source_t _timer; UITouch *_open; CGPoint _point;
}

+ (instancetype)shared {
    static Tapper *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [Tapper new]; });
    return s;
}

- (void)setup {
    UIWindow *target = TargetWindow();
    if (!target) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self setup]; });
        return;
    }
    overlay = [[PassWindow alloc] initWithWindowScene:target.windowScene];
    overlay.windowLevel = UIWindowLevelAlert + 1;
    overlay.rootViewController = [UIViewController new];
    UIView *root = overlay.rootViewController.view;

    _btn = [UIButton buttonWithType:UIButtonTypeSystem];
    _btn.frame = CGRectMake(20, 80, 60, 44);
    _btn.backgroundColor = UIColor.systemBackgroundColor;
    _btn.layer.cornerRadius = 10;
    [_btn setTitle:@"▶" forState:UIControlStateNormal];
    [_btn addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];

    _slider = [[UISlider alloc] initWithFrame:CGRectMake(90, 80, 180, 44)];
    _slider.minimumValue = 60; _slider.maximumValue = 10000; _slider.value = 600;
    [_slider addTarget:self action:@selector(rateChanged) forControlEvents:UIControlEventValueChanged];

    _label = [[UILabel alloc] initWithFrame:CGRectMake(90, 122, 180, 22)];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.backgroundColor = UIColor.systemBackgroundColor;

    _marker = [[UIView alloc] initWithFrame:CGRectMake(150, 300, 40, 40)];
    _marker.layer.cornerRadius = 20;
    _marker.layer.borderWidth = 3;
    _marker.layer.borderColor = UIColor.redColor.CGColor;
    [_marker addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];

    for (UIView *v in @[_btn, _slider, _label, _marker]) [root addSubview:v];
    [self rateChanged];
    overlay.hidden = NO;
}

- (void)rateChanged {
    _label.text = [NSString stringWithFormat:@"%d / دقيقة", (int)_slider.value];
    if (_timer) { [self stop]; [self start]; }
}

- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:_marker.superview];
    _marker.center = CGPointMake(_marker.center.x + d.x, _marker.center.y + d.y);
    [g setTranslation:CGPointZero inView:_marker.superview];
}

- (void)toggle { _timer ? [self stop] : [self start]; }

- (void)start {
    _point = _marker.center;
    uint64_t half = (uint64_t)(30.0 / _slider.value * NSEC_PER_SEC);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_main_queue());
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, half), half, 0);
    __weak Tapper *me = self;
    dispatch_source_set_event_handler(_timer, ^{ [me step]; });
    dispatch_resume(_timer);
    [_btn setTitle:@"■" forState:UIControlStateNormal];
}

- (void)step {
    if (_open) { [self finish]; return; }
    UIWindow *w = TargetWindow();
    CGPoint p = [w convertPoint:_point fromWindow:overlay];
    UIView *v = [w hitTest:p withEvent:nil];
    if (!v) return;
    _open = [UITouch new];
    [_open setWindow:w];
    [_open setView:v];
    [_open setTapCount:1];
    [_open _setLocationInWindow:p resetPrevious:YES];
    if ([_open respondsToSelector:@selector(_setIsFirstTouchForView:)]) [_open _setIsFirstTouchForView:YES];
    Send(_open, _point, UITouchPhaseBegan);
}

- (void)finish {
    if (!_open) return;
    Send(_open, _point, UITouchPhaseEnded);
    _open = nil;
}

- (void)stop {
    if (_timer) dispatch_source_cancel(_timer);
    _timer = nil;
    [self finish];
    [_btn setTitle:@"▶" forState:UIControlStateNormal];
}
@end

__attribute__((constructor)) static void Load(void) {
    void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
    if (!io) return;
    mkHand = (HandFn)dlsym(io, "IOHIDEventCreateDigitizerEvent");
    mkFinger = (FingerFn)dlsym(io, "IOHIDEventCreateDigitizerFingerEventWithQuality");
    setInt = (SetIntFn)dlsym(io, "IOHIDEventSetIntegerValue");
    append = (AppendFn)dlsym(io, "IOHIDEventAppendEvent");
    if (!mkHand || !mkFinger || !setInt || !append) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [[Tapper shared] setup];
    });
}
