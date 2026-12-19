// NutNoiDelay.tweak (v4 - TrollFools edition)
//
// Injected into Free Fire via TrollFools + TrollStore (no jailbreak needed).
// Delays outgoing UDP/TCP data by 300ms, default ON, with a small floating
// button inside the game to toggle it. Writes a log into the game's
// Documents folder so the desktop side can verify.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <sys/socket.h>
#import <notify.h>
#import <unistd.h>

static BOOL nnDelayEnabled = YES;
static uint64_t nnHitCount = 0;
static UIWindow *nnBallWindow;

static void NNFileLog(NSString *msg) {
    @autoreleasepool {
        NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (!dir) return;
        NSString *path = [dir stringByAppendingPathComponent:@"NutNoiDelay.log"];
        FILE *fp = fopen(path.fileSystemRepresentation, "a");
        if (!fp) return;
        fprintf(fp, "%s\n", msg.UTF8String);
        fclose(fp);
    }
}

static BOOL NNShouldDelay(void) {
    if (!nnDelayEnabled) return NO;
    usleep(300000); // 300ms
    nnHitCount++;
    if (nnHitCount == 1 || nnHitCount % 50 == 0) {
        NNFileLog([NSString stringWithFormat:@"delayed hits=%llu", nnHitCount]);
    }
    return YES;
}

static ssize_t (*orig_sendto)(int fd, const void *buf, size_t len, int flags,
                              const struct sockaddr *dest, socklen_t addrlen);
static ssize_t my_sendto(int fd, const void *buf, size_t len, int flags,
                         const struct sockaddr *dest, socklen_t addrlen) {
    NNShouldDelay();
    return orig_sendto(fd, buf, len, flags, dest, addrlen);
}

static ssize_t (*orig_send)(int fd, const void *buf, size_t len, int flags);
static ssize_t my_send(int fd, const void *buf, size_t len, int flags) {
    NNShouldDelay();
    return orig_send(fd, buf, len, flags);
}

static ssize_t (*orig_sendmsg)(int fd, const struct msghdr *msg, int flags);
static ssize_t my_sendmsg(int fd, const struct msghdr *msg, int flags) {
    NNShouldDelay();
    return orig_sendmsg(fd, msg, flags);
}

static ssize_t (*orig_write)(int fd, const void *buf, size_t count);
static ssize_t my_write(int fd, const void *buf, size_t count) {
    int type = 0;
    socklen_t tlen = sizeof(type);
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &tlen) == 0 &&
        (type == SOCK_DGRAM || type == SOCK_STREAM)) {
        NNShouldDelay();
    }
    return orig_write(fd, buf, count);
}

@interface NNBallController : UIViewController
@end

@implementation NNBallController {
    UIButton *_button;
    UILabel *_label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    _button = [UIButton buttonWithType:UIButtonTypeCustom];
    _button.frame = CGRectMake(0, 0, 56, 56);
    _button.layer.cornerRadius = 28;
    _button.layer.shadowColor = UIColor.blackColor.CGColor;
    _button.layer.shadowOpacity = 0.3;
    _button.layer.shadowRadius = 4;
    _button.layer.shadowOffset = CGSizeMake(0, 2);
    _label = [[UILabel alloc] initWithFrame:_button.bounds];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.font = [UIFont boldSystemFontOfSize:11];
    _label.textColor = UIColor.whiteColor;
    _label.userInteractionEnabled = NO;
    [_button addSubview:_label];
    [_button addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [_button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    [self.view addSubview:_button];
    [self updateLook];
}

- (void)updateLook {
    _button.backgroundColor = nnDelayEnabled ? UIColor.systemGreenColor : UIColor.systemRedColor;
    _label.text = nnDelayEnabled ? @"LAG\nON" : @"LAG\nOFF";
    _label.numberOfLines = 2;
}

- (void)toggle {
    nnDelayEnabled = !nnDelayEnabled;
    NNFileLog([NSString stringWithFormat:@"button -> %d", nnDelayEnabled]);
    [self updateLook];
}

- (void)pan:(UIPanGestureRecognizer *)g {
    UIView *v = g.view;
    CGPoint p = [g translationInView:v.superview];
    v.center = CGPointMake(v.center.x + p.x, v.center.y + p.y);
    [g setTranslation:CGPointZero inView:v.superview];
}
@end

static void NNSetupFloatingButton(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (nnBallWindow) return;
        CGRect screen = UIScreen.mainScreen.bounds;
        nnBallWindow = [[UIWindow alloc] initWithFrame:CGRectMake(screen.size.width - 90, 120, 56, 56)];
        nnBallWindow.windowLevel = UIWindowLevelAlert + 1000;
        nnBallWindow.rootViewController = [[NNBallController alloc] init];
        nnBallWindow.hidden = NO;
        NNFileLog(@"floating button shown");
    });
}

__attribute__((constructor)) static void NutNoiDelayInit(void) {
    NNFileLog([NSString stringWithFormat:@"loaded into %@", NSProcessInfo.processInfo.processName]);
    MSHookFunction((void *)sendto, (void *)my_sendto, (void **)&orig_sendto);
    MSHookFunction((void *)send, (void *)my_send, (void **)&orig_send);
    MSHookFunction((void *)sendmsg, (void *)my_sendmsg, (void **)&orig_sendmsg);
    MSHookFunction((void *)write, (void *)my_write, (void **)&orig_write);
    NNSetupFloatingButton();
}
