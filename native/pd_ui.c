// The Dashboard files (ui/dist), packed by hook/build.dart into one block. In Go: ui/embed.go.
// The isolates share it, and the system loads only the parts that are read.
#include <stdint.h>

#if defined(_MSC_VER) && !defined(__clang__)
#define PD_API __declspec(dllexport)
// (this compiler cannot include a binary file)
#include PD_UI_BIN
PD_API const uint8_t *pd_ui(void) { return (const uint8_t *)pd_ui_data; }
#else
#if defined(_WIN32)
#define PD_API __declspec(dllexport)
#define SECTION ".section .rdata,\"dr\"\n"
#define HIDE(n) ""
#define NAME(n) n
#elif defined(__APPLE__)
#define PD_API __attribute__((visibility("default")))
#define SECTION ".section __TEXT,__const\n"
#define HIDE(n) ".private_extern " n "\n"
#define NAME(n) "_" n
#else
#define PD_API __attribute__((visibility("default")))
#define SECTION ".section .rodata,\"a\"\n"
#define HIDE(n) ".hidden " n "\n"
#define NAME(n) n
#endif

__asm__(SECTION ".globl " NAME("pd_ui_data") "\n" HIDE(NAME("pd_ui_data")) ".balign 16\n" NAME("pd_ui_data") ":\n"
        ".incbin \"" PD_UI_BIN "\"\n.text\n");
extern const uint8_t pd_ui_data[];
PD_API const uint8_t *pd_ui(void) { return pd_ui_data; }
#endif
