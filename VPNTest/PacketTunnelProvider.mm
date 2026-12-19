#import <NetworkExtension/NetworkExtension.h>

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

@interface PacketTunnelProvider : NEPacketTunnelProvider
@end

@implementation PacketTunnelProvider

- (void)startTunnelWithOptions:(NSDictionary *)options completionHandler:(void (^)(NSError *))completionHandler {
    LogLine(@"provider start");

    NEPacketTunnelNetworkSettings *settings =
        [[NEPacketTunnelNetworkSettings alloc] initWithTunnelRemoteAddress:@"10.255.0.1"];

    NEIPv4Settings *ipv4 = [[NEIPv4Settings alloc] initWithAddresses:@[@"10.255.0.2"]
                                                          subnetMasks:@[@"255.255.255.0"]];
    // Capture only a dummy range so real traffic keeps working during this test.
    NEIPv4Route *dummyRoute = [[NEIPv4Route alloc] initWithDestinationAddress:@"240.0.0.0"
                                                                  subnetMask:@"255.0.0.0"];
    dummyRoute.gatewayAddress = @"10.255.0.1";
    ipv4.includedRoutes = @[dummyRoute];
    ipv4.excludedRoutes = @[[NEIPv4Route defaultRoute]];
    settings.IPv4Settings = ipv4;

    [self setTunnelNetworkSettings:settings completionHandler:^(NSError *error) {
        LogLine([NSString stringWithFormat:@"settings applied err=%@", error]);
        completionHandler(error);
    }];
}

- (void)stopTunnelWithReason:(NEProviderStopReason)reason completionHandler:(void (^)(void))completionHandler {
    LogLine([NSString stringWithFormat:@"provider stop reason=%ld", (long)reason]);
    completionHandler();
}

@end
