// Keeps a Mac mini framebuffer alive with no HDMI cable.
// Uses the private CGVirtualDisplay API. Stays running until killed.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width
                       height:(NSUInteger)height
                  refreshRate:(CGFloat)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic, strong) NSArray *modes;
@property(nonatomic, assign) uint32_t hiDPI;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) NSString *name;
@property(nonatomic, assign) uint32_t maxPixelsWide;
@property(nonatomic, assign) uint32_t maxPixelsHigh;
@property(nonatomic, assign) CGSize sizeInMillimeters;
@property(nonatomic, assign) uint32_t productID;
@property(nonatomic, assign) uint32_t vendorID;
@property(nonatomic, assign) uint32_t serialNum;
@property(nonatomic, assign) CGPoint redPrimary;
@property(nonatomic, assign) CGPoint greenPrimary;
@property(nonatomic, assign) CGPoint bluePrimary;
@property(nonatomic, assign) CGPoint whitePoint;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end

@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
@end

static CGVirtualDisplay *gDisplay = nil;

static BOOL start_display(uint32_t width, uint32_t height, uint32_t hiDPI) {
    Class descCls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class dispCls = NSClassFromString(@"CGVirtualDisplay");
    Class modeCls = NSClassFromString(@"CGVirtualDisplayMode");
    Class setCls = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!descCls || !dispCls || !modeCls || !setCls) {
        fprintf(stderr, "NOAPI\n");
        return NO;
    }

    CGVirtualDisplayDescriptor *descriptor = [[descCls alloc] init];
    [descriptor setDispatchQueue:dispatch_get_main_queue()];
    descriptor.name = @"Mac mini Headless";
    descriptor.maxPixelsWide = width;
    descriptor.maxPixelsHigh = height;
    descriptor.sizeInMillimeters = CGSizeMake((double)width / 110.0 * 25.4,
                                              (double)height / 110.0 * 25.4);
    descriptor.productID = 0x4D4D;
    descriptor.vendorID = 0xEEEE;
    descriptor.serialNum = 0x0001;
    descriptor.redPrimary = CGPointMake(0.6400, 0.3300);
    descriptor.greenPrimary = CGPointMake(0.3000, 0.6000);
    descriptor.bluePrimary = CGPointMake(0.1500, 0.0600);
    descriptor.whitePoint = CGPointMake(0.3127, 0.3290);

    CGVirtualDisplay *display = [[dispCls alloc] initWithDescriptor:descriptor];
    if (!display) {
        fprintf(stderr, "CREATE_FAIL\n");
        return NO;
    }

    NSUInteger modeW = hiDPI ? width / 2 : width;
    NSUInteger modeH = hiDPI ? height / 2 : height;
    CGVirtualDisplayMode *mode = [[modeCls alloc] initWithWidth:modeW
                                                         height:modeH
                                                    refreshRate:60];
    CGVirtualDisplaySettings *settings = [[setCls alloc] init];
    settings.modes = @[ mode ];
    settings.hiDPI = hiDPI;
    if (![display applySettings:settings]) {
        fprintf(stderr, "APPLY_FAIL\n");
        return NO;
    }
    gDisplay = display;
    printf("READY %u\n", display.displayID);
    fflush(stdout);
    return YES;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        uint32_t width = 1920;
        uint32_t height = 1080;
        uint32_t hiDPI = 0;
        if (argc >= 3) {
            width = (uint32_t)atoi(argv[1]);
            height = (uint32_t)atoi(argv[2]);
        }
        if (argc >= 4) {
            hiDPI = (uint32_t)atoi(argv[3]);
        }
        if (!start_display(width, height, hiDPI) && hiDPI == 0) {
            if (!start_display(width, height, 1)) {
                return 1;
            }
        } else if (!gDisplay) {
            return 1;
        }
        CFRunLoopRun();
    }
    return 0;
}
