/*
 * Stage 5-B : AI scanner - CNN result on the Text LCD (16x2)
 *
 *  Hardware (stage5_scanner bitstream):
 *    capture IP @ 0x43C0_0000 : 128x128 RGB frame, pixel word 0x00RRGGBB
 *    objdet  IP @ 0x43C2_0000 : background subtraction + TFT box. Threshold 120, min 10 blocks,
 *                               box red for scissors / green otherwise, background learned at start-up
 *                               and re-learned when the CNN says "empty" but blocks still changed
 *    textlcd IP @ 0x43C3_0000 : 10/19 lab IP, line 1 = reg0..3, line 2 = reg4..7,
 *                               4 chars per word, 1st char in [31:24]
 *    DDR3 1 GB on (program runs from DDR)
 *
 *  Runs by itself after start-up: capture -> 32x32 -> CNN -> Text LCD, repeated.
 *    LCD line 1 : "<CLASS>    <LEVEL>"   e.g. "SCISSORS  DANGER"
 *    LCD line 2 : "score 4.93  16ms"
 *    class "empty" (nothing on the tray) : "AI SCANNER" / "READY - NO ITEM"
 *  UART1 460800 bps prints the same result line as stage 4 (tools/cnn_board.py still works):
 *    PRED <name> <k>  logits ...  cap_us .. ds_us .. cnn_us ..
 *  Keys: a = auto on/off, l = auto on, p = one prediction, c = capture frame, t = test vector, i = status
 */
#include "xparameters.h"
#include "xil_io.h"
#include "xuartps_hw.h"
#include "xtime_l.h"
#include "cnn.h"

#define UART_BASE       XPAR_PS7_UART_1_BASEADDR
#define UART_CD         31u     /* 100 MHz / (31 * 7) = 460,829 bps */
#define UART_BDIV       6u

#define CAP_BASE        0x43C00000u
#define CAP_CTRL        (CAP_BASE + 0x00000u)
#define CAP_ID          (CAP_BASE + 0x00004u)
#define CAP_PIXEL(i)    (CAP_BASE + 0x10000u + 4u * (u32)(i))
#define IMG_W           128
#define IMG_H           128

#define OD_BASE         0x43C20000u
#define OD_CTRL         (OD_BASE + 0x00u)
#define OD_STATUS       (OD_BASE + 0x04u)
#define OD_THRESH       (OD_BASE + 0x08u)
#define OD_MINBLK       (OD_BASE + 0x0Cu)
#define OD_COUNT        (OD_BASE + 0x18u)
#define OD_COLOR        (OD_BASE + 0x1Cu)
#define OD_ID           (OD_BASE + 0x20u)
#define OD_LEARN        0x1u            /* CTRL bit0: learn the next frame as background */
#define OD_ENABLE       0x2u            /* CTRL bit1: draw the box on the TFT            */
#define OD_AUTO         0x4u            /* CTRL bit2: draw only while an object is there */

/* box settings measured on the board (2026-12-07, camera fixed above the tray):
 *   threshold 200 ignored shadows but missed the thin metal scissor blades,
 *   120 boxed the whole scissors; min 10 blocks ignores small noise */
#define OD_THRESH_DEF   120u
#define OD_MINBLK_DEF   10u
#define TFT_GREEN       0x07E0u         /* TFT RGB565 here: R=[4:0] G=[10:5] B=[15:11] */
#define TFT_RED         0x001Fu
/* re-learn the background when the CNN says "empty" this many times in a row
 * while objdet still reports changed blocks (shadow / light / paper moved) */
#define EMPTY_RELEARN_N 4

#define LCD_BASE        0x43C30000u
#define LCD_REG(n)      (LCD_BASE + 4u * (u32)(n))

static uint8_t      capture128[CNN_CAPTURE_BYTES];
static uint8_t      rgb32[CNN_IMAGE_BYTES];
static CnnWorkspace work;
static float        logits[CNN_CLASSES];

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
static void put_f3(float f)
{
    u32 v;
    if (f < 0.0f) { put_c('-'); f = -f; }
    v = (u32)(f * 1000.0f + 0.5f);
    put_dec(v / 1000u); put_c('.');
    put_c((char)('0' + (v / 100u) % 10u)); put_c((char)('0' + (v / 10u) % 10u)); put_c((char)('0' + v % 10u));
}
static u32 float_bits(float f) { union { float f; u32 u; } x; x.f = f; return x.u; }
static u32 us_since(XTime t0) { XTime t1; XTime_GetTime(&t1); return (u32)((t1 - t0) / (COUNTS_PER_SECOND / 1000000u)); }

/*------------------------------------------------------------------ Text LCD */
/* write one 16-char line (shorter strings are padded with spaces) */
static void lcd_line(int line, const char *s)
{
    char buf[16];
    int i, r, len = 1;
    for (i = 0; i < 16; i++) {
        char c = (len && s[i]) ? s[i] : (len = 0, ' ');
        if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
        buf[i] = c;
    }
    for (r = 0; r < 4; r++) {
        u32 w = ((u32)(u8)buf[4 * r] << 24) | ((u32)(u8)buf[4 * r + 1] << 16) |
                ((u32)(u8)buf[4 * r + 2] << 8) | (u32)(u8)buf[4 * r + 3];
        Xil_Out32(LCD_REG(line * 4 + r), w);
    }
}

/* small string helpers (no libc printf needed) */
static int s_cpy(char *d, int at, const char *s) { while (*s && at < 16) d[at++] = *s++; return at; }
static int s_dec(char *d, int at, u32 v)
{
    char b[11]; int n = 0;
    if (v == 0) b[n++] = '0';
    while (v && n < 10) { b[n++] = (char)('0' + v % 10); v /= 10; }
    while (n && at < 16) d[at++] = b[--n];
    return at;
}
static int s_eq(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return *a == *b; }

/* airport-scanner level per class */
static const char *level_of(const char *name)
{
    if (s_eq(name, "scissors"))   return "DANGER";
    if (s_eq(name, "power_bank")) return "CHECK";
    return "SAFE";
}

static void lcd_show_result(int best, u32 cnn_us)
{
    char l1[17], l2[17];
    const char *name = cnn_class_names[best], *lev = level_of(name);
    int i, at, lv;
    float sc = logits[best];
    u32 v;
    for (i = 0; i < 16; i++) { l1[i] = ' '; l2[i] = ' '; }
    l1[16] = l2[16] = 0;

    /* "empty" class (nothing on the tray): show a ready screen instead of a class + level */
    if (s_eq(name, "empty")) {
        lcd_line(0, "AI SCANNER");
        lcd_line(1, "READY - NO ITEM");
        return;
    }

    /* line 1: class name left, level right */
    at = 0;
    for (i = 0; name[i] && at < 16; i++) l1[at++] = (name[i] == '_') ? ' ' : name[i];
    for (lv = 0; lev[lv]; lv++) ;
    s_cpy(l1, 16 - lv, lev);

    /* line 2: "SCORE 4.93 16MS" */
    at = s_cpy(l2, 0, "SCORE ");
    if (sc < 0.0f) { l2[at++] = '-'; sc = -sc; }
    v = (u32)(sc * 100.0f + 0.5f);
    at = s_dec(l2, at, v / 100u);
    l2[at++] = '.';
    l2[at++] = (char)('0' + (v / 10u) % 10u);
    l2[at++] = (char)('0' + v % 10u);
    at++;
    at = s_dec(l2, at, (cnn_us + 500u) / 1000u);
    s_cpy(l2, at, "MS");

    lcd_line(0, l1);
    lcd_line(1, l2);
}

/*------------------------------------------------------------------ capture */
static int capture_frame(void)
{
    volatile u32 t = 0;
    Xil_Out32(CAP_CTRL, 1u);
    while ((Xil_In32(CAP_CTRL) & 1u) == 0u) { if (++t > 200000000u) return -1; }
    return 0;
}
static void read_frame(void)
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

static int empty_streak = 0;

static void od_learn(const char *why)
{
    Xil_Out32(OD_CTRL, OD_ENABLE | OD_AUTO | OD_LEARN);
    put_s("BG relearn ("); put_s(why); put_s(")\r\n");
}

/* box colour follows the CNN result; background re-learn on a stable "empty" */
static void od_update(int best)
{
    const char *name = cnn_class_names[best];
    Xil_Out32(OD_COLOR, s_eq(name, "scissors") ? TFT_RED : TFT_GREEN);
    if (s_eq(name, "empty")) {
        if (++empty_streak >= EMPTY_RELEARN_N) {
            empty_streak = 0;
            if (Xil_In32(OD_COUNT) > 0u) od_learn("empty tray but blocks changed");
        }
    } else {
        empty_streak = 0;
    }
}

static void predict_live(void)
{
    XTime t0;
    u32 cap_us, ds_us, cnn_us;
    int k, best;

    XTime_GetTime(&t0);
    if (capture_frame() != 0) { put_s("ERR timeout (camera not streaming?)\r\n"); lcd_line(0, "CAMERA ERROR"); return; }
    read_frame();
    cap_us = us_since(t0);
    XTime_GetTime(&t0);
    cnn_downsample(capture128, rgb32);
    ds_us = us_since(t0);
    XTime_GetTime(&t0);
    cnn_predict(rgb32, &work, logits);
    cnn_us = us_since(t0);

    best = argmax();
    lcd_show_result(best, ds_us + cnn_us);
    od_update(best);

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

static void print_status(int autorun)
{
    int k;
    put_s("capture ID="); put_hex(Xil_In32(CAP_ID), 8);
    put_s(" objdet ID="); put_hex(Xil_In32(OD_ID), 8);
    put_s(" auto=");      put_c(autorun ? '1' : '0');
    put_s(" box thresh="); put_dec(Xil_In32(OD_THRESH));
    put_s(" minblk=");    put_dec(Xil_In32(OD_MINBLK));
    put_s(" changed=");   put_dec(Xil_In32(OD_COUNT));
    put_s("  classes=");
    for (k = 0; k < CNN_CLASSES; k++) { put_s(cnn_class_names[k]); if (k + 1 < CNN_CLASSES) put_c(','); }
    put_s("\r\n");
}

int main(void)
{
    int autorun = 1;

    uart_init_fast();
    lcd_line(0, "AI SCANNER");
    lcd_line(1, "STARTING...");
    /* TFT box: settings, then learn the (empty) tray as background */
    Xil_Out32(OD_THRESH, OD_THRESH_DEF);
    Xil_Out32(OD_MINBLK, OD_MINBLK_DEF);
    Xil_Out32(OD_COLOR, TFT_GREEN);
    put_s("\r\n=== STAGE5 SCANNER (CNN -> TEXT LCD + TFT BOX)  UART 460800 ===\r\n");
    od_learn("start-up, keep the tray empty");
    print_status(autorun);
    put_s("keys: a=auto on/off  l=auto on  p=predict once  b=relearn background  c=capture  t=test vector  i=status\r\n");

    while (1) {
        if (XUartPs_IsReceiveData(UART_BASE)) {
            char c = (char)XUartPs_RecvByte(UART_BASE);
            switch (c) {
            case 'a': case 'A':
                autorun = !autorun;
                put_s(autorun ? "AUTO on\r\n" : "AUTO off\r\n");
                if (!autorun) { lcd_line(0, "AI SCANNER"); lcd_line(1, "PAUSED"); }
                break;
            case 'l': case 'L': autorun = 1; put_s("AUTO on\r\n"); break;
            case 'p': case 'P': predict_live(); break;
            case 'b': case 'B': od_learn("key b"); break;
            case 'c': case 'C':
                if (capture_frame() == 0) { read_frame(); send_frame(); }
                else put_s("ERR timeout (camera not streaming?)\r\n");
                break;
            case 't': case 'T': test_vector(); break;
            case 'i': case 'I': print_status(autorun); break;
            default: break;
            }
        }
        if (autorun) predict_live();
    }
    return 0;
}
