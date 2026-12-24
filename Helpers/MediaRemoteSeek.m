// Seeks the now-playing app to a position. Loaded by the system `perl` (like MediaRemoteAdapter),
// since MediaRemote is restricted for third-party processes on recent macOS.
//
// MediaRemoteAdapter's `seek` uses MRMediaRemoteSetElapsedTime, which some players (Firefox) reject
// even though they accept the "seek to playback position" command itself. This sends that command.
//
// Usage: GLASSNOTCH_SEEK_SECONDS=42.5 perl -e '<loader>' MediaRemoteSeek.dylib
// Exits 0 when the command was accepted, 1 when it was not, 2 when MediaRemote is unavailable.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdlib.h>

// MRMediaRemoteCommandSeekToPlaybackPosition
static const int kSeekToPlaybackPosition = 24;

void glassnotch_seek(void) {
    void *mediaRemote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mediaRemote) exit(2);
    Boolean (*sendCommand)(int, CFDictionaryRef) = dlsym(mediaRemote, "MRMediaRemoteSendCommand");
    CFStringRef *positionKey = dlsym(mediaRemote, "kMRMediaRemoteOptionPlaybackPosition");
    const char *value = getenv("GLASSNOTCH_SEEK_SECONDS");
    if (!sendCommand || !positionKey || !value) exit(2);

    double seconds = atof(value);
    if (seconds < 0) seconds = 0;
    Boolean ok;
    @autoreleasepool {
        NSDictionary *options = @{ (__bridge NSString *)*positionKey: @(seconds) };
        ok = sendCommand(kSeekToPlaybackPosition, (__bridge CFDictionaryRef)options);
        // The command is delivered asynchronously; give it a moment before the process exits.
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
    }
    exit(ok ? 0 : 1);
}

// Makes an app macOS's current player again, so commands (the notch's and the keyboard's media
// keys) reach it. A notification sound (WhatsApp's ping) becomes the current player when it plays
// and keeps that role after it ends, so music in another app can't be controlled.
//
// It takes two runs. "set" overrides the now-playing app, waits until the app is current, and exits
// with the override still on; "clear" (a new process) turns the override off. Clearing it from the
// process that set it hands the role straight back to the sound; after that process has exited, the
// chosen app stays current.
//
// Usage: GLASSNOTCH_ELECT_STEP=set|clear GLASSNOTCH_ELECT_APP=org.mozilla.firefox GLASSNOTCH_ELECT_PID=123
//        perl -e '<loader>' MediaRemoteSeek.dylib
// Exits 0 when that pid is current at the end, 1 when it is not, 2 when MediaRemote is unavailable.
static int glassnotch_current_pid(void *mediaRemote) {
    void (*getPID)(dispatch_queue_t, void (^)(int)) = dlsym(mediaRemote, "MRMediaRemoteGetNowPlayingApplicationPID");
    if (!getPID) return -1;
    __block int result = -1;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    getPID(dispatch_get_global_queue(0, 0), ^(int pid) { result = pid; dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return result;
}

void glassnotch_elect(void) {
    void *mediaRemote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mediaRemote) exit(2);
    void (*setEnabled)(Boolean) = dlsym(mediaRemote, "MRMediaRemoteSetNowPlayingApplicationOverrideEnabled");
    void (*setApp)(CFStringRef) = dlsym(mediaRemote, "MRMediaRemoteSetOverriddenNowPlayingApplication");
    const char *step = getenv("GLASSNOTCH_ELECT_STEP"), *app = getenv("GLASSNOTCH_ELECT_APP"), *pidText = getenv("GLASSNOTCH_ELECT_PID");
    if (!setEnabled || !setApp || !step || !pidText) exit(2);
    int pid = atoi(pidText);
    @autoreleasepool {
        if (strcmp(step, "set") == 0) {
            if (!app) exit(2);
            setEnabled(true);
            setApp((__bridge CFStringRef)[NSString stringWithUTF8String:app]);
            for (int i = 0; i < 20 && glassnotch_current_pid(mediaRemote) != pid; i++) {
                [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
            }
        } else {
            setApp(NULL);
            setEnabled(false);
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        }
    }
    exit(glassnotch_current_pid(mediaRemote) == pid ? 0 : 1);
}
