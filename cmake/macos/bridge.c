/* Native launcher adapter. Keep game identity, paths, saves and launch logic
 * in the existing desktop backend. No shell command construction. */
#include "bridge.h"
#include "platform.h"
#include "install_transaction.h"
#include "cJSON.h"
#include "local_import.h"
#include "save_store.h"
#include "mods.h"
#include "online_install.h"
#include <curl/curl.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/file.h>
#include <unistd.h>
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
/* The process retains this lock through classic UI or an engine launch.
 * CLOEXEC prevents an engine from retaining the manager lock. */
static bool acquire_library_lock(void)
{
    char path[HUB_PATH_SIZE];
    int n = snprintf(path, sizeof(path), "%s/.macos-manager.lock", hub_root());
    if (n < 0 || n >= sizeof(path)) return false;
    int fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return false;
    if (flock(fd, LOCK_EX | LOCK_NB)) { close(fd); return false; }
    return true; /* closed by the OS when this process exits */
}

static int print_json(cJSON *doc)
{
    char *json = doc ? cJSON_PrintUnformatted(doc) : NULL;
    int result = json && puts(json) != EOF ? 0 : 1;
    cJSON_free(json);
    cJSON_Delete(doc);
    return result;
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
        cJSON_AddItemToArray(games, row);
        if (!cJSON_AddStringToObject(row, "id", game->instance_id) ||
            !cJSON_AddStringToObject(row, "name", game->name) ||
            !cJSON_AddStringToObject(row, "engine", hub_engines[game->engine].id) ||
            !cJSON_AddStringToObject(row, "engineLabel", hub_engines[game->engine].label) ||
            !cJSON_AddStringToObject(row, "path", path)) goto done;
        if (hub_game_save_path(hub_root(), game, save) &&
            !cJSON_AddStringToObject(row, "savePath", save)) goto done;
        if (hub_game_save_manager_path(hub_root(), game, save) &&
            !cJSON_AddStringToObject(row, "managerPath", save)) goto done;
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
        !strcmp(screen, "online.catalog") || !strcmp(screen, "online.tasks") || !strcmp(screen, "online.access")) return argc == 3;
    if (!strcmp(screen, "details") || !strcmp(screen, "saves.manager") ||
        !strcmp(screen, "mods.categories")) return argc == 4 && *argv[3];
    return false;
}
static bool stopping(void *unused)
{
    (void)unused;
    return hub_platform_quit_requested();
}
static bool import_progress(void *unused, const char *detail, uint64_t done, uint64_t total)
{
    (void)detail; (void)done; (void)total;
    return !stopping(unused);
}
static int import_game(const char *source)
{
    char error[160] = {0};
    HubGame game = {0};
    ImportCallbacks cb = {.update = import_progress};
    char *real_source = realpath(source, NULL);
    char *real_root = realpath(hub_root(), NULL);
    bool safe = false;
    if (real_source && real_root && strcmp(real_source, "/")) {
        size_t a = strlen(real_source), b = strlen(real_root);
        /* Never import the managed library itself, its parent, or its child. */
        safe = !(a <= b && !strncmp(real_root, real_source, a) &&
                   (real_root[a] == '/' || !real_root[a])) &&
               !(b <= a && !strncmp(real_source, real_root, b) &&
                   (real_source[b] == '/' || !real_source[b]));
    }
    free(real_source); free(real_root);
    if (!safe || source[0] != '/') return fail("Choose a game folder/archive outside the managed library");
    if (!hub_install_recover(hub_root())) return fail("Install recovery needed");
    if (!hub_local_import(hub_root(), source, &cb, &game, error))
        return fail(*error ? error : "Import failed");
    return 0;
}
static int save_command(const char *id, const char *operation)
{
    static const char *const names[HUB_SAVE_OP_COUNT] = {
        "prepare", "import", "export", "export-pc", "backup", "restore", "sync", "pull", "push"
    };
    HubSaveOp op = HUB_SAVE_OP_COUNT;
    for (int i = 0; i < HUB_SAVE_OP_COUNT; ++i)
        if (!strcmp(operation, names[i])) op = (HubSaveOp)i;
    if (op == HUB_SAVE_OP_COUNT) return fail("Invalid save operation");
    HubLibrary library = {0};
    if (!scan_library(&library)) return fail("Could not scan library");
    const HubGame *game = lookup(&library, id);
    HubSaveResult result = {0};
    bool ok = game && hub_save_run(hub_root(), game, op, NULL, &result);
    hub_library_free(&library);
    if (!ok) return fail(*result.error ? result.error : "Save operation failed");
    cJSON *doc = cJSON_CreateObject();
    if (!doc || !cJSON_AddNumberToObject(doc, "copied", result.copied) ||
        !cJSON_AddNumberToObject(doc, "converted", result.converted) ||
        !cJSON_AddNumberToObject(doc, "conflicts", result.conflicts)) {
        cJSON_Delete(doc); return fail("Could not encode save result");
    }
    return print_json(doc);
}
static const ModsGame *mod_descriptor(const HubGame *game, char path[HUB_PATH_SIZE])
{
    return game && hub_game_path(hub_root(), game, path) ? mods_game(path, game->engine) : NULL;
}
static const char *mod_label(ModsKind kind)
{
    return kind == MODS_TRANSLATION ? "Chinese translation" :
           kind == MODS_UNCENSORED ? "CG patch" : "Mods and patches";
}
static bool mod_kind(const ModsGame *desc, const char *text, ModsKind *kind)
{
    if (!desc || strlen(text) != 1 || text[0] < '0' || text[0] > '2') return false;
    *kind = (ModsKind)(text[0] - '0');
    return *kind == desc->kind || (*kind == MODS_UNCENSORED && mods_game_has_uncensored(desc));
}
static int mod_state(const char *id)
{
    HubLibrary library = {0};
    if (!scan_library(&library)) return fail("Could not scan library");
    const HubGame *game = lookup(&library, id);
    char path[HUB_PATH_SIZE];
    const ModsGame *desc = mod_descriptor(game, path);
    cJSON *doc = cJSON_CreateArray();
    bool ok = game && doc;
    if (desc && ok) {
        for (int k = MODS_ARCHIVE; k <= MODS_UNCENSORED; ++k) {
            if (k != desc->kind && (k != MODS_UNCENSORED || !mods_game_has_uncensored(desc))) continue;
            ModsInstalled installed = {0};
            bool readable = mods_installed(path, k, &installed);
            cJSON *row = cJSON_CreateObject();
            if (!row) { ok = false; break; }
            cJSON_AddItemToArray(doc, row);
            if (!cJSON_AddNumberToObject(row, "kind", k) ||
                !cJSON_AddStringToObject(row, "title", mod_label(k)) ||
                !cJSON_AddBoolToObject(row, "readable", readable) ||
                !cJSON_AddBoolToObject(row, "installed", installed.installed) ||
                !cJSON_AddStringToObject(row, "version", installed.version)) { ok = false; break; }
        }
    }
    hub_library_free(&library);
    if (!ok) { cJSON_Delete(doc); return fail("Could not read mod state"); }
    return print_json(doc);
}

/* Reuse exactly the classic consent marker parser. No automatic consent. */
extern bool hub_macos_online_consent(void);
extern bool hub_macos_set_online_consent(bool enabled);
typedef struct { const char *id, *title; } OnlineGame;
#include "online_catalog.inc"
static const OnlineGame *catalog_game(const char *id)
{
    for (size_t i = 0; i < sizeof(online_games) / sizeof(*online_games); ++i)
        if (!strcmp(online_games[i].id, id)) return &online_games[i];
    return NULL;
}
static bool network_begin(void)
{
    if (!hub_macos_online_consent() || !hub_socket_acquire()) return false;
    if (curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK) {
        hub_socket_release(); return false;
    }
    return true;
}
static void network_end(void) { curl_global_cleanup(); hub_socket_release(); }
static void transfer_report(void *ctx, uint64_t present, uint64_t received)
{ (void)ctx; (void)present; (void)received; }
static void transfer_step(void *ctx, const char *step, uint64_t done, uint64_t total)
{ (void)ctx; (void)step; (void)done; (void)total; }

/* Native download IPC uses an app-owned private temporary directory.
 * Stop requests are cooperative files, not signals or process suspension.
 * Progress snapshots are atomically replaced; no effect on install success. */
enum { NATIVE_PAUSED = 75, NATIVE_CANCELED = 76 };
typedef struct {
    const char *progress_path, *stop_path, *phase;
    char detail[256];
    uint64_t base, total, done, file_size, remaining_after, remaining;
    uint64_t prior_received, current_received, start, last;
    double speed;
    bool remaining_known;
} NativeDownloadRun;

static bool native_stopping(void *ctx)
{
    NativeDownloadRun *run = ctx;
    return stopping(NULL) || (run && run->stop_path && !access(run->stop_path, F_OK));
}
static bool native_cancel_requested(const NativeDownloadRun *run)
{
    if (!run->stop_path) return false;
    FILE *f = fopen(run->stop_path, "rb");
    if (!f) return false;
    char word[16] = {0};
    size_t n = fread(word, 1, sizeof(word) - 1, f);
    fclose(f);
    return n == 6 && !strcmp(word, "cancel");
}
static uint64_t bounded_add(uint64_t a, uint64_t b)
{
    return b > UINT64_MAX - a ? UINT64_MAX : a + b;
}
static void native_publish(NativeDownloadRun *run)
{
    if (!run->progress_path || !*run->progress_path) return;
    char temp[HUB_PATH_SIZE];
    int n = snprintf(temp, sizeof(temp), "%s.tmp", run->progress_path);
    if (n < 0 || (size_t)n >= sizeof(temp)) return;
    cJSON *doc = cJSON_CreateObject();
    if (!doc) return;
    bool ok = cJSON_AddStringToObject(doc, "phase", run->phase ? run->phase : "preparing") &&
        cJSON_AddStringToObject(doc, "detail", run->detail) &&
        cJSON_AddNumberToObject(doc, "done", run->done) &&
        cJSON_AddNumberToObject(doc, "total", run->total) &&
        cJSON_AddNumberToObject(doc, "received", bounded_add(run->prior_received, run->current_received)) &&
        cJSON_AddBoolToObject(doc, "remainingKnown", run->remaining_known) &&
        cJSON_AddNumberToObject(doc, "remaining", run->remaining) &&
        cJSON_AddNumberToObject(doc, "speed", run->speed);
    char *json = ok ? cJSON_PrintUnformatted(doc) : NULL;
    if (json) {
        FILE *f = fopen(temp, "wb");
        if (f) {
            bool written = fputs(json, f) >= 0;
            written = !fclose(f) && written;
            if (!written || rename(temp, run->progress_path)) unlink(temp);
        }
        cJSON_free(json);
    }
    cJSON_Delete(doc);
}
static void native_step(void *ctx, const char *step, uint64_t done, uint64_t total)
{
    NativeDownloadRun *run = ctx;
    if (run->file_size) run->remaining = run->remaining_after;
    run->prior_received = bounded_add(run->prior_received, run->current_received);
    run->current_received = run->file_size = 0;
    run->base = run->done = done; run->total = total;
    run->start = run->last = hub_monotonic_ns();
    run->speed = 0;
    run->phase = !strcmp(step, "Committing verified install") ? "committing" :
                 !strcmp(step, "Unpacking verified archive") ? "unpacking" :
                 !strcmp(step, "Checking installed files and free space") ? "checking" : "processing";
    snprintf(run->detail, sizeof(run->detail), "%s", step);
    native_publish(run);
}
static void native_estimate(void *ctx, uint64_t file_size, uint64_t cached, uint64_t remaining_after)
{
    NativeDownloadRun *run = ctx;
    run->file_size = file_size; run->remaining_after = remaining_after;
    run->remaining_known = true;
    run->remaining = bounded_add(remaining_after, file_size > cached ? file_size - cached : 0);
    native_publish(run);
}
static void native_report(void *ctx, uint64_t present, uint64_t received)
{
    NativeDownloadRun *run = ctx;
    run->current_received = received;
    run->done = bounded_add(run->base, present);
    if (run->total && run->done > run->total) run->done = run->total;
    run->remaining = bounded_add(run->remaining_after, run->file_size > present ? run->file_size - present : 0);
    run->phase = "downloading";
    uint64_t now = hub_monotonic_ns();
    if (now - run->last < UINT64_C(250000000)) return;
    run->last = now;
    double elapsed = (now - run->start) / 1e9;
    run->speed = elapsed > 0.001 ? received / elapsed : 0;
    native_publish(run);
}
/* Reject symlinked cache directories; clear only the selected catalog ID's
 * .part/.resume files, never game directories or saves. Called under lock. */
static bool native_clear_cache(const char *id)
{
    if (!catalog_game(id) || !hub_install_recover(hub_root())) return false;
    char root[HUB_PATH_SIZE], path[HUB_PATH_SIZE];
    int n = snprintf(root, sizeof(root), "%s/.online-v1", hub_root());
    if (n < 0 || (size_t)n >= sizeof(root)) return false;
    struct stat st;
    if (lstat(root, &st)) return errno == ENOENT;
    if (!S_ISDIR(st.st_mode)) return false;
    n = snprintf(path, sizeof(path), "%s/%s", root, id);
    if (n < 0 || (size_t)n >= sizeof(path)) return false;
    if (lstat(path, &st)) return errno == ENOENT;
    return S_ISDIR(st.st_mode) && online_clear_cache(id);
}

static int online_catalog_json(void)
{
    cJSON *doc = cJSON_CreateObject();
    cJSON *rows = doc ? cJSON_AddArrayToObject(doc, "games") : NULL;
    if (!rows || !cJSON_AddBoolToObject(doc, "enabled", hub_macos_online_consent())) goto bad;
    for (size_t i = 0; i < sizeof(online_games) / sizeof(*online_games); ++i) {
        cJSON *row = cJSON_CreateObject();
        if (!row) goto bad;
        cJSON_AddItemToArray(rows, row);
        if (!cJSON_AddStringToObject(row, "id", online_games[i].id) ||
            !cJSON_AddStringToObject(row, "title", online_games[i].title)) goto bad;
    }
    return print_json(doc);
bad:
    cJSON_Delete(doc); return fail("Could not encode online catalog");
}
static int online_command(int argc, char **argv)
{
    if (!catalog_game(argv[2])) return fail("Unknown catalog entry");
    if (!network_begin()) return fail("Online access is disabled or HTTPS initialization failed");
    NativeDownloadRun run = {0};
    if (argc == 5) {
        run.progress_path = getenv("ALICEHUB_NATIVE_DOWNLOAD_PROGRESS");
        run.stop_path = getenv("ALICEHUB_NATIVE_DOWNLOAD_STOP");
        run.phase = "preparing";
        snprintf(run.detail, sizeof(run.detail), "Fetching manifest");
        native_publish(&run);
    }
    OnlineTransfer transfer = {
        .stopping = native_stopping, .report = native_report,
        .context = &run, .estimate = native_estimate
    };
    OnlinePlan plan = {0};
    int result = 1;
    if (argc == 3) {
        if (online_inspect(argv[2], &plan, &transfer)) {
            cJSON *doc = cJSON_CreateObject();
            if (doc && cJSON_AddStringToObject(doc, "instanceID", plan.game.instance_id) &&
                cJSON_AddBoolToObject(doc, "installed", plan.installed) &&
                cJSON_AddBoolToObject(doc, "conflict", plan.conflict) &&
                cJSON_AddBoolToObject(doc, "archives", plan.archives) &&
                cJSON_AddNumberToObject(doc, "downloadBytes", plan.download_bytes) &&
                cJSON_AddNumberToObject(doc, "stageBytes", plan.stage_bytes) &&
                cJSON_AddNumberToObject(doc, "availableBytes", plan.available_bytes))
                result = print_json(doc);
            else cJSON_Delete(doc);
        }
    } else if (argc == 5 && strlen(argv[3]) < sizeof(plan.game.instance_id) &&
               (!strcmp(argv[4], "new") || !strcmp(argv[4], "update"))) {
        /* Use the exact reviewed target/status, not a newly inferred consent
         * to replace a local game. online_install checks again under staging. */
        strcpy(plan.game.instance_id, argv[3]);
        plan.installed = !strcmp(argv[4], "update");
        if (hub_install_recover(hub_root()) && online_install(argv[2], &plan, &transfer, native_step))
            result = 0;
    }
    network_end();
    if (!result && argc == 5) {
        run.phase = "completed"; run.done = run.total; run.remaining = 0; run.speed = 0;
        snprintf(run.detail, sizeof(run.detail), "Installation complete");
        native_publish(&run);
    }
    if (result && argc == 5 && !transfer.rollback_failed && native_stopping(&run)) {
        /* A stop arriving during the final commit cannot undo a successful
         * installation. Only a failed, rolled-back install reaches here. */
        if (!hub_install_recover(hub_root())) return fail("Install recovery needed before stopping");
        if (native_cancel_requested(&run)) {
            if (!native_clear_cache(argv[2])) return fail("Canceled install; could not clear download cache");
            return NATIVE_CANCELED;
        }
        return NATIVE_PAUSED;
    }
    return result ? fail(*transfer.error ? transfer.error : "Online operation failed; check install recovery") : 0;
}
static bool fetch_mod(void *context, const ModsRelease *release, const char *path)
{
    OnlineTransfer *transfer = context;
    OnlineEntry entry = {.path = (char *)release->name, .key = (char *)release->key, .size = release->size};
    memcpy(entry.sha256, release->sha256, sizeof(entry.sha256));
    return online_fetch_verified_to(release->id, &entry, path, transfer);
}
static int mod_command(int argc, char **argv)
{
    HubLibrary library = {0};
    if (!scan_library(&library)) return fail("Could not scan library");
    const HubGame *game = lookup(&library, argv[2]);
    char path[HUB_PATH_SIZE], error[160] = {0};
    const ModsGame *desc = mod_descriptor(game, path);
    ModsKind kind;
    bool ok = mod_kind(desc, argv[3], &kind);
    OnlineTransfer transfer = {.stopping = stopping, .report = transfer_report};
    ModsCallbacks cb = {.data = &transfer, .update = import_progress, .fetch = fetch_mod};
    bool network = false, printed = false;
    ModsCatalog catalog = {0};
    char *json = NULL;
    if (!ok) goto done;
    if (!strcmp(argv[1], "--macos-mod-releases") || !strcmp(argv[1], "--macos-mod-install")) {
        network = network_begin();
        if (!network) { ok = false; strcpy(error, "Enable online access in classic settings first"); goto done; }
        ok = online_fetch_json(desc->id, mods_catalog_path(kind), MODS_MAX_MANIFEST, &json, &transfer) &&
             mods_catalog_parse(&catalog, &(ModsGame){.id = desc->id, .kind = kind}, json);
        if (!ok) goto done;
        if (argc == 4) {
            cJSON *rows = cJSON_CreateArray();
            ok = rows != NULL;
            for (size_t i = 0; ok && i < catalog.count; ++i) {
                ModsRelease *r = &catalog.rows[i];
                cJSON *row = cJSON_CreateObject();
                if (!row) { ok = false; break; }
                cJSON_AddItemToArray(rows, row);
                ok = cJSON_AddStringToObject(row, "sha", r->sha256) &&
                     cJSON_AddStringToObject(row, "version", r->version) &&
                     cJSON_AddStringToObject(row, "group", r->group) &&
                     cJSON_AddNumberToObject(row, "fileID", r->file_id) &&
                     cJSON_AddNumberToObject(row, "size", r->size) &&
                     cJSON_AddBoolToObject(row, "patch", r->patch);
            }
            if (ok) { ok = print_json(rows) == 0; printed = true; }
            else cJSON_Delete(rows);
        } else if (argc == 6) {
            ModsRelease *release = NULL, *base = NULL;
            for (size_t i = 0; i < catalog.count; ++i) {
                char id[32];
                snprintf(id, sizeof(id), "%d", catalog.rows[i].file_id);
                if (!strcmp(id, argv[4]) && !strcmp(catalog.rows[i].sha256, argv[5])) {
                    release = &catalog.rows[i]; break;
                }
            }
            if (release && release->patch)
                for (size_t i = 0; i < catalog.count; ++i)
                    if (!catalog.rows[i].patch && catalog.rows[i].file_id == release->base_id &&
                        !strcmp(catalog.rows[i].group, release->group)) { base = &catalog.rows[i]; break; }
            ok = release && (!release->patch || base) && hub_install_recover(hub_root()) &&
                 mods_apply(hub_root(), game, kind, release, base, NULL, &cb, error);
        } else ok = false;
    } else if (hub_install_recover(hub_root())) {
        const char *local = argc == 5 ? argv[4] : NULL;
        ok = (!local || (local[0] == '/' && mods_archive_name(local))) &&
             mods_apply(hub_root(), game, kind, NULL, NULL, local, &cb, error);
    } else ok = false;
done:
    free(json); free(catalog.rows);
    if (network) network_end();
    hub_library_free(&library);
    (void)printed;
    return ok ? 0 : fail(*error ? error : *transfer.error ? transfer.error : "MOD operation failed");
}

int hub_macos_cli(int argc, char **argv)
{
    if (!acquire_library_lock()) return fail("Another AliceHub process is using this library");
    if (argc < 2 || strncmp(argv[1], "--macos-", 8)) return -1;
    if (!strcmp(argv[1], "--macos-import") && argc == 3) return import_game(argv[2]);
    if (!strcmp(argv[1], "--macos-save") && argc == 4) return save_command(argv[2], argv[3]);
    if (!strcmp(argv[1], "--macos-mod-state") && argc == 3) return mod_state(argv[2]);
    if ((!strcmp(argv[1], "--macos-mod-releases") && argc == 4) ||
        (!strcmp(argv[1], "--macos-mod-install") && argc == 6) ||
        (!strcmp(argv[1], "--macos-mod-local") && argc == 5) ||
        (!strcmp(argv[1], "--macos-mod-remove") && argc == 4)) return mod_command(argc, argv);
    if (!strcmp(argv[1], "--macos-online-clear-cache") && argc == 3)
        return native_clear_cache(argv[2]) ? 0 : fail("Could not clear selected download cache");
    if (!strcmp(argv[1], "--macos-online-catalog") && argc == 2) return online_catalog_json();
    if (!strcmp(argv[1], "--macos-online-consent") && argc == 3) {
        bool enable;
        if (!strcmp(argv[2], "accept")) enable = true;
        else if (!strcmp(argv[2], "disable")) enable = false;
        else return fail("Invalid consent action");
        /* Explicit user action only. Reuse the Classic consent storage. */
        if (!hub_macos_set_online_consent(enable))
            return fail("Could not save online access preference");
        return online_catalog_json();
    }
    if ((!strcmp(argv[1], "--macos-online-inspect") && argc == 3) ||
        (!strcmp(argv[1], "--macos-online-install") && argc == 5)) return online_command(argc, argv);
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
