// NutNoiDelay.tweak
//
// Test tweak for Free Fire: when NutNoi app is toggled ON, every
// outgoing UDP/TCP packet via sendto() waits an extra 300ms before
// being sent. Toggle state arrives via Darwin notify state
// "com.ghost9086.nutnoi.delaystate" (posted by the NutNoi app).
//
// Note: this adds delay on the calling thread. If the game happens
// to call sendto() from its main thread, the UI will stutter.

#import <Foundation/Foundation.h>
#import <substrate.h>
#import <sys/socket.h>
#import <notify.h>
#import <unistd.h>

static BOOL nnDelayEnabled = NO;
static int nnToken = 0;

static ssize_t (*orig_sendto)(int fd, const void *buf, size_t len, int flags,
                              const struct sockaddr *dest, socklen_t addrlen);

static ssize_t my_sendto(int fd, const void *buf, size_t len, int flags,
                         const struct sockaddr *dest, socklen_t addrlen) {
    if (nnDelayEnabled) {
        usleep(300000); // 300ms
    }
    return orig_sendto(fd, buf, len, flags, dest, addrlen);
}

__attribute__((constructor)) static void NutNoiDelayInit(void) {
    MSHookFunction((void *)sendto, (void *)my_sendto, (void **)&orig_sendto);

    uint32_t res = notify_register_dispatch(
        "com.ghost9086.nutnoi.delaystate",
        &nnToken,
        dispatch_get_main_queue(),
        ^(int token) {
            uint64_t state = 0;
            if (notify_get_state(nnToken, &state) == 0) {
                nnDelayEnabled = (state != 0);
            }
        });

    if (res == 0) {
        uint64_t state = 0;
        if (notify_get_state(nnToken, &state) == 0) {
            nnDelayEnabled = (state != 0);
        }
    }
}
