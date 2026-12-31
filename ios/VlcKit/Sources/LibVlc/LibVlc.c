#include "LibVlc.h"

#include <arpa/inet.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

// VLC 3.0의 include/vlc/libvlc.h, libvlc_media.h와 같다.
typedef struct vlc_log_t libvlc_log_t;
typedef void (*libvlc_log_cb)(void *data, int level, const libvlc_log_t *ctx, const char *fmt,
                              va_list args);
typedef struct {
  int i_read_bytes;
  float f_input_bitrate;
  int i_demux_read_bytes;
  float f_demux_bitrate;
  int i_demux_corrupted;
  int i_demux_discontinuity;
  int i_decoded_video;
  int i_decoded_audio;
  int i_displayed_pictures;
  int i_lost_pictures;
  int i_played_abuffers;
  int i_lost_abuffers;
  int i_sent_packets;
  int i_sent_bytes;
  float f_send_bitrate;
} libvlc_media_stats_t;

libvlc_instance_t *libvlc_new(int argc, const char *const *argv);
void libvlc_log_set(libvlc_instance_t *instance, libvlc_log_cb cb, void *data);
void libvlc_log_get_context(const libvlc_log_t *ctx, const char **module, const char **file,
                            unsigned *line);
int libvlc_media_player_get_state(libvlc_media_player_t *player);
libvlc_media_t *libvlc_media_player_get_media(libvlc_media_player_t *player);
int libvlc_media_get_stats(libvlc_media_t *media, libvlc_media_stats_t *stats);

// live555 2016.10.21의 groupsock/include/GroupsockHelper.hh와 같다. 네트워크 바이트 순서이다.
extern uint32_t ReceivingInterfaceAddr;

enum { LOG_WARNING = 3, LOG_ERROR = 4, LOG_LINES = 6, LOG_LENGTH = 200 };

// VLC의 여러 스레드가 쓰므로 log_mutex로 보호한다.
static pthread_mutex_t log_mutex = PTHREAD_MUTEX_INITIALIZER;
static char log_lines[LOG_LINES][LOG_LENGTH];
static int log_count; // 지금까지 받은 줄 수. 최근 LOG_LINES줄만 남는다

static void on_log(void *data, int level, const libvlc_log_t *ctx, const char *fmt, va_list args) {
  (void)data;
  if (level < LOG_WARNING) return;
  // iOS용 엔진에 없는 자막·음량 설정 때문에 재생기를 만들 때마다 나오며, 재생과 관계없다.
  if (strcmp(fmt, "option %s does not exist") == 0) return;
  const char *module = NULL, *file = NULL;
  unsigned source_line = 0;
  libvlc_log_get_context(ctx, &module, &file, &source_line);

  char message[LOG_LENGTH - 40], line[LOG_LENGTH];
  vsnprintf(message, sizeof(message), fmt, args);
  snprintf(line, sizeof(line), "%s %.20s: %s", level == LOG_ERROR ? "[오류]" : "[경고]",
           module ? module : "vlc", message);

  pthread_mutex_lock(&log_mutex);
  // 같은 내용이 되풀이되어 다른 줄을 밀어내지 않게 한다.
  if (log_count == 0 || strcmp(log_lines[(log_count - 1) % LOG_LINES], line) != 0) {
    memcpy(log_lines[log_count % LOG_LINES], line, sizeof(line));
    log_count++;
  }
  pthread_mutex_unlock(&log_mutex);
}

void vlc_set_address(const char *ipv4) {
  struct in_addr address;
  ReceivingInterfaceAddr = inet_pton(AF_INET, ipv4, &address) == 1 ? address.s_addr : INADDR_ANY;
}

libvlc_instance_t *vlc_create(void) {
  const char *const options[] = {"--quiet", "--no-osd", "--no-video-title-show"};
  libvlc_instance_t *vlc = libvlc_new(sizeof(options) / sizeof(options[0]), options);
  if (vlc) libvlc_log_set(vlc, on_log, NULL);
  return vlc;
}

int vlc_has_failed(libvlc_media_player_t *player) {
  int state = libvlc_media_player_get_state(player);
  return state == 6 /* libvlc_Ended */ || state == 7 /* libvlc_Error */;
}

void vlc_clear_log(void) {
  pthread_mutex_lock(&log_mutex);
  log_count = 0;
  pthread_mutex_unlock(&log_mutex);
}

/// text 뒤에 이어 적는다. 자리가 모자라면 잘린다.
static void append(char *text, size_t size, const char *fmt, ...) {
  size_t used = strlen(text);
  va_list args;
  va_start(args, fmt);
  vsnprintf(text + used, size - used, fmt, args);
  va_end(args);
}

void vlc_describe(libvlc_media_player_t *player, char *text, size_t size) {
  // libvlc_state_t 순서
  static const char *const states[] = {"준비", "접속 중", "버퍼링", "재생 중",
                                       "일시정지", "정지", "끝남", "오류"};
  text[0] = '\0';
  if (player) {
    int state = libvlc_media_player_get_state(player);
    append(text, size, "VLC 상태: %s", state >= 0 && state < 8 ? states[state] : "?");
    libvlc_media_stats_t stats = {0};
    libvlc_media_t *media = libvlc_media_player_get_media(player);
    if (media) {
      libvlc_media_get_stats(media, &stats);
      libvlc_media_release(media);
    }
    append(text, size, "\n받음 %dKB, 해독 영상 %d·소리 %d, 표시 %d, 버림 %d",
           stats.i_demux_read_bytes / 1024, stats.i_decoded_video, stats.i_decoded_audio,
           stats.i_displayed_pictures, stats.i_lost_pictures);
  } else {
    append(text, size, "VLC 재생기를 만들지 못함");
  }
  pthread_mutex_lock(&log_mutex);
  for (int i = log_count > LOG_LINES ? log_count - LOG_LINES : 0; i < log_count; i++) {
    append(text, size, "\n%s", log_lines[i % LOG_LINES]);
  }
  pthread_mutex_unlock(&log_mutex);
}
