// Psiphon ClientLibrary v2.0.44 owns a global tunnel and result buffer.
// Never call Stop concurrently with Start. Isolate that lifetime in a child
// so cancellation during the blocking Start cannot freeze the app.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#include <io.h>
#include <fcntl.h>
#define SYMBOL GetProcAddress
#else
#include <dlfcn.h>
#include <signal.h>
#include <sys/prctl.h>
#include <unistd.h>
#define SYMBOL dlsym
#endif

struct Parameters {
    size_t size;
    char *directory, *platform, *network;
    int32_t *timeout;
};
typedef char *(*Start)(char *, char *, struct Parameters *);
typedef void (*Stop)(void);

// Configuration, entries and data path travel through stdin, never argv.
static char *read_frame(void) {
    uint32_t n;
    if (fread(&n, 4, 1, stdin) != 1 || n > 16 * 1024 * 1024) return NULL;
    char *s = (char *)calloc(n + 1, 1);
    if (!s || fread(s, 1, n, stdin) != n || memchr(s, 0, n)) {
        free(s);
        return NULL;
    }
    return s;
}

#ifdef _WIN32
int wmain(int argc, wchar_t **argv) {
    if (argc != 2) return 1;
    _setmode(_fileno(stdin), _O_BINARY);
    HMODULE library = LoadLibraryExW(argv[1], NULL,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    char platform[] = "Windows";
#else
int main(int argc, char **argv) {
    if (argc != 2) return 1;
    prctl(PR_SET_PDEATHSIG, SIGKILL);
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    char platform[] = "Android";
#endif
    if (!library) return 2;
    Start start = (Start)SYMBOL(library, "PsiphonTunnelStart");
    Stop stop = (Stop)SYMBOL(library, "PsiphonTunnelStop");
    if (!start || !stop) return 3;
    char *config = read_frame(), *entries = read_frame(), *path = read_frame();
    if (!config || !entries || !path) return 4;
    int32_t seconds = 100;
    struct Parameters options = {sizeof(options), path, platform, "UNKNOWN", &seconds};
    char *result = start(config, entries, &options);
    if (!result) return 5;
    // The pinned ABI returns compact JSON. The parent never logs this reply.
    printf("RESULT %s\n", result);
    fflush(stdout);
    (void)getchar();
    stop();
    return 0;
}
