/* HERV's 32-bit negacyclic NTT (q < 2^30) on MIST-EP1: scalar and vector code.
 * Every result is compared with a plain transform computed on the board; the
 * cycles come from the counter of the SoC. Needs 128 KB of data memory. */
#include <stdint.h>
#include "herv/ntt32_core.h"

#define MAX_N 4096u
#define UART_TX   (*(volatile uint32_t *)0x10000000u)
#define UART_BUSY (*(volatile uint32_t *)0x10000004u)
#define CYCLES    (*(volatile uint32_t *)0x20000008u)

static uint32_t w[MAX_N], wp[MAX_N], iw[MAX_N], iwp[MAX_N], x[MAX_N], ref[MAX_N];

static void out(char c) { while (UART_BUSY & 1) {} UART_TX = (uint32_t)c; }
static void str(const char *s) { for (; *s; s++) { if (*s == '\n') out('\r'); out(*s); } }
static void num(uint32_t v, int width) {
  char b[12]; int i = 0;
  do { b[i++] = (char)('0' + v % 10); v /= 10; } while (v);
  while (width-- > i) out(' ');
  while (i) out(b[--i]);
}
static uint32_t instret(void) { uint32_t c; __asm__ volatile("csrr %0, minstret" : "=r"(c)); return c; }
static uint32_t mulmod(uint32_t a, uint32_t b, uint32_t q) { return (uint32_t)((uint64_t)a * b % q); }
static uint32_t powmod(uint32_t a, uint32_t e, uint32_t q) {
  uint32_t r = 1;
  for (; e; e >>= 1, a = mulmod(a, a, q)) if (e & 1) r = mulmod(r, a, q);
  return r;
}
static uint32_t companion(uint32_t a, uint32_t q) { return (uint32_t)(((uint64_t)a << 32) / q); }
static uint32_t input(uint32_t i, uint32_t q) { return i * 2654435761u % q; }

static int bench(uint32_t bits) {
  const uint32_t q = 1073479681u, n = 1u << bits;            /* prime, q = 1 mod 2^18 */
  const uint32_t psi = powmod(11, (q - 1) / (2 * n), q), ipsi = powmod(psi, q - 2, q);
  herv_ntt32_tables tb;
  uint32_t a = 1, b = 1, i, j, k, m, t;
  int vec, bad = powmod(psi, n, q) != q - 1;

  for (k = 0; k < n; k++) {
    uint32_t r = 0;
    for (i = 0; i < bits; i++) r |= ((k >> i) & 1) << (bits - 1 - i);
    w[r] = a; wp[r] = companion(a, q); iw[r] = b; iwp[r] = companion(b, q);
    a = mulmod(a, psi, q); b = mulmod(b, ipsi, q);
  }
  tb.n = n; tb.q = q; tb.w = w; tb.wp = wp; tb.iw = iw; tb.iwp = iwp;
  tb.last[0] = powmod(n, q - 2, q); tb.last[1] = companion(tb.last[0], q);
  tb.last[2] = mulmod(iw[1], tb.last[0], q); tb.last[3] = companion(tb.last[2], q);

  for (i = 0; i < n; i++) ref[i] = input(i, q);
  for (m = 1, t = n / 2; m < n; m *= 2, t /= 2)
    for (i = 0; i < m; i++)
      for (j = 2 * i * t; j < (2 * i + 1) * t; j++) {
        const uint32_t u = ref[j], v = mulmod(ref[j + t], w[m + i], q);
        ref[j] = (u + v) % q; ref[j + t] = (u + q - v) % q;
      }

  for (vec = 0; vec < 2; vec++) {
    uint32_t c, d, wrong = 0;
    for (i = 0; i < n; i++) x[i] = input(i, q);
    d = instret(); c = CYCLES; herv_ntt32_forward(&tb, x, 0, vec); c = CYCLES - c; d = instret() - d;
    for (i = 0; i < n; i++) wrong += x[i] != ref[i];
    num(n, 6); str(vec ? "  vector  forward " : "  scalar  forward "); num(c, 9); num(d, 9);
    d = instret(); c = CYCLES; herv_ntt32_inverse(&tb, x, 0, vec); c = CYCLES - c; d = instret() - d;
    for (i = 0; i < n; i++) wrong += x[i] != input(i, q);
    str("  inverse "); num(c, 9); num(d, 9); str("  wrong "); num(wrong, 0); str("\n");
    bad |= wrong != 0;
  }
  return bad;
}

int main(void) {
  uint32_t bits; int bad = 0;
  __asm__ volatile("csrs mstatus, %0" :: "r"(0x600));         /* vector unit on */
  str("\nHERV 32-bit NTT on MIST-EP1, q = 1073479681, "); num(CLK_MHZ, 0); str(" MHz\n");
  str("     n  code    direction  cycles   instr.  direction  cycles   instr.\n");
  for (bits = 6; bits <= 12; bits++) bad |= bench(bits);
  str(bad ? "ERRORS detected\n" : "Correct operation validated\n");
  str("NTT done\n");
  return bad;
}
