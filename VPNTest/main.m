#import <UIKit/UIKit.h>
#import <NetworkExtension/NetworkExtension.h>

static void LogLine(NSString *msg) {
    FILE *fp = fopen("/tmp/NutNoiVPN.log", "a");
    if (!fp) return;
    fprintf(fp, "%s\n", msg.UTF8String);
    fclose(fp);
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NETunnelProviderManager *manager;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, 340, 60)];
    label.numberOfLines = 3;
    label.text = @"NutNoiVPN thử nghiệm\n(chưa bật)";
    self.statusLabel = label;
    [vc.view addSubview:label];

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.frame = CGRectMake(20, 220, 300, 60);
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    [btn setTitle:@"BẬT / TẮT VPN" forState:UIControlStateNormal];
    [btn addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:btn];

    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    LogLine(@"app launched");

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(vpnStatusChanged:)
                                                 name:NEVPNStatusDidChangeNotification
                                               object:nil];
    return YES;
}

- (void)vpnStatusChanged:(NSNotification *)note {
    NEVPNConnection *conn = note.object;
    NSInteger st = conn.status;
    NSString *name = @"?";
    switch (st) {
        case NEVPNStatusInvalid: name = @"Invalid"; break;
        case NEVPNStatusDisconnected: name = @"Disconnected"; break;
        case NEVPNStatusConnecting: name = @"Connecting"; break;
        case NEVPNStatusConnected: name = @"Connected"; break;
        case NEVPNStatusReasserting: name = @"Reasserting"; break;
        case NEVPNStatusDisconnecting: name = @"Disconnecting"; break;
    }
    LogLine([NSString stringWithFormat:@"status changed: %@ (%ld)", name, (long)st]);
    [self setStatus:[NSString stringWithFormat:@"Trạng thái VPN: %@", name]];
}

- (void)setStatus:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.statusLabel.text = text;
    });
}

- (void)toggle {
    [NETunnelProviderManager loadAllFromPreferencesWithCompletionHandler:^(NSArray<NETunnelProviderManager *> *managers, NSError *error) {
        LogLine([NSString stringWithFormat:@"loadAll err=%@ count=%lu", error, (unsigned long)managers.count]);
        NETunnelProviderManager *m = managers.firstObject;
        if (m && m.connection.status != NEVPNStatusDisconnected) {
            [m.connection stopVPNTunnel];
            [self setStatus:@"Đã tắt VPN"];
            LogLine(@"stop requested");
            return;
        }
        if (!m) {
            m = [[NETunnelProviderManager alloc] init];
        }
        NETunnelProviderProtocol *proto = [[NETunnelProviderProtocol alloc] init];
        proto.providerBundleIdentifier = @"com.ghost9086.nutnoivpn.tunnel";
        proto.serverAddress = @"NutNoiVPN";
        m.protocolConfiguration = proto;
        m.localizedDescription = @"NutNoiVPN thử nghiệm";
        m.enabled = YES;
        [m saveToPreferencesWithCompletionHandler:^(NSError *saveErr) {
            LogLine([NSString stringWithFormat:@"save err=%@", saveErr]);
            if (saveErr) {
                [self setStatus:[NSString stringWithFormat:@"Lỗi lưu: %@", saveErr.localizedDescription]];
                return;
            }
            [m loadFromPreferencesWithCompletionHandler:^(NSError *loadErr) {
                LogLine([NSString stringWithFormat:@"load err=%@", loadErr]);
                NSError *startErr = nil;
                BOOL ok = [m.connection startVPNTunnelAndReturnError:&startErr];
                LogLine([NSString stringWithFormat:@"start ok=%d err=%@", ok, startErr]);
                [self setStatus:ok ? @"Đã gửi lệnh bật VPN" : [NSString stringWithFormat:@"Không bật được: %@", startErr.localizedDescription]];
            }];
        }];
    }];
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
