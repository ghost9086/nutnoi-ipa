#import "StackRelay.h"
#import <notify.h>
#include <lwip/init.h>
#include <lwip/netif.h>
#include <lwip/pbuf.h>
#include <lwip/tcp.h>
#include <lwip/udp.h>
#include <lwip/ip_addr.h>
#include <lwip/err.h>
#include <lwip/ip.h>
#include <lwip/timers.h>
#include <netinet/in.h>
#include <netinet/udp.h>
#include <sys/socket.h>
#include <unistd.h>
#include <netdb.h>
#include <ifaddrs.h>
#include <net/if.h>

static void LogLine(NSString *msg) {
    NSArray *paths = @[
        @"/tmp/NutNoiVPN.log",
        [NSTemporaryDirectory() stringByAppendingPathComponent:@"NutNoiVPN-tunnel.log"],
    ];
    for (NSString *p in paths) {
        FILE *fp = fopen(p.fileSystemRepresentation, "a");
        if (!fp) continue;
        fprintf(fp, "[stack] %s\n", msg.UTF8String);
        fclose(fp);
    }
}

// Physical uplink interface, so our own outbound sockets never re-enter
// the tunnel we are running.
static uint32_t NNUplinkIndex(void) {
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

static NEPacketTunnelFlow *gFlow = nil;
static dispatch_queue_t gLwipQueue;
static struct tcp_pcb *gListenPCB = NULL;
static NSMutableSet *gTCBRelays = nil;   // keep TCP relays alive
static NSMutableDictionary *gUDPFlows = nil; // "lport-dip-dport" -> NSDictionary{socket, source}
static BOOL gDelayEnabled = NO;
static int gDelayToken = 0;
static uint64_t gTCPSockets = 0, gUDPSockets = 0;

static BOOL NNDelayActive(void) {
    return gDelayEnabled;
}

// ---------------- netif output: lwIP -> tunnel (towards apps) ----------------
static err_t NNNetifOutput(struct netif *netif, struct pbuf *p, ip_addr_t *ipaddr) {
    NSMutableData *data = [NSMutableData dataWithLength:p->tot_len];
    pbuf_copy_partial(p, data.mutableBytes, p->tot_len, 0);
    [gFlow writePackets:@[data] withProtocols:@[@(AF_INET)]];
    return ERR_OK;
}

// ---------------- TCP ----------------
@interface NNTCPRelay : NSObject
@property (nonatomic) struct tcp_pcb *pcb;
@property (nonatomic) int fd;
@property (nonatomic, strong) dispatch_source_t readSource;
@property (nonatomic) BOOL closed;
@property (nonatomic, readonly) BOOL delayActive;
- (void)connectOutbound;
- (void)close;
@end

static err_t NNTCPRecv(void *arg, struct tcp_pcb *pcb, struct pbuf *p, err_t err) {
    NNTCPRelay *relay = (__bridge NNTCPRelay *)arg;
    if (!p) {
        if (relay) [relay close];
        else tcp_close(pcb);
        return ERR_OK;
    }
    NSMutableData *data = [NSMutableData dataWithLength:p->tot_len];
    pbuf_copy_partial(p, data.mutableBytes, p->tot_len, 0);
    tcp_recved(pcb, p->tot_len);
    pbuf_free(p);

    NNTCPRelay *r = relay;
    dispatch_async(gLwipQueue, ^{
        if (r.delayActive) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), gLwipQueue, ^{
                if (r.fd >= 0) write(r.fd, data.bytes, data.length);
            });
        } else if (r.fd >= 0) {
            write(r.fd, data.bytes, data.length);
        }
    });
    return ERR_OK;
}

static void NNTCPErr(void *arg, err_t err) {
    NNTCPRelay *relay = (__bridge NNTCPRelay *)arg;
    [relay close];
}

static void NNTCPCloseCallback(void *arg, struct tcp_pcb *pcb) {
    (void)pcb;
    NNTCPRelay *relay = (__bridge NNTCPRelay *)arg;
    [relay close];
}

static err_t NNTCPSent(void *arg, struct tcp_pcb *pcb, u16_t len) {
    return ERR_OK;
}

static err_t NNTCPAccept(void *arg, struct tcp_pcb *pcb, err_t err) {
    tcp_accepted(gListenPCB);
    NNTCPRelay *relay = [[NNTCPRelay alloc] init];
    relay.pcb = pcb;
    relay.fd = -1;
    gTCPSockets++;
    LogLine([NSString stringWithFormat:@"tcp accept #%llu dst=%s:%u from=%s:%u", gTCPSockets,
             ipaddr_ntoa(&pcb->local_ip), pcb->local_port,
             ipaddr_ntoa((ip_addr_t *)&pcb->remote_ip), pcb->remote_port]);
    [gTCBRelays addObject:relay];
    tcp_arg(pcb, (__bridge void *)relay);
    tcp_recv(pcb, NNTCPRecv);
    tcp_err(pcb, NNTCPErr);
    tcp_sent(pcb, NNTCPSent);
    [relay connectOutbound];
    return ERR_OK;
}

@implementation NNTCPRelay
- (BOOL)delayActive { return NNDelayActive(); }

- (void)connectOutbound {
    // From lwIP's point of view "local" is the side the app connected TO
    // (the original destination) and "remote" is the app itself.
    struct tcp_pcb *pcb = self.pcb;
    struct in_addr dst = { .s_addr = pcb->local_ip.addr };
    uint16_t dport = pcb->local_port;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) { dispatch_async(gLwipQueue, ^{ [self close]; }); return; }
        uint32_t up = NNUplinkIndex();
        if (up) setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &up, sizeof(up));
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        sa.sin_addr = dst;
        sa.sin_port = htons(dport);
        int rc = connect(fd, (struct sockaddr *)&sa, sizeof(sa));
        dispatch_async(gLwipQueue, ^{
            if (rc != 0) {
                LogLine([NSString stringWithFormat:@"tcp connect failed dst=%08x:%u rc=%d errno=%d",
                         ntohl(dst.s_addr), dport, rc, errno]);
                close(fd);
                [self close];
                return;
            }
            self.fd = fd;
            self.readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, gLwipQueue);
            __weak NNTCPRelay *weakSelf = self;
            dispatch_source_set_event_handler(self.readSource, ^{
                NNTCPRelay *s = weakSelf;
                if (!s) return;
                uint8_t buf[16384];
                ssize_t n = read(s.fd, buf, sizeof(buf));
                if (n <= 0) { [s close]; return; }
                if (s.pcb) {
                    tcp_write(s.pcb, buf, (u16_t)n, TCP_WRITE_FLAG_COPY);
                    tcp_output(s.pcb);
                }
            });
            dispatch_resume(self.readSource);
        });
    });
}

- (void)close {
    if (self.closed) return;
    self.closed = YES;
    if (self.readSource) {
        dispatch_source_cancel(self.readSource);
        self.readSource = nil;
    }
    if (self.fd >= 0) {
        close(self.fd);
        self.fd = -1;
    }
    if (self.pcb) {
        tcp_arg(self.pcb, NULL);
        tcp_recv(self.pcb, NULL);
        tcp_err(self.pcb, NULL);
        tcp_sent(self.pcb, NULL);
        tcp_close(self.pcb);
        self.pcb = NULL;
    }
    [gTCBRelays removeObject:self];
}
@end

// ---------------- UDP ----------------
static void NNUDPRecv(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                      ip_addr_t *addr, u16_t port) {
    if (!p) return;
    const struct ip_hdr *iph = ip_current_header();
    struct udphdr *udph = (struct udphdr *)((u8_t *)iph + IPH_HL(iph) * 4);
    uint16_t dport = ntohs(udph->uh_dport);
    struct in_addr dst = { .s_addr = ip_current_dest_addr()->addr };

    NSMutableData *data = [NSMutableData dataWithLength:p->tot_len];
    pbuf_copy_partial(p, data.mutableBytes, p->tot_len, 0);
    pbuf_free(p);

    struct in_addr srcApp = { .s_addr = addr->addr };
    uint16_t srcPort = port;

    dispatch_async(gLwipQueue, ^{
        NSString *key = [NSString stringWithFormat:@"%u-%08x-%u", srcPort, ntohl(dst.s_addr), dport];
        NSMutableDictionary *flow = gUDPFlows[key];
        if (!flow) {
            int fd = socket(AF_INET, SOCK_DGRAM, 0);
            if (fd < 0) return;
            uint32_t up = NNUplinkIndex();
            if (up) setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &up, sizeof(up));
            struct sockaddr_in sa;
            memset(&sa, 0, sizeof(sa));
            sa.sin_family = AF_INET;
            sa.sin_addr = dst;
            sa.sin_port = htons(dport);
            if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)) != 0) {
                close(fd);
                return;
            }
            dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, gLwipQueue);
            __block int bfd = fd;
            dispatch_source_set_event_handler(src, ^{
                uint8_t buf[65536];
                ssize_t n = read(bfd, buf, sizeof(buf));
                if (n <= 0) return;
                struct pbuf *rp = pbuf_alloc(PBUF_TRANSPORT, (u16_t)n, PBUF_RAM);
                if (!rp) return;
                memcpy(rp->payload, buf, (size_t)n);
                ip_addr_t backAddr;
                backAddr.addr = srcApp.s_addr;
                udp_sendto(pcb, rp, &backAddr, srcPort);
                pbuf_free(rp);
            });
            dispatch_resume(src);
            flow = [NSMutableDictionary dictionary];
            flow[@"socket"] = @(fd);
            flow[@"source"] = src;
            gUDPFlows[key] = flow;
            gUDPSockets++;
            LogLine([NSString stringWithFormat:@"udp flow #%llu dst=%08x:%u", gUDPSockets, ntohl(dst.s_addr), dport]);
        }
        int fd = [flow[@"socket"] intValue];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (NNDelayActive() ? 300 : 0) * NSEC_PER_MSEC), gLwipQueue, ^{
            write(fd, data.bytes, data.length);
        });
    });
}

// ---------------- public ----------------
@implementation NNStackRelay

+ (instancetype)startWithPacketFlow:(NEPacketTunnelFlow *)flow {
    static NNStackRelay *relay = nil;
    if (relay) return relay;
    relay = [[NNStackRelay alloc] init];
    gFlow = flow;
    gLwipQueue = dispatch_queue_create("nutnoi.lwip", DISPATCH_QUEUE_SERIAL);
    gTCBRelays = [NSMutableSet set];
    gUDPFlows = [NSMutableDictionary dictionary];

    notify_register_dispatch("com.ghost9086.nutnoi.delaystate", &gDelayToken, gLwipQueue, ^(int token) {
        uint64_t state = 0;
        if (notify_get_state(token, &state) == 0) {
            gDelayEnabled = (state != 0);
            LogLine([NSString stringWithFormat:@"delaystate -> %d", gDelayEnabled]);
        }
    });
    uint64_t state0 = 0;
    if (notify_get_state(gDelayToken, &state0) == 0) gDelayEnabled = (state0 != 0);

    dispatch_async(gLwipQueue, ^{
        lwip_init();
        netif_list->output = NNNetifOutput;

        gListenPCB = tcp_new();
        ip_addr_t any;
        any.addr = 0;
        tcp_bind(gListenPCB, &any, 0);
        gListenPCB = tcp_listen_with_backlog(gListenPCB, 64);
        tcp_accept(gListenPCB, NNTCPAccept);

        struct udp_pcb *udp = udp_new();
        udp_recv(udp, NNUDPRecv, NULL);

        LogLine(@"lwip started");
    });

    // lwIP timers (NO_SYS mode): every 250ms on the same queue.
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gLwipQueue);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                              250 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        sys_check_timeouts();
    });
    dispatch_resume(timer);

    // Read loop from the tunnel.
    static NSUInteger packetsIn = 0;
    __block void (^readLoop)(void);
    readLoop = ^{
        [flow readPacketsWithCompletionHandler:^(NSArray<NSData *> *packets, NSArray<NSNumber *> *protocols) {
            packetsIn += packets.count;
            if (packetsIn % 20 < packets.count) {
                LogLine([NSString stringWithFormat:@"packets from tunnel=%lu", (unsigned long)packetsIn]);
            }
            for (NSUInteger i = 0; i < packets.count; i++) {
                NSData *packet = packets[i];
                dispatch_async(gLwipQueue, ^{
                    struct pbuf *buf = pbuf_alloc(PBUF_RAW, (u16_t)packet.length, PBUF_RAM);
                    if (!buf) return;
                    memcpy(buf->payload, packet.bytes, packet.length);
                    if (netif_list && netif_list->input) {
                        netif_list->input(buf, netif_list);
                    } else {
                        pbuf_free(buf);
                    }
                });
            }
            readLoop();
        }];
    };
    readLoop();
    return relay;
}

- (void)stop {
    gFlow = nil;
}

@end
