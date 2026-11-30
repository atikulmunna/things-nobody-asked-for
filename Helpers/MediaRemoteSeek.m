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
