/* AsmOS libc — точка входа DLL (tcc -shared, шаг 31; и самой LIBC.DLL —
 * шаг 32). Ядро AsmOS её не вызывает: она нужна формату PE. Для DLL от
 * TCC — в /TCC/LIB/libcrt.a, то есть в каждой такой DLL своя. */
int _dllstart(void *module, unsigned reason, void *reserved)
{
    (void)module;
    (void)reason;
    (void)reserved;
    return 1;
}
