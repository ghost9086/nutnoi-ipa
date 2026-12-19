#import <NetworkExtension/NetworkExtension.h>
#import "StackRelay.h"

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

static NNStackRelay *gStackRelay = nil;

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

    // DNS must be set explicitly, otherwise name lookups inside a tunnel
    // that captures everything can break even when forwarding works.
    NEDNSSettings *dns = [[NEDNSSettings alloc] initWithServers:@[@"1.1.1.1", @"8.8.8.8"]];
    settings.DNSSettings = dns;

    [self setTunnelNetworkSettings:settings completionHandler:^(NSError *error) {
        LogLine([NSString stringWithFormat:@"settings applied err=%@", error]);
        if (!error) {
            gStackRelay = [NNStackRelay startWithPacketFlow:self.packetFlow];
            LogLine(@"stack relay started");
        }
        completionHandler(error);
    }];
}

- (void)stopTunnelWithReason:(NEProviderStopReason)reason completionHandler:(void (^)(void))completionHandler {
    LogLine([NSString stringWithFormat:@"provider stop reason=%ld", (long)reason]);
    [gStackRelay stop];
    gStackRelay = nil;
    completionHandler();
}

@end
