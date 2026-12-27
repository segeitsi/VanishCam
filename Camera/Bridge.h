#include <stdint.h>
#include <stddef.h>
int vc_signed(void);
int vc_open(void);
void vc_close(void);
void vc_install(void);
int vc_send(const uint8_t *,size_t);
int vc_check(const uint8_t *,size_t);
