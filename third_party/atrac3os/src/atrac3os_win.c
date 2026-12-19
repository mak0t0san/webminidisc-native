/*
 * atrac3os — native Windows CLI for the original Sony ATRAC3/ATRAC3+ encoder.
 *
 * Upstream (webminidisc extra/atrac3os) is a Caldera system image: program.c
 * wraps Sony's libatrac.so.1 (i386 ELF) with GCC inline-asm port I/O and runs
 * inside v86 in the browser. There is no Windows libatrac, so the native path
 * delegates to Sony's own Windows host tool `psp_at3tool.exe` (PSP SDK,
 * "SCEI ATRAC3plus Codec TOOL", statically linked, needs msvcr71.dll) which
 * must sit next to this executable.
 *
 * CLI mirrors at3tool:
 *   atrac3os.exe [-e|-d] [-br N] [-loop S E] [-wholeloop] [-repeat N] file1 [file2]
 *   atrac3os.exe --list-codecs
 *   atrac3os.exe -h | --help
 *
 * Encode output difference vs psp_at3tool: the RIFF "ATRAC-WAVE" header
 * (12 + fmt + fact chunks + data-chunk header; 76 bytes for the 2 s test WAV)
 * is stripped, so file2 contains raw ATRAC frames — exactly what program.c's
 * encode_atrac() emits (0-byte header) and what NetMD upload expects.
 * Decode (-d) is passed through (psp_at3tool writes PCM WAV).
 *
 * Bitrate table embedded from the vendored configs.c (reverse-engineered by
 * @cillyvms) powers --list-codecs and the sanity check.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>

#include "configs.c"

static const char *USAGE =
    "atrac3os — native Sony ATRAC3/ATRAC3+ encoder (psp_at3tool.exe sidecar)\n"
    "\n"
    "Usage : atrac3os [-<option>] file1 file2\n"
    "  -e : encode file1 (16-bit linear PCM WAV, 44100 Hz) to file2 (raw ATRAC frames)\n"
    "  -d : decode file1 (ATRAC3/ATRAC3+) to file2 (16-bit linear PCM WAV)\n"
    "  -br N : bitrate in kbps (encode mode)\n"
    "  -loop S E : loop start/end sample offsets (encode mode)\n"
    "  -wholeloop : loop the whole file (encode mode)\n"
    "  -repeat N : repeat loop N times when decoding (default 2)\n"
    "  --list-codecs : show supported bitrate/channel combinations\n"
    "  -h, --help : this help\n"
    "\n"
    "Encode output is raw ATRAC frames: the RIFF ATRAC-WAVE header psp_at3tool\n"
    "writes is stripped (matches extra/atrac3os program.c output, 0-byte header).\n";

static void list_codecs(void) {
    printf("%-10s %-8s %-9s %-10s %s\n", "codec", "bitrate", "channels", "frame_size", "samples/frame");
    for (size_t i = 0; i < sizeof(supported_encoding_configurations) / sizeof(supported_encoding_configurations[0]); i++) {
        const atrac_encoding_configuration *d = &supported_encoding_configurations[i];
        printf("%-10s %-8u %-9u 0x%-8x %u\n",
               d->atrac_version == ATRAC_VERSION_3PLUS ? "ATRAC3+" : "ATRAC3",
               d->bitrate_kbps, d->channel_count, d->frame_size,
               d->samples_per_channel_per_frame);
    }
}

/* Port of webminidisc src/utils.ts getATRACWAVEncoding chunk walk: offset of
 * ATRAC data = 12 + sum(preceding chunk sizes + 8) + 8 (data-chunk header). */
static long riff_data_offset(const unsigned char *buf, long len) {
    if (len < 12 || memcmp(buf, "RIFF", 4) != 0 || memcmp(buf + 8, "WAVE", 4) != 0)
        return -1;
    long pos = 12;
    while (pos + 8 <= len) {
        long chunk_size = (long)buf[pos + 4] | ((long)buf[pos + 5] << 8) |
                          ((long)buf[pos + 6] << 16) | ((long)buf[pos + 7] << 24);
        if (memcmp(buf + pos, "data", 4) == 0)
            return pos + 8;
        pos += 8 + chunk_size;
    }
    return -1;
}

static int strip_atrac_wave_header(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "atrac3os: cannot open %s\n", path); return 1; }
    fseek(f, 0, SEEK_END);
    long len = ftell(f);
    fseek(f, 0, SEEK_SET);
    unsigned char *buf = (unsigned char *)malloc(len ? len : 1);
    if (!buf || fread(buf, 1, len, f) != (size_t)len) {
        fprintf(stderr, "atrac3os: read failed\n"); free(buf); fclose(f); return 1;
    }
    fclose(f);
    long data_off = riff_data_offset(buf, len);
    if (data_off < 0) {
        fprintf(stderr, "atrac3os: no RIFF WAVE 'data' chunk in %s (left as-is)\n", path);
        free(buf);
        return 0;
    }
    f = fopen(path, "wb");
    if (!f) { fprintf(stderr, "atrac3os: cannot rewrite %s\n", path); free(buf); return 1; }
    fwrite(buf + data_off, 1, len - data_off, f);
    fclose(f);
    fprintf(stderr, "atrac3os: stripped %ld-byte ATRAC-WAVE header, %ld raw ATRAC bytes written\n",
            data_off, len - data_off);
    free(buf);
    return 0;
}

static int run_sidecar(int argc, char **argv) {
    char exe_path[MAX_PATH];
    DWORD n = GetModuleFileNameA(NULL, exe_path, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) { fprintf(stderr, "atrac3os: GetModuleFileName failed\n"); return 1; }
    char *slash = strrchr(exe_path, '\\');
    if (slash) slash[1] = '\0'; else exe_path[0] = '\0';
    char sidecar[MAX_PATH];
    sprintf(sidecar, "%spsp_at3tool.exe", exe_path);

    /* Build command line: sidecar + all original args, quoted. */
    size_t cap = strlen(sidecar) + 4;
    for (int i = 1; i < argc; i++) cap += strlen(argv[i]) + 3;
    char *cmd = (char *)malloc(cap);
    sprintf(cmd, "\"%s\"", sidecar);
    for (int i = 1; i < argc; i++) {
        size_t l = strlen(cmd);
        sprintf(cmd + l, " \"%s\"", argv[i]);
    }
    STARTUPINFOA si = {0};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi = {0};
    if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi)) {
        fprintf(stderr, "atrac3os: failed to start %s (err=%lu)\n", sidecar, GetLastError());
        free(cmd);
        return 1;
    }
    free(cmd);
    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exit_code = 0;
    GetExitCodeProcess(pi.hProcess, &exit_code);
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
    return (int)exit_code;
}

int main(int argc, char **argv) {
    if (argc < 2) { fputs(USAGE, stdout); return 1; }
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-h") || !strcmp(argv[i], "--help")) { fputs(USAGE, stdout); return 0; }
        if (!strcmp(argv[i], "--list-codecs")) { list_codecs(); return 0; }
    }

    int encoding = 0;
    int file2_index = -1;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-e")) encoding = 1;
        if (!strcmp(argv[i], "-d")) encoding = -1;
    }
    /* Last non-option argument is file2 (where psp_at3tool writes). */
    for (int i = argc - 1; i >= 1; i--) {
        if (argv[i][0] != '-') { file2_index = i; break; }
    }
    /* Options with values: -br N, -loop S E, -repeat N — skip their operands
     * when scanning for file2. */
    if (file2_index >= 0) {
        for (int i = 1; i < argc - 1; i++) {
            if (!strcmp(argv[i], "-br") || !strcmp(argv[i], "-repeat")) {
                if (file2_index == i + 1) { file2_index = -1; }
            } else if (!strcmp(argv[i], "-loop")) {
                if (file2_index == i + 1 || file2_index == i + 2) { file2_index = -1; }
            }
        }
    }

    int rc = run_sidecar(argc, argv);
    if (rc != 0) return rc;
    if (encoding == 1 && file2_index >= 1) {
        char full[MAX_PATH];
        if (!_fullpath(full, argv[file2_index], MAX_PATH)) {
            fprintf(stderr, "atrac3os: cannot resolve output path\n");
            return 1;
        }
        return strip_atrac_wave_header(full);
    }
    return 0;
}