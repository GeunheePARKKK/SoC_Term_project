#ifndef CNN_H
#define CNN_H
#include <stdint.h>

#define CNN_CAPTURE_BYTES (128 * 128 * 3)
#define CNN_INPUT_SIDE 64
#define CNN_IMAGE_BYTES (CNN_INPUT_SIDE * CNN_INPUT_SIDE * 3)
#define CNN_CLASSES 4

typedef struct {
    float input[3 * 64 * 64];
    float pool1[12 * 32 * 32];
    float pool2[20 * 16 * 16];
    float pool3[28 * 8 * 8];
    float pool4[32 * 4 * 4];
} CnnWorkspace;

extern const char *const cnn_class_names[CNN_CLASSES];
void cnn_downsample(const uint8_t capture[CNN_CAPTURE_BYTES], uint8_t rgb[CNN_IMAGE_BYTES]);
void cnn_predict(const uint8_t rgb[CNN_IMAGE_BYTES], CnnWorkspace *work,
                 float logits[CNN_CLASSES]);
#endif
