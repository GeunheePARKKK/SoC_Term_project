#include "cnn.h"
#include "cnn_weights.h"

const char *const cnn_class_names[CNN_CLASSES] = { "phone", "power_bank", "scissors", "wallet" };

/* Combine padded convolution, ReLU and max pooling without a full conv buffer. */
static void conv_pool(const float *input, int channels, int side,
                      const float *weights, const float *bias, int filters,
                      float *output)
{
    const int pooled = side / 2;
    for (int filter = 0; filter < filters; ++filter) {
        for (int y = 0; y < pooled; ++y) {
            for (int x = 0; x < pooled; ++x) {
                float best = 0.0f;
                for (int py = 0; py < 2; ++py) {
                    for (int px = 0; px < 2; ++px) {
                        float sum = bias[filter];
                        for (int channel = 0; channel < channels; ++channel) {
                            for (int ky = 0; ky < 3; ++ky) {
                                const int iy = y * 2 + py + ky - 1;
                                if (iy < 0 || iy >= side) {
                                    continue;
                                }
                                for (int kx = 0; kx < 3; ++kx) {
                                    const int ix = x * 2 + px + kx - 1;
                                    if (ix >= 0 && ix < side) {
                                        const int pixel = (channel * side + iy) * side + ix;
                                        const int kernel = ((filter * channels + channel) * 3 + ky) * 3 + kx;
                                        sum += input[pixel] * weights[kernel];
                                    }
                                }
                            }
                        }
                        if (sum > best) {
                            best = sum;
                        }
                    }
                }
                output[(filter * pooled + y) * pooled + x] = best;
            }
        }
    }
}

void cnn_downsample(const uint8_t capture[CNN_CAPTURE_BYTES], uint8_t rgb[CNN_IMAGE_BYTES])
{
    for (int i = 0; i < CNN_CAPTURE_BYTES; ++i) {
        rgb[i] = capture[i];
    }
}

void cnn_predict(const uint8_t rgb[CNN_IMAGE_BYTES], CnnWorkspace *work,
                 float logits[CNN_CLASSES])
{
    const int pixels = CNN_INPUT_SIDE * CNN_INPUT_SIDE;
    for (int channel = 0; channel < 3; ++channel) {
        for (int pixel = 0; pixel < pixels; ++pixel) {
            work->input[channel * pixels + pixel] = rgb[pixel * 3 + channel] / 255.0f;
        }
    }
    conv_pool(work->input, 3, 128, conv1_weight, conv1_bias, 12, work->pool1);
    conv_pool(work->pool1, 12, 64, conv2_weight, conv2_bias, 20, work->pool2);
    conv_pool(work->pool2, 20, 32, conv3_weight, conv3_bias, 28, work->pool3);
    conv_pool(work->pool3, 28, 16, conv4_weight, conv4_bias, 32, work->pool4);

    float pooled[32];
    for (int channel = 0; channel < 32; ++channel) {
        float sum = 0.0f;
        for (int i = 0; i < 64; ++i) {
            sum += work->pool4[channel * 64 + i];
        }
        pooled[channel] = sum / 64.0f;
    }

    for (int label = 0; label < CNN_CLASSES; ++label) {
        float sum = fc_bias[label];
        for (int feature = 0; feature < 32; ++feature) {
            sum += fc_weight[label * 32 + feature] * pooled[feature];
        }
        logits[label] = sum;
    }
}
