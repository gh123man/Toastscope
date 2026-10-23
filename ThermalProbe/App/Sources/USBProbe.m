#import "USBProbe.h"
#import <dlfcn.h>
#import <mach/mach.h>

// Diagnostic only. Uses dynamically available IOKit entry points without private
// entitlements. A symbol's presence is NOT proof that the sandbox allows USB I/O.
NSString *ThermalUSBProbe(void) {
    NSMutableString *report = [NSMutableString stringWithString:@"IOKit diagnostic (no USB transfers or firmware writes)\n"];
    void *lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!lib) return [report stringByAppendingString:@"IOKit cannot be loaded.\n"];
    CFMutableDictionaryRef (*matching)(const char *) = dlsym(lib, "IOServiceMatching");
    kern_return_t (*services)(mach_port_t, CFDictionaryRef, mach_port_t *) = dlsym(lib, "IOServiceGetMatchingServices");
    mach_port_t (*next)(mach_port_t) = dlsym(lib, "IOIteratorNext");
    kern_return_t (*release)(mach_port_t) = dlsym(lib, "IOObjectRelease");
    kern_return_t (*openService)(mach_port_t,mach_port_t,uint32_t,mach_port_t *) = dlsym(lib, "IOServiceOpen");
    kern_return_t (*closeService)(mach_port_t) = dlsym(lib, "IOServiceClose");
    if (!matching || !services || !next || !release || !openService || !closeService) {
        dlclose(lib); return [report stringByAppendingString:@"Required IOKit functions unavailable.\n"];
    }
    for (NSString *className in @[@"IOUSBHostDevice", @"IOUSBDevice"]) {
        CFMutableDictionaryRef query = matching(className.UTF8String);
        if (!query) continue;
        CFDictionarySetValue(query, CFSTR("IOPropertyMatch"), (__bridge CFDictionaryRef)@{@"idVendor":@0x0bda, @"idProduct":@0x5830});
        mach_port_t iterator = 0;
        kern_return_t rc = services(0, query, &iterator); // consumes query
        [report appendFormat:@"%@ matching=0x%08x (%s)\n",className,rc,mach_error_string(rc)];
        if (rc != KERN_SUCCESS) continue;
        unsigned count = 0; mach_port_t service;
        while ((service = next(iterator))) {
            count++;
            mach_port_t connection = 0;
            rc = openService(service, mach_task_self(), 0, &connection);
            [report appendFormat:@"  P2 Pro user-client open=0x%08x (%s)\n",rc,mach_error_string(rc)];
            if (rc == KERN_SUCCESS) closeService(connection);
            release(service);
        }
        if (iterator) release(iterator);
        [report appendFormat:@"  matching devices visible=%u\n",count];
    }
    [report appendString:@"Zero matches alone cannot distinguish disconnected hardware from sandbox filtering. Successful open alone does not prove streaming access.\n"];
    dlclose(lib);
    return report;
}
