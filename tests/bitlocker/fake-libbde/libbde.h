/* A made-up libbde for test-bitlocker.ps1: a "volume" of FAKE_BDE_SIZE bytes, with places that cannot be read.
 * FAKE_BDE_BAD = "start length start length ..."; FAKE_BDE_GONE = from this offset on the drive no longer answers at all.
 * It lets the test compile the real bdeexport.c without libbde. Nothing here opens a drive. ASCII only. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

typedef uint64_t size64_t;
typedef struct { int dummy; } libbde_volume_t;
typedef struct { int dummy; } libbde_error_t;
#define LIBBDE_OPEN_READ 1

static int fake_gone = 0;

static uint64_t fake_number(const char *name) {
    const char *v = getenv(name);
    return v ? strtoull(v, NULL, 10) : 0;
}

static int libbde_volume_initialize(libbde_volume_t **v, libbde_error_t **e) { (void)e; *v = calloc(1, sizeof(**v)); return 1; }
static int libbde_volume_set_utf8_recovery_password(libbde_volume_t *v, const uint8_t *k, size_t n, libbde_error_t **e) { (void)v; (void)k; (void)n; (void)e; return 1; }
static int libbde_volume_set_utf8_password(libbde_volume_t *v, const uint8_t *k, size_t n, libbde_error_t **e) { (void)v; (void)k; (void)n; (void)e; return 1; }
static int libbde_volume_open(libbde_volume_t *v, const char *p, int f, libbde_error_t **e) { (void)v; (void)p; (void)f; (void)e; return 1; }
static int libbde_volume_is_locked(libbde_volume_t *v, libbde_error_t **e) { (void)v; (void)e; return 0; }
static int libbde_volume_get_size(libbde_volume_t *v, size64_t *s, libbde_error_t **e) { (void)v; (void)e; *s = fake_number("FAKE_BDE_SIZE"); return 1; }
static int libbde_volume_get_encryption_method(libbde_volume_t *v, uint16_t *m, libbde_error_t **e) { (void)v; (void)e; *m = 0x8005; return 1; }
static int libbde_volume_close(libbde_volume_t *v, libbde_error_t **e) { (void)v; (void)e; return 0; }
static int libbde_volume_free(libbde_volume_t **v, libbde_error_t **e) { (void)e; free(*v); *v = NULL; return 1; }
static int libbde_error_fprint(libbde_error_t *e, FILE *f) { (void)e; fprintf(f, "made-up read error\n"); return 1; }
static void libbde_error_free(libbde_error_t **e) { free(*e); *e = NULL; }

static ssize_t libbde_volume_read_buffer_at_offset(libbde_volume_t *v, void *buf, size_t n, off64_t at, libbde_error_t **e) {
    uint64_t from = (uint64_t)at, gone = fake_number("FAKE_BDE_GONE");
    const char *p = getenv("FAKE_BDE_BAD");
    int bad;
    size_t i;
    (void)v;
    if (gone && from + n > gone) { fake_gone = 1; }
    bad = fake_gone;
    while (p && *p && !bad) {
        char *q;
        uint64_t start = strtoull(p, &q, 10), length = strtoull(q, &q, 10);
        bad = (from < start + length && start < from + n);
        p = q;
    }
    if (bad) { memset(buf, 0xEE, n); *e = calloc(1, sizeof(**e)); return -1; }   /* a failed read leaves rubbish */
    for (i = 0; i < n; i++) { ((uint8_t *)buf)[i] = (uint8_t)(1 + ((from + i) / 4096) % 251); }
    return (ssize_t)n;
}