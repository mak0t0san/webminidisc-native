/*
 * ksasm — Keystone ARM/THUMB assembler sidecar for webminidisc-native.
 *
 * Reads Keystone assembly text (file arg or stdin), assembles it with the
 * vendored keystone static library (third_party/keystone/src, tag 0.9.2),
 * and writes raw machine code to a file (-o) or stdout.
 *
 * Mirrors netmd-exploits/dist/assembler/keystone-arm.js:
 *   new Keystone(ARCH_ARM=1, MODE_ARM=1 | MODE_THUMB=16), asm(code, 0).
 *
 * Usage:
 *   ksasm [--arch arm|arm64] [--mode <arm|thumb|N>] [--bigend]
 *         [-o out.bin] [in.s]
 *
 *   --arch   target architecture (default: arm)
 *   --mode   "arm"/"a32" => KS_MODE_ARM (32-bit ARM, default);
 *            "thumb"/"t16"/"t32"/16    => KS_MODE_THUMB;
 *            32                       => KS_MODE_ARM;
 *            any other integer is passed through as the raw mode bitmask
 *            (e.g. 1073741824 = KS_MODE_BIG_ENDIAN)
 *   --bigend OR in KS_MODE_BIG_ENDIAN
 *   -o FILE  write machine code to FILE (default: stdout, binary)
 *
 * Exit: 0 on success; 1 on usage/IO/assembler error (message on stderr).
 */

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <keystone/keystone.h>

#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#define KSASM_SET_BINARY() _setmode(_fileno(stdout), _O_BINARY)
#else
#define KSASM_SET_BINARY() ((void)0)
#endif

static void die(const char *fmt, ...)
{
    va_list ap;
    fprintf(stderr, "ksasm: ");
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    fputc('\n', stderr);
    exit(1);
}

static void usage(void)
{
    fprintf(stderr,
        "Usage: ksasm [--arch arm|arm64] [--mode <arm|thumb|N>] [--bigend]\n"
        "             [-o out.bin] [in.s]\n"
        "  Reads Keystone assembly (file or stdin), writes raw machine code\n"
        "  to -o file or stdout. Default: KS_ARCH_ARM, KS_MODE_ARM (32-bit).\n"
        "  --mode 16 == KS_MODE_THUMB; symbolic arm/thumb or raw bitmask ok.\n");
    exit(1);
}

static char *read_all(const char *path, size_t *out_len)
{
    FILE *f = stdin;
    size_t cap = 64 * 1024, len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf)
        die("out of memory");
    if (path) {
        f = fopen(path, "rb");
        if (!f)
            die("cannot open %s", path);
    }
    for (;;) {
        size_t n;
        if (len + 4096 > cap) {
            cap *= 2;
            buf = (char *)realloc(buf, cap);
            if (!buf)
                die("out of memory");
        }
        n = fread(buf + len, 1, cap - len - 1, f);
        len += n;
        if (n == 0) {
            if (ferror(f))
                die("read error%s%s", path ? ": " : "", path ? path : " (stdin)");
            break;
        }
    }
    buf[len] = '\0';
    if (path)
        fclose(f);
    *out_len = len;
    return buf;
}

int main(int argc, char **argv)
{
    const char *infile = NULL;
    const char *outfile = NULL;
    ks_arch arch = KS_ARCH_ARM;
    int mode = KS_MODE_ARM; /* 32-bit ARM (A32) by default */

    int i;
    for (i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (!strcmp(a, "-h") || !strcmp(a, "--help"))
            usage();
        else if (!strcmp(a, "--arch") && i + 1 < argc) {
            const char *v = argv[++i];
            if (!strcmp(v, "arm") || !strcmp(v, "aarch32"))
                arch = KS_ARCH_ARM;
            else if (!strcmp(v, "arm64") || !strcmp(v, "aarch64"))
                arch = KS_ARCH_ARM64;
            else
                die("unknown --arch %s (arm|arm64)", v);
        }
        else if (!strcmp(a, "--mode") && i + 1 < argc) {
            const char *v = argv[++i];
            char *end = NULL;
            long raw;
            if (!strcmp(v, "arm") || !strcmp(v, "a32"))
                mode = KS_MODE_ARM;
            else if (!strcmp(v, "thumb") || !strcmp(v, "t16") ||
                     !strcmp(v, "t32"))
                mode = KS_MODE_THUMB;
            else {
                raw = strtol(v, &end, 0);
                if (!end || *end)
                    die("unknown --mode %s", v);
                if (raw == 16)
                    mode = KS_MODE_THUMB; /* convenience: 16-bit == thumb */
                else if (raw == 32)
                    mode = KS_MODE_ARM;
                else
                    mode = (int)raw; /* raw mode bitmask passthrough */
            }
        }
        else if (!strcmp(a, "--bigend"))
            mode |= KS_MODE_BIG_ENDIAN;
        else if ((!strcmp(a, "-o") || !strcmp(a, "--output")) &&
                 i + 1 < argc)
            outfile = argv[++i];
        else if (a[0] == '-')
            die("unknown option %s", a);
        else if (infile)
            die("multiple input files");
        else
            infile = a;
    }

    {
        size_t len;
        char *src = read_all(infile, &len);
        ks_engine *ks = NULL;
        ks_err err;
        int ret;
        unsigned char *enc = NULL;
        size_t encsz = 0, cnt = 0;

        err = ks_open(arch, mode, &ks);
        if (err != KS_ERR_OK)
            die("ks_open(arch=%d, mode=%d) failed: %s (%u)",
                (int)arch, mode, ks_strerror(err), (unsigned)err);

        ret = ks_asm(ks, src, 0, &enc, &encsz, &cnt);
        if (ret != 0 || !enc) {
            err = ks_errno(ks);
            die("ks_asm failed: %s (%u)", ks_strerror(err),
                (unsigned)err);
        }

        if (outfile) {
            FILE *f = fopen(outfile, "wb");
            if (!f)
                die("cannot write %s", outfile);
            if (encsz && fwrite(enc, 1, encsz, f) != encsz)
                die("short write to %s", outfile);
            fclose(f);
            fprintf(stderr, "ksasm: %lu statement(s), %lu byte(s) -> %s\n",
                    (unsigned long)cnt, (unsigned long)encsz, outfile);
        } else {
            KSASM_SET_BINARY();
            if (encsz && fwrite(enc, 1, encsz, stdout) != encsz)
                die("short write to stdout");
            fflush(stdout);
            fprintf(stderr, "ksasm: %lu statement(s), %lu byte(s)\n",
                    (unsigned long)cnt, (unsigned long)encsz);
        }

        ks_free(enc);
        ks_close(ks);
        free(src);
    }
    return 0;
}
