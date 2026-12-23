// tbfloor_intel.m
// Intel (T2) version of tbfloor: keeps the Touch Bar brightness at or above a
// chosen level. Same commands as tbfloor.m.
//
// On T2 Macs the DisplayBrightness calls used by tbfloor.m return nothing. The
// Touch Bar backlight is a USB HID device ("Touch Bar Backlight", 05ac:8102) that
// can be opened with the public IOHIDManager API, without root:
//   page 0xff70, usage 0x01  brightness (raw units, 100 to 14660)
//   page 0xff70, usage 0x02  sent with it; treated here as a fade time in ms
//   page 0xff12, usage 0x21  panel level: 1 = on, 3 = dimmed, 4 = off
// These usages are not documented by Apple. The panel levels match the ones
// described in Linux's hid-appletb-bl driver. The meaning of page 0xff70 is
// inferred from its units and range.
//
// Usage:
//   tbfloor status                 print current Touch Bar brightness info
//   tbfloor set <0.0-1.0>          set brightness once
//   tbfloor run [floor] [seconds]  keep brightness >= floor (default 0.1),
//                                  checking every [seconds] (default 0.5)

#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDManager.h>
#import <math.h>
#import <signal.h>
#import <string.h>
#import <unistd.h>

enum { kPanelOn = 1, kFadeMs = 350 };

static IOHIDManagerRef manager = NULL;
static id panelElement = nil;       // IOHIDElementRef, page 0xff12 usage 0x21
static id brightnessElement = nil;  // IOHIDElementRef, page 0xff70 usage 0x01
static volatile sig_atomic_t stopping = 0;

static void onSignal(int sig) { (void)sig; stopping = 1; }

static NSString *timestamp(void) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:[NSDate date]];
}

static id findFeature(IOHIDDeviceRef device, int page, int usage) {
    NSDictionary *match = @{@kIOHIDElementUsagePageKey: @(page), @kIOHIDElementUsageKey: @(usage)};
    NSArray *elements = CFBridgingRelease(
        IOHIDDeviceCopyMatchingElements(device, (__bridge CFDictionaryRef)match, kIOHIDOptionsTypeNone));
    for (id e in elements)
        if (IOHIDElementGetType((__bridge IOHIDElementRef)e) == kIOHIDElementTypeFeature) return e;
    return nil;
}

static void disconnect(void) {
    panelElement = brightnessElement = nil;
    if (manager) {
        IOHIDManagerClose(manager, kIOHIDOptionsTypeNone);
        CFRelease(manager);
        manager = NULL;
    }
}

static BOOL connectBacklight(void) {
    disconnect();
    manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    IOHIDManagerSetDeviceMatching(manager, (__bridge CFDictionaryRef)@{@kIOHIDVendorIDKey: @0x05ac,
                                                                       @kIOHIDProductIDKey: @0x8102});
    if (IOHIDManagerOpen(manager, kIOHIDOptionsTypeNone) == kIOReturnSuccess) {
        NSSet *devices = CFBridgingRelease(IOHIDManagerCopyDevices(manager));
        for (id d in devices) {
            IOHIDDeviceRef device = (__bridge IOHIDDeviceRef)d;
            if (!panelElement) panelElement = findFeature(device, 0xff12, 0x21);
            if (!brightnessElement) brightnessElement = findFeature(device, 0xff70, 0x01);
        }
    }
    if (panelElement && brightnessElement) return YES;
    disconnect();
    return NO;
}

// Returns the current value of a feature element, or -1 if it can't be read.
static long readElement(id element) {
    if (!element) return -1;
    IOHIDElementRef e = (__bridge IOHIDElementRef)element;
    IOHIDValueRef value = NULL;
    if (IOHIDDeviceGetValue(IOHIDElementGetDevice(e), e, &value) != kIOReturnSuccess || !value) return -1;
    return (long)IOHIDValueGetIntegerValue(value);
}

static long maxBrightness(void) { return (long)IOHIDElementGetLogicalMax((__bridge IOHIDElementRef)brightnessElement); }
static long minBrightness(void) { return (long)IOHIDElementGetLogicalMin((__bridge IOHIDElementRef)brightnessElement); }

static long rawFromLevel(double level) {
    return MAX(minBrightness(), lround(level * maxBrightness()));
}

static BOOL setBrightness(long raw) {
    if (raw < minBrightness() || raw > maxBrightness()) return NO;
    IOHIDElementRef e = (__bridge IOHIDElementRef)brightnessElement;
    uint8_t reportID = (uint8_t)IOHIDElementGetReportID(e);
    // Report layout: ID, brightness (uint32 LE), fade time (uint32 LE).
    uint8_t report[9] = {reportID};
    uint32_t brightness = (uint32_t)raw, fade = kFadeMs;
    memcpy(report + 1, &brightness, 4);
    memcpy(report + 5, &fade, 4);
    return IOHIDDeviceSetReport(IOHIDElementGetDevice(e), kIOHIDReportTypeFeature, reportID,
                                report, sizeof report) == kIOReturnSuccess;
}

static BOOL parseLevel(const char *s, double *out) {
    char *end = NULL;
    double v = strtod(s, &end);
    if (end == s || *end != '\0' || !isfinite(v) || v < 0.0 || v > 1.0) return NO;
    *out = v;
    return YES;
}

static int cmdStatus(void) {
    if (!connectBacklight()) {
        fprintf(stderr, "Could not connect to the Touch Bar backlight.\n");
        return 1;
    }
    long raw = readElement(brightnessElement);
    printf("Panel level: %ld (1 = on, 3 = dimmed, 4 = off)\n", readElement(panelElement));
    printf("Brightness:  %.3f (raw %ld of %ld)\n", (double)raw / maxBrightness(), raw, maxBrightness());
    return raw < 0;
}

static int cmdSet(double level) {
    if (!connectBacklight()) {
        fprintf(stderr, "Could not connect to the Touch Bar backlight.\n");
        return 1;
    }
    long before = readElement(brightnessElement), target = rawFromLevel(level);
    if (!setBrightness(target)) {
        fprintf(stderr, "Brightness write failed.\n");
        return 1;
    }
    usleep(700000);
    printf("Raw brightness before: %ld, requested: %ld, now: %ld\n", before, target, readElement(brightnessElement));
    return 0;
}

static int cmdRun(double floorLevel, double interval) {
    signal(SIGTERM, onSignal);
    signal(SIGINT, onSignal);
    printf("%s tbfloor (Intel) started: floor %.3f, checking every %.2fs\n",
           [timestamp() UTF8String], floorLevel, interval);
    fflush(stdout);

    NSDate *lastLog = [NSDate distantPast];
    NSDate *lastConnectAttempt = [NSDate distantPast];
    unsigned long raisesSinceLog = 0;
    long lowestSinceLog = 0;
    long systemValue = -1;  // last value macOS chose, put back on exit

    while (!stopping) {
        @autoreleasepool {
            // Reconnect at most every 5 seconds (needed if the device goes away during sleep).
            if (!brightnessElement && [[NSDate date] timeIntervalSinceDate:lastConnectAttempt] >= 5.0) {
                lastConnectAttempt = [NSDate date];
                if (connectBacklight()) {
                    printf("%s connected to Touch Bar backlight\n", [timestamp() UTF8String]);
                    fflush(stdout);
                }
            }

            if (brightnessElement) {
                long panel = readElement(panelElement);
                if (panel < 0) {
                    disconnect();
                } else if (panel == kPanelOn) {  // leave a dimmed or off panel alone
                    long raw = readElement(brightnessElement), target = rawFromLevel(floorLevel);
                    if (raw < 0) {
                        disconnect();
                    } else if (raw < target) {
                        if (setBrightness(target)) {
                            systemValue = raw;
                            if (raisesSinceLog++ == 0 || raw < lowestSinceLog) lowestSinceLog = raw;
                        } else {
                            disconnect();
                        }
                    } else if (raw > target) {
                        systemValue = -1;  // macOS went above the floor by itself
                    }
                }
            }

            // Log at most once a minute so the log file stays small.
            if (raisesSinceLog > 0 && [[NSDate date] timeIntervalSinceDate:lastLog] >= 60.0) {
                printf("%s raised brightness %lu time(s) since last log (lowest seen: raw %ld)\n",
                       [timestamp() UTF8String], raisesSinceLog, lowestSinceLog);
                fflush(stdout);
                lastLog = [NSDate date];
                raisesSinceLog = 0;
            }
        }
        usleep((useconds_t)(interval * 1000000.0));
    }

    if (brightnessElement && systemValue >= 0) setBrightness(systemValue);
    printf("%s tbfloor stopped\n", [timestamp() UTF8String]);
    return 0;
}

static void usage(void) {
    fprintf(stderr,
            "Usage:\n"
            "  tbfloor status\n"
            "  tbfloor set <0.0-1.0>\n"
            "  tbfloor run [floor 0.0-1.0, default 0.1] [interval seconds, default 0.5]\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) { usage(); return 2; }
        NSString *cmd = [NSString stringWithUTF8String:argv[1]];

        if ([cmd isEqualToString:@"status"]) return cmdStatus();

        if ([cmd isEqualToString:@"set"]) {
            double level;
            if (argc < 3 || !parseLevel(argv[2], &level)) { usage(); return 2; }
            return cmdSet(level);
        }

        if ([cmd isEqualToString:@"run"]) {
            double floorLevel = 0.1, interval = 0.5;
            if (argc >= 3 && !parseLevel(argv[2], &floorLevel)) { usage(); return 2; }
            if (argc >= 4) {
                interval = atof(argv[3]);
                if (!(interval >= 0.1 && interval <= 60.0)) { usage(); return 2; }
            }
            return cmdRun(floorLevel, interval);
        }

        usage();
        return 2;
    }
}
