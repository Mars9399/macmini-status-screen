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
    if (!descCls || !dispCls || !modeCls || !setCls) return NO;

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
    if (!display) return NO;

    NSUInteger modeW = hiDPI ? width / 2 : width;
    NSUInteger modeH = hiDPI ? height / 2 : height;
    CGVirtualDisplayMode *mode = [[modeCls alloc] initWithWidth:modeW
                                                         height:modeH
                                                    refreshRate:60];
    CGVirtualDisplaySettings *settings = [[setCls alloc] init];
    settings.modes = @[ mode ];
    settings.hiDPI = hiDPI;
    if (![display applySettings:settings]) return NO;
    gDisplay = display;
    return YES;
}

uint32_t MacStatusStartVirtualDisplay(void) {
    @autoreleasepool {
        if (gDisplay) return gDisplay.displayID;
        if (!start_display(1920, 1080, 0) && !start_display(1920, 1080, 1)) return 0;
        return gDisplay ? gDisplay.displayID : 0;
    }
}

void MacStatusStopVirtualDisplay(void) {
    @autoreleasepool {
        gDisplay = nil;
    }
}
