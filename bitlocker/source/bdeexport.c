/*
 * bdeexport.c - Read-only BitLocker volume decrypter/exporter for Ianitor.
 *
 * Uses libbde (Joachim Metz / libyal, LGPL-3.0-or-later) to open a locked
 * BitLocker volume read-only and stream decrypted sectors to a raw NTFS/FAT
 * image file, without requiring manage-bde.exe or any kernel filesystem driver.
 *
 * A place that cannot be read is zeros in the image, so every other byte keeps
 * its offset and the image keeps its size. stdout: "MISSING <offset> <length>"
 * for each such place.
 * Exit codes: 0 = complete, 1 = not completed, 2 = wrong key, 3 = completed
 * with missing places.
 *
 * Licence: LGPL-3.0-or-later (matching libbde).
 * ASCII only.
 */

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libbde.h>

#define CHUNK_SIZE (1024 * 1024)
#define PIECE_SIZE 4096             /* the smallest part that is given up */
#define PIECE_SIZE_DEAD (64 * 1024) /* the same inside a long dead area, where each failed read takes seconds */
#define DEAD_CHUNKS 16              /* so many chunks in a row without one good byte = a long dead area */

typedef struct {
    uint64_t start;
    uint64_t length;
    uint64_t total;
} missing_t;

static void secure_zero(void *p, size_t n) {
    volatile unsigned char *vp = (volatile unsigned char *)p;
    while (n--) {
        *vp++ = 0;
    }
}

static void print_usage(FILE *out) {
    fprintf(out,
        "Usage: bdeexport [options] <source> [output.img]\n"
        "  --recovery-stdin   Read 48-digit recovery password from stdin (recommended)\n"
        "  --password-stdin   Read user password from stdin (recommended)\n"
        "  -r <key>           48-digit recovery password\n"
        "  -p <password>      User password\n"
        "  --verify-only      Verify key and print volume info without writing\n"
        "  -h, --help         Show this help\n");
}

static void print_libbde_error(const char *prefix, libbde_error_t *error) {
    fprintf(stderr, "%s\n", prefix);
    if (error != NULL) {
        libbde_error_fprint(error, stderr);
    }
}

static int read_line_stdin(char *buf, size_t cap) {
    if (fgets(buf, (int)cap, stdin) == NULL) {
        return -1;
    }
    size_t len = strlen(buf);
    while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r')) {
        buf[--len] = '\0';
    }
    return (int)len;
}

static void flush_missing(missing_t *m) {
    if (m->length > 0) {
        printf("MISSING %llu %llu\n",
               (unsigned long long)m->start, (unsigned long long)m->length);
        fflush(stdout);
        m->total += m->length;
        m->length = 0;
    }
}

static void add_missing(missing_t *m, uint64_t offset, size_t length) {
    if (m->length > 0 && m->start + m->length == offset) {
        m->length += length;
        return;
    }
    flush_missing(m);
    m->start = offset;
    m->length = length;
}

/* Fills buf. What cannot be read is halved down to min_piece, and then zeros.
 * Returns the number of bytes that were read. */
static size_t read_pieces(libbde_volume_t *volume, uint8_t *buf, size_t want,
                          uint64_t offset, size_t min_piece, missing_t *m) {
    size_t done = 0;
    while (done < want) {
        libbde_error_t *error = NULL;
        ssize_t got = libbde_volume_read_buffer_at_offset(
            volume, buf + done, want - done, (off64_t)(offset + done), &error);
        if (error != NULL) {
            libbde_error_free(&error);
        }
        if (got <= 0) {
            break;
        }
        done += (size_t)got;
    }
    size_t left = want - done;
    if (left == 0) {
        return done;
    }
    if (left <= min_piece) {
        memset(buf + done, 0, left);
        add_missing(m, offset + done, left);
        return done;
    }
    size_t half = (left / 2 + min_piece - 1) / min_piece * min_piece;
    size_t good = done;
    good += read_pieces(volume, buf + done, half, offset + done, min_piece, m);
    good += read_pieces(volume, buf + done + half, left - half,
                        offset + done + half, min_piece, m);
    return good;
}

int main(int argc, char **argv) {
    const char *src_path = NULL;
    const char *dst_path = NULL;
    char key_buf[512];
    int key_mode = 0; /* 0 = none, 1 = recovery, 2 = password */
    int read_stdin_mode = 0;
    int verify_only = 0;
    int i;

    memset(key_buf, 0, sizeof(key_buf));

    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
            print_usage(stdout);
            return 0;
        } else if (strcmp(argv[i], "--recovery-stdin") == 0) {
            key_mode = 1;
            read_stdin_mode = 1;
        } else if (strcmp(argv[i], "--password-stdin") == 0) {
            key_mode = 2;
            read_stdin_mode = 1;
        } else if (strcmp(argv[i], "-r") == 0 && i + 1 < argc) {
            key_mode = 1;
            read_stdin_mode = 0;
            snprintf(key_buf, sizeof(key_buf), "%s", argv[++i]);
        } else if (strcmp(argv[i], "-p") == 0 && i + 1 < argc) {
            key_mode = 2;
            read_stdin_mode = 0;
            snprintf(key_buf, sizeof(key_buf), "%s", argv[++i]);
        } else if (strcmp(argv[i], "--verify-only") == 0) {
            verify_only = 1;
        } else if (argv[i][0] == '-' && argv[i][1] != '\0') {
            fprintf(stderr, "Unknown option: %s\n", argv[i]);
            print_usage(stderr);
            return 1;
        } else if (src_path == NULL) {
            src_path = argv[i];
        } else if (dst_path == NULL) {
            dst_path = argv[i];
        } else {
            fprintf(stderr, "Too many arguments.\n");
            print_usage(stderr);
            return 1;
        }
    }

    if (src_path == NULL || (!verify_only && dst_path == NULL)) {
        print_usage(stderr);
        return 1;
    }

    if (read_stdin_mode) {
        if (read_line_stdin(key_buf, sizeof(key_buf)) <= 0) {
            fprintf(stderr, "No key or password received on stdin.\n");
            secure_zero(key_buf, sizeof(key_buf));
            return 1;
        }
    }

    libbde_volume_t *volume = NULL;
    libbde_error_t *error = NULL;
    FILE *out = NULL;
    uint8_t *buf = NULL;
    int rc = 1;

    if (libbde_volume_initialize(&volume, &error) != 1) {
        print_libbde_error("Failed to initialize libbde volume.", error);
        goto cleanup;
    }

    if (key_mode == 1) {
        if (libbde_volume_set_utf8_recovery_password(
                volume, (const uint8_t *)key_buf, strlen(key_buf), &error) != 1) {
            print_libbde_error("Invalid recovery password format.", error);
            rc = 2;
            goto cleanup;
        }
    } else if (key_mode == 2) {
        if (libbde_volume_set_utf8_password(
                volume, (const uint8_t *)key_buf, strlen(key_buf), &error) != 1) {
            print_libbde_error("Invalid password.", error);
            rc = 2;
            goto cleanup;
        }
    }
    secure_zero(key_buf, sizeof(key_buf));

    if (libbde_volume_open(volume, src_path, LIBBDE_OPEN_READ, &error) != 1) {
        print_libbde_error("Failed to open BitLocker volume.", error);
        goto cleanup;
    }

    int locked = libbde_volume_is_locked(volume, &error);
    if (locked != 0) {
        fprintf(stderr, "Volume is still locked (check the recovery key or password).\n");
        rc = 2;
        goto cleanup;
    }

    size64_t vol_size = 0;
    if (libbde_volume_get_size(volume, &vol_size, &error) != 1) {
        print_libbde_error("Failed to read BitLocker volume size.", error);
        goto cleanup;
    }

    uint16_t enc_method = 0;
    (void)libbde_volume_get_encryption_method(volume, &enc_method, &error);
    if (error != NULL) {
        libbde_error_free(&error);
    }

    printf("UNLOCKED SIZE=%llu METHOD=0x%04X\n",
           (unsigned long long)vol_size, (unsigned int)enc_method);
    fflush(stdout);

    if (verify_only) {
        rc = 0;
        goto cleanup;
    }

    out = fopen(dst_path, "wb");
    if (out == NULL) {
        fprintf(stderr, "Could not open output file '%s': %s\n", dst_path, strerror(errno));
        goto cleanup;
    }

    buf = (uint8_t *)malloc(CHUNK_SIZE);
    if (buf == NULL) {
        fprintf(stderr, "Out of memory allocating 1 MiB buffer.\n");
        goto cleanup;
    }

    uint64_t offset = 0;
    uint64_t last_good = 0; /* the last chunk that was read whole; before the first one, the end of the volume */
    if ((uint64_t)vol_size > CHUNK_SIZE) {
        last_good = (uint64_t)vol_size - CHUNK_SIZE;
    }
    unsigned int dead = 0;  /* chunks in a row without one good byte */
    missing_t missing = {0, 0, 0};
    int last_pct = -1;
    while (offset < (uint64_t)vol_size) {
        size_t want = CHUNK_SIZE;
        if ((uint64_t)vol_size - offset < (uint64_t)want) {
            want = (size_t)((uint64_t)vol_size - offset);
        }
        size_t good = read_pieces(volume, buf, want, offset,
                                  dead >= DEAD_CHUNKS ? PIECE_SIZE_DEAD : PIECE_SIZE, &missing);
        dead = (good == 0) ? dead + 1 : 0;
        if (fwrite(buf, 1, want, out) != want) {
            fprintf(stderr, "Write error on output file '%s': %s\n", dst_path, strerror(errno));
            goto cleanup;
        }
        if (dead > 0 && dead % DEAD_CHUNKS == 0) {
            /* a dead area, or a drive that is gone? A chunk that was good before tells */
            if (libbde_volume_read_buffer_at_offset(
                    volume, buf, CHUNK_SIZE, (off64_t)last_good, &error) <= 0) {
                flush_missing(&missing);
                print_libbde_error("Read error: the drive no longer answers.", error);
                goto cleanup;
            }
        }
        if (good == CHUNK_SIZE) {
            last_good = offset;
        }
        offset += (uint64_t)want;
        int pct = (vol_size > 0) ? (int)((offset * 100ULL) / (uint64_t)vol_size) : 100;
        if (pct != last_pct) {
            last_pct = pct;
            printf("PCT %d %llu %llu\n", pct,
                   (unsigned long long)offset, (unsigned long long)vol_size);
            fflush(stdout);
        }
    }

    if (fflush(out) != 0) {
        fprintf(stderr, "Flush error on output file '%s': %s\n", dst_path, strerror(errno));
        goto cleanup;
    }
    flush_missing(&missing);
    rc = (missing.total > 0) ? 3 : 0;

cleanup:
    secure_zero(key_buf, sizeof(key_buf));
    if (buf != NULL) {
        secure_zero(buf, CHUNK_SIZE);
        free(buf);
    }
    if (out != NULL) {
        fclose(out);
    }
    if (volume != NULL) {
        libbde_volume_close(volume, NULL);
        libbde_volume_free(&volume, NULL);
    }
    if (error != NULL) {
        libbde_error_free(&error);
    }
    return rc;
}
