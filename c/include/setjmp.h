/* AsmOS libc — setjmp.h: EBX, ESI, EDI, EBP, ESP, EIP */
#ifndef _SETJMP_H
#define _SETJMP_H
typedef unsigned int jmp_buf[6];
int setjmp(jmp_buf env) __attribute__((returns_twice));
void longjmp(jmp_buf env, int val) __attribute__((noreturn));
#endif
