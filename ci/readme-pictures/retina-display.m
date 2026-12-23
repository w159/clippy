// Gives a CI runner a 2x display, so window captures come out at Retina sharpness.
// Hosted macOS runners have one 1x display, and `screencapture` saves a window at the scale of its display.
//
//   retina-display create        adds a virtual display with CoreGraphics' private CGVirtualDisplay classes, prints
//                                "display <id>" and stays alive: the display goes away when this process exits
//   retina-display switch <id>   puts that display in its 1440x900 point, 2x mode for the login session
//
// Two processes, because the one that creates a display cannot read its modes.
// Only the README picture job runs this. Nothing in Clippy uses it.
//
// Build: clang -fobjc-arc -framework Foundation -framework CoreGraphics -o retina-display retina-display.m
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic, strong) NSArray *modes;
@property(nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int vendorID;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int serialNum;
@end

@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static const size_t kPointsWide = 1440, kPointsHigh = 900;

static int fail(const char *message) {
    fprintf(stderr, "%s\n", message);
    return 1;
}

static int createDisplay(void) {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descriptorClass || !displayClass || !settingsClass || !modeClass) {
        return fail("CGVirtualDisplay is not available on this macOS");
    }

    CGVirtualDisplayDescriptor *descriptor = [[descriptorClass alloc] init];
    descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    descriptor.name = @"README pictures";
    descriptor.maxPixelsWide = 2 * kPointsWide;
    descriptor.maxPixelsHigh = 2 * kPointsHigh;
    descriptor.sizeInMillimeters = CGSizeMake(332, 207);
    descriptor.vendorID = 0x5245;
    descriptor.productID = 0x4144;
    descriptor.serialNum = 1;

    static CGVirtualDisplay *display;  // static: the display lasts as long as this object
    display = [[displayClass alloc] initWithDescriptor:descriptor];
    CGVirtualDisplaySettings *settings = [[settingsClass alloc] init];
    settings.hiDPI = 1;  // offers each size at 2x too
    settings.modes = @[
        [[modeClass alloc] initWithWidth:2 * kPointsWide height:2 * kPointsHigh refreshRate:60],
        [[modeClass alloc] initWithWidth:kPointsWide height:kPointsHigh refreshRate:60],
    ];
    if (!display || ![display applySettings:settings]) return fail("macOS refused the virtual display");
    printf("display %u\n", display.displayID);
    fflush(stdout);
    dispatch_main();
}

static int switchToRetina(CGDirectDisplayID display) {
    NSDictionary *options = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES};
    NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(display, (__bridge CFDictionaryRef)options));
    for (id item in modes) {
        CGDisplayModeRef mode = (__bridge CGDisplayModeRef)item;
        size_t width = CGDisplayModeGetWidth(mode), height = CGDisplayModeGetHeight(mode);
        size_t pixels = CGDisplayModeGetPixelWidth(mode);
        printf("mode %zux%zu points, %zu pixels wide\n", width, height, pixels);
        if (width != kPointsWide || height != kPointsHigh || pixels != 2 * width) continue;
        CGDisplayConfigRef configuration;
        if (CGBeginDisplayConfiguration(&configuration) != kCGErrorSuccess) return fail("cannot configure displays");
        if (CGConfigureDisplayWithDisplayMode(configuration, display, mode, NULL) != kCGErrorSuccess ||
            CGCompleteDisplayConfiguration(configuration, kCGConfigureForSession) != kCGErrorSuccess) {
            return fail("switching to the 2x mode failed");
        }
        printf("display %u is at 2x\n", display);
        return 0;
    }
    return fail("the display has no 1440x900 2x mode");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "create") == 0) return createDisplay();
        if (argc == 3 && strcmp(argv[1], "switch") == 0) return switchToRetina((CGDirectDisplayID)strtoul(argv[2], NULL, 10));
        return fail("usage: retina-display create | switch <display id>");
    }
}
