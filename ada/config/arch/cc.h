#include <sys/types.h>
#include <stdint.h>
void stone_panic(void);
uint32_t sys_now(void);
uint32_t stone_random(void);
#define LWIP_RAND() stone_random()
#define LWIP_NO_CTYPE_H 1
#define LWIP_NO_INTTYPES_H 0
#define LWIP_NO_UNISTD_H 1
#define LWIP_PLATFORM_BYTESWAP 0
