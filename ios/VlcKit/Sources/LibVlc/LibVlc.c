#include "LibVlc.h"

libvlc_instance_t *libvlc_new(int argc, const char *const *argv);
int libvlc_media_player_get_state(libvlc_media_player_t *player);

libvlc_instance_t *vlc_create(void) {
  const char *const options[] = {"--quiet", "--no-osd", "--no-video-title-show"};
  return libvlc_new(sizeof(options) / sizeof(options[0]), options);
}

int vlc_has_failed(libvlc_media_player_t *player) {
  int state = libvlc_media_player_get_state(player);
  return state == 6 /* libvlc_Ended */ || state == 7 /* libvlc_Error */;
}
