// NutNoiDelay.tweak (diagnostic v2)
//
// When NutNoi app is toggled ON, outgoing packets wait an extra 300ms.
// Toggle state arrives via Darwin notify state
// "com.ghost9086.nutnoi.delaystate" (posted by the NutNoi app).
//
// v2 adds: hooks on sendto/send/sendmsg/write (socket fds only for
// write), a "loaded" notify post at init, and a hit counter reported
// back via Darwin notify state "com.ghost9086.nutnoi.delayhits" so
// the NutNoi HUD log can show whether the game actually loads this
// tweak and how many packets got delayed.

#import <Foundation/Foundation.h>
#import <substrate.h>
#import <sys/socket.h>
#import <notify.h>
#import <unistd.h>

static BOOL nnDelayEnabled = NO;
static int nnToken = 0;
static int nnHitToken = 0;
static uint64_t nnHitCount = 0;

// Write a log into the host app's Documents dir so the desktop side can
// verify injection and hits by reading it over the device shell.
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

static void NNNoteHit(void) {
    nnHitCount++;
    if (nnHitCount % 10 == 0 && nnHitToken != 0) {
        notify_set_state(nnHitToken, nnHitCount);
        notify_post("com.ghost9086.nutnoi.delayhits");
    }
}

static BOOL NNShouldDelay(void) {
    if (!nnDelayEnabled) return NO;
    usleep(300000); // 300ms
    NNNoteHit();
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
    // Only delay writes to actual sockets, never files/pipes/stdout.
    int type = 0;
    socklen_t tlen = sizeof(type);
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &tlen) == 0 &&
        (type == SOCK_DGRAM || type == SOCK_STREAM)) {
        NNShouldDelay();
    }
    return orig_write(fd, buf, count);
}

__attribute__((constructor)) static void NutNoiDelayInit(void) {
    NNFileLog([NSString stringWithFormat:@"loaded into %@", [[NSProcessInfo processInfo] processName]]);
    MSHookFunction((void *)sendto, (void *)my_sendto, (void **)&orig_sendto);
    MSHookFunction((void *)send, (void *)my_send, (void **)&orig_send);
    MSHookFunction((void *)sendmsg, (void *)my_sendmsg, (void **)&orig_sendmsg);
    MSHookFunction((void *)write, (void *)my_write, (void **)&orig_write);

    // Report "loaded" to the HUD process (best effort, diagnostics only).
    int loadedToken = 0;
    if (notify_register_check("com.ghost9086.nutnoi.delayloaded", &loadedToken) == 0) {
        notify_set_state(loadedToken, 1);
    }
    notify_post("com.ghost9086.nutnoi.delayloaded");

    if (notify_register_check("com.ghost9086.nutnoi.delayhits", &nnHitToken) != 0) {
        nnHitToken = 0;
    }

    uint32_t res = notify_register_dispatch(
        "com.ghost9086.nutnoi.delaystate",
        &nnToken,
        dispatch_get_main_queue(),
        ^(int token) {
            uint64_t state = 0;
            if (notify_get_state(nnToken, &state) == 0) {
                nnDelayEnabled = (state != 0);
                NNFileLog([NSString stringWithFormat:@"delaystate -> %d", nnDelayEnabled]);
            }
        });

    if (res == 0) {
        uint64_t state = 0;
        if (notify_get_state(nnToken, &state) == 0) {
            nnDelayEnabled = (state != 0);
        }
    }
}
