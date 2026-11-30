# 경보음 파일

| 파일 | 원본 | 길이 |
|---|---|---|
| `alarm.wav` | [Detector #3 (ID 2253)](https://bigsoundbank.com/detector-3-s2253.html) | 7.9초, 400Hz -> 800Hz |
| `alarm_short.wav` | [Detector #2 (ID 2252)](https://bigsoundbank.com/detector-2-s2252.html) | 3.9초, 293Hz |

- 라이선스: CC0 (퍼블릭 도메인), 출처 표기 의무 없음. Additional sounds: Joseph SARDIN - BigSoundBank.com
- 형식: 모노, 48kHz, 24bit WAV (윈도우 winsound로 재생 확인)
- 사용: `cnn_board.py ... live --alarm` (짧은 소리는 `--alarm-wav stage4_cnn\board\tools\sounds\alarm_short.wav`)
