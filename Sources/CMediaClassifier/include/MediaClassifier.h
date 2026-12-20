#ifndef IVINYL_MEDIA_CLASSIFIER_H
#define IVINYL_MEDIA_CLASSIFIER_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Returns true if the current Now Playing metadata describes a movie, episode,
/// podcast, screencast, tutorial, or other non-song video that should NOT open iVinyl.
bool ivinyl_is_non_music_media(
    const char *bundle_id,
    const char *app_name,
    const char *title,
    const char *artist,
    const char *album,
    double duration_seconds
);

#ifdef __cplusplus
}
#endif

#endif /* IVINYL_MEDIA_CLASSIFIER_H */
