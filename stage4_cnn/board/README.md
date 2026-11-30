# Stage 4 보드: ARM에서 CNN 추론

3단계 비트스트림(capture IP)을 그대로 쓰고, ARM 프로그램만 새로 만든다. 하드웨어 재빌드 없음.
모델은 `../out/cnn_weights.h` (3클래스: phone, power_bank, scissors).

## 실행

```bat
cd C:\workspace_SoC\SoC_Term_project\stage4_cnn\board
C:\Xilinx\SDK\2019.1\bin\xsct.bat run_cnn.tcl
cd ..\..
py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 test    & rem 테스트 사진 42장으로 PC 결과와 비교
py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 live    & rem 카메라 실시간 판정 (Ctrl+C로 종료)
```

- `run_cnn.tcl`은 FPGA가 비어 있을 때만 굽는다 (전원 켠 뒤 1번만 굽기 규칙).
- 모델을 바꾸면 `../out/cnn_weights.h`를 교체하고 `xsct build_sw.tcl`로 다시 빌드.

## UART 명령 (460800 bps)

| 키 | 동작 |
|---|---|
| `p` | 캡처 → 32×32 → CNN, 결과 한 줄 |
| `l` | 연속 판정 (아무 키나 누르면 정지) |
| `c` | 128×128 사진 전송 (3단계와 같은 형식, `capture_to_png.py` 사용 가능) |
| `t` | 테스트 모드: PC가 128×128 RGB 49,152바이트를 보내면 logits 반환 |
| `i` | 상태 |

결과 줄 예: `PRED scissors 2  logits -3.112 0.412 5.870  cap_us 37756 ds_us 353 cnn_us 9635`

## 결과 (2026-11-30)

| 항목 | 결과 |
|---|---|
| 보드 vs PC (테스트 42장) | argmax **42/42 일치**, logits 최대 오차 1.5e-7 |
| 정확도 | 39/42 = 92.9% (PC와 동일) |
| 추론 시간 (줄이기 + CNN) | **약 10 ms** (줄이기 0.35 ms + CNN 9.6 ms), 목표 50 ms 달성 |
| 캡처 시간 | 25~38 ms (다음 프레임을 기다리는 시간 포함) |
| 빌드 | -O2, 프로그램 크기 약 150 KB (OCM 안) |

## 알아둘 점
- "물건 없음" 클래스가 없어서, 빈 화면에서도 셋 중 하나로 답한다. 이때 logits 값이 모두 작다(예: 0.16 / 0.06 / -0.31).
  5단계에서는 objdet가 물건을 감지했을 때만 추론하거나, 가장 큰 logit이 일정 값 이하이면 "UNKNOWN"으로 처리한다.
