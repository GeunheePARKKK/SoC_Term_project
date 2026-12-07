"""Turn tb_tft_label.vhd frame dumps (x y rgb565 per line) into PNGs, 2x enlarged.
The image is rotated 180 deg, as the TFT panel shows it (raster (0,0) = bottom-right of the glass).
   py -3 render_tft.py <dir with frame_*.txt> <out dir>
RGB565 order on this board: R = [4:0], G = [10:5], B = [15:11]."""
import glob
import os
import sys

import numpy as np
from PIL import Image

src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
for f in sorted(glob.glob(os.path.join(src, 'frame_*.txt'))):
    a = np.loadtxt(f, dtype=np.int64)
    img = np.zeros((272, 480, 3), np.uint8)
    v = a[:, 2]
    img[a[:, 1], a[:, 0], 0] = (v & 0x1F) * 255 // 31
    img[a[:, 1], a[:, 0], 1] = ((v >> 5) & 0x3F) * 255 // 63
    img[a[:, 1], a[:, 0], 2] = ((v >> 11) & 0x1F) * 255 // 31
    img = img[::-1, ::-1]                             # as seen on the panel (rotated 180 deg)
    name = os.path.join(out, os.path.basename(f).replace('.txt', '.png'))
    Image.fromarray(img).resize((960, 544), Image.NEAREST).save(name)
    print(name)
