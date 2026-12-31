// MobileVLCKit에 들어 있는 libVLC 3 C 함수 중 이 앱이 쓰는 것.
// VLCKit의 공개 헤더에는 프레임마다 불리는 콜백이 없어서 직접 선언한다.
// 선언은 VLC 3.0의 include/vlc/libvlc_media.h, libvlc_media_player.h와 같다.
#ifndef LIB_VLC_H
#define LIB_VLC_H

#include <stddef.h>

typedef struct libvlc_instance_t libvlc_instance_t;
typedef struct libvlc_media_t libvlc_media_t;
typedef struct libvlc_media_player_t libvlc_media_player_t;

typedef void *(*libvlc_video_lock_cb)(void *opaque, void **planes);
typedef void (*libvlc_video_unlock_cb)(void *opaque, void *picture, void *const *planes);
typedef void (*libvlc_video_display_cb)(void *opaque, void *picture);
typedef unsigned (*libvlc_video_format_cb)(void **opaque, char *chroma, unsigned *width,
                                           unsigned *height, unsigned *pitches, unsigned *lines);
typedef void (*libvlc_video_cleanup_cb)(void *opaque);

libvlc_media_t *libvlc_media_new_location(libvlc_instance_t *instance, const char *mrl);
void libvlc_media_add_option(libvlc_media_t *media, const char *options);
void libvlc_media_release(libvlc_media_t *media);

libvlc_media_player_t *libvlc_media_player_new_from_media(libvlc_media_t *media);
void libvlc_media_player_release(libvlc_media_player_t *player);
int libvlc_media_player_play(libvlc_media_player_t *player);
void libvlc_media_player_stop(libvlc_media_player_t *player);
void libvlc_video_set_callbacks(libvlc_media_player_t *player, libvlc_video_lock_cb lock,
                                libvlc_video_unlock_cb unlock, libvlc_video_display_cb display,
                                void *opaque);
void libvlc_video_set_format_callbacks(libvlc_media_player_t *player,
                                       libvlc_video_format_cb setup,
                                       libvlc_video_cleanup_cb cleanup);

/// RTSP로 접속하기 전에 이 기기의 IPv4 주소를 알려 준다. 모르면 ""을 준다.
///
/// 알려 주지 않으면 VLC 안의 live555가 멀티캐스트로 주소를 알아내려 하는데, iOS에서는 Apple의 별도 권한이
/// 없으면 실패한다. 실패하면 UDP 패킷을 받을 때마다 조회를 되풀이하느라 영상을 받지 못한다.
void vlc_set_address(const char *ipv4);

/// 실패하면 NULL.
libvlc_instance_t *vlc_create(void);

/// 재생이 끝났거나(Ended) 오류(Error)가 났으면 1.
int vlc_has_failed(libvlc_media_player_t *player);

/// 지금까지 모은 VLC의 경고와 오류를 지운다.
void vlc_clear_log(void);

/// 어느 단계까지 진행됐는지와 최근의 경고·오류를 text에 적는다. player는 NULL이어도 된다.
void vlc_describe(libvlc_media_player_t *player, char *text, size_t size);

#endif
