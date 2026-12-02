#import <Cocoa/Cocoa.h>
#import <QuartzCore/CALayer.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <dlfcn.h>
#import <math.h>
#import <stdint.h>

@protocol KeyboardBacklight
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (BOOL)isKeyboardBuiltIn:(uint64_t)keyboard;
- (float)brightnessForKeyboard:(uint64_t)keyboard;
- (BOOL)setBrightness:(float)brightness forKeyboard:(uint64_t)keyboard;
@end

static CFMachPortRef eventTap;
static id<KeyboardBacklight> backlight;
static NSNumber *keyboardID;

@interface KeyboardBacklightIcon : NSView
@property (nonatomic) CGFloat intensity;
@end

@implementation KeyboardBacklightIcon
- (void)drawRect:(NSRect)dirtyRect {
    NSColor *ink = NSColor.labelColor;
    [ink setStroke];
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(7, 5, 66, 35)
                                                           xRadius:7 yRadius:7];
    outline.lineWidth = 2;
    [outline stroke];

    // Keycaps and the rays above them brighten with the actual backlight setting.
    [[ink colorWithAlphaComponent:0.24 + 0.76 * self.intensity] setFill];
    for (NSInteger row = 0; row < 2; row++) {
        for (NSInteger column = 0; column < 7; column++) {
            NSRect key = NSMakeRect(14 + 8 * column, 22 + 8 * row, 4, 4);
            [[NSBezierPath bezierPathWithRoundedRect:key xRadius:1 yRadius:1] fill];
        }
    }
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(25, 13, 30, 4)
                                    xRadius:1 yRadius:1] fill];

    [[ink colorWithAlphaComponent:self.intensity] setStroke];
    NSBezierPath *rays = [NSBezierPath bezierPath];
    rays.lineWidth = 2;
    rays.lineCapStyle = NSLineCapStyleRound;
    [rays moveToPoint:NSMakePoint(40, 46)];
    [rays lineToPoint:NSMakePoint(40, 54)];
    [rays moveToPoint:NSMakePoint(31, 45)];
    [rays lineToPoint:NSMakePoint(27, 51)];
    [rays moveToPoint:NSMakePoint(49, 45)];
    [rays lineToPoint:NSMakePoint(53, 51)];
    [rays stroke];
}
@end

// Runs on the main thread along with the backlight adjustment.
static void showBrightness(float brightness) {
    static NSPanel *panel;
    static KeyboardBacklightIcon *icon;
    static NSMutableArray<NSView *> *segments;
    static NSTimer *hideTimer;
    static NSUInteger updateCount;

    NSScreen *screen = NSScreen.mainScreen;
    if (!screen) return;

    const CGFloat width = 164;
    const CGFloat height = 116;
    const NSInteger segmentCount = 16;
    if (!panel) {
        NSRect bounds = NSMakeRect(0, 0, width, height);
        panel = [[NSPanel alloc] initWithContentRect:bounds
                                           styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                             backing:NSBackingStoreBuffered defer:NO];
        panel.level = NSStatusWindowLevel;
        panel.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                   NSWindowCollectionBehaviorFullScreenAuxiliary |
                                   NSWindowCollectionBehaviorIgnoresCycle;
        panel.hidesOnDeactivate = NO;
        panel.ignoresMouseEvents = YES;
        panel.opaque = NO;
        panel.backgroundColor = NSColor.clearColor;
        panel.hasShadow = YES;

        NSVisualEffectView *background = [[NSVisualEffectView alloc] initWithFrame:bounds];
        background.material = NSVisualEffectMaterialHUDWindow;
        background.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        background.state = NSVisualEffectStateActive;
        background.wantsLayer = YES;
        background.layer.cornerRadius = 20;
        background.layer.masksToBounds = YES;
        panel.contentView = background;

        icon = [[KeyboardBacklightIcon alloc] initWithFrame:NSMakeRect(42, 38, 80, 60)];
        [background addSubview:icon];

        segments = [NSMutableArray arrayWithCapacity:segmentCount];
        for (NSInteger index = 0; index < segmentCount; index++) {
            NSView *segment = [[NSView alloc] initWithFrame:NSMakeRect(19 + index * 8, 21, 6, 7)];
            segment.wantsLayer = YES;
            segment.layer.cornerRadius = 1.5;
            [background addSubview:segment];
            [segments addObject:segment];
        }
    }

    icon.intensity = brightness;
    icon.needsDisplay = YES;
    NSInteger filled = lround(segmentCount * brightness);
    NSColor *onColor = NSColor.labelColor;
    NSColor *offColor = NSColor.quaternaryLabelColor;
    for (NSInteger index = 0; index < segmentCount; index++) {
        segments[index].layer.backgroundColor = (index < filled ? onColor : offColor).CGColor;
    }
    [panel.contentView setAccessibilityLabel:
        [NSString stringWithFormat:@"Keyboard brightness %ld percent", lround(100 * brightness)]];
    NSRect area = screen.visibleFrame;
    NSPoint origin = NSMakePoint(round(NSMidX(area) - width / 2), NSMinY(area) + 64);
    if (!NSEqualPoints(panel.frame.origin, origin)) [panel setFrameOrigin:origin];

    NSUInteger currentUpdate = ++updateCount;
    [hideTimer invalidate];
    if (panel.alphaValue < 1) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *animation) {
            animation.duration = 0;
            panel.animator.alphaValue = 1;
        } completionHandler:nil];
    }
    if (!panel.visible) [panel orderFrontRegardless];

    hideTimer = [NSTimer timerWithTimeInterval:0.9 repeats:NO block:^(NSTimer *timer) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *animation) {
            animation.duration = 0.18;
            panel.animator.alphaValue = 0;
        } completionHandler:^{
            if (currentUpdate == updateCount) [panel orderOut:nil];
        }];
    }];
    [NSRunLoop.mainRunLoop addTimer:hideTimer forMode:NSRunLoopCommonModes];
}

static CGEventRef handleMediaKey(CGEventTapProxy proxy, CGEventType type,
                                 CGEventRef event, void *context) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        CGEventTapEnable(eventTap, true);
        return event;
    }
    if (type != (CGEventType)NSEventTypeSystemDefined) return event;

    @autoreleasepool {
        NSEvent *mediaKey = [NSEvent eventWithCGEvent:event];
        if (!mediaKey || mediaKey.subtype != 8) return event; // Auxiliary control button.
        uint32_t data = (uint32_t)mediaKey.data1;
        unsigned key = data >> 16;
        if (key != NX_KEYTYPE_BRIGHTNESS_UP && key != NX_KEYTYPE_BRIGHTNESS_DOWN) return event;

        unsigned state = (data >> 8) & 0xff;
        const CGEventFlags shortcutModifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl |
                                               kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate;
        BOOL shifted = (CGEventGetFlags(event) & shortcutModifiers) == kCGEventFlagMaskShift;
        static BOOL consumed[2];
        unsigned index = key == NX_KEYTYPE_BRIGHTNESS_UP ? 1 : 0;
        if (state == 0x0b) { // Key up may arrive after Shift was released.
            BOOL swallow = consumed[index];
            consumed[index] = NO;
            return swallow ? NULL : event;
        }
        if (state != 0x0a) return event;
        if (!(data & 1)) consumed[index] = shifted;
        if (!consumed[index]) return event;
        if (shifted) {
            float increment = index ? 1.0f / 16.0f : -1.0f / 16.0f;
            dispatch_async(dispatch_get_main_queue(), ^{
                uint64_t keyboard = keyboardID.unsignedLongLongValue;
                static float lastBrightness;
                static NSTimeInterval lastAdjustment;
                NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
                float current = lastAdjustment > 0 && now - lastAdjustment < 0.35
                    ? lastBrightness : [backlight brightnessForKeyboard:keyboard];
                if (isfinite(current)) {
                    float next = fminf(1.0f, fmaxf(0.0f, current + increment));
                    if (next == current || [backlight setBrightness:next forKeyboard:keyboard]) {
                        lastBrightness = next;
                        lastAdjustment = now;
                        showBrightness(next);
                    } else {
                        lastAdjustment = 0;
                    }
                }
            });
        }
        return NULL;
    }
}

@interface KeyboardLight : NSObject <NSApplicationDelegate>
@property (strong) NSStatusItem *statusItem;
@property (strong) NSMenuItem *statusLine;
@property (strong) NSMenuItem *retryItem;
@end

@implementation KeyboardLight
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSImage *icon = [NSImage imageWithSystemSymbolName:@"keyboard" accessibilityDescription:@"Keyboard Light"];
    self.statusItem.button.image = icon;
    self.statusItem.button.toolTip = @"Keyboard Light";

    NSMenu *menu = [[NSMenu alloc] init];
    self.statusLine = [menu addItemWithTitle:@"Shift + brightness keys"
                                     action:NULL keyEquivalent:@""];
    self.retryItem = [menu addItemWithTitle:@"Enable shortcuts" action:@selector(enable)
                             keyEquivalent:@""];
    self.retryItem.target = self;
    NSMenuItem *quit = [menu addItemWithTitle:@"Quit Keyboard Light"
                                       action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target = NSApp;
    self.statusItem.menu = menu;
    [self enable];
}

- (void)enable {
    if (eventTap) return;
    if (!backlight) {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
               RTLD_LAZY | RTLD_LOCAL);
        id client = [[NSClassFromString(@"KeyboardBrightnessClient") alloc] init];
        if ([client respondsToSelector:@selector(copyKeyboardBacklightIDs)] &&
            [client respondsToSelector:@selector(isKeyboardBuiltIn:)] &&
            [client respondsToSelector:@selector(brightnessForKeyboard:)] &&
            [client respondsToSelector:@selector(setBrightness:forKeyboard:)]) {
            for (NSNumber *candidate in [client copyKeyboardBacklightIDs]) {
                if ([client isKeyboardBuiltIn:candidate.unsignedLongLongValue]) {
                    keyboardID = candidate;
                    backlight = client;
                    break;
                }
            }
        }
    }
    if (!backlight) {
        self.statusLine.title = @"Built-in keyboard backlight unavailable";
        self.retryItem.title = @"Retry";
        return;
    }

    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    if (AXIsProcessTrusted() || AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options)) {
        eventTap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                                    CGEventMaskBit(NSEventTypeSystemDefined), handleMediaKey, NULL);
    }
    if (!eventTap) {
        self.statusLine.title = @"Allow Accessibility access, then retry";
        self.retryItem.title = @"Retry";
        return;
    }

    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CFRelease(source);
    CGEventTapEnable(eventTap, true);
    self.statusLine.title = @"Shift + brightness keys";
    self.retryItem.hidden = YES;
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        KeyboardLight *delegate = [[KeyboardLight alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
