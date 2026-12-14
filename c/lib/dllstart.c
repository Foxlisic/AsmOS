/* AsmOS libc — точка входа DLL, собранной TCC (tcc -shared, шаг 31).
 * Ядро AsmOS её не вызывает: она нужна формату PE. Отдельный модуль: в
 * start.c — __libc_start, который зовёт main, а у DLL main нет. */
int _dllstart(void *module, unsigned reason, void *reserved)
{
    (void)module;
    (void)reason;
    (void)reserved;
    return 1;
}
