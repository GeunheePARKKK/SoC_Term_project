/*
 * Stage 4 : CNN inference on the ARM (Cortex-A9, bare metal)
 *
 *  Hardware = stage3 bitstream (capture IP @ 0x43C0_0000, 128x128, pixel word 0x00RRGGBB)
 *  Model    = stage4_cnn/sdk/cnn.c + stage4_cnn/out/cnn_weights.h (3 classes)
 *
 *  UART1 460800 bps 8N1. Commands:
 *    'i' : status
 *    'c' : capture + send frame (same binary format as stage3 -> tools/capture_to_png.py still works)
 *    'p' : capture -> 32x32 -> CNN, print one result line
 *    'l' : continuous prediction (any key stops)
 *    't' : test-vector mode: board answers "READY", PC sends 49,152 bytes (128x128 RGB),
 *          board answers "LOGITS <hex float> ... ARGMAX <k> US <inference us>"
 *
 *  Result line:
 *    PRED <name> <k>  logits <l0> <l1> <l2>  cap_us <..> ds_us <..> cnn_us <..>
 */
#include "xparameters.h"
#include "xil_io.h"
#include "xuartps_hw.h"
#include "xtime_l.h"
#include "cnn.h"

#define UART_BASE       XPAR_PS7_UART_1_BASEADDR
#define CAP_BASE        0x43C00000u
#define CAP_CTRL        (CAP_BASE + 0x00000u)
#define CAP_ID          (CAP_BASE + 0x00004u)
#define CAP_INFO        (CAP_BASE + 0x00008u)
#define CAP_PIXEL(i)    (CAP_BASE + 0x10000u + 4u * (u32)(i))
#define IMG_W           128
#define IMG_H           128

#define UART_CD         31u     /* 100 MHz / (31 * 7) = 460,829 bps */
#define UART_BDIV       6u

static uint8_t     capture128[CNN_CAPTURE_BYTES];
static uint8_t     rgb32[CNN_IMAGE_BYTES];
static CnnWorkspace work;
static float       logits[CNN_CLASSES];

/*------------------------------------------------------------------ UART */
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
static void put_hex(u32 v, int d) { static const char h[] = "0123456789ABCDEF"; while (d--) put_c(h[(v >> (4 * d)) & 0xF]); }
static void put_dec(u32 v)
{
    char b[11]; int n = 0;
    if (v == 0) { put_c('0'); return; }
    while (v && n < 10) { b[n++] = (char)('0' + v % 10); v /= 10; }
    while (n) put_c(b[--n]);
}
/* fixed-point print of a float with 3 decimals (xil_printf has no %f) */
static void put_f3(float f)
{
    int neg = f < 0.0f;
    u32 v;
    if (neg) { put_c('-'); f = -f; }
    v = (u32)(f * 1000.0f + 0.5f);
    put_dec(v / 1000u); put_c('.');
    put_c((char)('0' + (v / 100u) % 10u)); put_c((char)('0' + (v / 10u) % 10u)); put_c((char)('0' + v % 10u));
}
static u32 float_bits(float f) { union { float f; u32 u; } x; x.f = f; return x.u; }

/*------------------------------------------------------------------ timer (global timer, CPU/2) */
static u32 us_since(XTime t0)
{
    XTime t1;
    XTime_GetTime(&t1);
    return (u32)((t1 - t0) / (COUNTS_PER_SECOND / 1000000u));
}

/*------------------------------------------------------------------ capture */
static int capture_frame(void)
{
    volatile u32 t = 0;
    Xil_Out32(CAP_CTRL, 1u);
    while ((Xil_In32(CAP_CTRL) & 1u) == 0u) { if (++t > 200000000u) return -1; }
    return 0;
}
static void read_frame(void)        /* 0x00RRGGBB words -> R,G,B bytes */
{
    u32 i, p;
    for (i = 0; i < (u32)(IMG_W * IMG_H); i++) {
        p = Xil_In32(CAP_PIXEL(i));
        capture128[3 * i + 0] = (uint8_t)(p >> 16);
        capture128[3 * i + 1] = (uint8_t)(p >> 8);
        capture128[3 * i + 2] = (uint8_t)(p);
    }
}
static void send_frame(void)
{
    u32 i;
    put_s("FRAME "); put_dec(Xil_In32(CAP_CTRL) >> 16);
    put_c(' '); put_dec(IMG_W); put_c(' '); put_dec(IMG_H); put_s("\r\n");
    for (i = 0; i < CNN_CAPTURE_BYTES; i++) put_c((char)capture128[i]);
    put_s("END\r\n");
}

/*------------------------------------------------------------------ CNN */
static int argmax(void)
{
    int k, best = 0;
    for (k = 1; k < CNN_CLASSES; k++) if (logits[k] > logits[best]) best = k;
    return best;
}

static void predict_live(void)
{
    XTime t0;
    u32 cap_us, ds_us, cnn_us;
    int k, best;

    XTime_GetTime(&t0);
    if (capture_frame() != 0) { put_s("ERR timeout (camera not streaming?)\r\n"); return; }
    read_frame();
    cap_us = us_since(t0);

    XTime_GetTime(&t0);
    cnn_downsample(capture128, rgb32);
    ds_us = us_since(t0);

    XTime_GetTime(&t0);
    cnn_predict(rgb32, &work, logits);
    cnn_us = us_since(t0);

    best = argmax();
    put_s("PRED "); put_s(cnn_class_names[best]); put_c(' '); put_dec((u32)best);
    put_s("  logits");
    for (k = 0; k < CNN_CLASSES; k++) { put_c(' '); put_f3(logits[k]); }
    put_s("  cap_us "); put_dec(cap_us);
    put_s(" ds_us ");   put_dec(ds_us);
    put_s(" cnn_us ");  put_dec(cnn_us);
    put_s("\r\n");
}

static void test_vector(void)
{
    XTime t0;
    u32 i, us;
    int k;
    put_s("READY\r\n");
    for (i = 0; i < CNN_CAPTURE_BYTES; i++) capture128[i] = XUartPs_RecvByte(UART_BASE);
    XTime_GetTime(&t0);
    cnn_downsample(capture128, rgb32);
    cnn_predict(rgb32, &work, logits);
    us = us_since(t0);
    put_s("LOGITS");
    for (k = 0; k < CNN_CLASSES; k++) { put_c(' '); put_hex(float_bits(logits[k]), 8); }
    put_s(" ARGMAX "); put_dec((u32)argmax());
    put_s(" US "); put_dec(us);
    put_s("\r\n");
}

static void print_status(void)
{
    u32 ctrl = Xil_In32(CAP_CTRL);
    int k;
    put_s("capture ID="); put_hex(Xil_In32(CAP_ID), 8);
    put_s(" count=");      put_dec(ctrl >> 16);
    put_s("  classes=");
    for (k = 0; k < CNN_CLASSES; k++) { put_s(cnn_class_names[k]); if (k + 1 < CNN_CLASSES) put_c(','); }
    put_s("\r\n");
}

int main(void)
{
    uart_init_fast();
    put_s("\r\n=== STAGE4 CNN ON ARM  UART 460800 ===\r\n");
    print_status();
    put_s("keys: p=predict  l=loop  c=capture frame  t=test vector  i=status\r\n");

    while (1) {
        char c = (char)XUartPs_RecvByte(UART_BASE);
        switch (c) {
        case 'p': case 'P': predict_live(); break;
        case 'l': case 'L':
            put_s("LOOP start (any key stops)\r\n");
            while (!XUartPs_IsReceiveData(UART_BASE)) predict_live();
            (void)XUartPs_RecvByte(UART_BASE);
            put_s("LOOP stop\r\n");
            break;
        case 'c': case 'C':
            if (capture_frame() == 0) { read_frame(); send_frame(); }
            else put_s("ERR timeout (camera not streaming?)\r\n");
            break;
        case 't': case 'T': test_vector(); break;
        case 'i': case 'I': print_status(); break;
        default: break;
        }
    }
    return 0;
}
