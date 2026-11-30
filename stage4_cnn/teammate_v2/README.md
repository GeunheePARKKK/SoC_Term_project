# Stage 4 board package

Classes in SDK order: phone, power_bank, scissors, wallet.
Model: 32x32 RGB, Conv3x3 channels 12/20/28, ReLU and max-pool after each convolution, linear output.
Packaged recipe: width_12_20_28. Held-out capture frames: 50/57.
See out/report.json for all ten candidates, both validation folds, and the two final evaluations.

Copy all three files from sdk/ into the SDK project's src folder together.
Capture input: 128x128 RGB888, row-major R,G,B bytes (49,152 bytes).
For 0x00RRGGBB capture words, extract R, G and B into that byte order.
Declare CnnWorkspace and image buffers in static storage.
Call cnn_downsample(capture128, rgb32), then cnn_predict(rgb32, &work, logits).
Display the class of the largest of the four raw logits.

Validate with test/rgb/*.rgb and test/test_vectors.json. Match the same sample's PyTorch argmax and
compare the four raw logits (initial absolute tolerance 1e-4). PNG files are for inspection.
The PC build matched all 57 predictions. Measure ARM latency and verify live capture on hardware.

Reproduce the comparison from the extracted folder with Python, PyTorch, NumPy and Pillow:
    python compare_recipes.py --captures captures.zip --out out-reproduced

The test is the trailing file-number block per class, with a separation gap.
It is drawn from the supplied captures, so it does not establish new-session accuracy.
