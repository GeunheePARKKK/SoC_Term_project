# Stage 5: AI 검색대 통합 설계

카메라 → capture IP → ARM CNN → Text LCD 표시 + TFT 박스(가위 빨강, 나머지 초록, 이름표, 부드럽게 따라감)까지 보드 혼자 동작한다. 경보음은 노트북(`cnn_board.py live --alarm`).

## 구성

```
term_top
 ├─ system_wrapper (block design)
 │    ├─ ZYNQ7 PS : UART1(MIO 48/49, 460800), DDR3 1GB(강의 PDF p.174 값), M_AXI_GP0, FCLK0 100 MHz
 │    ├─ capture_0 @ 0x43C0_0000 : 128x128 RGB (가운데 256x256을 2x2 평균)
 │    ├─ objdet_0  @ 0x43C2_0000 : v5, 8x8 블록마다 진함(어두워짐)/무늬 지도 → ARM이 박스 계산, 이름표 글자
 │    └─ textlcd_0 @ 0x43C3_0000 : 10/19 실습 Text LCD IP (16x2)
 └─ camera_top : OV5640 → BRAM → TFT-LCD (+ 박스·이름표 오버레이, 패널은 180도 돌아가 있음)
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
C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl
C:\Xilinx\SDK\2019.1\bin\xsct.bat run_scanner.tcl
```

- `build_sw.tcl [모델 폴더]`: `sdk/cnn.c`, `cnn.h`, `cnn_weights.h`가 있는 폴더. 인자가 없으면 최종 모델 `stage4_cnn/train_128/final`
- `run_scanner.tcl`은 FPGA가 비어 있을 때만 굽는다 (전원 켠 뒤 1번)
- **`attempting to launch hw_server`에서 몇 분씩 멈추면**: 다른 명령 프롬프트 창에서 `C:\Xilinx\SDK\2019.1\bin\hw_server.bat`를 먼저 실행해 두고(창은 닫지 않음) `run_scanner.tcl`을 실행하면 바로 연결된다 (2026-12-07 확인).
  원인: `xsct`가 실행할 때마다 hw_server를 새로 띄우는데, 전원 재투입 직후나 Vivado 빌드와 동시 실행일 때 hw_server가 케이블 검색에서 헛돌았음 (메모리 526MB, 3121 포트 안 열림). 멈췄으면 Ctrl+C → `taskkill /F /IM hw_server.exe` → JTAG 케이블 다시 꽂기
- `bitstream/scanner_app.elf`는 현재 **train_128/final** (phone/scissors/wallet/empty)로 빌드돼 있음 (추론 약 381 ms)

### GUI로 실행하기 (터미널 대신)
크게 나누면 **Vivado = PL**(FPGA 회로 → `term_top.bit`), **SDK = PS**(ARM 프로그램 → `scanner_app.elf`). PS 설정(DDR3, UART, 클럭)도 Vivado 블록 디자인에서 정해서 `term_top.hdf`로 SDK에 넘어간다.
- 처음 한 번은 위 명령 중 `package_ip.tcl`, `create_project.tcl`, `build_sw.tcl`을 실행해야 한다 (`vivado/` 폴더는 GitHub에 안 올라감)
- **Vivado**: `Open Project` → `stage5_scanner\vivado\stage5.xpr` → `Open Hardware Manager` → `Auto Connect` → `Program Device`에 `bitstream\term_top.bit`
- **SDK**: Workspace `stage5_scanner\vivado\sw` → `scanner_app` 오른쪽 클릭 → `Run As` → `Launch on Hardware (System Debugger)` (ps7_init 자동, Run Configuration에서 `Program FPGA`를 켜면 굽기까지)
- 주의: SDK 안의 `main.c`는 `sdk_src\main.c`의 **복사본**. 원본을 고쳐야 GitHub에 남고, `build_sw.tcl`을 다시 돌리면 복사본은 덮어써진다
- 주의: 같은 프로젝트를 터미널 빌드 중에 GUI로 열었다면 보기만 하고 저장하지 말 것
- FPGA는 전원 켠 뒤 한 번만 굽는다

노트북에서 (선택):
```bat
cd C:\workspace_SoC\SoC_Term_project
py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 live --alarm   & rem 판정 줄 + 가위 2초 연속이면 경보음
py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 test --vectors stage4_cnn\train_128\final\test_vectors.json --data stage3_capture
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

## TFT 박스 (2026-12-07 ✅)
- 시작할 때 **트레이를 비우고 그림자 없이** (배경 학습). 이후 CNN이 `empty`를 3번 연속 판정하면 자동 재학습, `b` = 수동 재학습
- 카메라는 고정 (들고 있으면 화면 전체가 바뀜으로 잡힘)
- 진단: `py -3 stage5_scanner\test\box_view.py --port COM23 --name phone` → `test/views/`에 사진 + 진한/무늬 블록 + 박스 (cnn_board.py는 꺼둘 것)
- UART 키: `m` 블록 지도, `[` `]` 무늬 기준, `,` `.` 넓히는 거리
- 문제→원인→해결 과정과 사진: 루트 README 5단계 "5-A 완료", 대표 사진은 [`docs/box/`](docs/box/)
- 이름표(`SCISSORS DANGER` 등)와 부드러운 움직임: 루트 README 5단계 "5-A3". 문구는 `main.c`의 `od_set_label`

## 진행 상황
- 5-A 박스: ✅ (objdet v4 + ARM 가장 큰 덩어리 + 화면이 멈춘 빈 트레이에서만 재학습 + 무늬 안전장치, PRED `box 0/1/2`)
- 박스 꾸미기 (2026-12-07 ✅): 이름표 + 부드러운 움직임 + 여백 4픽셀, objdet v5
- 판정 다수결 (2026-12-07 ✅): 최근 3번 중 2번 이상 나온 클래스를 LCD·박스 색·PRED 줄(→ 노트북 경보)에 표시, 과반이 없으면 이전 결과 유지. PRED 줄 끝 `raw` = 그 프레임 혼자 판정. 배경 재학습은 raw `empty` 3연속 기준 그대로
- 5-B Text LCD: ✅
- 경보: 보드에 부저 없음 → 노트북 스피커 (`--alarm`) ✅
- 자세한 기록과 트러블슈팅은 루트 [`README.md`](../README.md) 5단계
