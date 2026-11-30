# Stage 4 DDR CNN comparison

Start the hardware timing check with 64_four_conv. Each variant contains its own
sdk/cnn.c, cnn.h and cnn_weights.h. Copy the three files from one folder together.
Do not mix files from different architectures.

Capture buffer: 128x128 RGB888, interleaved RGB, row-major, 49,152 bytes.
CNN inputs: 64x64 uses rounded 2x2 block averages; 128x128 copies the frame.
Both paths normalize with /255 and use CHW internally.

Declare capture, rgb and CnnWorkspace in static storage placed in DDR.
Call cnn_downsample(capture, rgb) then cnn_predict(rgb, &work, logits).
Argmax order: 0 phone, 1 power_bank, 2 scissors, 3 wallet.
Compare raw logits with the matching test/test_vectors.json entry and test/rgb file.
Use 1e-4 as an initial absolute tolerance and match the predicted class.
Time preprocessing and inference on Cortex-A9 without UART logging in the timer.
The included parity results are from PC C, and hardware latency has not been measured.

The split manifest records contiguous 10-frame groups. Every group belongs to
one partition. The test blocks are drawn from the same capture archive.
Re-run training with: python train.py --captures captures.zip --out results
