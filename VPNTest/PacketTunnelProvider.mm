#import <NetworkExtension/NetworkExtension.h>
#import <netinet/in.h>
#import <netinet/ip.h>
#import <sys/socket.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <arpa/inet.h>
#import <fcntl.h>

#ifndef IP_BOUND_IF
#define IP_BOUND_IF 25
#endif

static void LogLine(NSString *msg) {
    // Two destinations on purpose: /tmp only works with the no-sandbox
    // entitlement, the container path works even without it.
    NSArray *paths = @[
        @"/tmp/NutNoiVPN.log",
        [NSTemporaryDirectory() stringByAppendingPathComponent:@"NutNoiVPN-tunnel.log"],
    ];
    for (NSString *p in paths) {
        FILE *fp = fopen(p.fileSystemRepresentation, "a");
        if (!fp) continue;
        fprintf(fp, "[tunnel] %s\n", msg.UTF8String);
        fclose(fp);
    }
}

static int gRawSocket = -1;
static dispatch_queue_t gDelayQueue;
static NSUInteger gDelayedCount = 0;

// Pick the physical uplink interface (Wi-Fi en0 first, then cellular).
static uint32_t NNPickUplinkInterface(void) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return 0;
    uint32_t wifi = 0, cell = 0;
    for (struct ifaddrs *p = list; p; p = p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET) continue;
        NSString *name = [NSString stringWithUTF8String:p->ifa_name];
        if ([name isEqualToString:@"en0"]) wifi = if_nametoindex(p->ifa_name);
        else if ([name hasPrefix:@"pdp_ip"]) cell = if_nametoindex(p->ifa_name);
    }
    freeifaddrs(list);
    return wifi ? wifi : cell;
}

@interface PacketTunnelProvider : NEPacketTunnelProvider
@end

@implementation PacketTunnelProvider

- (void)startTunnelWithOptions:(NSDictionary *)options completionHandler:(void (^)(NSError *))completionHandler {
    LogLine(@"provider start");

    NEPacketTunnelNetworkSettings *settings =
        [[NEPacketTunnelNetworkSettings alloc] initWithTunnelRemoteAddress:@"10.255.0.1"];

    NEIPv4Settings *ipv4 = [[NEIPv4Settings alloc] initWithAddresses:@[@"10.255.0.2"]
                                                          subnetMasks:@[@"255.255.255.0"]];
    ipv4.includedRoutes = @[[NEIPv4Route defaultRoute]];
    settings.IPv4Settings = ipv4;

    [self setTunnelNetworkSettings:settings completionHandler:^(NSError *error) {
        LogLine([NSString stringWithFormat:@"settings applied err=%@", error]);
        if (!error) {
            [self startRelay];
        }
        completionHandler(error);
    }];
}

- (void)startRelay {
    gDelayQueue = dispatch_queue_create("nutnoi.delay", DISPATCH_QUEUE_SERIAL);

    uint32_t uplink = NNPickUplinkInterface();
    gRawSocket = socket(AF_INET, SOCK_RAW, IPPROTO_RAW);
    int on = 1;
    setsockopt(gRawSocket, IPPROTO_IP, IP_HDRINCL, &on, sizeof(on));
    int bound = (gRawSocket >= 0 && uplink) ? setsockopt(gRawSocket, IPPROTO_IP, IP_BOUND_IF, &uplink, sizeof(uplink)) : -2;
    LogLine([NSString stringWithFormat:@"relay start raw=%d uplink=%u bound=%d errno=%d",
             gRawSocket, uplink, bound, gRawSocket < 0 ? errno : 0]);

    [self readLoop];
}

- (void)readLoop {
    __weak typeof(self) weakSelf = self;
    [self.packetFlow readPacketsWithCompletionHandler:^(NSArray<NSData *> *packets, NSArray<NSNumber *> *protocols) {
        typeof(self) self2 = weakSelf;
        if (!self2) return;
        for (NSUInteger i = 0; i < packets.count; i++) {
            [self2 handlePacket:packets[i]];
        }
        [self2 readLoop];
    }];
}

- (void)handlePacket:(NSData *)data {
    if (data.length < 20) return;
    const struct ip *ip = (const struct ip *)data.bytes;
    if ((ip->ip_v & 0x0f) != 4) return;
    size_t hlen = ip->ip_hl * 4;
    if (data.length < hlen) return;

    struct in_addr dst = ip->ip_dst;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), gDelayQueue, ^{
        if (gRawSocket < 0) return;
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        sa.sin_addr = dst;
        ssize_t n = sendto(gRawSocket, data.bytes, data.length, 0, (struct sockaddr *)&sa, sizeof(sa));
        gDelayedCount++;
        if (gDelayedCount % 50 == 1) {
            LogLine([NSString stringWithFormat:@"relayed=%lu last=%ld errno=%d",
                     (unsigned long)gDelayedCount, (long)n, n < 0 ? errno : 0]);
        }
    });
}

- (void)stopTunnelWithReason:(NEProviderStopReason)reason completionHandler:(void (^)(void))completionHandler {
    LogLine([NSString stringWithFormat:@"provider stop reason=%ld relayed=%lu", (long)reason, (unsigned long)gDelayedCount]);
    if (gRawSocket >= 0) {
        close(gRawSocket);
        gRawSocket = -1;
    }
    completionHandler();
}

@end
