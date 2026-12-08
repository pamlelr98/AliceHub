/* Native launcher adapter. Keep game identity, paths, saves and launch logic
 * in the existing desktop backend. No shell command construction. */
#include "bridge.h"
#include "platform.h"
#include "install_transaction.h"
#include "cJSON.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

extern bool picker_art_macos_reference(const char *, char path[HUB_PATH_SIZE]);

static int fail(const char *message)
{
    fprintf(stderr, "AliceHub: %s\n", message);
    return 1;
}
static bool scan_library(HubLibrary *library)
{
    struct stat st;
    const char *root = hub_root();
    if (stat(root, &st) || !S_ISDIR(st.st_mode) || !hub_library_scan(library, root))
        return false;
    size_t count = 0;
    for (size_t i = 0; i < library->count; ++i)
        if (!hub_install_pending(root, &library->games[i]))
            library->games[count++] = library->games[i];
    library->count = count;
    return true;
}
static const HubGame *lookup(const HubLibrary *library, const char *id)
{
    for (size_t i = 0; i < library->count; ++i)
        if (!strcmp(library->games[i].instance_id, id)) return &library->games[i];
    return NULL;
}
static int library_json(void)
{
    HubLibrary library = {0};
    if (!scan_library(&library)) return fail("Could not scan game library");
    cJSON *document = cJSON_CreateObject();
    cJSON *games = document ? cJSON_AddArrayToObject(document, "games") : NULL;
    int result = 1;
    if (!games || !cJSON_AddStringToObject(document, "root", hub_root()) ||
        !cJSON_AddNumberToObject(document, "schema", 1)) goto done;
    for (size_t i = 0; i < library.count; ++i) {
        const HubGame *game = &library.games[i];
        char path[HUB_PATH_SIZE], save[HUB_PATH_SIZE], art[HUB_PATH_SIZE];
        if (!hub_game_path(hub_root(), game, path)) continue;
        cJSON *row = cJSON_CreateObject();
        if (!row) goto done;
        if (!cJSON_AddItemToArray(games, row)) { cJSON_Delete(row); goto done; }
        if (!cJSON_AddStringToObject(row, "id", game->instance_id) ||
            !cJSON_AddStringToObject(row, "name", game->name) ||
            !cJSON_AddStringToObject(row, "engine", hub_engines[game->engine].id) ||
            !cJSON_AddStringToObject(row, "engineLabel", hub_engines[game->engine].label) ||
            !cJSON_AddStringToObject(row, "path", path)) goto done;
        if (hub_game_save_path(hub_root(), game, save) &&
            !cJSON_AddStringToObject(row, "savePath", save)) goto done;
        if (picker_art_macos_reference(path, art) &&
            !cJSON_AddStringToObject(row, "artworkPath", art)) goto done;
        if (game->engine != HUB_SYSTEM3 &&
            !cJSON_AddStringToObject(row, "encoding", hub_text_encoding_label(hub_game_encoding_get(path)))) goto done;
    }
    char *json = cJSON_PrintUnformatted(document);
    if (json) { result = puts(json) == EOF ? 1 : 0; cJSON_free(json); }
done:
    cJSON_Delete(document);
    hub_library_free(&library);
    return result ? fail("Could not encode game library") : 0;
}
static int play(const char *id)
{
    HubLibrary library = {0};
    if (!scan_library(&library)) return fail("Could not scan game library");
    const HubGame *game = lookup(&library, id);
    char error[160] = {0};
    bool ok = game && hub_launch_game(NULL, game, error);
    hub_library_free(&library);
    return ok ? 0 : fail(*error ? error : "Unknown or unavailable game");
}
static bool screen_args(int argc, char **argv)
{
    if (argc < 3) return false;
    const char *screen = argv[2];
    if (!strcmp(screen, "settings") || !strcmp(screen, "local-import.files") ||
        !strcmp(screen, "online.catalog") || !strcmp(screen, "online.tasks")) return argc == 3;
    if (!strcmp(screen, "details") || !strcmp(screen, "saves.manager") ||
        !strcmp(screen, "mods.categories")) return argc == 4 && *argv[3];
    return false;
}
int hub_macos_cli(int argc, char **argv)
{
    if (argc < 2 || strncmp(argv[1], "--macos-", 8)) return -1;
    if (!strcmp(argv[1], "--macos-library-json") && argc == 2) return library_json();
    if (!strcmp(argv[1], "--macos-play") && argc == 3 && *argv[2]) return play(argv[2]);
    if (!strcmp(argv[1], "--macos-open") && screen_args(argc, argv)) return -1;
    return fail("Invalid native launcher command");
}
bool hub_macos_open_screen(HubApp *app, int argc, char **argv)
{
    if (!screen_args(argc, argv)) return false;
    const HubGame *game = argc == 4 ? lookup(hub_library(app), argv[3]) : NULL;
    if (argc == 4 && !game) { fail("Game is no longer available"); return false; }
    if (game && strcmp(argv[2], "details")) {
        const HubActionEntry *entry;
        bool available = false;
        for (size_t i = 0; (entry = hub_action_entry(app, HUB_DETAIL_ACTION, game, i)); ++i)
            if (!strcmp(entry->screen_id, argv[2])) { available = true; break; }
        if (!available) { fail("Management action unavailable"); return false; }
        if (!hub_push(app, "details", game)) return false;
    }
    if (!hub_push(app, argv[2], game)) { fail("Could not open requested screen"); return false; }
    return true;
}
