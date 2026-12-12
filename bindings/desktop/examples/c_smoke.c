#include <stdio.h>
#include "mgl_ffi.h"

int main(void) {
  const char* ver = mgl_version();
  printf("mongol-layout-engine C-ABI version: %s\n", ver ? ver : "(null)");
  return 0;
}
