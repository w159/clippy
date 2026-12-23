// Gives a CI runner a 2x display, so window captures come out at Retina sharpness.
// Hosted macOS runners have one 1x display, and `screencapture` saves a window at the scale of its display.
//
// Creates a virtual display with CoreGraphics' private CGVirtualDisplay classes, switches it to a 2x mode,
// prints "ready <points> <pixels>" and stays alive: the display goes away when this process exits.
// Only the README picture job runs this. Nothing in Clippy uses it.
//
// Build: clang -fobjc-arc -framework AppKit -o retina-display retina-display.m
#import <AppKit/AppKit.h>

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

/// The 2x mode that shows kPointsWide x kPointsHigh points, or NULL. Prints every mode, for a failed run's log.
static CGDisplayModeRef copyRetinaMode(CGDirectDisplayID display) {
    NSDictionary *options = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES};
    NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(display, (__bridge CFDictionaryRef)options));
    CGDisplayModeRef found = NULL;
    for (id item in modes) {
        CGDisplayModeRef mode = (__bridge CGDisplayModeRef)item;
        size_t width = CGDisplayModeGetWidth(mode), height = CGDisplayModeGetHeight(mode);
        size_t pixels = CGDisplayModeGetPixelWidth(mode);
        printf("mode %zux%zu points, %zu pixels wide\n", width, height, pixels);
        if (!found && width == kPointsWide && height == kPointsHigh && pixels == 2 * width) found = CGDisplayModeRetain(mode);
    }
    return found;
}

int main(void) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);  // the log shows how far a run got
        [NSApplication sharedApplication];  // connects to the window server
        Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
        Class displayClass = NSClassFromString(@"CGVirtualDisplay");
        Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
        Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
        if (!descriptorClass || !displayClass || !settingsClass || !modeClass) {
            fprintf(stderr, "CGVirtualDisplay is not available on this macOS\n");
            return 1;
        }

        CGVirtualDisplayDescriptor *descriptor = [[descriptorClass alloc] init];
        descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        descriptor.name = @"README pictures";
        descriptor.maxPixelsWide = 4 * kPointsWide;
        descriptor.maxPixelsHigh = 4 * kPointsHigh;
        descriptor.sizeInMillimeters = CGSizeMake(332, 207);
        descriptor.vendorID = 0x5245;
        descriptor.productID = 0x4144;
        descriptor.serialNum = 1;

        CGVirtualDisplay *display = [[displayClass alloc] initWithDescriptor:descriptor];
        printf("created display %u\n", display.displayID);
        CGVirtualDisplaySettings *settings = [[settingsClass alloc] init];
        settings.hiDPI = 1;
        // Both sizes, because the headers do not say whether a mode's size counts points or pixels.
        settings.modes = @[
            [[modeClass alloc] initWithWidth:2 * kPointsWide height:2 * kPointsHigh refreshRate:60],
            [[modeClass alloc] initWithWidth:kPointsWide height:kPointsHigh refreshRate:60],
        ];
        if (!display || ![display applySettings:settings]) {
            fprintf(stderr, "macOS refused the virtual display\n");
            return 1;
        }

        printf("applied the display's modes\n");

        // The window server lists the new display and its modes a moment later.
        CGDisplayModeRef mode = NULL;
        for (int attempt = 0; attempt < 20 && !mode; attempt++) {
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
            mode = copyRetinaMode(display.displayID);
        }
        if (!mode) {
            fprintf(stderr, "the virtual display has no %zux%zu 2x mode\n", kPointsWide, kPointsHigh);
            return 1;
        }
        CGError error = CGDisplaySetDisplayMode(display.displayID, mode, NULL);
        if (error != kCGErrorSuccess) {
            fprintf(stderr, "switching to the 2x mode failed: %d\n", error);
            return 1;
        }
        printf("ready %zux%zu %zux%zu\n", CGDisplayModeGetWidth(mode), CGDisplayModeGetHeight(mode),
               CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode));
        CGDisplayModeRelease(mode);
        [NSRunLoop.mainRunLoop run];
    }
    return 0;
}
