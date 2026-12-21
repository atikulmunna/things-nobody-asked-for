// Streams every now-playing app, not just the one macOS considers current. Loaded by the system
// `perl` (like MediaRemoteAdapter), since MediaRemote is restricted for third-party processes.
//
// Reading works for all players. Commands don't: mediaremoted drops the player named in a command
// unless the sender holds an Apple-only entitlement, and gives the command to the current player.
//
// Prints one JSON object per line whenever something changes:
//   {"current": pid, "players": [{"pid", "bundle", "parent", "name", "playing", "title", "artist",
//    "album", "duration", "elapsed", "timestamp", "rate", "artwork"}]}
// Times are in seconds, `timestamp` since 1970. `artwork` (base64) is present only when it changed
// since the last line for that pid; "" means the player has none now.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <unistd.h>

@interface NSObject (GlassNotchMediaRemote)
+ (id)localOrigin;
- (instancetype)initWithOrigin:(id)origin client:(id)client player:(id)player;
- (instancetype)initWithPlayerPath:(id)path;
- (void)requestNowPlayingInfoOnQueue:(dispatch_queue_t)queue completion:(void (^)(NSDictionary *, NSError *))completion;
- (void)requestIsPlayingOnQueue:(dispatch_queue_t)queue completion:(void (^)(BOOL, NSError *))completion;
- (NSString *)bundleIdentifier;
- (NSString *)parentApplicationBundleIdentifier;
- (NSString *)displayName;
- (int)processIdentifier;
- (instancetype)initWithRange:(NSRange)range;
- (void)setArtworkWidth:(double)width;
- (void)setArtworkHeight:(double)height;
- (NSArray *)contentItems;
@end

static void *mediaRemote;
static void (*getClients)(dispatch_queue_t, void (^)(CFArrayRef));
static void (*getCurrent)(dispatch_queue_t, void (^)(id));
static void (*requestQueue)(id, id, dispatch_queue_t, void (^)(id, id));
static NSData *(*itemArtwork)(id);
static NSMutableDictionary<NSNumber *, NSData *> *sentArtwork;
/// The cover fetched for each player's track: {"track", "data", "tries"}.
static NSMutableDictionary<NSNumber *, NSDictionary *> *fetched;
static NSData *lastLine;
static BOOL reading, readAgain, scheduled;

static id value(NSDictionary *info, NSString *name) {
    return info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:name]];
}

/// Covers of players other than the current one aren't in their info; they have to be asked for.
/// Once per track, and a few times more while there's none (players add it a moment later).
static void fetchArtwork(NSMutableDictionary *player, id path, dispatch_group_t group) {
    if (player[@"artwork"] || !player[@"title"] || !requestQueue || !itemArtwork) return;
    NSNumber *pid = player[@"pid"];
    NSString *track = [NSString stringWithFormat:@"%@|%@|%@", player[@"title"], player[@"artist"], player[@"album"]];
    NSDictionary *known = [fetched[pid][@"track"] isEqual:track] ? fetched[pid] : nil;
    if ([known[@"data"] length]) { player[@"artwork"] = known[@"data"]; return; }
    int tries = [known[@"tries"] intValue];
    if (tries >= 5) return;
    fetched[pid] = @{ @"track": track, @"tries": @(tries + 1) };
    id request = [[NSClassFromString(@"MRPlaybackQueueRequest") alloc] initWithRange:NSMakeRange(0, 1)];
    [request setArtworkWidth:300];
    [request setArtworkHeight:300];
    dispatch_group_enter(group);
    requestQueue(request, path, dispatch_get_main_queue(), ^(id playbackQueue, id error) {
        id item = [playbackQueue contentItems].firstObject;
        NSData *data = item ? itemArtwork(item) : nil;
        if (data.length) {
            NSData *copy = [data copy];
            player[@"artwork"] = copy;
            fetched[pid] = @{ @"track": track, @"data": copy };
        }
        dispatch_group_leave(group);
    });
}

static void print(NSArray<NSMutableDictionary *> *players, int current) {
    NSMutableSet *alive = [NSMutableSet set];
    for (NSMutableDictionary *player in players) {
        NSNumber *pid = player[@"pid"];
        [alive addObject:pid];
        NSData *artwork = player[@"artwork"] ?: [NSData data];
        [player removeObjectForKey:@"artwork"];
        if (![artwork isEqual:sentArtwork[pid] ?: [NSData data]]) {
            sentArtwork[pid] = artwork;
            player[@"artwork"] = [artwork base64EncodedStringWithOptions:0];
        }
    }
    for (NSNumber *pid in sentArtwork.allKeys) if (![alive containsObject:pid]) [sentArtwork removeObjectForKey:pid];
    for (NSNumber *pid in fetched.allKeys) if (![alive containsObject:pid]) [fetched removeObjectForKey:pid];
    NSData *line = [NSJSONSerialization dataWithJSONObject:@{ @"current": @(current), @"players": players }
                                                   options:NSJSONWritingSortedKeys error:nil];
    if (!line || [line isEqual:lastLine]) return;
    lastLine = line;
    fwrite(line.bytes, 1, line.length, stdout);
    fputc('\n', stdout);
    if (fflush(stdout) != 0) exit(0);  // macToys is gone.
}

static void readPlayers(void) {
    if (reading) { readAgain = YES; return; }
    reading = YES;
    dispatch_queue_t queue = dispatch_get_main_queue();
    dispatch_group_t group = dispatch_group_create();
    NSMutableArray<NSMutableDictionary *> *players = [NSMutableArray array];
    __block int current = 0;

    dispatch_group_enter(group);
    getCurrent(queue, ^(id client) {
        if (client) current = [client processIdentifier];
        dispatch_group_leave(group);
    });
    dispatch_group_enter(group);
    getClients(queue, ^(CFArrayRef clients) {
        for (id client in (__bridge NSArray *)clients) {
            NSMutableDictionary *player = [NSMutableDictionary dictionary];
            player[@"pid"] = @([client processIdentifier]);
            player[@"bundle"] = [client bundleIdentifier] ?: @"";
            player[@"parent"] = [client parentApplicationBundleIdentifier];
            player[@"name"] = [client displayName];
            [players addObject:player];
            id path = [[NSClassFromString(@"MRPlayerPath") alloc] initWithOrigin:[NSClassFromString(@"MROrigin") localOrigin]
                                                                          client:client player:nil];
            id request = [[NSClassFromString(@"MRNowPlayingRequest") alloc] initWithPlayerPath:path];
            dispatch_group_enter(group);
            [request requestIsPlayingOnQueue:queue completion:^(BOOL playing, NSError *error) {
                player[@"playing"] = @(playing);
                dispatch_group_leave(group);
            }];
            dispatch_group_enter(group);
            [request requestNowPlayingInfoOnQueue:queue completion:^(NSDictionary *info, NSError *error) {
                (void)request;
                player[@"title"] = value(info, @"Title");
                player[@"artist"] = value(info, @"Artist");
                player[@"album"] = value(info, @"Album");
                player[@"duration"] = value(info, @"Duration");
                player[@"elapsed"] = value(info, @"ElapsedTime");
                player[@"rate"] = value(info, @"PlaybackRate");
                NSDate *timestamp = value(info, @"Timestamp");
                if (timestamp) player[@"timestamp"] = @(timestamp.timeIntervalSince1970);
                player[@"artwork"] = value(info, @"ArtworkData");
                for (NSString *key in @[@"duration", @"elapsed", @"rate"])  // JSON has no infinity (live streams).
                    if (player[key] && !isfinite([player[key] doubleValue])) [player removeObjectForKey:key];
                fetchArtwork(player, path, group);
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_leave(group);
    });

    __block BOOL finished = NO;
    void (^finish)(BOOL) = ^(BOOL complete) {
        if (finished) return;
        finished = YES;
        reading = NO;
        if (complete) print(players, current);
        if (readAgain) { readAgain = NO; readPlayers(); }
    };
    dispatch_group_notify(group, queue, ^{ finish(YES); });
    // A player that never answers must not stop the stream.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), queue, ^{ finish(NO); });
}

void glassnotch_players(void) {
    mediaRemote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mediaRemote) exit(2);
    getClients = dlsym(mediaRemote, "MRMediaRemoteGetNowPlayingClients");
    getCurrent = dlsym(mediaRemote, "MRMediaRemoteGetNowPlayingClient");
    void (*registerForNotifications)(dispatch_queue_t) = dlsym(mediaRemote, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (!getClients || !getCurrent || !registerForNotifications
        || !NSClassFromString(@"MRNowPlayingRequest") || !NSClassFromString(@"MRPlayerPath")) exit(2);
    requestQueue = dlsym(mediaRemote, "MRMediaRemoteRequestNowPlayingPlaybackQueueForPlayer");
    itemArtwork = dlsym(mediaRemote, "MRContentItemGetArtworkData");
    if (!NSClassFromString(@"MRPlaybackQueueRequest")) requestQueue = NULL;
    sentArtwork = [NSMutableDictionary dictionary];
    fetched = [NSMutableDictionary dictionary];

    // Quit with macToys, even if it crashed.
    dispatch_source_t parent = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, getppid(), DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(parent, ^{ exit(0); });
    dispatch_resume(parent);

    // Every MediaRemote notification means some player may have changed; several arrive at once.
    [NSNotificationCenter.defaultCenter addObserverForName:nil object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        if (![note.name containsString:@"kMR"] || scheduled) return;
        scheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            scheduled = NO;
            readPlayers();
        });
    }];
    registerForNotifications(dispatch_get_main_queue());
    readPlayers();
    [[NSRunLoop mainRunLoop] run];
    exit(0);
}
