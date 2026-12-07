# Stage 5: AI 검색대 통합 설계 (진행 중)

카메라 → capture IP → ARM CNN → Text LCD 표시까지 보드 혼자 동작한다. TFT 박스(objdet)는 원인 분석 중이라 꺼둠.

## 구성

```
term_top
 ├─ system_wrapper (block design)
 │    ├─ ZYNQ7 PS : UART1(MIO 48/49, 460800), DDR3 1GB(강의 PDF p.174 값), M_AXI_GP0, FCLK0 100 MHz
 │    ├─ capture_0 @ 0x43C0_0000 : 128x128 RGB (가운데 256x256을 2x2 평균)
 │    ├─ objdet_0  @ 0x43C2_0000 : 8x8 블록 배경 차분 + 박스 (5-A, 원인 분석 중)
 │    └─ textlcd_0 @ 0x43C3_0000 : 10/19 실습 Text LCD IP (16x2)
 └─ camera_top : OV5640 → BRAM → TFT-LCD (+ 박스 오버레이)
```

| 핀 | 용도 |
|---|---|
| M19 | 25 MHz 클럭 (카메라 경로 + Text LCD) |
| Y18 (PUSH_G0) | Text LCD 리셋 (누르면 LCD 초기화) |
| F19 / H20 / G19 | LCD RS / RW / EN |
| A22 D22 C22 E21 D21 B21 B22 H19 | LCD DATA[7..0] |
| Y20 (SW1-1) | ON = OV5640 |

## 빌드와 실행

```bat
cd C:\workspace_SoC\SoC_Term_project\stage5_scanner
C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source package_ip.tcl
C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source create_project.tcl
C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source build.tcl
C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl ../stage4_cnn/teammate_v3_ddr/128_five_conv
C:\Xilinx\SDK\2019.1\bin\xsct.bat run_scanner.tcl
```

- `build_sw.tcl [모델 폴더]`: `sdk/cnn.c`, `cnn.h`, `cnn_weights.h`가 있는 폴더. 인자가 없으면 `stage4_cnn/teammate_v2`
- `run_scanner.tcl`은 FPGA가 비어 있을 때만 굽는다 (전원 켠 뒤 1번)
- **`attempting to launch hw_server`에서 몇 분씩 멈추면**: 다른 명령 프롬프트 창에서 `C:\Xilinx\SDK\2019.1\bin\hw_server.bat`를 먼저 실행해 두고(창은 닫지 않음) `run_scanner.tcl`을 실행하면 바로 연결된다 (2026-12-07 확인).
  원인: `xsct`가 실행할 때마다 hw_server를 새로 띄우는데, 전원 재투입 직후나 Vivado 빌드와 동시 실행일 때 hw_server가 케이블 검색에서 헛돌았음 (메모리 526MB, 3121 포트 안 열림). 멈췄으면 Ctrl+C → `taskkill /F /IM hw_server.exe` → JTAG 케이블 다시 꽂기
- `bitstream/scanner_app.elf`는 현재 **128_five_conv**로 빌드돼 있음 (추론 약 381 ms)

노트북에서 (선택):
```bat
cd C:\workspace_SoC\SoC_Term_project
py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 live --alarm   & rem 판정 줄 + 가위 2초 연속이면 경보음
py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 test --vectors stage4_cnn\teammate_v3_ddr\128_five_conv\test\test_vectors.json --data stage3_capture
```
테스트 전에는 UART로 `a`를 보내 자동 판정을 꺼야 한다.

## Text LCD 표시

```
SCISSORS  DANGER     클래스 + 등급 (scissors DANGER, power_bank CHECK, phone/wallet SAFE)
SCORE 6.40 381MS     가장 큰 logit + 추론 시간
```

## 보드 확인 (2026-11-30, 타이밍 제약 + 새 모델)
- 줄무늬: 타이밍 제약 넣은 빌드로 20장 캡처 → **줄무늬 0장** (제약 없던 빌드는 새 사진 100장 중 75장)
- 모델(당시): 새 데이터셋 첫 3클래스 모델 (나중에 `train_128/final`로 대체, 파일은 정리하며 삭제) → 보드 vs PC **51/51 일치**, 49/51 정답, 추론 381 ms

## 진행 상황
- 5-A 박스: IP 계산은 정상 확인 (정지 장면 바뀐 블록 0). 물건이 있으면 300~800블록이 바뀜 → 자동 화이트밸런스 의심, 측정 중
- 5-B Text LCD: ✅
- 경보: 보드에 부저 없음 → 노트북 스피커 (`--alarm`) ✅
- 자세한 기록과 트러블슈팅은 루트 [`README.md`](../README.md) 5단계
