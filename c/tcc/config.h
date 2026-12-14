/* AsmOS — config.h для TCC (шаг 30). Вместо того, что пишет configure.
 * Цель: i386, формат PE в варианте AsmOS (TCC_TARGET_ASMOS). Один и тот же
 * исходник собирается дважды: для хоста (tcc-host, им готовятся libc и
 * libtcc1 на диск) и для самой AsmOS (TCC.EXE). */
#define TCC_VERSION "0.9.28rc"
#define ONE_SOURCE 1
#define TCC_TARGET_I386 1
#define TCC_TARGET_PE 1
#define TCC_TARGET_ASMOS 1
#define CONFIG_TCC_PREDEFS 0        /* tccdefs.h читается с диска */
#define CONFIG_TCC_BACKTRACE 0
#define CONFIG_TCC_BCHECK 0
#define CONFIG_TCC_SEMLOCK 0
#ifndef CONFIG_TCCDIR
# define CONFIG_TCCDIR "/TCC"       /* {B}: /TCC/INCLUDE, /TCC/LIB */
#endif
/* -run (шаг 31) — только у TCC внутри AsmOS (собран с -D__ASMOS__):
 * программа компонуется в память своего же процесса и вызывается */
#ifdef __ASMOS__
# define TCC_IS_NATIVE 1
/* DLL в -run (шаг 32) — через dlopen/dlsym из libc (SYS_DLL_OPEN/SYM) */
#else
# define CONFIG_TCC_STATIC 1        /* на хосте -run нет: dlopen не нужен */
#endif
