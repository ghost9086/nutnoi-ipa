#import <Foundation/Foundation.h>
#import <NetworkExtension/NetworkExtension.h>

/// Userspace TCP/UDP relay for the packet tunnel, built on lwIP.
/// The tunnel hands us raw IP packets; lwIP terminates TCP/UDP and we
/// forward to the real network with ordinary sockets (no raw sockets).
/// Outbound (app -> server) data is held 300ms when the delay state is on.
@interface NNStackRelay : NSObject

+ (instancetype)startWithPacketFlow:(NEPacketTunnelFlow *)flow;
- (void)stop;

@end
