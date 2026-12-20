#include "MediaClassifier.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

static void to_lower_copy(const char *src, char *dst, size_t dst_cap) {
    if (!dst || dst_cap == 0) return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    size_t i = 0;
    for (; src[i] != '\0' && i + 1 < dst_cap; i++) {
        dst[i] = (char)tolower((unsigned char)src[i]);
    }
    dst[i] = '\0';
}

static bool is_word_char(char c) {
    return isalnum((unsigned char)c) || c == '_';
}

static bool contains_substr(const char *haystack, const char *needle) {
    if (!haystack || !needle || !*needle) return false;
    return strstr(haystack, needle) != NULL;
}

static bool contains_phrase_bounded(const char *haystack, const char *phrase) {
    if (!haystack || !phrase || !*phrase) return false;
    size_t nlen = strlen(phrase);
    const char *p = haystack;
    while ((p = strstr(p, phrase)) != NULL) {
        bool left_ok = (p == haystack) || !is_word_char(p[-1]);
        bool right_ok = (p[nlen] == '\0') || !is_word_char(p[nlen]);
        if (left_ok && right_ok) {
            return true;
        }
        p += 1;
    }
    return false;
}

static bool contains_any_substr(const char *haystack, const char * const *terms, size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (contains_substr(haystack, terms[i])) return true;
    }
    return false;
}

static bool contains_any_bounded(const char *haystack, const char * const *terms, size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (contains_phrase_bounded(haystack, terms[i])) return true;
    }
    return false;
}

/// Detects TV episode tags like S01E02, S2 E10, 1x04, etc.
static bool contains_episode_code(const char *s) {
    if (!s) return false;
    for (size_t i = 0; s[i] != '\0'; i++) {
        // Check bounded 's' followed by 1-2 digits, optional whitespace/separator, 'e', 1-2 digits
        if (s[i] == 's' && (i == 0 || !is_word_char(s[i - 1]))) {
            size_t j = i + 1;
            int sd = 0;
            while (isdigit((unsigned char)s[j]) && sd < 3) { j++; sd++; }
            if (sd >= 1 && sd <= 2) {
                while (s[j] == ' ' || s[j] == '-' || s[j] == '.') j++;
                if (s[j] == 'e') {
                    j++;
                    int ed = 0;
                    while (isdigit((unsigned char)s[j]) && ed < 3) { j++; ed++; }
                    if (ed >= 1 && ed <= 3 && !is_word_char(s[j])) {
                        return true;
                    }
                }
            }
        }
        // Check 1x02 / 10x04 bounded
        if (isdigit((unsigned char)s[i]) && (i == 0 || !is_word_char(s[i - 1]))) {
            size_t j = i;
            int sd = 0;
            while (isdigit((unsigned char)s[j]) && sd < 3) { j++; sd++; }
            if (sd >= 1 && sd <= 2 && s[j] == 'x' && isdigit((unsigned char)s[j + 1])) {
                j++;
                int ed = 0;
                while (isdigit((unsigned char)s[j]) && ed < 3) { j++; ed++; }
                if (ed >= 1 && ed <= 3 && !is_word_char(s[j])) {
                    return true;
                }
            }
        }
    }
    return false;
}

bool ivinyl_is_non_music_media(
    const char *bundle_id,
    const char *app_name,
    const char *title,
    const char *artist,
    const char *album,
    double duration_seconds
) {
    char lbundle[256];
    char lapp[256];
    char ltitle[1024];
    char lartist[512];
    char lalbum[512];
    char lcombined[1600];

    to_lower_copy(bundle_id, lbundle, sizeof(lbundle));
    to_lower_copy(app_name, lapp, sizeof(lapp));
    to_lower_copy(title, ltitle, sizeof(ltitle));
    to_lower_copy(artist, lartist, sizeof(lartist));
    to_lower_copy(album, lalbum, sizeof(lalbum));

    if (ltitle[0] == '\0') {
        return true;
    }

    size_t tlen = strlen(ltitle);
    size_t alen = strlen(lartist);
    size_t used = 0;
    if (tlen < sizeof(lcombined) - 2) {
        memcpy(lcombined, ltitle, tlen);
        used = tlen;
    }
    if (alen > 0 && used + 1 + alen < sizeof(lcombined) - 1) {
        lcombined[used++] = ' ';
        memcpy(lcombined + used, lartist, alen);
        used += alen;
    }
    lcombined[used] = '\0';

    // Always reject dedicated Podcast apps and Movie/TV streaming/DRM apps
    static const char *always_non_music_apps[] = {
        "com.apple.podcasts", "overcast", "pocketcasts", "castro",
        "netflix", "prime video", "primevideo", "disneyplus", "disney+",
        "hulu", "infuse", "plex", "stremio", "movist", "quicktime"
    };
    if (contains_any_substr(lbundle, always_non_music_apps, sizeof(always_non_music_apps) / sizeof(always_non_music_apps[0])) ||
        contains_any_substr(lapp, always_non_music_apps, sizeof(always_non_music_apps) / sizeof(always_non_music_apps[0]))) {
        // QuickTime playing an explicit audio file extension still counts as a song
        static const char *audio_exts[] = { ".mp3", ".flac", ".m4a", ".wav", ".aac", ".alac", ".ogg", ".opus", ".aiff" };
        if (contains_substr(lbundle, "quicktime") &&
            contains_any_substr(ltitle, audio_exts, sizeof(audio_exts) / sizeof(audio_exts[0]))) {
            return false;
        }
        return true;
    }

    // Hard video-file and scene-release indicators anywhere in title
    static const char *video_file_tokens[] = {
        ".mkv", ".mp4", ".avi", ".mov", ".m4v", ".webm", ".ts", ".iso",
        "1080p", "720p", "2160p", "480p", "bluray", "blu-ray", "bdrip", "brrip",
        "web-dl", "webrip", "hdrip", "dvdrip", "camrip", "x264", "x265",
        "h264", "h265", "hevc", "dd5.1", "ddp5", "dd2.0", "aac5.1", "esub",
        "esubs", "hindi dubbed", "dual audio", "yify", "rarbg",
        "hdhub", "vegamovies", "filmyzilla", "mkvcinemas", "bolly4u",
        "123movies", "fmovies"
    };
    if (contains_any_substr(ltitle, video_file_tokens, sizeof(video_file_tokens) / sizeof(video_file_tokens[0])) ||
        contains_episode_code(ltitle)) {
        return true;
    }

    // Strong hard non-song concepts (movies, podcasts, tutorials, gameplay, trailers, etc.)
    static const char *hard_non_music_phrases[] = {
        "full movie", "movie dubbed", "hindi movie", "movie explained", "film explained",
        "ending explained", "official trailer", "teaser trailer", "movie trailer",
        "movie review", "film review", "podcast", "audiobook", "crash course",
        "full course", "tutorial", "walkthrough", "playthrough", "gameplay",
        "let's play", "unboxing", "tech review", "hands on", "teardown",
        "benchmark", "study with me", "rain sounds", "white noise", "asmr",
        "press conference", "match highlights", "full match", "game highlights",
        "1 hour", "2 hours", "3 hours", "10 hours", "day in the life",
        "comedy special", "stand-up special"
    };
    bool has_hard_non_music = contains_any_bounded(lcombined, hard_non_music_phrases, sizeof(hard_non_music_phrases) / sizeof(hard_non_music_phrases[0]));

    // Trusted music-dedicated applications
    bool is_music_app = contains_substr(lbundle, "spotify")
        || contains_substr(lbundle, "com.apple.music")
        || contains_substr(lbundle, "tidal")
        || contains_substr(lbundle, "roon")
        || strcmp(lapp, "spotify") == 0
        || strcmp(lapp, "music") == 0
        || strcmp(lapp, "apple music") == 0
        || strcmp(lapp, "tidal") == 0
        || contains_substr(ltitle, "youtube music");

    if (is_music_app) {
        if (has_hard_non_music) return true;
        // Spotify/Apple Podcasts & audiobooks are typically > 20 minutes and carry episode/chapter markers
        if (duration_seconds > 1500.0) return true;
        static const char *episode_markers[] = { "episode", "chapter", "ep.", "part " };
        if (duration_seconds > 720.0 &&
            contains_any_bounded(lcombined, episode_markers, sizeof(episode_markers) / sizeof(episode_markers[0]))) {
            return true;
        }
        return false;
    }

    // Explicit audio-file tracks in general players (IINA / VLC)
    static const char *audio_exts[] = { ".mp3", ".flac", ".m4a", ".wav", ".aac", ".alac", ".ogg", ".opus", ".aiff" };
    if (contains_any_substr(ltitle, audio_exts, sizeof(audio_exts) / sizeof(audio_exts[0]))) {
        return has_hard_non_music || duration_seconds > 1200.0;
    }

    bool is_video_player = contains_substr(lbundle, "iina")
        || contains_substr(lbundle, "vlc")
        || contains_substr(lbundle, "mpv")
        || strcmp(lapp, "iina") == 0
        || strcmp(lapp, "vlc") == 0;

    if (is_video_player) {
        if (has_hard_non_music) return true;
        // Video players playing local/stream media without song album/artist tags or long runtime are movies/videos
        if (duration_seconds > 720.0) return true;
        if (lalbum[0] == '\0' && lartist[0] == '\0') return true;
    }

    // Strong positive music cues for browser tabs (YouTube, SoundCloud, etc.)
    bool has_explicit_music_cue = contains_substr(lartist, "- topic")
        || contains_substr(lcombined, "vevo")
        || contains_substr(ltitle, "official audio")
        || contains_substr(ltitle, "official music video")
        || contains_substr(ltitle, "lyric video")
        || contains_substr(ltitle, "(lyrics)")
        || contains_substr(ltitle, "[lyrics]")
        || contains_substr(ltitle, "full song")
        || contains_substr(ltitle, "music video")
        || contains_phrase_bounded(ltitle, "feat")
        || contains_phrase_bounded(ltitle, "ft")
        || contains_phrase_bounded(ltitle, "prod")
        || (lalbum[0] != '\0' && lartist[0] != '\0');

    if (has_hard_non_music && !has_explicit_music_cue) {
        return true;
    }

    // Reject common YouTube / web non-song video genres unless clearly tagged as a music track
    if (!has_explicit_music_cue) {
        static const char *web_non_music_terms[] = {
            "trailer", "teaser", "explained", "reaction", "reacts to", "review",
            "interview", "q&a", "livestream", "highlights", "documentary",
            "lecture", "lesson", "episode", "season", "recap", "vlog",
            "keynote", "coding", "programming", "python", "javascript",
            "swiftui", "how to", "comparison", "tier list", "top 10", "top 5",
            "full album", "jukebox"
        };
        if (contains_any_bounded(ltitle, web_non_music_terms, sizeof(web_non_music_terms) / sizeof(web_non_music_terms[0]))) {
            return true;
        }
    }

    // Ignore short browser ads/Shorts (< 25s) and long non-song videos/podcasts (> 12m in browser)
    if (duration_seconds > 1.0 && duration_seconds < 25.0) {
        return true;
    }
    if (duration_seconds > 720.0) {
        return true;
    }

    return false;
}
