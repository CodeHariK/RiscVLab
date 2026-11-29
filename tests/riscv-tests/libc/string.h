// The few C library declarations the -v kernel (src/env/v) includes.
// Homebrew's riscv64-elf-gcc is a compiler without a C library, so these
// headers stand in for one; the functions themselves are in
// src/env/v/string.c. (stdint.h and stddef.h come from GCC itself, with
// -ffreestanding: see the Makefile.)
#ifndef RISCVLAB_STRING_H
#define RISCVLAB_STRING_H

#include <stddef.h>

void* memcpy(void* dest, const void* src, size_t len);
void* memset(void* dest, int byte, size_t len);
int memcmp(const void* s1, const void* s2, size_t n);
size_t strlen(const char* s);
int strcmp(const char* s1, const char* s2);
char* strcpy(char* dest, const char* src);

#endif
