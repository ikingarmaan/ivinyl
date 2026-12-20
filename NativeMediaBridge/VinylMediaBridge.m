#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <pthread.h>
#include <CommonCrypto/CommonDigest.h>

typedef void (*MRGetNowPlayingInfoFn)(dispatch_queue_t queue, void (^reply)(NSDictionary *info));
typedef void (*MRGetNowPlayingClientFn)(dispatch_queue_t queue, void (^reply)(id client));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t queue, void (^reply)(BOOL isPlaying));
typedef void (*MRGetPIDFn)(dispatch_queue_t queue, void (^reply)(int pid));
typedef void (*MRRegisterFn)(dispatch_queue_t queue);
typedef BOOL (*MRSendCommandFn)(unsigned int command, id userInfo);
typedef void (*MRSetElapsedTimeFn)(double elapsedTime);
typedef NSString *(*MRClientStrFn)(id client);
typedef int (*MRClientPidFn)(id client);

static void *gMR = NULL;
static MRGetNowPlayingInfoFn pGetNowPlayingInfo = NULL;
static MRGetNowPlayingClientFn pGetNowPlayingClient = NULL;
static MRGetIsPlayingFn pGetIsPlaying = NULL;
static MRGetPIDFn pGetPID = NULL;
static MRRegisterFn pRegister = NULL;
static MRSendCommandFn pSendCommand = NULL;
static MRSetElapsedTimeFn pSetElapsedTime = NULL;
static MRClientStrFn pClientBundleID = NULL;
static MRClientStrFn pClientParentBundleID = NULL;
static MRClientStrFn pClientDisplayName = NULL;
static MRClientPidFn pClientPID = NULL;

static NSString *gInfoDidChangeNotif = nil;
static NSString *gIsPlayingDidChangeNotif = nil;
static NSString *gAppDidChangeNotif = nil;
static NSString *gClientStateDidChangeNotif = nil;

static dispatch_queue_t gWorkQueue = NULL;
static NSString *gLastArtworkHash = nil;
static NSString *gLastPayloadHash = nil;
static BOOL gPendingRefresh = NO;
static BOOL gLastKnownPlaying = NO;

static NSString *LoadMRStringConstant(const char *symbolName) {
    if (!gMR) return nil;
    void **ptr = (void **)dlsym(gMR, symbolName);
    if (ptr && *ptr) {
        return (__bridge NSString *)(*ptr);
    }
    return nil;
}

static NSString *SHA256Hex(NSData *data) {
    if (!data || data.length == 0) return @"";
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", hash[i]];
    }
    return hex;
}

static void EmitJSON(NSDictionary *dict) {
    NSError *err = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&err];
    if (!jsonData || err) return;
    NSString *line = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
    if (!line) return;
    @synchronized([NSProcessInfo processInfo]) {
        fwrite(line.UTF8String, 1, strlen(line.UTF8String), stdout);
        fputc('\n', stdout);
        fflush(stdout);
    }
}

static void FetchAndEmitNowPlaying(BOOL forceArtwork) {
    if (!pGetNowPlayingInfo) return;

    dispatch_group_t group = dispatch_group_create();
    __block NSDictionary *capturedInfo = nil;
    __block BOOL capturedPlaying = NO;
    __block int capturedPID = 0;
    __block NSString *capturedBundleID = @"";
    __block NSString *capturedParentBundleID = @"";
    __block NSString *capturedAppName = @"";

    dispatch_group_enter(group);
    pGetNowPlayingInfo(gWorkQueue, ^(NSDictionary *info) {
        capturedInfo = info ? [info copy] : @{};
        dispatch_group_leave(group);
    });

    if (pGetIsPlaying) {
        dispatch_group_enter(group);
        pGetIsPlaying(gWorkQueue, ^(BOOL isPlaying) {
            capturedPlaying = isPlaying;
            dispatch_group_leave(group);
        });
    }

    if (pGetPID) {
        dispatch_group_enter(group);
        pGetPID(gWorkQueue, ^(int pid) {
            capturedPID = pid;
            dispatch_group_leave(group);
        });
    }

    if (pGetNowPlayingClient) {
        dispatch_group_enter(group);
        pGetNowPlayingClient(gWorkQueue, ^(id client) {
            if (client) {
                if (pClientBundleID) {
                    NSString *b = pClientBundleID(client);
                    if ([b isKindOfClass:[NSString class]]) capturedBundleID = [b copy];
                }
                if (pClientParentBundleID) {
                    NSString *pb = pClientParentBundleID(client);
                    if ([pb isKindOfClass:[NSString class]]) capturedParentBundleID = [pb copy];
                }
                if (pClientDisplayName) {
                    NSString *dn = pClientDisplayName(client);
                    if ([dn isKindOfClass:[NSString class]]) capturedAppName = [dn copy];
                }
                if (capturedPID == 0 && pClientPID) {
                    capturedPID = pClientPID(client);
                }
            }
            dispatch_group_leave(group);
        });
    }

    dispatch_group_notify(group, gWorkQueue, ^{
        NSString *title = @"";
        NSString *artist = @"";
        NSString *album = @"";
        double duration = 0.0;
        double elapsed = 0.0;
        double rate = 0.0;
        double timestamp = [[NSDate date] timeIntervalSince1970];
        NSData *artworkData = nil;

        for (id keyObj in capturedInfo) {
            if (![keyObj isKindOfClass:[NSString class]]) continue;
            NSString *k = (NSString *)keyObj;
            id val = capturedInfo[k];
            if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoTitle"] && [val isKindOfClass:[NSString class]]) {
                title = val;
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoArtist"] && [val isKindOfClass:[NSString class]]) {
                artist = val;
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoAlbum"] && [val isKindOfClass:[NSString class]]) {
                album = val;
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoDuration"] && [val isKindOfClass:[NSNumber class]]) {
                duration = [val doubleValue];
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoElapsedTime"] && [val isKindOfClass:[NSNumber class]]) {
                elapsed = [val doubleValue];
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] && [val isKindOfClass:[NSNumber class]]) {
                rate = [val doubleValue];
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoTimestamp"] && [val isKindOfClass:[NSDate class]]) {
                timestamp = [(NSDate *)val timeIntervalSince1970];
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoArtworkData"] && [val isKindOfClass:[NSData class]]) {
                artworkData = (NSData *)val;
            }
        }

        // Resolve parent app name/bundle via NSRunningApplication if available
        NSString *resolvedBundle = capturedParentBundleID.length > 0 ? capturedParentBundleID : capturedBundleID;
        NSString *resolvedName = capturedAppName;
        if (capturedPID > 0) {
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:capturedPID];
            if (app) {
                if (resolvedBundle.length == 0 && app.bundleIdentifier.length > 0) {
                    resolvedBundle = app.bundleIdentifier;
                }
                if (resolvedName.length == 0 && app.localizedName.length > 0) {
                    resolvedName = app.localizedName;
                }
            }
        }

        BOOL hasExplicitRate = (capturedInfo[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] != nil);
        BOOL effectivePlaying = pGetIsPlaying
            ? (capturedPlaying && (!hasExplicitRate || rate > 0.01))
            : (rate > 0.01);
        gLastKnownPlaying = effectivePlaying;
        NSString *artworkHash = artworkData.length > 0 ? SHA256Hex(artworkData) : @"";
        BOOL includeArtwork = forceArtwork || ![artworkHash isEqualToString:(gLastArtworkHash ?: @"")];
        if (artworkHash.length == 0 && gLastArtworkHash.length > 0) {
            includeArtwork = YES; // explicitly signal cleared artwork
        }

        NSMutableDictionary *payload = [NSMutableDictionary dictionary];
        payload[@"hasTrack"] = @(title.length > 0);
        payload[@"title"] = title ?: @"";
        payload[@"artist"] = artist ?: @"";
        payload[@"album"] = album ?: @"";
        payload[@"duration"] = @(isfinite(duration) ? duration : 0.0);
        payload[@"elapsed"] = @(isfinite(elapsed) ? elapsed : 0.0);
        payload[@"rate"] = @(isfinite(rate) ? rate : 0.0);
        payload[@"timestamp"] = @(isfinite(timestamp) ? timestamp : 0.0);
        payload[@"playing"] = @(effectivePlaying);
        payload[@"pid"] = @(capturedPID);
        payload[@"bundleId"] = resolvedBundle ?: @"";
        payload[@"appName"] = resolvedName ?: @"";
        payload[@"artworkHash"] = artworkHash;
        if (includeArtwork) {
            payload[@"artworkUpdated"] = @YES;
            payload[@"artworkBase64"] = artworkData.length > 0 ? [artworkData base64EncodedStringWithOptions:0] : @"";
            gLastArtworkHash = artworkHash;
        } else {
            payload[@"artworkUpdated"] = @NO;
        }

        // Include rounded timestamp so restarts/seeks back to the same anchor elapsed (e.g. 0.0s) are never deduplicated away.
        double tsVal = [payload[@"timestamp"] doubleValue];
        NSString *dedupKey = [NSString stringWithFormat:@"%@|%@|%@|%.3f|%.3f|%.2f|%.2f|%d|%@|%@",
                              title, artist, album, duration, elapsed, tsVal, rate, effectivePlaying ? 1 : 0, resolvedBundle, artworkHash];
        if (!forceArtwork && [dedupKey isEqualToString:(gLastPayloadHash ?: @"")]) {
            return;
        }
        gLastPayloadHash = dedupKey;
        EmitJSON(payload);
    });
}

static void ScheduleRefresh(BOOL forceArtwork) {
    dispatch_async(gWorkQueue, ^{
        if (gPendingRefresh && !forceArtwork) return;
        gPendingRefresh = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40 * NSEC_PER_MSEC)), gWorkQueue, ^{
            gPendingRefresh = NO;
            FetchAndEmitNowPlaying(forceArtwork);
        });
    });
}

static void *StdinCommandLoop(void *arg) {
    char buf[1024];
    while (fgets(buf, sizeof(buf), stdin) != NULL) {
        size_t len = strlen(buf);
        while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r')) {
            buf[--len] = '\0';
        }
        if (len == 0) continue;

        if (strcmp(buf, "refresh") == 0) {
            dispatch_async(gWorkQueue, ^{ FetchAndEmitNowPlaying(YES); });
        } else if (strcmp(buf, "toggle") == 0 && pSendCommand) {
            pSendCommand(2, nil); // kMRTogglePlayPause
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.14 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
        } else if (strcmp(buf, "play") == 0 && pSendCommand) {
            pSendCommand(0, nil); // kMRPlay
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.14 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
        } else if (strcmp(buf, "pause") == 0 && pSendCommand) {
            pSendCommand(1, nil); // kMRPause
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.14 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.42 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
        } else if (strcmp(buf, "next") == 0 && pSendCommand) {
            pSendCommand(4, nil); // kMRNextTrack
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
        } else if (strcmp(buf, "previous") == 0 && pSendCommand) {
            pSendCommand(5, nil); // kMRPreviousTrack
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
        } else if (strncmp(buf, "seek ", 5) == 0 && pSetElapsedTime) {
            double pos = atof(buf + 5);
            pSetElapsedTime(pos);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), gWorkQueue, ^{
                FetchAndEmitNowPlaying(NO);
            });
        }
    }
    // Parent closed stdin -> exit cleanly so we never orphan.
    _exit(0);
    return NULL;
}

__attribute__((visibility("default")))
void vinyl_media_bridge_run(void *arg1, void *arg2) {
    (void)arg1;
    (void)arg2;
    @autoreleasepool {
        gMR = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (!gMR) {
            EmitJSON(@{@"error": @"Failed to load MediaRemote"});
            return;
        }

        pGetNowPlayingInfo = (MRGetNowPlayingInfoFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingInfo");
        pGetNowPlayingClient = (MRGetNowPlayingClientFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingClient");
        pGetIsPlaying = (MRGetIsPlayingFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        pGetPID = (MRGetPIDFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingApplicationPID");
        pRegister = (MRRegisterFn)dlsym(gMR, "MRMediaRemoteRegisterForNowPlayingNotifications");
        pSendCommand = (MRSendCommandFn)dlsym(gMR, "MRMediaRemoteSendCommand");
        pSetElapsedTime = (MRSetElapsedTimeFn)dlsym(gMR, "MRMediaRemoteSetElapsedTime");
        pClientBundleID = (MRClientStrFn)dlsym(gMR, "MRNowPlayingClientGetBundleIdentifier");
        pClientParentBundleID = (MRClientStrFn)dlsym(gMR, "MRNowPlayingClientGetParentAppBundleIdentifier");
        pClientDisplayName = (MRClientStrFn)dlsym(gMR, "MRNowPlayingClientGetDisplayName");
        pClientPID = (MRClientPidFn)dlsym(gMR, "MRNowPlayingClientGetProcessIdentifier");

        gInfoDidChangeNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingInfoDidChangeNotification");
        gIsPlayingDidChangeNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification");
        gAppDidChangeNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingApplicationDidChangeNotification");
        gClientStateDidChangeNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingApplicationClientStateDidChange");

        gWorkQueue = dispatch_queue_create("com.vinyl.mediabridge", DISPATCH_QUEUE_SERIAL);

        if (pRegister) {
            pRegister(dispatch_get_main_queue());
        }

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSArray<NSString *> *notifNames = @[
            gInfoDidChangeNotif ?: @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            gIsPlayingDidChangeNotif ?: @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            gAppDidChangeNotif ?: @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            gClientStateDidChangeNotif ?: @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange"
        ];
        for (NSString *name in notifNames) {
            [nc addObserverForName:name object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
                ScheduleRefresh(NO);
            }];
        }

        pthread_t stdinThread;
        pthread_create(&stdinThread, NULL, StdinCommandLoop, NULL);
        pthread_detach(stdinThread);

        // Initial fetch + lightweight 1.2s elapsed-time drift sync ONLY while playing
        FetchAndEmitNowPlaying(YES);
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gWorkQueue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), (int64_t)(1.2 * NSEC_PER_SEC), 150 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer, ^{
            if (gLastKnownPlaying) {
                FetchAndEmitNowPlaying(NO);
            }
        });
        dispatch_resume(timer);

        CFRunLoopRun();
    }
}
