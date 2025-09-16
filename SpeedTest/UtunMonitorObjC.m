#import "UtunMonitorObjC.h"

typedef const struct CF_BRIDGED_TYPE(id) __SCDynamicStore *SCDynamicStoreRef;

typedef struct {
    CFIndex         version;
    void           * __nullable info;
    const void     * __nullable (* __nullable retain)(const void *info);
    void           (* __nullable release)(const void *info);
    CFStringRef     __nonnull (* __nullable copyDescription)(const void *info);
} SCDynamicStoreContext;

typedef void (*SCDynamicStoreCallBack)(
    SCDynamicStoreRef store,
    CFArrayRef changedKeys,
    void * __nullable info
);

extern SCDynamicStoreRef __nullable SCDynamicStoreCreate(
    CFAllocatorRef __nullable allocator,
    CFStringRef name,
    SCDynamicStoreCallBack __nullable callout,
    SCDynamicStoreContext * __nullable context
);

extern Boolean SCDynamicStoreSetNotificationKeys(
    SCDynamicStoreRef store,
    CFArrayRef __nullable keys,
    CFArrayRef __nullable patterns
);

extern Boolean SCDynamicStoreSetDispatchQueue(SCDynamicStoreRef store, dispatch_queue_t queue);

@interface UtunMonitorObjC ()
@property (nonatomic, copy) UtunChangeHandler handler;
@property (nonatomic) SCDynamicStoreRef store;
@end

static void utunCallback(SCDynamicStoreRef store, CFArrayRef changedKeys, void *info) {
    UtunMonitorObjC *self = (__bridge UtunMonitorObjC *)info;
    if (self.handler) self.handler();
}

@implementation UtunMonitorObjC

- (instancetype)initWithHandler:(UtunChangeHandler)handler {
    if ((self = [super init])) {
        _handler = [handler copy];
    }
    return self;
}

- (void)start {
    if (self.store) return;

    SCDynamicStoreContext ctx = {0};
    ctx.info = (__bridge void *)self;

    SCDynamicStoreRef s = SCDynamicStoreCreate(NULL, CFSTR("MultiUtunMonitor"), utunCallback, &ctx);
    if (!s) return;
    self.store = s;

    CFArrayRef patterns = (__bridge CFArrayRef)@[ @"State:/Network/Interface/utun.*/IPv6" ];
    SCDynamicStoreSetNotificationKeys(s, NULL, patterns);
    SCDynamicStoreSetDispatchQueue(s, dispatch_get_main_queue());
}

- (void)stop {
    if (self.store) {
        SCDynamicStoreSetDispatchQueue(self.store, NULL);
        CFRelease(self.store);
        self.store = NULL;
    }
}

- (void)dealloc {
    [self stop];
}

@end
