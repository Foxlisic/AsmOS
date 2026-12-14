/* AsmOS libc — dlopen, dlsym, dlclose, dlerror (шаг 32).
 * Тонкая прослойка над SYS_DLL_OPEN/SYM/CLOSE: описатель DLL — её база
 * в памяти процесса. dlerror — текст последней ошибки (и сброс). */
#include <dlfcn.h>
#include <asmos.h>

static const char *dl_err;

static void *dl_fail(int code)
{
    switch (-code) {
    case FS_E_NOTFOUND: dl_err = "DLL not found"; break;
    case E_NOSYM:       dl_err = "symbol not found"; break;
    case E_NOMEM:       dl_err = "out of memory or too many DLLs"; break;
    case E_INVAL:       dl_err = "bad DLL handle"; break;
    case E_FAULT:       dl_err = "bad name"; break;
    default:            dl_err = "not a valid DLL"; break;
    }
    return 0;
}

void *dlopen(const char *name, int flags)
{
    int r;
    (void)flags;
    if (!name)
        return dl_fail(-E_INVAL);       /* «сама программа» — не поддержано */
    r = sys_dll_open(name);
    return r < 0 && r > -1000 ? dl_fail(r) : (void *)r;
}

void *dlsym(void *handle, const char *name)
{
    int r = sys_dll_sym((int)handle, name);
    return r < 0 && r > -1000 ? dl_fail(r) : (void *)r;
}

int dlclose(void *handle)
{
    int r = sys_dll_close((int)handle);
    if (r < 0) {
        dl_fail(r);
        return -1;
    }
    return 0;
}

const char *dlerror(void)
{
    const char *e = dl_err;
    dl_err = 0;
    return e;
}
