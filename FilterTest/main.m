#import <UIKit/UIKit.h>
#import <NetworkExtension/NetworkExtension.h>

static void LogLine(NSString *msg) {
    FILE *fp = fopen("/tmp/NutNoiFilter.log", "a");
    if (!fp) return;
    fprintf(fp, "%s\n", msg.UTF8String);
    fclose(fp);
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UISwitch *toggle;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 140, 340, 80)];
    label.numberOfLines = 4;
    label.text = @"NutNoiFilter thử nghiệm";
    self.statusLabel = label;
    [vc.view addSubview:label];

    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(20, 240, 60, 40)];
    self.toggle = sw;
    [sw addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
    [vc.view addSubview:sw];

    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    LogLine(@"app launched");
    return YES;
}

- (void)switched:(UISwitch *)sw {
    BOOL want = sw.isOn;
    LogLine([NSString stringWithFormat:@"switch -> %d", want]);
    NEFilterManager *fm = [NEFilterManager sharedManager];
    [fm loadFromPreferencesWithCompletionHandler:^(NSError *error) {
        LogLine([NSString stringWithFormat:@"load err=%@", error]);
        if (want) {
            if (!fm.providerConfiguration) {
                NEFilterProviderConfiguration *cfg = [[NEFilterProviderConfiguration alloc] init];
                cfg.filterBrowsers = YES;
                cfg.filterSockets = YES;
                cfg.username = @"NutNoi";
                cfg.organization = @"NutNoi";
                cfg.serverAddress = @"127.0.0.1";
                fm.providerConfiguration = cfg;
            }
            fm.localizedDescription = @"NutNoi Filter";
            fm.enabled = YES;
        } else {
            fm.enabled = NO;
        }
        [fm saveToPreferencesWithCompletionHandler:^(NSError *saveErr) {
            LogLine([NSString stringWithFormat:@"save enabled=%d err=%@", want, saveErr]);
            dispatch_async(dispatch_get_main_queue(), ^{
                self.statusLabel.text = saveErr
                    ? [NSString stringWithFormat:@"Lỗi: %@", saveErr.localizedDescription]
                    : (want ? @"Đã BẬT bộ lọc độ trễ" : @"Đã TẮT bộ lọc");
            });
        }];
    }];
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
