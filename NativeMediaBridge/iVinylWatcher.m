#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <libproc.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <string.h>
#include <sys/wait.h>
#include "MediaClassifier.h"

extern char **environ;

typedef void (*MRGetNowPlayingInfoFn)(dispatch_queue_t queue, void (^reply)(NSDictionary *info));
typedef void (*MRGetNowPlayingClientFn)(dispatch_queue_t queue, void (^reply)(id client));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t queue, void (^reply)(BOOL isPlaying));
typedef void (*MRGetPIDFn)(dispatch_queue_t queue, void (^reply)(int pid));
typedef void (*MRRegisterFn)(dispatch_queue_t queue);
typedef NSString *(*MRClientStrFn)(id client);
typedef int (*MRClientPidFn)(id client);

static void *gMR = NULL;
static MRGetNowPlayingInfoFn pGetNowPlayingInfo = NULL;
static MRGetNowPlayingClientFn pGetNowPlayingClient = NULL;
static MRGetIsPlayingFn pGetIsPlaying = NULL;
static MRGetPIDFn pGetPID = NULL;
static MRRegisterFn pRegister = NULL;
static MRClientStrFn pClientBundleID = NULL;
static MRClientStrFn pClientParentBundleID = NULL;
static MRClientStrFn pClientDisplayName = NULL;
static MRClientPidFn pClientPID = NULL;

static dispatch_queue_t gWorkQueue = NULL;
static dispatch_source_t gExitSource = nil;
static dispatch_block_t gPendingEvalBlock = nil;
static pid_t gWatchedVinylPID = 0;

static BOOL gManualQuitSuppressed = NO;
static NSString *gSuppressedTrackSig = nil;
static CFAbsoluteTime gLastLaunchTime = 0.0;
static NSString *gAppBundlePath = nil;

static NSString *LoadMRStringConstant(const char *symbolName) {
    if (!gMR) return nil;
    void **ptr = (void **)dlsym(gMR, symbolName);
    if (ptr && *ptr) {
        return (__bridge NSString *)(*ptr);
    }
    return nil;
}

static void vinyl_watcher_entry_marker(void);

static NSString *ResolveHostAppBundlePath(void) {
    Dl_info dlInfo;
    if (dladdr((const void *)vinyl_watcher_entry_marker, &dlInfo) != 0 && dlInfo.dli_fname != NULL) {
        char resolved[PATH_MAX];
        const char *src = realpath(dlInfo.dli_fname, resolved) ? resolved : dlInfo.dli_fname;
        NSString *path = [NSString stringWithUTF8String:src];
        // Expected layout: <Bundle>/iVinyl.app/Contents/Resources/libVinylWatcher.dylib
        NSString *appDir = [[[path stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        if ([appDir.pathExtension isEqualToString:@"app"] && [[NSFileManager defaultManager] fileExistsAtPath:appDir]) {
            return appDir;
        }
    }
    return @"/Applications/iVinyl.app";
}

static pid_t FindRunningVinylPID(void) {
    int count = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (count <= 0) return 0;
    size_t bufSize = (size_t)count * sizeof(pid_t) + 64 * sizeof(pid_t);
    pid_t *pids = (pid_t *)malloc(bufSize);
    if (!pids) return 0;
    int actualBytes = proc_listpids(PROC_ALL_PIDS, 0, pids, (int)bufSize);
    int n = actualBytes / (int)sizeof(pid_t);
    pid_t found = 0;
    char pathbuf[PROC_PIDPATHINFO_MAXSIZE];
    const char *suffix = "/Contents/MacOS/iVinyl";
    size_t slen = strlen(suffix);
    for (int i = 0; i < n; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        if (proc_pidpath(pid, pathbuf, sizeof(pathbuf)) > 0) {
            size_t plen = strlen(pathbuf);
            if (plen >= slen && strcmp(pathbuf + plen - slen, suffix) == 0) {
                found = pid;
                break;
            }
        }
    }
    free(pids);
    return found;
}

static void WatchVinylProcessExit(pid_t pid) {
    if (pid <= 0) return;
    if (gWatchedVinylPID == pid && gExitSource != nil) return;
    if (gExitSource) {
        dispatch_source_cancel(gExitSource);
        gExitSource = nil;
    }
    gWatchedVinylPID = pid;
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, gWorkQueue);
    if (!src) return;
    gExitSource = src;
    dispatch_source_set_event_handler(src, ^{
        dispatch_source_cancel(src);
        if (gExitSource == src) {
            gExitSource = nil;
            gWatchedVinylPID = 0;
        }
    });
    dispatch_resume(src);
}

static void SpawnVinylInBackground(void) {
    if (!gAppBundlePath || ![[NSFileManager defaultManager] fileExistsAtPath:gAppBundlePath]) {
        return;
    }
    const char *appArg = gAppBundlePath.UTF8String;
    const char *argv[] = { "/usr/bin/open", "-g", appArg, "--args", "--auto-launched", NULL };
    pid_t child = 0;
    int rc = posix_spawn(&child, "/usr/bin/open", NULL, NULL, (char *const *)argv, environ);
    if (rc == 0 && child > 0) {
        int status = 0;
        waitpid(child, &status, 0);
        // Attach exit monitor once launched so MediaRemote work drops to zero while app is alive
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.40 * NSEC_PER_SEC)), gWorkQueue, ^{
            pid_t pid = FindRunningVinylPID();
            if (pid > 0) {
                WatchVinylProcessExit(pid);
            }
        });
    }
}

static void EvaluateNowPlayingAndWakeIfNeeded(void) {
    if (!pGetNowPlayingInfo) return;

    // While iVinyl.app is running, its own MediaBridge handles everything cleanly with zero redundant work here
    if (gWatchedVinylPID > 0) {
        return;
    }
    pid_t existing = FindRunningVinylPID();
    if (existing > 0) {
        WatchVinylProcessExit(existing);
        return;
    }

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
        double rate = 0.0;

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
            } else if ([k isEqualToString:@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] && [val isKindOfClass:[NSNumber class]]) {
                rate = [val doubleValue];
            }
        }

        NSString *resolvedBundle = capturedParentBundleID.length > 0 ? capturedParentBundleID : capturedBundleID;
        NSString *resolvedName = capturedAppName ?: @"";
        if (resolvedName.length == 0 && capturedPID > 0) {
            char procPath[PROC_PIDPATHINFO_MAXSIZE];
            if (proc_pidpath(capturedPID, procPath, sizeof(procPath)) > 0) {
                resolvedName = [[NSString stringWithUTF8String:procPath] lastPathComponent] ?: @"";
            }
        }

        BOOL hasExplicitRate = (capturedInfo[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] != nil);
        BOOL effectivePlaying = pGetIsPlaying
            ? (capturedPlaying && (!hasExplicitRate || rate > 0.01))
            : (rate > 0.01);

        NSString *sig = [NSString stringWithFormat:@"%@|%@", title ?: @"", artist ?: @""];

        if (!effectivePlaying || title.length == 0) {
            // Playback stopped or paused -> clear manual quit suppression so next Play wakes iVinyl
            gManualQuitSuppressed = NO;
            gSuppressedTrackSig = nil;
            return;
        }

        if (gManualQuitSuppressed) {
            if ([sig isEqualToString:(gSuppressedTrackSig ?: @"")]) {
                return;
            }
            gManualQuitSuppressed = NO;
            gSuppressedTrackSig = nil;
        }

        if (ivinyl_is_non_music_media(
                resolvedBundle.UTF8String,
                resolvedName.UTF8String,
                title.UTF8String,
                artist.UTF8String,
                album.UTF8String,
                duration
            )) {
            return;
        }

        if (FindRunningVinylPID() > 0) {
            return;
        }

        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - gLastLaunchTime < 4.0) {
            return;
        }
        gLastLaunchTime = now;
        NSLog(@"iVinylWatcher: launching %@ for song '%@'", gAppBundlePath, title);
        SpawnVinylInBackground();
    });
}

static void ScheduleEvaluate(double delaySeconds) {
    dispatch_async(gWorkQueue, ^{
        if (gWatchedVinylPID > 0) {
            return;
        }
        if (gPendingEvalBlock) {
            dispatch_block_cancel(gPendingEvalBlock);
            gPendingEvalBlock = nil;
        }
        dispatch_block_t block = dispatch_block_create(0, ^{
            gPendingEvalBlock = nil;
            EvaluateNowPlayingAndWakeIfNeeded();
        });
        gPendingEvalBlock = block;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySeconds * NSEC_PER_SEC)), gWorkQueue, block);
    });
}

static void DarwinNotifyCallback(
    CFNotificationCenterRef center,
    void *observer,
    CFNotificationName name,
    const void *object,
    CFDictionaryRef userInfo
) {
    (void)center;
    (void)observer;
    (void)object;
    (void)userInfo;
    NSString *notifName = (__bridge NSString *)name;
    if ([notifName isEqualToString:@"com.armank.vinyl.manualQuit"]) {
        dispatch_async(gWorkQueue, ^{
            gManualQuitSuppressed = YES;
            // Capture current track info so suppression stays scoped to this playing track session
            if (pGetNowPlayingInfo) {
                pGetNowPlayingInfo(gWorkQueue, ^(NSDictionary *info) {
                    NSString *t = [info[@"kMRMediaRemoteNowPlayingInfoTitle"] isKindOfClass:[NSString class]] ? info[@"kMRMediaRemoteNowPlayingInfoTitle"] : @"";
                    NSString *a = [info[@"kMRMediaRemoteNowPlayingInfoArtist"] isKindOfClass:[NSString class]] ? info[@"kMRMediaRemoteNowPlayingInfoArtist"] : @"";
                    gSuppressedTrackSig = [NSString stringWithFormat:@"%@|%@", t, a];
                });
            }
        });
    } else if ([notifName isEqualToString:@"com.armank.vinyl.appLaunched"]) {
        dispatch_async(gWorkQueue, ^{
            gManualQuitSuppressed = NO;
            gSuppressedTrackSig = nil;
            pid_t pid = FindRunningVinylPID();
            if (pid > 0) {
                WatchVinylProcessExit(pid);
            }
        });
    }
}

static void vinyl_watcher_entry_marker(void) {}

__attribute__((visibility("default")))
void vinyl_watcher_run(void *arg1, void *arg2) {
    (void)arg1;
    (void)arg2;
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);

        gAppBundlePath = ResolveHostAppBundlePath();
        gWorkQueue = dispatch_queue_create("com.armank.vinyl.watcher.queue", DISPATCH_QUEUE_SERIAL);

        gMR = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (!gMR) {
            return;
        }

        pGetNowPlayingInfo = (MRGetNowPlayingInfoFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingInfo");
        pGetNowPlayingClient = (MRGetNowPlayingClientFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingClient");
        pGetIsPlaying = (MRGetIsPlayingFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        pGetPID = (MRGetPIDFn)dlsym(gMR, "MRMediaRemoteGetNowPlayingApplicationPID");
        pRegister = (MRRegisterFn)dlsym(gMR, "MRMediaRemoteRegisterForNowPlayingNotifications");
        pClientBundleID = (MRClientStrFn)dlsym(gMR, "MRNowPlayingClientGetBundleIdentifier");
        pClientParentBundleID = (MRClientStrFn)dlsym(gMR, "MRNowPlayingClientGetParentAppBundleIdentifier");
        pClientDisplayName = (MRClientStrFn)dlsym(gMR, "MRNowPlayingClientGetDisplayName");
        pClientPID = (MRClientPidFn)dlsym(gMR, "MRNowPlayingClientGetProcessIdentifier");

        pid_t currentPID = FindRunningVinylPID();
        if (currentPID > 0) {
            WatchVinylProcessExit(currentPID);
        }

        if (pRegister) {
            pRegister(dispatch_get_main_queue());
        }

        NSString *infoNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingInfoDidChangeNotification");
        NSString *playNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification");
        NSString *appNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingApplicationDidChangeNotification");
        NSString *clientNotif = LoadMRStringConstant("kMRMediaRemoteNowPlayingApplicationClientStateDidChange");

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSArray<NSString *> *notifNames = @[
            infoNotif ?: @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            playNotif ?: @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            appNotif ?: @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            clientNotif ?: @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange"
        ];
        for (NSString *name in notifNames) {
            [nc addObserverForName:name object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
                ScheduleEvaluate(0.08);
            }];
        }

        // Instant wake hook for Apple Music & Spotify state changes before MediaRemote coalescing finishes
        NSDistributedNotificationCenter *dnc = [NSDistributedNotificationCenter defaultCenter];
        for (NSString *dname in @[@"com.apple.Music.playerInfo", @"com.spotify.client.PlaybackStateChanged"]) {
            [dnc addObserverForName:dname object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
                ScheduleEvaluate(0.06);
            }];
        }

        CFNotificationCenterRef darwinCenter = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(
            darwinCenter,
            NULL,
            DarwinNotifyCallback,
            CFSTR("com.armank.vinyl.manualQuit"),
            NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately
        );
        CFNotificationCenterAddObserver(
            darwinCenter,
            NULL,
            DarwinNotifyCallback,
            CFSTR("com.armank.vinyl.appLaunched"),
            NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately
        );

        // One-shot startup check in case a song is already playing when watcher starts
        ScheduleEvaluate(0.15);

        CFRunLoopRun();
    }
}
