#import <UIKit/UIKit.h>

@interface RootViewController : UIViewController
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, assign) BOOL isOn;
@end

@implementation RootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    self.isOn = [[NSUserDefaults standardUserDefaults] boolForKey:@"NutNoiIsOn"];

    UILabel *label = [[UILabel alloc] init];
    label.text = @"Kéo nút tròn để di chuyển\nBấm vào nút để BẬT / TẮT";
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [label.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24.0],
        [label.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24.0],
    ]];

    CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
    self.floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.floatingButton.frame = CGRectMake(screenWidth - 84.0, 220.0, 64.0, 64.0);
    self.floatingButton.layer.cornerRadius = 32.0;
    self.floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.floatingButton.layer.shadowOpacity = 0.25;
    self.floatingButton.layer.shadowRadius = 6.0;
    self.floatingButton.layer.shadowOffset = CGSizeMake(0.0, 3.0);
    self.floatingButton.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    [self.floatingButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.floatingButton addTarget:self action:@selector(toggleButton) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self.floatingButton addGestureRecognizer:pan];

    [self.view addSubview:self.floatingButton];
    [self updateButtonAppearance];
}

- (void)updateButtonAppearance {
    if (self.isOn) {
        self.floatingButton.backgroundColor = [UIColor systemGreenColor];
        [self.floatingButton setTitle:@"BẬT" forState:UIControlStateNormal];
        self.floatingButton.accessibilityLabel = @"Nút đang bật";
    } else {
        self.floatingButton.backgroundColor = [UIColor systemRedColor];
        [self.floatingButton setTitle:@"TẮT" forState:UIControlStateNormal];
        self.floatingButton.accessibilityLabel = @"Nút đang tắt";
    }
    [[NSUserDefaults standardUserDefaults] setBool:self.isOn forKey:@"NutNoiIsOn"];
}

- (void)toggleButton {
    self.isOn = !self.isOn;
    [self updateButtonAppearance];
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *view = gesture.view;
    UIView *superview = view.superview;
    if (!superview) {
        return;
    }
    CGPoint translation = [gesture translationInView:superview];
    CGPoint center = CGPointMake(view.center.x + translation.x, view.center.y + translation.y);

    CGFloat half = CGRectGetWidth(view.bounds) / 2.0;
    CGFloat minX = half + 8.0;
    CGFloat maxX = CGRectGetWidth(superview.bounds) - half - 8.0;
    CGFloat minY = half + 8.0;
    CGFloat maxY = CGRectGetHeight(superview.bounds) - half - 8.0;
    center.x = MAX(minX, MIN(center.x, maxX));
    center.y = MAX(minY, MIN(center.y, maxY));

    view.center = center;
    [gesture setTranslation:CGPointZero inView:superview];
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [[RootViewController alloc] init];
    self.window.backgroundColor = [UIColor whiteColor];
    [self.window makeKeyAndVisible];
    return YES;
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
