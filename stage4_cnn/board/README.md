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
- 모델 선택: `xsct build_sw.tcl` = 우리 3클래스(`stage4_cnn/sdk`, `out`), `xsct build_sw.tcl ../teammate_v2` = 팀원 4클래스. 빌드 후 `run_cnn.tcl`로 다시 올린다.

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

## 팀원 4클래스 모델 (teammate_v2, 2026-11-30)

| 항목 | 결과 |
|---|---|
| 구조 | conv 12 → 20 → 28채널 (우리 것보다 넓음), FC 448 → 4 |
| 선택 방식 | 레시피 10개를 검증 fold 2개로 비교해서 선택 (테스트로 고르지 않음) |
| 테스트 (57장, 우리와 같은 마지막 구간) | 50/57 = 87.7% (휴대폰 3장, 가위 4장을 보조배터리로) |
| 보드 vs PC | argmax **57/57 일치**, 최대 오차 7.6e-6 |
| 추론 시간 | **약 15.9 ms** (목표 50 ms) |
| 프로그램 크기 | 약 169 KB (OCM 안) |

실시간 판정이 틀릴 때 먼저 볼 것: 카메라가 학습 때와 같은 장면(흰 종이, 같은 조명, 위에서 내려다봄)을 보고 있는지.
학습 사진은 평균 밝기 150~190인데, 확인 당시 카메라는 어두운 책상(평균 약 50)을 보고 있었다.
