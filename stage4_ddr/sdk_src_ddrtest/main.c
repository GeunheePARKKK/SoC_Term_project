/*
 * stage4_ddr : DDR3 test (program runs from OCM, tests DDR at 0x0010_0000 .. 0x3FFF_FFFF)
 *
 *  UART1 460800 bps. Data cache is turned off during the test so every access really goes to DDR.
 *  Tests
 *    1. data bus  : walking 1s on one word (each of the 32 DQ lines)
 *    2. address   : each word = its own address, over the whole 1 GB  (catches address/bank faults)
 *    3. inverse   : each word = ~address, over the whole 1 GB
 *    4. speed     : cached copy of 16 MB (MB/s)
 *  Result line at the end:  "DDR TEST PASS"  or  "DDR TEST FAIL <n errors>"
 */
#include "xparameters.h"
#include "xil_io.h"
#include "xil_cache.h"
#include "xuartps_hw.h"
#include "xtime_l.h"

#define UART_BASE   XPAR_PS7_UART_1_BASEADDR
#define UART_CD     31u     /* 100 MHz / (31 * 7) = 460,829 bps */
#define UART_BDIV   6u

#define DDR_LO      0x00100000u     /* below 1 MB is OCM-mapped on Zynq */
#define DDR_HI      0x40000000u     /* 1 GB */
#define STEP_MB     64u

static void uart_init_fast(void)
{
    XUartPs_WriteReg(UART_BASE, XUARTPS_CR_OFFSET, XUARTPS_CR_TX_DIS | XUARTPS_CR_RX_DIS);
    XUartPs_WriteReg(UART_BASE, XUARTPS_BAUDGEN_OFFSET, UART_CD);
    XUartPs_WriteReg(UART_BASE, XUARTPS_BAUDDIV_OFFSET, UART_BDIV);
    XUartPs_WriteReg(UART_BASE, XUARTPS_MR_OFFSET,
                     XUARTPS_MR_CHMODE_NORM | XUARTPS_MR_STOPMODE_1_BIT |
                     XUARTPS_MR_PARITY_NONE | XUARTPS_MR_CHARLEN_8_BIT);
    XUartPs_WriteReg(UART_BASE, XUARTPS_CR_OFFSET, XUARTPS_CR_TXRST | XUARTPS_CR_RXRST);
    XUartPs_WriteReg(UART_BASE, XUARTPS_CR_OFFSET, XUARTPS_CR_TX_EN | XUARTPS_CR_RX_EN);
}
static void put_c(char c)        { XUartPs_SendByte(UART_BASE, (u8)c); }
static void put_s(const char *s) { while (*s) put_c(*s++); }
static void put_hex(u32 v)       { static const char h[] = "0123456789ABCDEF"; int d; for (d = 7; d >= 0; d--) put_c(h[(v >> (4 * d)) & 0xF]); }
static void put_dec(u32 v)
{
    char b[11]; int n = 0;
    if (v == 0) { put_c('0'); return; }
    while (v && n < 10) { b[n++] = (char)('0' + v % 10); v /= 10; }
    while (n) put_c(b[--n]);
}
static u32 ms_since(XTime t0) { XTime t1; XTime_GetTime(&t1); return (u32)((t1 - t0) / (COUNTS_PER_SECOND / 1000u)); }

static u32 errors = 0;
static void report_err(u32 addr, u32 want, u32 got)
{
    errors++;
    if (errors <= 10) {
        put_s("  ERR @"); put_hex(addr); put_s(" want "); put_hex(want); put_s(" got "); put_hex(got); put_s("\r\n");
    }
}

static void test_data_bus(void)
{
    volatile u32 *p = (volatile u32 *)DDR_LO;
    u32 b;
    put_s("[1] data bus (walking 1s)\r\n");
    for (b = 0; b < 32; b++) {
        u32 v = 1u << b;
        *p = v;
        if (*p != v) report_err(DDR_LO, v, *p);
        *p = ~v;
        if (*p != ~v) report_err(DDR_LO, ~v, *p);
    }
}

static void test_pattern(int inverse)
{
    u32 a, chunk;
    XTime t0;
    put_s(inverse ? "[3] inverse address pattern, 1 GB\r\n" : "[2] address pattern, 1 GB\r\n");
    XTime_GetTime(&t0);
    for (chunk = DDR_LO; chunk < DDR_HI; chunk += STEP_MB << 20) {
        u32 end = chunk + (STEP_MB << 20);
        if (end > DDR_HI) end = DDR_HI;
        for (a = chunk; a < end; a += 4) Xil_Out32(a, inverse ? ~a : a);
    }
    for (chunk = DDR_LO; chunk < DDR_HI; chunk += STEP_MB << 20) {
        u32 end = chunk + (STEP_MB << 20);
        if (end > DDR_HI) end = DDR_HI;
        for (a = chunk; a < end; a += 4) {
            u32 want = inverse ? ~a : a, got = Xil_In32(a);
            if (got != want) report_err(a, want, got);
        }
        put_s("    checked up to "); put_hex(end - 1); put_s("  errors "); put_dec(errors); put_s("\r\n");
    }
    put_s("    time "); put_dec(ms_since(t0)); put_s(" ms\r\n");
}

static void test_speed(void)
{
    volatile u32 *src = (volatile u32 *)0x01000000u, *dst = (volatile u32 *)0x02000000u;
    u32 i, n = (16u << 20) / 4u, ms;
    XTime t0;
    put_s("[4] cached copy 16 MB\r\n");
    Xil_DCacheEnable();
    for (i = 0; i < n; i++) src[i] = i * 2654435761u;
    XTime_GetTime(&t0);
    for (i = 0; i < n; i++) dst[i] = src[i];
    ms = ms_since(t0);
    for (i = 0; i < n; i++) if (dst[i] != i * 2654435761u) { report_err((u32)&dst[i], i * 2654435761u, dst[i]); }
    put_s("    "); put_dec(ms); put_s(" ms  ("); put_dec(ms ? 16000u / ms : 0); put_s(" MB/s)\r\n");
}

int main(void)
{
    uart_init_fast();
    put_s("\r\n=== STAGE4_DDR DDR3 TEST (program in OCM)  UART 460800 ===\r\n");
    put_s("range "); put_hex(DDR_LO); put_s(" .. "); put_hex(DDR_HI - 1); put_s("\r\n");
    Xil_DCacheDisable();
    test_data_bus();
    test_pattern(0);
    test_pattern(1);
    test_speed();
    if (errors == 0) put_s("DDR TEST PASS\r\n");
    else { put_s("DDR TEST FAIL "); put_dec(errors); put_s(" errors\r\n"); }
    while (1) ;
    return 0;
}
