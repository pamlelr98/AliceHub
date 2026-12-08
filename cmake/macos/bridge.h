#ifndef ALICEHUB_MACOS_BRIDGE_H
#define ALICEHUB_MACOS_BRIDGE_H
#include "../switch/hub/hub.h"
int hub_macos_cli(int argc, char **argv);
bool hub_macos_open_screen(HubApp *app, int argc, char **argv);
#endif
