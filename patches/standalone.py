"""Patch upstream poe2-mac-boost src/main.m for the standalone (non-Steam) Path of Exile 2 client.

Usage: python3 -I standalone.py path/to/src/main.m   (idempotent)

1. Survive exec: the standalone client re-execs itself on the same PID right after start. Upstream drops the
   library from DYLD_INSERT_LIBRARIES and sets POE2_BOOST_ACTIVE, so after the exec the boost never loads again.
   Here the library stays in the environment, guards against a double load per image instead, and only activates
   in the game executable itself (not in helpers such as PackCheck).
2. Main-queue fallback: if the GCD main queue has not run the Metal start block after 8 s, start the Metal hooks
   from a background queue (they are install-safe while the game runs).
3. Optional CPU experiment (off unless the file "cpu_qos" exists in the boost folder): game threads created after
   load start at QOS_CLASS_USER_INTERACTIVE so macOS keeps them on the performance cores.
"""
import sys
p = sys.argv[1]
s = open(p).read()
marker = "// standalone-fallback"
if marker in s:
    sys.exit(0)
s = s.replace('#include <dlfcn.h>\n', '#include <dlfcn.h>\n#include <stdatomic.h>\n', 1)
helper = '''
// standalone-fallback: the standalone client may never service the GCD main queue, so the Metal hooks
// (concurrent compute, pass merging) would never start. Start them once, from whichever path runs first.
static atomic_bool g_metal_started, g_diag_started;
static void start_metal_once(boost_settings_t settings, const char *how) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&g_metal_started, &expected, true)) return;
    boost_log("boost: starting Metal hooks (%s)", how);
    boost_metal_start(settings);
    check_build();
}
static void start_diag_once(boost_settings_t settings) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&g_diag_started, &expected, true)) return;
    diag_start(settings, true);
}

static void __attribute__((constructor)) boot(void) {'''
old_boot = '\nstatic void __attribute__((constructor)) boot(void) {'
assert old_boot in s
s = s.replace(old_boot, helper, 1)
old = '    dispatch_async(dispatch_get_main_queue(), ^{ boost_metal_start(settings); check_build(); diag_start(settings, true); });\n'
assert old in s
new = '''    dispatch_async(dispatch_get_main_queue(), ^{ start_metal_once(settings, "main queue"); start_diag_once(settings); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (atomic_load(&g_metal_started)) return;
        boost_log("boost: main queue not serviced after 8 s; starting Metal hooks off the main thread");
        start_metal_once(settings, "background fallback");
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{ start_diag_once(settings); });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    });
'''
s = s.replace(old, new, 1)

old_guard = """    // Loaded twice: the first copy does the work.
    if (getenv("POE2_BOOST_ACTIVE")) return;
    setenv("POE2_BOOST_ACTIVE", "1", 1);
    drop_self_from_env();  // keep this library out of processes the game starts
"""
assert old_guard in s, "guard block not found"
new_guard = """    // standalone: the client re-execs itself (same pid), so the library must stay in DYLD_INSERT_LIBRARIES
    // and must not refuse the load after exec. Helpers in the bundle (PackCheck) are skipped by executable name.
    (void)drop_self_from_env;
    if (!is_game_executable()) return;
    static atomic_bool loaded_once;
    bool first = false;
    if (!atomic_compare_exchange_strong(&loaded_once, &first, true)) return;
"""
s = s.replace(old_guard, new_guard, 1)
s = s.replace('    boost_log("poe2-mac-boost %s loaded", VERSION);\n',
              '    boost_log("poe2-mac-boost %s loaded (standalone, pid %d)", VERSION, (int)getpid());\n', 1)
exe_check = """
static bool is_game_executable(void) {
    char exe[2048];
    uint32_t n = sizeof exe;
    if (_NSGetExecutablePath(exe, &n)) return true;
    CFBundleRef b = CFBundleGetMainBundle();
    CFTypeRef name = b ? CFBundleGetValueForInfoDictionaryKey(b, kCFBundleExecutableKey) : NULL;
    if (!name || CFGetTypeID(name) != CFStringGetTypeID()) return true;
    char want[512];
    if (!CFStringGetCString((CFStringRef)name, want, sizeof want, kCFStringEncodingUTF8)) return true;
    const char *base = strrchr(exe, '/');
    base = base ? base + 1 : exe;
    return strcmp(base, want) == 0;
}
"""
s = s.replace('\n// standalone-fallback:', exe_check + '\n// standalone-fallback:', 1)

# ---- CPU: thread QoS promotion (opt-in, file "cpu_qos" in the boost folder) ----
s = s.replace('#include <stdatomic.h>\n', '#include <stdatomic.h>\n#include <pthread/qos.h>\n', 1)
cpu = """
// standalone-cpu: optional thread QoS promotion. Game threads created after load start at QOS_CLASS_USER_INTERACTIVE,
// so macOS keeps them on the performance cores. Opt-in: on only if the file "cpu_qos" exists in the boost folder.
typedef struct { void *(*fn)(void *); void *arg; } boost_qos_tramp_t;
static atomic_bool g_cpu_qos;
static atomic_int g_qos_threads;
static void *boost_qos_trampoline(void *p) {
    boost_qos_tramp_t t = *(boost_qos_tramp_t *)p;
    free(p);
    if (pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0) == 0) atomic_fetch_add(&g_qos_threads, 1);
    return t.fn(t.arg);
}
static int boost_pthread_create(pthread_t *th, const pthread_attr_t *attr, void *(*fn)(void *), void *arg) {
    if (!atomic_load(&g_cpu_qos)) return pthread_create(th, attr, fn, arg);
    boost_qos_tramp_t *t = malloc(sizeof *t);
    if (!t) return pthread_create(th, attr, fn, arg);
    t->fn = fn;
    t->arg = arg;
    int r = pthread_create(th, attr, boost_qos_trampoline, t);
    if (r) free(t);
    return r;
}
__attribute__((used)) static const struct { const void *replacement; const void *replacee; } boost_interposers[]
    __attribute__((section("__DATA,__interpose"))) = {
    { (const void *)(uintptr_t)boost_pthread_create, (const void *)(uintptr_t)pthread_create },
};
static void cpu_qos_start(void) {
    const char *dir = boost_folder();
    if (!dir) return;
    char path[1200];
    snprintf(path, sizeof path, "%s/cpu_qos", dir);
    if (access(path, F_OK) != 0) { boost_log("boost: cpu qos off (experiment; turn on with: poe2-boost-standalone.sh cpu-on)"); return; }
    atomic_store(&g_cpu_qos, true);
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);  // main thread
    boost_log("boost: cpu qos on: game threads start at user-interactive (performance cores)");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        boost_log("boost: cpu qos: %d threads promoted", atomic_load(&g_qos_threads));
    });
}
"""
s = s.replace('\n// standalone-fallback:', cpu + '\n// standalone-fallback:', 1)
s = s.replace('    boost_log("poe2-mac-boost %s loaded (standalone, pid %d)", VERSION, (int)getpid());\n',
              '    boost_log("poe2-mac-boost %s loaded (standalone, pid %d)", VERSION, (int)getpid());\n    cpu_qos_start();\n', 1)

open(p, 'w').write(s)
print("patched", p)
