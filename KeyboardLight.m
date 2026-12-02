#import <Cocoa/Cocoa.h>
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
                float current = [backlight brightnessForKeyboard:keyboard];
                if (isfinite(current)) {
                    float next = fminf(1.0f, fmaxf(0.0f, current + increment));
                    [backlight setBrightness:next forKeyboard:keyboard];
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
