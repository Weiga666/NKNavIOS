#pragma once
#if __has_include(<zlib.h>)
#include <zlib.h>
#else
#include <cstdint>
// Standard C ABI declarations for system zlib / MinGW-w64 zlib1.dll when <zlib.h> is not installed separately
using Bytef = unsigned char;
using uLong = unsigned long;
using uLongf = unsigned long;
#ifndef Z_OK
#define Z_OK 0
#endif
extern "C" int uncompress(Bytef* dest, uLongf* destLen, const Bytef* source, uLong sourceLen);
#endif
