#import <NetworkExtension/NetworkExtension.h>
#import <notify.h>

static void LogLine(NSString *msg) {
    NSArray *paths = @[
        @"/tmp/NutNoiFilter.log",
        [NSTemporaryDirectory() stringByAppendingPathComponent:@"NutNoiFilter-provider.log"],
    ];
    for (NSString *p in paths) {
        FILE *fp = fopen(p.fileSystemRepresentation, "a");
        if (!fp) continue;
        fprintf(fp, "[filter] %s\n", msg.UTF8String);
        fclose(fp);
    }
}

static BOOL gDelayEnabled = YES;
static uint64_t gDelayed = 0;

@interface FilterDataProvider : NEFilterDataProvider
@end

@implementation FilterDataProvider

__attribute__((constructor)) static void NNLoaded(void) {
    LogLine(@"appex loaded (constructor)");
    int token = 0;
    if (notify_register_check("com.ghost9086.nutnoi.delaystate", &token) == 0) {
        uint64_t state = 0;
        if (notify_get_state(token, &state) == 0) gDelayEnabled = (state != 0);
    }
}

- (NEFilterNewFlowVerdict *)handleNewFlow:(NEFilterFlow *)flow {
    return [NEFilterNewFlowVerdict allowVerdict];
}

- (void)delayAndAllowData:(NEFilterDataVerdict *(^)(void))completionIsIgnored {
    // placeholder
}

- (NEFilterDataVerdict *)handleOutboundDataFromFlow:(NEFilterFlow *)flow
                                readBytesStartOffset:(NSUInteger)offset
                                         readBytes:(NSData *)readBytes {
    if (gDelayEnabled) {
        usleep(300000);
        gDelayed++;
        if (gDelayed % 50 == 1) {
            LogLine([NSString stringWithFormat:@"delayed=%llu", gDelayed]);
        }
    }
    return [NEFilterDataVerdict allowVerdict];
}

- (NEFilterDataVerdict *)handleInboundDataFromFlow:(NEFilterFlow *)flow
                               readBytesStartOffset:(NSUInteger)offset
                                        readBytes:(NSData *)readBytes {
    return [NEFilterDataVerdict allowVerdict];
}

- (NEFilterDataVerdict *)handleOutboundDataCompleteForFlow:(NEFilterFlow *)flow {
    return [NEFilterDataVerdict allowVerdict];
}

- (NEFilterDataVerdict *)handleInboundDataCompleteForFlow:(NEFilterFlow *)flow {
    return [NEFilterDataVerdict allowVerdict];
}

@end
