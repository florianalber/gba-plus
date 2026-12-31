/* Test program for tb_state_roundtrip.
   Runs a loop that depends on everything a state has to bring back: registers of all
   CPU modes, three timers (one cascaded), interrupts from the timers and the picture, DMA 3 and Halt. Every round it
   writes its number (MARK) and a sum over all of that (SUM) to the large WRam, where
   the bench reads them. An interrupt handler in start.s counts in MARK2. */
typedef unsigned u32; typedef unsigned short u16;
#define R16(a) (*(volatile u16*)(a))
#define R32(a) (*(volatile u32*)(a))
#define MARK R32(0x0203FF00)
#define SUM  R32(0x0203FF04)
extern void irq_handler(void);
extern u32 fiq_swap(u32), mode_mix(u32, u32), svc_div(u32, u32);
extern void halt_cpu(void);
volatile u32 irq_count;
static u32 ents[32];
static volatile u16 fill;
static const u32 table[16] = {
  0x9E3779B9, 0x7F4A7C15, 0xF39CC060, 0x5CEDC834, 0x1082276B, 0xF3A27251, 0xF86C6A11, 0xD0C18E95,
  0x2767F0B1, 0x53D5A79D, 0xEB9D2A8F, 0x32583499, 0xFAF1039D, 0x260E05CC, 0x6C078965, 0x3C6EF372 };

__attribute__((noinline)) static u32 work(u32 s, u32 i)
{
  for (int k = 0; k < 8; k++) {
    u32 *e = &ents[(i + k * 5) & 31];
    s = s * 1664525u + 1013904223u;
    *e += s >> 7;
    s ^= *e << 3;
    if (s & 0x800) s += table[(s >> 3) & 15];
  }
  return s;
}

int main(void)
{
  R32(0x03007FFC) = (u32)irq_handler;
  R16(0x04000100) = 0x10000 - 499; R16(0x04000102) = 0x00C0;  /* timer 0: interrupt every 499 cycles */
  R16(0x04000104) = 0x10000 - 5;   R16(0x04000106) = 0x00C4;  /* timer 1: counts timer 0, interrupt every 5 */
  R16(0x04000108) = 0x1234;        R16(0x0400010A) = 0x0081;  /* timer 2: prescaler 64, free running */
  R16(0x04000004) = 0x0018;                                   /* V-Blank and H-Blank interrupts */
  R16(0x04000200) = 0x001B;                                   /* IE: V-Blank, H-Blank, timer 0, timer 1 */
  R16(0x04000208) = 1;
  u32 s = 0x12345678;
  u32 n3 = 0, n4 = 0, n5 = 0, n7 = 0, n9 = 0, n11 = 0;        /* i modulo 3, 4, ... without a division */
  for (u32 i = 1;; i++) {
    if (++n3 == 3) n3 = 0;
    if (++n4 == 4) n4 = 0;
    if (++n5 == 5) n5 = 0;
    if (++n7 == 7) n7 = 0;
    if (++n9 == 9) n9 = 0;
    if (++n11 == 11) n11 = 0;
    R16(0x04000208) = 0;
    MARK = i;
    s = work(s, i);              /* a state requested on the mark is taken at this call */
    R16(0x04000208) = 1;
    if (n3 == 0) {               /* DMA 3: 16 words from ROM */
      u32 dst = 0x02001000 + ((i & 63) << 6);
      R32(0x040000D4) = (u32)table; R32(0x040000D8) = dst; R32(0x040000DC) = 0x84000010;
      s += R32(dst + 8);
    }
    if (n4 == 1) {               /* DMA 3: fill 8 halfwords in the small WRam */
      fill = (u16)s;
      R32(0x040000D4) = (u32)&fill; R32(0x040000D8) = (u32)&ents[16]; R32(0x040000DC) = 0x81000008;
    }
    if (n5 == 0) s ^= svc_div(s | 1, (i & 0xFF) + 3);
    if (n7 == 0) s += fiq_swap(s);
    if (n9 == 0) s ^= mode_mix(s, (i & 1) ? 0x17 : 0x1B);
    if (n11 == 0) halt_cpu();
    s += irq_count + R16(0x04000108);
    SUM = s;
  }
}
