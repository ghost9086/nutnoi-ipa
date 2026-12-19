#import <NetworkExtension/NetworkExtension.h>
#import <notify.h>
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
static BOOL gDelayEnabled = NO;
static int gDelayToken = 0;
static int gConsecutiveSendErrors = 0;

// Pseudo-header checksums: packets coming from the tun device may carry
// partial checksums (offload metadata is lost when we re-send via raw socket),
// so recompute IP/UDP/TCP checksums ourselves before sending.
static uint32_t NNSum16(const uint8_t *data, size_t len, uint32_t sum) {
    while (len > 1) {
        sum += (uint32_t)((data[0] << 8) | data[1]);
        data += 2;
        len -= 2;
    }
    if (len == 1) sum += (uint32_t)(data[0] << 8);
    return sum;
}

static uint16_t NNFold(uint32_t sum) {
    while (sum >> 16) sum = (sum & 0xffff) + (sum >> 16);
    return (uint16_t)(~sum & 0xffff);
}

static void NNFixChecksums(uint8_t *pkt, size_t len) {
    if (len < 20) return;
    struct ip *ip = (struct ip *)pkt;
    size_t hlen = ip->ip_hl * 4;
    if (hlen < 20 || len < hlen) return;

    ip->ip_sum = 0;
    ip->ip_sum = NNFold(NNSum16(pkt, hlen, 0));

    uint16_t frag = ntohs(ip->ip_off);
    if ((frag & 0x1fff) != 0 || (frag & 0x2000) != 0) return; // fragments: leave payload alone

    uint8_t proto = ip->ip_p;
    size_t plen = ntohs(ip->ip_len) - hlen;
    if ((hlen + plen) > len) plen = len - hlen;

    if (proto == IPPROTO_UDP && plen >= 8) {
        uint8_t *udp = pkt + hlen;
        udp[6] = 0; udp[7] = 0;
        uint32_t sum = 0;
        sum = NNSum16(pkt + 12, 8, sum);            // src + dst
        sum += proto;
        sum += (uint32_t)plen;
        sum = NNSum16(udp, plen, sum);
        uint16_t c = NNFold(sum);
        if (c == 0) c = 0xffff;                      // 0 means "no checksum" in UDP
        udp[6] = (uint8_t)(c >> 8); udp[7] = (uint8_t)(c & 0xff);
    } else if (proto == IPPROTO_TCP && plen >= 20) {
        uint8_t *tcp = pkt + hlen;
        tcp[16] = 0; tcp[17] = 0;
        uint32_t sum = 0;
        sum = NNSum16(pkt + 12, 8, sum);
        sum += proto;
        sum += (uint32_t)plen;
        sum = NNSum16(tcp, plen, sum);
        uint16_t c = NNFold(sum);
        tcp[16] = (uint8_t)(c >> 8); tcp[17] = (uint8_t)(c & 0xff);
    }
}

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

@interface PacketTunnelProvider ()
- (void)startTunnelInnerWithOptions:(NSDictionary *)options completionHandler:(void (^)(NSError *))completionHandler;
@end

@implementation PacketTunnelProvider

__attribute__((constructor)) static void NNTunnelLoaded(void) {
    LogLine(@"appex loaded (constructor)");
}

- (void)startTunnelWithOptions:(NSDictionary *)options completionHandler:(void (^)(NSError *))completionHandler {
    LogLine(@"provider start");
    @try {
        [self startTunnelInnerWithOptions:options completionHandler:completionHandler];
    } @catch (NSException *ex) {
        LogLine([NSString stringWithFormat:@"EXCEPTION in start: %@ %@", ex.name, ex.reason]);
        completionHandler([NSError errorWithDomain:@"NutNoiTunnel" code:1 userInfo:@{NSLocalizedDescriptionKey: ex.reason ?: @"exception"}]);
    }
}

- (void)startTunnelInnerWithOptions:(NSDictionary *)options completionHandler:(void (^)(NSError *))completionHandler {

    // Delay toggle comes from the NutNoi app via Darwin notify state.
    notify_register_dispatch("com.ghost9086.nutnoi.delaystate", &gDelayToken, dispatch_get_main_queue(), ^(int token) {
        uint64_t state = 0;
        if (notify_get_state(token, &state) == 0) {
            gDelayEnabled = (state != 0);
            LogLine([NSString stringWithFormat:@"delay toggled -> %d", gDelayEnabled]);
        }
    });
    uint64_t state0 = 0;
    if (notify_get_state(gDelayToken, &state0) == 0) {
        gDelayEnabled = (state0 != 0);
    }

    NEPacketTunnelNetworkSettings *settings =
        [[NEPacketTunnelNetworkSettings alloc] initWithTunnelRemoteAddress:@"10.255.0.1"];

    NEIPv4Settings *ipv4 = [[NEIPv4Settings alloc] initWithAddresses:@[@"10.255.0.2"]
                                                          subnetMasks:@[@"255.255.255.0"]];
    ipv4.includedRoutes = @[[NEIPv4Route defaultRoute]];
    settings.IPv4Settings = ipv4;

    // DNS must be set explicitly, otherwise name lookups inside a tunnel
    // that captures everything can break even when forwarding works.
    NEDNSSettings *dns = [[NEDNSSettings alloc] initWithServers:@[@"1.1.1.1", @"8.8.8.8"]];
    settings.DNSSettings = dns;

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

    // If we cannot send out the physical interface, every relayed packet
    // would loop back into the tunnel and kill networking. Stop instead.
    if (gRawSocket < 0 || uplink == 0 || bound != 0) {
        LogLine(@"relay unusable -> cancelling tunnel to restore network");
        [self cancelTunnelWithError:nil];
        return;
    }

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
    NSMutableData *fixed = [data mutableCopy];
    NNFixChecksums((uint8_t *)fixed.mutableBytes, fixed.length);
    void (^sendIt)(void) = ^{
        if (gRawSocket < 0) return;
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        sa.sin_addr = dst;
        ssize_t n = sendto(gRawSocket, fixed.bytes, fixed.length, 0, (struct sockaddr *)&sa, sizeof(sa));
        gDelayedCount++;
        if (n < 0) {
            gConsecutiveSendErrors++;
            if (gConsecutiveSendErrors > 20) {
                // Relay is broken; keeping the tunnel up would leave the
                // phone without network. Stop it to restore routing.
                LogLine([NSString stringWithFormat:@"too many sendto errors (errno=%d), stopping tunnel", errno]);
                [self cancelTunnelWithError:nil];
                return;
            }
        } else {
            gConsecutiveSendErrors = 0;
        }
        if (gDelayedCount % 50 == 1) {
            LogLine([NSString stringWithFormat:@"relayed=%lu last=%ld errno=%d delay=%d",
                     (unsigned long)gDelayedCount, (long)n, n < 0 ? errno : 0, gDelayEnabled]);
        }
    };

    if (gDelayEnabled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), gDelayQueue, sendIt);
    } else {
        dispatch_async(gDelayQueue, sendIt);
    }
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
