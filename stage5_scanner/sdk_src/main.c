/*
 * Stage 5-B : AI scanner - CNN result on the Text LCD (16x2)
 *
 *  Hardware (stage5_scanner bitstream):
 *    capture IP @ 0x43C0_0000 : 128x128 RGB frame, pixel word 0x00RRGGBB
 *    objdet  IP @ 0x43C2_0000 (v4) : background subtraction (darkening only) + block map. The ARM grows strong blocks (>200)
 *                               through connected texture blocks (up to 12 blocks away) and sets the box,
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
 *    PRED <name> <k>  logits ...  cap_us .. ds_us .. cnn_us ..  box .. strong .. weak ..  raw <name>
 *    box 0 = none, 1 = normal (strong group), 2 = fallback from texture only
 *    (<name> = majority of the last 3 predictions, raw = this frame alone; logits are this frame's)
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
#define OD_THRESH_LO    (OD_BASE + 0x24u)
#define OD_OVR_X        (OD_BASE + 0x28u)
#define OD_OVR_Y        (OD_BASE + 0x2Cu)
#define OD_MAPINFO      (OD_BASE + 0x30u)
#define OD_TEX          (OD_BASE + 0x34u)
#define OD_LABEL(w)     (OD_BASE + 0x38u + 4u * (u32)(w))   /* v5: 16 ASCII chars on the TFT label band */
#define BOX_MARGIN      4u              /* px added around the box so it does not hug the item */
#define OD_MAP(i)       (OD_BASE + 0x400u + 4u * (u32)(i))
#define OD_LEARN        0x1u            /* CTRL bit0: learn the next frame as background   */
#define OD_ENABLE       0x2u            /* CTRL bit1: draw the box on the TFT              */
#define OD_AUTO         0x4u            /* CTRL bit2: draw only while an object is there   */
#define OD_OVR          0x8u            /* CTRL bit3: box comes from OVR_X/OVR_Y (the ARM) */
#define OD_OVR_SHOW     0x10u           /* CTRL bit4: override box visible                 */

/* box = strong blocks + "weak" blocks connected to them (measured on the board 2026-12-07):
 *   one brightness threshold could not work: 200 ignored shadows (shadow diff <= 167) but missed thin
 *   metal scissor blades, 120 caught the blades but also shadows.
 *   v2 (weak = brightness > 80, connected): shadows touching the object still grew the box.
 *   v3 (now): weak = the block's TEXTURE rose (objdet v3, variance of green). Smooth shadows add no
 *   texture, object edges and thin blades do. Brightness-weak is switched off (THRESH_LO = 1023).
 *   Weak blocks join only when connected to a strong block and at most grow_max blocks (8 px) away. */
#define OD_THRESH_DEF   200u            /* strong: brightness change                       */
#define OD_THRESH_LO_DEF 1023u          /* brightness-weak off (max diff is 765)            */
#define OD_TEX_DEF      100u            /* weak: texture rise (keys [ / ] change it by 20)  */
#define OD_MINBLK_DEF   3u
#define MIN_STRONG      4               /* a group needs this many strong blocks to count as an object */
static int grow_max = 12;               /* weak blocks join up to 12 blocks (96 px) from a strong one (keys , / .) */
#define GROW_MAX        grow_max
#define N_BX            60
#define N_BY            34
#define TFT_GREEN       0x07E0u         /* TFT RGB565 here: R=[4:0] G=[10:5] B=[15:11] */
#define TFT_RED         0x001Fu
/* re-learn the background EVERY time the CNN says "empty" this many times in a row (~1.3 s).
 * (2026-12-07: re-learning only "when blocks changed" missed one case: the tray was learned darker
 *  (shadow / dimmer light) than it is now -> paper is brighter (counts 0) and the scissor handles were
 *  no longer "darker" enough -> 0 strong blocks, no box. Fresh background before every item fixes it.) */
#define EMPTY_RELEARN_N 3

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

/* majority vote over the last VOTE_N raw CNN results (2026-12-07): one odd frame (hand, motion blur,
 * reflection) no longer flips the LCD / box colour / alarm. A class is shown once it has VOTE_NEED of
 * the last VOTE_N votes; with no majority the shown result stays as it was.
 * ~0.45 s per prediction -> a new item is shown after 2 predictions (~0.9 s) */
#define VOTE_N    3
#define VOTE_NEED 2
static int vote_hist[VOTE_N] = { -1, -1, -1 };
static int vote_pos = 0, shown = -1;

static int vote(int raw)
{
    int k, i, n;
    vote_hist[vote_pos] = raw;
    vote_pos = (vote_pos + 1) % VOTE_N;
    for (k = 0; k < CNN_CLASSES; k++) {
        for (n = 0, i = 0; i < VOTE_N; i++) n += (vote_hist[i] == k);
        if (n >= VOTE_NEED) { shown = k; break; }
    }
    if (shown < 0) shown = raw;          /* very first prediction */
    return shown;
}

static int empty_streak = 0;
static u32 od_ctrl = OD_ENABLE | OD_AUTO | OD_OVR;      /* box from the ARM, hidden until found */

/* block map of the last complete frame: 0 none, 1 weak, 2 strong */
static u8  lvl[N_BY][N_BX];
static u8  dist[N_BY][N_BX];                             /* 255 = not reached */
#define QMAX            (N_BY * N_BX * 4)   /* a block can be queued again when reached by a shorter path */
static u16 queue_y[QMAX], queue_x[QMAX];
static u32 map_strong, map_weak;

static int od_read_map(void)
{
    int tries, w, k;
    for (tries = 0; tries < 3; tries++) {
        u32 info = Xil_In32(OD_MAPINFO), bank = info & 1u;
        for (w = 0; w < 128; w++) {
            u32 v = Xil_In32(OD_MAP(bank * 128u + (u32)w));
            for (k = 0; k < 16; k++) {
                int b = w * 16 + k;
                if (b < N_BX * N_BY) lvl[b / N_BX][b % N_BX] = (u8)((v >> (2 * k)) & 3u);
            }
        }
        if (Xil_In32(OD_MAPINFO) == info) return 0;     /* bank did not change while reading */
    }
    return -1;
}

#define WEAK_MIN_BLOCKS 25          /* fallback box: texture group must have at least this many blocks */
static int od_weak_fallback = 0;    /* 1 while the (voted) CNN result is an item, not "empty" */

/* strong blocks -> groups grown through weak/strong neighbours (8-connected), up to GROW_MAX away.
 * Box = the LARGEST group (most strong blocks, at least MIN_STRONG). Returns 1 if a box was found. */
static int od_find_box(u32 *x0, u32 *x1, u32 *y0, u32 *y1)
{
    static u8 seen[N_BY][N_BX];
    int y, x, found = 0, best_strong = 0;
    int bx0 = N_BX, bx1 = -1, by0 = N_BY, by1 = -1;
    map_strong = map_weak = 0;
    for (y = 0; y < N_BY; y++) for (x = 0; x < N_BX; x++) {
        seen[y][x] = 0; dist[y][x] = 255;
        if (lvl[y][x] == 2) map_strong++; else if (lvl[y][x] == 1) map_weak++;
    }
    for (y = 0; y < N_BY; y++) for (x = 0; x < N_BX; x++) {
        int head = 0, tail = 0, strong = 0, gx0, gx1, gy0, gy1;
        if (lvl[y][x] != 2 || seen[y][x]) continue;
        /* 1) the strong group itself (strong blocks connected to each other) */
        seen[y][x] = 1; dist[y][x] = 0; queue_y[tail] = (u16)y; queue_x[tail] = (u16)x; tail++;
        while (head < tail) {
            int cy = queue_y[head], cx = queue_x[head], dy, dx; head++;
            strong += (lvl[cy][cx] == 2);
            for (dy = -1; dy <= 1; dy++) for (dx = -1; dx <= 1; dx++) {
                int ny = cy + dy, nx = cx + dx, nd = dist[cy][cx] + 1;
                if (ny < 0 || ny >= N_BY || nx < 0 || nx >= N_BX || lvl[ny][nx] == 0) continue;
                if (lvl[ny][nx] == 2) nd = 0;                           /* strong resets the distance */
                if (nd > GROW_MAX || (seen[ny][nx] && dist[ny][nx] <= nd)) continue;
                seen[ny][nx] = 1; dist[ny][nx] = (u8)nd;
                queue_y[tail] = (u16)ny; queue_x[tail] = (u16)nx; tail++;
                if (tail >= QMAX) tail = QMAX - 1;                      /* never overflow */
            }
        }
        if (strong < MIN_STRONG) continue;
        /* 2) bounding box of everything reached */
        gx0 = N_BX; gx1 = -1; gy0 = N_BY; gy1 = -1;
        for (head = 0; head < tail; head++) {
            int cy = queue_y[head], cx = queue_x[head];
            if (cx < gx0) gx0 = cx;
            if (cx > gx1) gx1 = cx;
            if (cy < gy0) gy0 = cy;
            if (cy > gy1) gy1 = cy;
        }
        /* keep only the LARGEST group (most strong blocks): a hand, a leftover shadow or noise
         * somewhere else on the tray must not stretch the box (v2/v3 used the union of all groups) */
        if (strong > best_strong) {
            best_strong = strong;
            bx0 = gx0; bx1 = gx1; by0 = gy0; by1 = gy1;
            found = 1;
        }
    }
    /* FALLBACK (2026-12-07): the CNN sees an item but there is no strong group (background was learned
     * darker than the tray is now -> the item is not "darker enough"). Use the LARGEST group of
     * texture blocks instead, if it is big enough (paper-edge lines after a tiny shift are ~15 blocks). */
    if (!found && od_weak_fallback) {
        int best_n = 0;
        for (y = 0; y < N_BY; y++) for (x = 0; x < N_BX; x++) seen[y][x] = 0;
        for (y = 0; y < N_BY; y++) for (x = 0; x < N_BX; x++) {
            int head = 0, tail = 0, gx0 = N_BX, gx1 = -1, gy0 = N_BY, gy1 = -1;
            if (lvl[y][x] == 0 || seen[y][x]) continue;
            seen[y][x] = 1; queue_y[tail] = (u16)y; queue_x[tail] = (u16)x; tail++;
            while (head < tail) {
                int cy = queue_y[head], cx = queue_x[head], dy, dx; head++;
                if (cx < gx0) gx0 = cx;
                if (cx > gx1) gx1 = cx;
                if (cy < gy0) gy0 = cy;
                if (cy > gy1) gy1 = cy;
                for (dy = -1; dy <= 1; dy++) for (dx = -1; dx <= 1; dx++) {
                    int ny = cy + dy, nx = cx + dx;
                    if (ny < 0 || ny >= N_BY || nx < 0 || nx >= N_BX || lvl[ny][nx] == 0 || seen[ny][nx]) continue;
                    seen[ny][nx] = 1;
                    if (tail < QMAX) { queue_y[tail] = (u16)ny; queue_x[tail] = (u16)nx; tail++; }
                }
            }
            if (tail >= WEAK_MIN_BLOCKS && tail > best_n) {
                best_n = tail;
                bx0 = gx0; bx1 = gx1; by0 = gy0; by1 = gy1;
                found = 2;
            }
        }
    }
    if (!found) return 0;
    *x0 = (u32)bx0 * 8u; *x1 = (u32)bx1 * 8u + 7u;
    *y0 = (u32)by0 * 8u; *y1 = (u32)by1 * 8u + 7u;
    return found;                           /* 1 = strong group, 2 = texture-only fallback */
}

static void od_learn(const char *why)
{
    Xil_Out32(OD_CTRL, od_ctrl | OD_LEARN);
    put_s("BG relearn ("); put_s(why); put_s(")\r\n");
}

/* TFT label band text: "SCISSORS DANGER", "PHONE SAFE", ... (upper case, '_' -> ' ', max 16 chars) */
static void od_set_label(const char *name)
{
    char t[16];
    const char *lev = level_of(name);
    int i, n = 0, w;
    for (i = 0; i < 16; i++) t[i] = 0;
    for (i = 0; name[i] && n < 16; i++) {
        char c = name[i];
        if (c >= 'a' && c <= 'z') c = (char)(c - 32);
        t[n++] = (c == '_') ? ' ' : c;
    }
    if (n + 1 < 16) t[n++] = ' ';
    for (i = 0; lev[i] && n < 16; i++) t[n++] = lev[i];
    for (w = 0; w < 4; w++)
        Xil_Out32(OD_LABEL(w), (u32)(u8)t[4 * w] | ((u32)(u8)t[4 * w + 1] << 8) |
                               ((u32)(u8)t[4 * w + 2] << 16) | ((u32)(u8)t[4 * w + 3] << 24));
}

/* read the block map, compute the box, hand it to the TFT overlay */
static int od_box_found = 0;
static u32 box_x0, box_x1, box_y0, box_y1;
static void od_box_update(void)
{
    u32 x0 = 0, x1 = 0, y0 = 0, y1 = 0;
    if (od_read_map() != 0) return;
    od_box_found = od_find_box(&x0, &x1, &y0, &y1);
    if (od_box_found) {                                 /* small margin, kept on the 480 x 272 screen */
        x0 = (x0 >= BOX_MARGIN) ? x0 - BOX_MARGIN : 0u;
        y0 = (y0 >= BOX_MARGIN) ? y0 - BOX_MARGIN : 0u;
        x1 = (x1 + BOX_MARGIN <= 479u) ? x1 + BOX_MARGIN : 479u;
        y1 = (y1 + BOX_MARGIN <= 271u) ? y1 + BOX_MARGIN : 271u;
    }
    box_x0 = x0; box_x1 = x1; box_y0 = y0; box_y1 = y1;
    if (od_box_found) {
        Xil_Out32(OD_OVR_X, (x1 << 16) | x0);
        Xil_Out32(OD_OVR_Y, (y1 << 16) | y0);
        od_ctrl |= OD_OVR_SHOW;
    } else {
        od_ctrl &= ~OD_OVR_SHOW;
    }
    Xil_Out32(OD_CTRL, od_ctrl);
}

/* 'm': the block map used for the current box, as text (for stage5_scanner/test/box_view.py)
 *   MAP 60 34 / 34 rows of '.' (none) 'w' (weak: texture) 'S' (strong) / BOX found x0 x1 y0 y1 / END MAP */
static void od_dump_map(void)
{
    int y, x;
    put_s("MAP 60 34\r\n");
    for (y = 0; y < N_BY; y++) {
        for (x = 0; x < N_BX; x++) put_c(lvl[y][x] == 2 ? 'S' : lvl[y][x] == 1 ? 'w' : '.');
        put_s("\r\n");
    }
    put_s("BOX "); put_dec((u32)od_box_found);
    put_c(' '); put_dec(box_x0); put_c(' '); put_dec(box_x1);
    put_c(' '); put_dec(box_y0); put_c(' '); put_dec(box_y1);
    put_s(" TEX "); put_dec(Xil_In32(OD_TEX)); put_s(" GROW "); put_dec((u32)grow_max);
    put_s("\r\nEND MAP\r\n");
}

/* box colour follows the CNN result; background re-learn on a stable "empty" */
/* mean R+G+B (0..765) of the 128x128 capture: used to see whether the scene is still */
static u32 frame_mean(void)
{
    u32 i, s = 0;
    for (i = 0; i < CNN_CAPTURE_BYTES; i++) s += capture128[i];
    return s / (CNN_CAPTURE_BYTES / 3u);
}

/* re-learn only when the empty frames are STILL: max-min of their mean R+G+B <= this.
 * (2026-12-07: a hand reaching in / exposure settling while the CNN still said "empty" was learned as
 *  a darker tray -> the scissors were not "darker enough" -> no strong blocks, no box) */
#define STABLE_TOL 9u
static u32 empty_mean[EMPTY_RELEARN_N];

static void od_update(int best, int raw, u32 mean)
{
    const char *name = cnn_class_names[best];
    Xil_Out32(OD_COLOR, s_eq(name, "scissors") ? TFT_RED : TFT_GREEN);
    od_set_label(name);
    od_weak_fallback = !s_eq(name, "empty");
    if (s_eq(cnn_class_names[raw], "empty")) {          /* re-learn on RAW empties: already a streak */
        empty_mean[empty_streak] = mean;
        if (++empty_streak >= EMPTY_RELEARN_N) {
            u32 lo = empty_mean[0], hi = empty_mean[0];
            int i;
            for (i = 1; i < EMPTY_RELEARN_N; i++) {
                if (empty_mean[i] < lo) lo = empty_mean[i];
                if (empty_mean[i] > hi) hi = empty_mean[i];
            }
            empty_streak = 0;
            if (hi - lo <= STABLE_TOL) {
                od_learn("empty tray");
            } else {
                put_s("BG skip (scene moving, mean "); put_dec(lo); put_s(".."); put_dec(hi); put_s(")\r\n");
            }
        }
    } else {
        empty_streak = 0;
    }
}

static void predict_live(void)
{
    XTime t0;
    u32 cap_us, ds_us, cnn_us;
    int k, best, raw;

    od_box_update();                        /* box twice per loop: before and after the CNN */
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

    raw  = argmax();
    best = vote(raw);                       /* shown result = majority of the last 3 */
    lcd_show_result(best, ds_us + cnn_us);
    od_box_update();
    od_update(best, raw, frame_mean());

    put_s("PRED "); put_s(cnn_class_names[best]); put_c(' '); put_dec((u32)best);
    put_s("  logits");
    for (k = 0; k < CNN_CLASSES; k++) { put_c(' '); put_f3(logits[k]); }
    put_s("  cap_us "); put_dec(cap_us);
    put_s(" ds_us ");   put_dec(ds_us);
    put_s(" cnn_us ");  put_dec(cnn_us);
    put_s("  box ");    put_dec((u32)od_box_found);              /* 0 none, 1 normal, 2 texture fallback */
    if (od_box_found) {
        put_s(" x "); put_dec(box_x0); put_s(".."); put_dec(box_x1);
        put_s(" y "); put_dec(box_y0); put_s(".."); put_dec(box_y1);
    }
    put_s(" strong ");  put_dec(map_strong);
    put_s(" weak ");    put_dec(map_weak);
    put_s("  raw ");    put_s(cnn_class_names[raw]);    /* this frame's own result (before the vote) */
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
    Xil_Out32(OD_THRESH_LO, OD_THRESH_LO_DEF);
    Xil_Out32(OD_TEX, OD_TEX_DEF);
    Xil_Out32(OD_MINBLK, OD_MINBLK_DEF);
    Xil_Out32(OD_COLOR, TFT_GREEN);
    put_s("\r\n=== STAGE5 SCANNER (CNN -> TEXT LCD + TFT BOX)  UART 460800 ===\r\n");
    od_learn("start-up, keep the tray empty");
    print_status(autorun);
    put_s("keys: a=auto on/off  l=auto on  p=predict once  b=relearn background  c=capture  t=test vector  i=status\r\n");
    put_s("box:  [ / ] texture threshold -/+20   , / . grow distance -/+2 blocks\r\n");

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
            case '[': case ']': {
                u32 t = Xil_In32(OD_TEX);
                t = (c == ']') ? t + 20u : (t > 20u ? t - 20u : 0u);
                Xil_Out32(OD_TEX, t);
                put_s("TEX "); put_dec(t); put_s("  GROW "); put_dec((u32)grow_max); put_s("\r\n");
                break;
            }
            case ',': case '.':
                grow_max += (c == '.') ? 2 : -2;
                if (grow_max < 0) grow_max = 0;
                if (grow_max > 40) grow_max = 40;
                put_s("TEX "); put_dec(Xil_In32(OD_TEX)); put_s("  GROW "); put_dec((u32)grow_max); put_s("\r\n");
                break;
            case 'c': case 'C':
                if (capture_frame() == 0) { read_frame(); send_frame(); }
                else put_s("ERR timeout (camera not streaming?)\r\n");
                break;
            case 't': case 'T': test_vector(); break;
            case 'i': case 'I': print_status(autorun); break;
            case 'm': case 'M': od_box_update(); od_dump_map(); break;
            default: break;
            }
        }
        if (autorun) predict_live();
        else         od_box_update();       /* keep the box live even with the CNN paused */
    }
    return 0;
}
