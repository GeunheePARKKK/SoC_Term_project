# SoC Term Project 실습 순서

> 주제: **카메라 기반 소형 AI 검색대** (OV5640 카메라 → PL 영상 경로 → PS(ARM)에서 소형 CNN 추론 → Text LCD 표시, 위험물이면 LED/부저 경보)
>
> 보드: HUINS RPS-Z7020-TK (Zynq XC7Z020-CLG484-1) / Vivado & SDK 2019.1 / 베어메탈
>
> 이 문서는 1단계부터 끝까지의 작업 순서와, 진행 중 실제로 막혔던 질문·에러와 해결책을 함께 기록한다.

## 🎬 시연 빠른 안내 (최종 버전)

**직접 여는 파일** (`vivado/` 폴더는 GitHub에 없음 → 새 PC면 [stage5_scanner/README.md](stage5_scanner/README.md)의 빌드 명령을 먼저 실행)

| 무엇 | 위치 | 역할 |
|---|---|---|
| Vivado 프로젝트 (PL) | `stage5_scanner\vivado\stage5.xpr` | FPGA 회로 → `term_top.bit` |
| SDK 워크스페이스 (PS) | `stage5_scanner\vivado\sw` (안의 `scanner_app`) | ARM 프로그램(CNN 포함) → `scanner_app.elf` |
| 완성 파일 | `stage5_scanner\bitstream\` (`term_top.bit`, `term_top.hdf`, `scanner_app.elf`) | 보드에 굽는 최종 결과물 |
| CNN 모델 | `stage4_cnn\train_128\final\` | elf 안에 같이 컴파일됨 |

**시연 순서 A — GUI**
1. 보드 전원 켜기 (JTAG + UART USB 연결)
2. Vivado에서 `stage5.xpr` 열기 → `Open Hardware Manager` → `Auto Connect` → `Program Device` (`bitstream\term_top.bit`) → `Close Hardware Manager`
3. `File` → `Launch SDK` → **Exported location = `stage5_scanner\bitstream`, Workspace = `stage5_scanner\vivado\sw`로 바꿈** (기본값이면 빈 SDK가 뜸)
4. SDK에서 `scanner_app` 오른쪽 클릭 → `Run As` (디버깅은 `Debug As`) → `Launch on Hardware (System Debugger)`
5. 노트북 경보: 저장소 맨 위 폴더에서 `py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 live --alarm`

**시연 순서 B — 터미널 3개**
1. `C:\Xilinx\SDK\2019.1\bin\hw_server.bat` (창 닫지 않기)
2. `stage5_scanner` 폴더에서 `C:\Xilinx\SDK\2019.1\bin\xsct.bat run_scanner.tcl` (`scanner_app running` 나오면 끝)
3. 위 A-5와 같은 경보 명령 (창 닫지 않기)

**주의**
- 시작할 때 카메라 앞을 **비워 둔 상태**로 실행 (배경 학습). 장소·조명이 바뀌면 시연 전에 한 번 확인
- FPGA는 전원 켤 때마다 한 번 굽는다 (전원 끄면 지워짐). 회로 수정 = Vivado 비트스트림부터, `main.c`만 수정 = SDK 빌드만
- COM 번호는 장치 관리자에서 확인. SDK Terminal과 `cnn_board.py`는 같은 COM 포트를 동시에 못 씀
- SDK 안의 `main.c`는 `stage5_scanner\sdk_src\main.c`의 복사본 → 원본을 고쳐야 GitHub에 남음

---

## 전체 흐름 한눈에 보기

| 단계 | 내용 | 완료 기준 |
|---|---|---|
| 1 ✅ | ch13 카메라 예제로 카메라 → TFT-LCD 영상 확인 (PL만) | TFT-LCD에 카메라 영상이 나온다 |
| 2 ✅ | Zynq PS가 포함된 새 프로젝트로 카메라 경로 이식 | PS Hello World + TFT 영상 동시 동작 |
| 3 ✅ | capture IP (128x128, 가운데 256x256을 2x2 평균) + UART 전송 | PC에서 128x128 PNG가 저장된다 |
| 4 ✅ | 데이터 수집 → PyTorch 학습 → C 추론 포팅 | 보드 추론 결과 = PC 결과 (42/42 일치, 추론 약 10 ms) |
| 5 🔧 | objdet IP(물체 감지 + 위치), TFT 2D 박스, textlcd IP, alert IP 통합 | 물건 올리면 TFT에 박스, LCD 표시 + 경보 (5-B LCD ✅, 노트북 경보음 ✅, 5-A TFT 박스 + 이름표 ✅ 12/07) |
| 6 | 환경 고정 후 재학습, 시연 리허설, 발표 자료 | 연속 시연 성공 |

## 지금 보드에서 쓰는 CNN 모델 (2026-12-07 기준)

| 항목 | 내용 |
|---|---|
| 위치 | [`stage4_cnn/train_128/final/`](stage4_cnn/train_128/final/) — 보드용 C 파일은 `sdk/` (`cnn.c`, `cnn.h`, `cnn_weights.h`), 요약은 `MODEL_INFO.txt` |
| 구조 | 팀원 v3의 128×128 5층 CNN (conv 12/20/28/32/32 + ReLU + maxpool, FC 512→4), 가중치 약 2.6만 개 |
| 클래스 | `phone`(검은 휴대폰) SAFE, `scissors` **DANGER**, `wallet` SAFE, `empty`(빈 종이) → LCD `READY - NO ITEM` |
| 데이터 | `stage3_capture/captures_2` 376장 (휴대폰 88, 가위 83, 지갑 111, 빈 종이 94, GitHub 제외) |
| 학습 | `py -3 stage4_cnn\train_128\train_128.py --final --folders phone scissors wallet empty --geo --bright 0.3 --epochs 40` (사진 전부, 회전·뒤집기·이동 + 밝기 증강) |
| 성능 | 같은 방법 5폴드 교차 검증 평균 **95.5%**, 보드 vs PC 38/38 일치, 추론 381 ms |
| 보드에 넣기 | `stage5_scanner\build_sw.tcl` (기본 모델이 `final`, 없으면 빌드 중단) → `run_scanner.tcl` |

만든 과정은 아래 4~5단계의 "최종 CNN을 만든 과정" 참고.

용어 주의
- **TFT-LCD**: 4.3인치 큰 화면. 카메라 영상이 나오는 곳.
- **Text LCD**: 16x2 글자 LCD. 추론 결과 글자("SCISSORS 94%")가 나오는 곳.

---

## 1단계. ch13 카메라 예제로 카메라 → TFT-LCD 확인

목적: 카메라 모듈, 커넥터, DIP 스위치, TFT-LCD가 전부 정상인지 **PS 없이 PL만으로** 먼저 확인한다.

사용 자료: `관련 자료\Education\1_End\ch13_pl_cis` (Vivado 2014.4로 만들어진 VHDL 프로젝트)

### 1-A. 보드 세팅

1. 카메라 모듈을 **CMOS CAMERA1 커넥터**에 꽂는다.
   - 보드 아래쪽 왼편, 매뉴얼/과제 예시 4페이지 사진의 "CMOS CAMERA1 CON".
   - ch13의 핀(PCLK=W16, HSYNC=W17, VSYNC=W18, DATA0=U15 ...)이 CAMERA1 쪽이다. CAMERA2에 꽂으면 아무것도 안 나온다.
2. TFT-LCD 리본 케이블이 꽂혀 있는지 확인.
3. **DIP 스위치 SW1의 1번(핀 Y20)을 ON**.
   - 코드에서 `SW_1` 입력으로 읽는다. `'1'` = OV5640용 설정, `'0'` = CIS_2M(다른 카메라)용 설정.
4. JTAG 케이블(14핀) 연결, 보드 전원 ON.

### 1-B. 기존 비트스트림으로 하드웨어 먼저 확인 (약 10분)

프로젝트 안에 이미 빌드된 비트스트림이 있다. 프로젝트를 열지 않고 이것만 구워서 하드웨어를 검증한다.

1. Vivado 2019.1 실행 → 시작 화면 **Open Hardware Manager**
2. **Open target → Auto Connect** → `xc7z020` 장치가 보이는지 확인
3. 장치 우클릭 → **Program Device** → Bitstream file 경로 지정 → Program
   ```
   C:\workspace_SoC\term_project\관련 자료\Education\1_End\ch13_pl_cis\ch13_pl_cis.runs\impl_1\top.bit
   ```
4. 결과 판정
   - TFT에 카메라 영상이 나오면 → 카메라, 커넥터, 스위치, TFT 전부 정상. 1-C로.
   - TFT 백라이트는 켜지는데 영상이 검정/노이즈 → SW1-1 위치 반대로 해보기, 카메라 커넥터 다시 꽂기, 리셋 버튼(PB0 = Y18, 이 프로젝트에서는 resetn) 한 번 눌렀다 떼기.
   - TFT 자체가 안 켜짐 → TFT 리본 케이블 확인.
5. 영상이 나오면 흰 종이와 물건을 비춰서 **색감/밝기를 휴대폰으로 찍어둔다.** (나중에 AWB/노출 설정 결정에 사용)

### 1-C. 프로젝트를 Vivado 2019.1로 열어 직접 빌드 (약 30분~1시간)

2단계에서 소스를 가져다 쓰려면 2019.1에서 합성이 되는지 확인해야 한다.

1. 원본 보존을 위해 `1_End\ch13_pl_cis` 폴더를 통째로 복사한다.
   ```
   복사 위치: C:\workspace_SoC\ch13_cam_test
   ```
   - 한글 경로를 피하는 목적도 있다 (Vivado는 한글 경로에서 가끔 에러).
2. Vivado 2019.1 → **Open Project** → `C:\workspace_SoC\ch13_cam_test\ch13_pl_cis.xpr`
3. **"Older Project Version" 창**이 뜬다 → `Automatically upgrade to the current version` 선택 → OK. (아래 Q&A 참고)
4. 보드 파트(zc702)를 못 찾는다는 경고는 무시. 칩(xc7z020clg484-1)만 맞으면 된다.
5. **"Your project uses Xilinx IP ..." 창**이 뜬다 → **Report IP Status** 클릭 → `RAM_camera` 체크 → **Upgrade Selected** → OK → "Generate Output Products" 창에서 **Generate**. (아래 Q&A 참고)
6. Sources 창에서 `top`이 최상위(굵은 글씨)인지 확인. 아니면 `top.vhd` 우클릭 → **Set as Top**.
7. **Generate Bitstream** 실행.
8. 완료 후 Open Hardware Manager → Program Device로 새 bit 굽기
   ```
   C:\workspace_SoC\ch13_cam_test\ch13_pl_cis.runs\impl_1\top.bit
   ```
9. 1-B와 같은 영상이 나오면 1단계 완료.

### 1-D. 혼자 다시 실행하기 (빌드 없이 굽기만)

1단계 결과물은 이미 만들어져 있다. 영상을 다시 보려면 **비트스트림 하나만** 구우면 된다.

```
C:\workspace_SoC\ch13_cam_test\ch13_pl_cis.runs\impl_1\top.bit
```

1. **전원 OFF 상태에서** 카메라를 CMOS CAMERA1에 꽂는다 (카메라 19번 = 보드 19번). DIP SW1-1 ON. JTAG 케이블 연결.
2. 전원 ON → 카메라 모듈 빨간 전원 LED 확인.
3. Vivado 2019.1 → **Open Hardware Manager** (프로젝트는 열 필요 없음)
4. **Open target → Auto Connect**
5. `xc7z020_1` 우클릭 → **Program Device** → 위 `top.bit` 선택 → **Program**
6. TFT에 카메라 영상, 보드 LED D1/D2/D3 깜빡이면 정상.

| 증상 | 해결 |
|---|---|
| Auto Connect가 장치를 못 찾음 | 전원, JTAG 케이블 확인. Vivado 재시작 |
| Program 실패 (`DONE PIN is not HIGH` 등) | Close Target 후 다시 Open Target. 안 되면 보드 전원 껐다 켜고 처음부터. JTAG 속도를 낮춘 상태라면 기본 속도로 |
| TFT 검정, D1 안 깜빡임 | 카메라 전원 LED 확인, 전원 끄고 다시 꽂기, SW1-1 ON, PB0 한 번 |
| 카메라가 손 못 댈 만큼 뜨거움 | 즉시 전원 OFF (방향 반대) |

- 보드 전원을 끄면 FPGA 설정이 사라지므로 켤 때마다 3번부터 다시 한다.
- 코드를 고쳤을 때만 `C:\workspace_SoC\ch13_cam_test\ch13_pl_cis.xpr` 를 열고 Generate Bitstream → 같은 방법으로 굽는다.

### 1단계 Q&A (실제로 막혔던 것들)

**Q. xpr을 여니까 "Older project version" 이라면서 업그레이드할지 묻는다. 어떻게 해야 하나?**
A. `Automatically upgrade to the current version` (첫 번째 항목) 선택 후 OK.
- `Open project in read-only mode`는 보기만 가능하고 빌드가 안 된다.
- 업그레이드하면 프로젝트 파일이 2019.1 형식으로 덮어써져서 2014.4로는 다시 못 연다. 그래서 **반드시 복사본(`ch13_cam_test`)에서** 작업한다. 원본을 열었다면 Cancel 후 복사본을 다시 연다.

**Q. "Your project uses Xilinx IP. Some of these IP may have undergone changes in this release of the software. To see the recommended actions, use the Report IP Status button." 이 뜨는데 무시해도 되나?**
A. 무시하면 안 된다. 그 창의 **Report IP Status** 버튼을 누른다.
1. 아래 IP Status 창에 `RAM_camera`(블록 메모리 IP)가 upgrade 권장으로 뜬다 → 체크박스가 켜져 있는지 확인 → **Upgrade Selected**
2. 업그레이드 로그 창 → OK
3. "Generate Output Products" 창이 뜨면 **Generate**
- 안 하면 Generate Bitstream에서 "IP is locked" 에러로 멈춘다.
- 블록 메모리 IP라 설정(크기 128K x 16bit, 듀얼포트)은 그대로 유지된다.

**Q. Upgrade Selected를 눌렀더니 `[Common 17-69] Command failed: No IP specified. Please specify IP with 'objects'` 에러가 난다.**
A. 선택된 IP가 없을 때 나는 메시지다 (체크박스가 안 켜져 있었거나 목록이 비어 있음). Tcl Console에서 직접 처리한다.
```tcl
get_ips
```
- `RAM_camera`가 출력되면:
  ```tcl
  upgrade_ip [get_ips RAM_camera]
  generate_target all [get_ips RAM_camera]
  ```
  끝나면 Generate Bitstream.
- 아무것도 출력되지 않으면 IP가 프로젝트에 안 들어온 것. Add Sources → Add or create design sources → Add Files로 아래 파일을 추가한 뒤 위 두 명령 실행.
  ```
  C:\workspace_SoC\ch13_cam_test\ch13_pl_cis.srcs\sources_1\ip\RAM_camera\RAM_camera.xci
  ```
- IP Status 창 위쪽 **"Up-to-dates" 체크박스**를 켜면 이미 최신인 IP도 보인다. RAM_camera가 Up-to-date로 떠 있으면 업그레이드 없이 바로 Generate Bitstream 해도 된다.

**Q. 한글 경로(`관련 자료\...`) 원본 프로젝트에서 Generate Bitstream 했더니 `synth_1 Failed`가 뜬다. 로그(runme.log)도 안 생긴다.**
A. Vivado 2019.1이 한글 경로를 제대로 처리하지 못해서 생긴 문제다. Tcl Console에 경로가 `��u��A Aa` 처럼 깨져 보이면 확정. 블록 메모리 IP 합성 도중 `TclStackFree: incorrect freePtr` 로 Vivado 내부가 죽는다.
- 해결: 프로젝트(`ch13_pl_cis.xpr` + `ch13_pl_cis.srcs` 폴더)를 **영문 경로 `C:\workspace_SoC\ch13_cam_test`로 복사**해서 그쪽 xpr을 연다. 같은 소스로 합성/구현/비트스트림 모두 정상 통과했다.
- 앞으로 모든 프로젝트는 `C:\workspace_SoC` 아래 영문 폴더에만 만든다.

**Q. 카메라 20핀 커넥터를 어느 방향으로 꽂아야 하나? 방향 표시가 없다.**
A. 카메라 모듈 J1과 보드 J23(CMOS CAMERA1)은 **핀 번호가 1:1로 같다.** 카메라에 인쇄된 번호(예: 19)와 보드에 인쇄된 같은 번호가 같은 쪽에 오게 꽂는다.

| 핀 | 신호 | 핀 | 신호 |
|---|---|---|---|
| 1 | **3.3V** | 2 | HREF |
| 3 | VSYNC | 4 | PWDN |
| 5 | PCLK | 6 | **3.3V** |
| 7 | **GND** | 8 | SDA |
| 9 | MCLK | 10 | SCL |
| 11 | D0 | 12 | D1 |
| 13 | D2 | 14 | D3 |
| 15 | **GND** | 16 | D4 |
| 17 | D5 | 18 | D6 |
| 19 | D7 | 20 | RESET |

- **180° 뒤집어 꽂으면 보드 3.3V(6번)가 모듈 GND(15번)에 닿아 단락된다.** 실제로 이렇게 꽂았던 첫 번째 카메라 모듈은 손으로 못 만질 만큼 뜨거워졌고, 이후 바로 꽂아도 PCLK를 내지 못하는 고장 상태가 됐다. 반드시 **전원을 끈 상태에서** 꽂는다.
- 정상 모듈도 동작 중에는 미지근하게 따뜻하다(모듈 위 24MHz 오실레이터 + 레귤레이터 3개). 몇 초 만에 손을 못 댈 정도면 즉시 전원 OFF.
- 꽂은 뒤 **카메라 모듈의 빨간 전원 LED가 켜지는지** 확인. 안 켜지면 핀이 덜 들어갔거나 한 칸 밀린 것.
- 참고: 보드 매뉴얼 26페이지(2.12 CMOS camera connector), `Omnivision_OV5640_5M_CAM.pdf` 회로도의 BOARD CONNECTOR.

**Q. 비트스트림을 구우니까 TFT 백라이트가 꺼진다. 전원만 켰을 때는 켜져 있었는데?**
A. 백라이트가 꺼진 게 아니라 **카메라 영상이 전부 0(검정)이라 꺼진 것처럼 보인 것**이었다.
- 전원만 켰을 때(FPGA 미설정)는 모든 PL 핀이 풀업이라 TFT가 하얗게 보인다. 설계가 동작하면 BRAM 내용(카메라가 안 돌면 전부 0)을 그대로 내보내서 까맣게 된다. 밝은 실습실에서는 백라이트 꺼짐과 구분이 안 된다.
- 확인 방법: 카메라 없는 TFT 강의 코드(`related_src\TFT-LCD_Code (FPGA Programming)`, `TFT-LCD (FPGA Programming).pdf` 13~38p 그대로)를 빌드해서 구웠더니 검은 배경에 파란 사각형이 보이고 PB0~3으로 움직였다 → TFT, 백라이트(W22=High), 버튼 전부 정상.
- 보드 매뉴얼에는 LCD_BL_EN 핀이 W22/W20으로 표마다 다르게 적혀 있지만, 강의 코드의 **W22 = '1'이 맞다.**

**Q. 카메라 경로가 어디서 끊겼는지 어떻게 아나? (ILA 없이)**
A. 보드 LED 8개에 카메라 신호 상태를 띄우는 진단 로직을 ch13 top.vhd에 추가했다 (`C:\workspace_SoC\ch13_cam_test`, LED 핀 T16,T17,R19,T19,R18,T18,P16,R16).

| LED | 의미 | 정상 |
|---|---|---|
| D1 | 카메라 PCLK 들어옴 | 깜빡 |
| D2 | VSYNC(프레임) | 깜빡 |
| D3 | HSYNC(라인) | 깜빡 |
| D4 / D5 | I2C SCL / SDA 활동 | 켜짐 |
| D6 | 카메라 RESETn 해제 | 켜짐 |
| D7 | BRAM에 픽셀 기록됨 | 켜짐 |
| D8 | DIP SW1-1 (OV5640 선택) | 켜짐 |

- 비트스트림을 굽는 순간 LED 8개가 잠깐 다 켜지는 건 정상(설정 중 핀 풀업).
- **D4, D5, D6, D8만 켜지고 D1이 안 뛰면** → FPGA는 I2C를 보내는데 카메라 센서가 응답하지 않음 = 카메라 모듈 고장 또는 전원 미공급. 실제로 고장 난 첫 모듈에서 이 상태였고, 새 모듈로 바꾸자 D1, D2, D3이 깜빡이기 시작했다.
- 주의: VSYNC/HSYNC를 `process(camera_VSYNC)` 처럼 클럭으로 쓰면 `[Place 30-876] Port 'camera_VSYNC' is assigned to PACKAGE_PIN 'W18' which can only be used as the N side of a differential clock input` 에러가 난다. PCLK로 샘플링해서 에지를 검출해야 한다.

**Q. 카메라 센서가 동작하는지 렌즈 영상 없이 확인하려면?**
A. OV5640 내장 **컬러바 테스트 패턴**을 켠다. `camera_i2c_rom.vhd` 에 주석으로 준비된 줄을 살린다.
```vhdl
when    x"6F"   =>  i2c_rom_data        <=   x"78503D" & '1' & "000" & x"0";    -- test pattern
```
- TFT에 세로 색띠가 나오면 I2C 설정 → 센서 → PCLK/VSYNC/HSYNC → BRAM → TFT 전 경로 정상.
- 확인 후 다시 주석 처리하면 실제 카메라 영상이 나온다.

**Q. 합성 중 chipscope_icon / chipscope_ila 관련 에러**
A. top.vhd에 주석 처리된 옛날 디버그 코어(ChipScope)가 남아 있다. 주석이 풀려 있어서 에러가 나면 그 component/인스턴스 부분만 삭제한다.

**Q. 빌드 후 영상은 나오는데 색이 이상하다**
A. 정상 범위. OV5640 레지스터 설정 차이이며 3단계에서 AWB/AEC 설정을 손본다.

**Q. Hardware Manager에서 장치를 못 잡는다 (`error DR shift through all ones`)**
A. 케이블은 PC에 잡혔는데 보드 쪽 JTAG 체인에서 응답이 없는 상태. 소프트웨어 문제가 아니다.
1. 보드 전원 LED 확인 (어댑터 꽂고 스위치 ON)
2. Platform Cable 본체 LED가 **초록**인지 확인 (주황 = 보드에서 VREF 전압을 못 받음)
3. 14핀 리본이 올바른 헤더에 끝까지 꽂혔는지, 빨간 선이 1번 핀 쪽인지 확인
4. 포드와 리본 사이 커넥터도 뽑았다 다시 꽂기
5. Vivado Hardware Manager와 SDK가 동시에 케이블을 잡고 있으면 한쪽은 Close Target
6. **FPGA(`xc7z020`)는 보이는데 ARM(`arm_dap`)만 안 보이면 → J19 점퍼 접촉 불량.** 2단계 시작 전 체크 참고

---

## 2단계. Zynq PS가 포함된 새 프로젝트로 카메라 경로 이식

목적: 최종 설계는 PS(ARM)가 필요하므로, ch13의 VHDL 모듈들을 PS 블록 디자인 안으로 옮긴다.

### 2단계 시작 전 체크: ARM(PS)이 JTAG에서 보이는가

1단계는 PL(FPGA)만 쓰므로 ARM이 안 보여도 동작한다. 2단계부터는 SDK로 ARM에 접속해야 하므로 먼저 확인한다.

- Vivado Hardware Manager(Auto Connect) 또는 xsct `jtag targets`에서 **`arm_dap`과 `xc7z020` 둘 다** 보여야 한다.
- **`xc7z020`만 보이면 ARM 접근 불가.** SDK Debug 시 `no targets found with "name =~"APU*"..."` 에러가 난다.

> ## ⚠️ ARM(arm_dap)이 안 보일 때: 원인은 **J19 점퍼 접촉 불량**이었다
>
> **해결법: J19 점퍼를 같은 위치에 뽑았다가 꾹 눌러 다시 꽂고 → 보드 전원 어댑터 뽑고 30초 → 다시 켠다.**
>
> 다른 것부터 바꾸지 말고 이것부터 한다.

#### 증상

| 증상 | 화면 |
|---|---|
| JTAG 체인에 FPGA만 보임 | `jtag targets` 결과에 `xc7z020`만 있고 `arm_dap` 없음 |
| SDK Debug 실패 | `no targets found with "name =~"APU*" ..." available targets: 1 xc7z020` |
| ARM이 보이긴 하는데 접근이 막힘 | `APU (JTAG port open error. AP transaction timeout)` |
| 보드 전원을 껐다 켜도 그대로 | 위 상태가 계속 유지됨 |

- FPGA(PL) 쪽은 그동안 계속 정상이었다. 비트스트림 굽기, 카메라 영상 모두 문제없음.
- 2026-11-16에 처음 발생, 다음 날 아무것도 안 했는데 정상으로 돌아왔다가, 2026-11-23 SDK 작업 중 다시 발생.

#### 원인

Zynq는 **전원을 켜는 순간 MIO2 핀(= 보드의 J19 점퍼)** 값을 읽어서 JTAG 체인 모드를 정한다.

| J19 | 모드 | JTAG 커넥터에 보이는 것 |
|---|---|---|
| 0 (정상) | **Cascaded** | `arm_dap` + `xc7z020` (ARM과 FPGA 둘 다) |
| 1 또는 **접촉 불량** | **Independent** | **`xc7z020`만** (ARM 디버그 포트가 체인에서 빠짐) |

J19 점퍼 **위치는 맞았지만 접촉이 불안정**해서, 전원 켤 때마다 0으로 읽히기도 하고 1로 읽히기도 했다. 그래서 같은 설정인데도 어떤 날은 되고 어떤 날은 안 됐다. 보드 고장이 아니다.

- 근거: Xilinx 공식 답변 [AR 47599](https://www.xilinx.com/support/answers/47599.html) — Independent JTAG 모드에서는 PL TAP만 접근되고 PS(DAP)에는 접근할 수 없다.
- 확인: J19 재삽입 후 ARM 정상 복귀, 레지스터 직접 읽음 → `BOOT_MODE (0xF800025C) = 0x0` = **JTAG 부팅 모드 (정상)**, `OCM_CFG (0xF8000910) = 0x18` (정상).

#### 시도했지만 해결 안 된 것들 (전부 원인 아님)

| # | 시도 | 결과 | 비고 |
|---|---|---|---|
| 1 | 보드 전원 스위치 OFF/ON (여러 번) | ✗ | 간헐적으로 됐다 안 됐다 함 |
| 2 | 보드 전원 어댑터 뽑고 30초 후 재투입 | ✗ | |
| 3 | JTAG USB 케이블 뽑았다 다시 꽂기 | ✗ | |
| 4 | JTAG 서버(hw_server) 강제 종료 후 재시작 | ✗ | 11/16에는 우연히 이때 보인 적 있음 |
| 5 | JTAG 속도 10 MHz → 1 MHz → 250 kHz | ✗ | 속도 낮추면 오히려 FPGA 굽기가 `DONE PIN is not HIGH`로 실패 |
| 6 | 카메라 모듈 뺐다 꽂기 / 교체 | ✗ | |
| 7 | SD카드 빼기 / 다시 꽂기 | ✗ | 부팅 모드가 원래 JTAG이라 SD는 무관 |
| 8 | UART USB 케이블 빼기 | ✗ | |
| 9 | SDK, Vivado 완전 종료 후 스캔 | ✗ | 툴 충돌 아님 |
| 10 | J23, J27(부팅 모드) 점퍼 둘 다 반대로 | ✗ | **하면 안 됨.** 원래 JTAG 모드였다. 원래대로 되돌림 |
| 11 | J19를 반대 위치로 옮기기 (11/16) | ✗ | 반대 위치는 Independent 모드라 당연히 안 됨 |
| 12 | 비트스트림만 다시 굽기 | ✗ | 굽기 성공은 ARM 표시와 무관. 단, **굽기가 실패하면 ARM이 잠긴다** (아래 "두 번째 문제") |
| 13 | JTAG으로 시스템 리셋 (`rst -system`) | ✗ | ARM이 이미 안 보이면 명령 자체가 안 들어감 |
| ✅ | **J19를 같은 위치에 다시 꾹 꽂고 전원 재투입** | **해결** | 4회 연속 스캔 모두 ARM 정상 |

> 중간에 "카메라 단락으로 보드가 고장났다", "SD카드 부팅 모드다" 같은 추측이 있었지만 **모두 틀렸다.** 다음에 같은 증상이 나오면 위 표의 1~13을 반복하지 말고 바로 J19부터 확인한다.

#### 같이 알게 된 것: SDK 디버그 설정

- **Reset entire system은 체크 해제**한다. 켜두면 SDK가 `rst -system` 후 FPGA를 구울 때 `fpga configuration failed. DONE PIN is not HIGH`로 실패하고, 이후 JTAG 서버를 재시작해야 FPGA 굽기가 다시 된다.
- **Program FPGA도 체크 해제**하고, 비트스트림은 Vivado Hardware Manager(또는 xsct `fpga -f`)로 **먼저 따로 굽는다.**
- Run ps7_init, Run ps7_post_config는 **체크 유지**.
- 순서: 보드 전원 ON → JTAG에 `arm_dap` 보이는지 확인 → 비트스트림 굽기 → SDK Debug → Resume.

#### 두 번째 문제: FPGA 굽기 실패 → 직후 ARM 잠김 (`AP transaction timeout`)

J19와는 **별개의 문제**다. J19를 고친 뒤에도 아래 순서로 똑같이 재현됐다 (2026-11-23).

```
① 스캔: arm_dap, APU 모두 정상
② 이미 구워져 있는 FPGA에 비트스트림을 전원 재투입 없이 다시 굽기
   → fpga configuration failed. DONE PIN is not HIGH
③ JTAG 서버(hw_server) 재시작 후 다시 굽기 → 성공 (FPGA is configured)
④ ARM 접근 → APU (JTAG port open error. AP transaction timeout)  ← 잠김
```

같은 날 오전 SDK 1차 Debug(Reset entire system 켜짐)도 `rst -system` → FPGA 굽기 실패 → ARM 잠김으로 **같은 패턴**이었다.

| 관찰 | 정리 |
|---|---|
| FPGA 굽기가 **실패**하면 | 그 직후부터 ARM이 `AP transaction timeout`으로 잠긴다 |
| 굽기 실패는 언제 나나 | **이미 구워진 FPGA를 전원 재투입 없이 다시 구울 때**, `rst -system` 직후 구울 때, JTAG 속도를 낮췄을 때 |
| JTAG 서버 재시작 | FPGA 굽기는 다시 되지만 **잠긴 ARM은 안 풀린다** |
| 잠긴 ARM 푸는 법 | **보드 전원 재투입**만 가능 |

**규칙**
- **전원 한 번 켤 때 FPGA 굽기는 딱 한 번만.** 이미 `FPGA is configured` 상태면 다시 굽지 않는다.
- 비트스트림을 바꿔서 다시 구워야 하면 **보드 전원을 껐다 켠 뒤** 굽는다.
- 굽기가 한 번이라도 실패했으면, 다시 구워서 성공했더라도 ARM은 잠겨 있으니 **전원 재투입부터** 한다.
- 순서: 전원 ON → `arm_dap` 확인 → **FPGA 굽기 1회** → (다시 굽지 말고) SDK Debug / ARM 프로그램 실행.

#### 최종 결론 (2026-11-23): 첫 번째 보드는 교체, 새 보드에서 2단계 성공

- 첫 번째 보드는 J19 재삽입, **J19 점퍼 캡 교체**, 전원/JTAG/UART 케이블 **전부 동시에 분리 후 1분 대기**까지 해도 전원 켤 때마다 `arm_dap`이 체인에서 빠졌다. (J19 재삽입 직후 한 번만 정상)
- **다른 보드로 교체**하자 처음부터 `arm_dap`, APU 모두 정상. 같은 노트북, 같은 JTAG 케이블, 같은 비트스트림/ELF 사용.
- → 노트북, 케이블, 설계 파일은 정상이고 **첫 번째 보드 쪽 문제**로 확정.
- 같은 증상이 나오면: J19 재삽입 1회 시도 → 안 되면 **보드 교체**. 위 1~13번 시도를 반복하지 않는다.

#### Hello World가 터미널에 안 찍힐 때: UART를 직접 켜야 한다

SDK의 **Hello World 템플릿을 그대로 쓰면 JTAG로 올렸을 때 아무것도 안 찍힌다.** 템플릿은 부트로더가 UART를 켜줬다고 가정하는데, JTAG으로 바로 올리면 UART 송신(TX)이 꺼져 있어서 글자가 UART 내부 버퍼에만 쌓인다. 9/28 실습 main.c 맨 앞의 UART enable 코드가 필요하다.

```c
#include "xuartps_hw.h"
u32 cr = XUartPs_ReadReg(XPAR_PS7_UART_1_BASEADDR, XUARTPS_CR_OFFSET);
XUartPs_WriteReg(XPAR_PS7_UART_1_BASEADDR, XUARTPS_CR_OFFSET,
                 ((cr & ~XUARTPS_CR_EN_DIS_MASK) | XUARTPS_CR_TX_EN | XUARTPS_CR_RX_EN));
```

- 확인용 코드: `stage2_ps/sdk_src/helloworld.c` (UART 켜기 + `Hello World 0, 1, 2...` 무한 반복)
- 무한 반복이라 **실행 중에 터미널을 늦게 연결해도** 출력이 보인다. 템플릿처럼 한 번 찍고 끝나면 연결 타이밍을 놓치기 쉽다.
- 2026-11-23 새 보드 결과: COM23, 115200에서 50초 동안 `Hello World 0`~`78` 수신, 그동안 ARM 잠김 없음.

#### 빠른 확인 명령 (xsct)

```bat
C:\Xilinx\SDK\2019.1\bin\xsct.bat
```
```tcl
connect
jtag targets
targets
```
정상이면:
```
  1  Digilent JTAG-HS2 ...
     2  arm_dap (idcode 4ba00477 irlen 4)
     3  xc7z020 (idcode 23727093 irlen 6 fpga)
  1  APU
     2  ARM Cortex-A9 MPCore #0 (Running)
     3  ARM Cortex-A9 MPCore #1 (Running)
  4  xc7z020
```

### 2-A. 새 프로젝트 생성
1. Vivado 2019.1 → Create Project → 이름 `term_project`, 위치 `C:\workspace_SoC` (한글 경로 금지)
2. RTL Project, "Do not specify sources at this time" 체크, 파트 `xc7z020clg484-1`
3. 생성 후 Add Sources → Add or create design sources로 ch13의 VHDL 7개 추가 (Copy sources into project 체크)
   ```
   camera_i2c.vhd, camera_i2c_command.vhd, camera_i2c_rom.vhd,
   camera_to_RAM.vhd, RAM_to_TFTLCD.vhd, clk_generator.vhd, top.vhd
   ```
4. Add Sources로 `RAM_camera.xci`도 추가 (1-C에서 업그레이드된 것)
5. Add Sources → Add or create constraints로 ch13 `top.xdc` 추가

### 2-B. 블록 디자인 + PS
1. Create Block Design → 이름 `system`
2. Add IP → ZYNQ7 Processing System → Run Block Automation
3. PS 설정: UART1(MIO 48..49), DDR Enable 유지(PS 프로그램이 DDR에서 실행), M_AXI_GP0 체크 유지(나중에 AXI IP 연결용), FCLK_CLK0 100 MHz
4. 카메라 경로를 블록 디자인 안에 넣는 방법 두 가지 중 택 1
   - (쉬움) ch13 `top.vhd`를 RTL 모듈로 추가: Diagram 빈 곳 우클릭 → **Add Module** → `top` 선택. 포트들을 Make External.
   - (정석) 카메라 경로를 AXI IP로 패키징 (3단계에서 capture IP를 만들 때 함께 묶어도 됨)
5. **리셋 변경**: ch13은 resetn = PB0(Y18) 버튼이었다. 텀프에서는 PB0을 입력 버튼으로 써야 하므로 카메라 경로의 resetn을 PS의 `FCLK_RESET0_N` 또는 proc_sys_reset의 `peripheral_aresetn`에 연결한다. top.xdc에서 resetn 핀 줄은 삭제.
6. Validate Design (F6) → 저장 → Create HDL Wrapper → Generate Bitstream

### 2-C. SDK 확인
1. File → Export → Export Hardware (Include bitstream 체크)
2. File → Launch SDK → Application Project (Hello World 템플릿)
3. Debug Configuration: Reset entire system, **Program FPGA**, Run ps7_init 체크
4. 터미널에 Hello World가 찍히고 **동시에 TFT에 카메라 영상**이 나오면 2단계 완료

### 2단계 체크포인트
- PS가 FPGA를 프로그램한 뒤에도 카메라 영상이 유지되는가
- 카메라 I2C 설정이 PS 리셋 후에도 정상 전송되는가 (영상이 흑백/깨짐이면 resetn 연결 확인)

---

## 3단계. capture IP (128x128) + UART 전송 — ✅ 완료 (2026-11-23)

목적: ARM이 카메라 영상을 읽을 수 있게 하고, CNN 학습 데이터 수집 경로를 만든다.

**자세한 내용과 실행 방법은 [`stage3_capture/README.md`](stage3_capture/README.md).**

### 결과 요약
- 직접 설계한 AXI4-Lite IP `capture_v1_0` (Verilog, `user.org:user:capture:1.0`) @ `0x43C0_0000`
- 카메라 화면 가운데 256x256을 **2x2 평균 → 128x128 RGB888**로 BRAM에 저장, ARM이 AXI로 읽음
- ARM이 UART **460,800bps, 바이너리**로 전송 → 노트북 `tools/capture_to_png.py`가 PNG 저장 (장당 약 1.1초)
- 시뮬레이션 16,384픽셀 전부 일치, 구현 타이밍 충족, BRAM 72/140, 보드에서 실제 캡처 확인

### 처음 계획(32x32)에서 바뀐 점
| 항목 | 처음 계획 | 실제 |
|---|---|---|
| 해상도 | 32x32 (화면 전체를 15x8.5 블록 평균, 가로로 찌그러짐) | **128x128** (가운데 정사각형, 2x2 평균) |
| 전송 | 115,200bps hex 텍스트 | **460,800bps 바이너리** (921,600은 노트북 쪽에서 바이트 유실이 잦아 낮춤) |
| 픽셀 읽기 | ADDR/DATA 레지스터 | 픽셀 영역을 주소 공간에 직접 매핑 (`0x10000 + 4*i`) |

- 이유: 32x32는 사람이 봐도 물체를 알아보기 어려워 데이터 확인이 힘들다. CNN 입력은 여전히 32x32지만, 원본을 128x128로 남겨두면 입력 크기를 바꾸거나 데이터 증강할 때 다시 찍을 필요가 없다.
- 해상도를 480x272 원본까지 올리는 것도 가능하지만, 32x32로 줄이면 결과가 거의 같고 장당 시간(약 3초)과 BRAM(칩 거의 꽉 참)만 늘어서 128x128로 정했다.

### 3단계에서 겪은 것
- AXI 읽기에서 BRAM 출력 대기를 1클럭 덜 기다려 **픽셀이 한 칸씩 밀려 읽힘** → 시뮬레이션에서 발견, 2클럭 대기로 수정.
- UART를 460,800으로 바꾸므로 **터미널 프로그램을 115,200으로 열면 글자가 깨진다.** Python 스크립트 기본값이 460,800.
- 921,600bps에서는 연속 캡처 시 3~4장에 한 번 바이트가 빠졌다(노트북 USB-시리얼 칩 한계). 460,800으로 낮추고 PC 수신 버퍼 확대 + 깨진 장 자동 재촬영을 넣어 20장 중 1장 재시도 수준으로 안정화.

---

## 4단계. 데이터 수집 → 학습 → C 추론 포팅

### 4-A. 촬영 환경 고정
- 흰 트레이(A4 용지), 카메라를 위에서 내려다보게 고정, 스탠드 조명
- 발표장에서도 같은 세팅을 그대로 재현해야 하므로 거치대 사진/거리 기록

### 4-B. 데이터 수집
- 클래스(안): `scissors`(위험), `knife`(위험, 장난감/커터칼), `bottle`(안전), `phone`(안전), `empty`(없음)
- 클래스당 150~300장. 물건 위치/회전/약간의 조명 변화를 섞는다.
- 3-B의 `c` 명령으로 덤프 → 클래스 폴더별로 저장

### 4-B2. 팀원(CNN 담당)에게 전달할 조건
보드에는 PyTorch 같은 실행 환경이 없어서, 학습된 모델을 **보드용 C 코드로 옮겨야** 한다. 그러려면 학습 때 아래를 지켜야 한다.

1. **학습 데이터는 이 보드 카메라로 찍은 사진** (3단계 스크립트로 찍은 128x128 PNG). 인터넷/폰 사진만으로 학습하면 실제 정확도가 크게 떨어진다.
2. **입력 크기 32x32** (최대 48x48). 보드 메모리(OCM 약 256KB, DDR 꺼둠) 제약. → 2026-11-30 DDR3 1GB 켬(`stage4_cnn/ddr_check/`, 통합은 stage5), 더 큰 입력 가능. 128x128을 **4x4 평균으로 줄여서** 학습 (보드도 같은 방법으로 줄인다).
3. **단순한 층만**: Conv2d(3x3), ReLU, MaxPool, Linear. BatchNorm은 학습 후 Conv에 합쳐서 내보낸다. Dropout은 상관없음.
4. **작은 모델**: 가중치 수만 개 수준 (float 100KB 안쪽).
5. **전처리 공유**: 줄이는 방법, 0~1 스케일, mean/std 정규화 여부, RGB 순서.
6. **결과물**: PyTorch `state_dict`(.pt) + 테스트 사진 몇 장의 PyTorch 출력값(클래스별 점수). 보드 결과와 비교용.

우리 쪽 일: 가중치 → `cnn_weights.h` 변환 스크립트, ARM용 C 추론 코드, 노트북에서 C 결과 = PyTorch 결과 확인, 보드에서 캡처 → 32x32 → 추론.

### 4-C. 학습 (PC, PyTorch)
- 모델(안): 32x32x3 → conv3x3(8) → ReLU → maxpool → conv3x3(16) → ReLU → maxpool → FC(5) → softmax
- 데이터 증강: 평행이동, 좌우반전, 밝기 ±20%
- 검증 정확도 90% 이상 목표
- 가중치를 `cnn_weights.h`(const float 배열)로 내보내기

### 4-D. C 추론 코드
- `cnn.c`: conv/relu/maxpool/fc를 for문으로 직접 구현 (라이브러리 없음)
- 입력 정규화는 학습과 동일하게 (0~255 → 0~1 등)
- PC에서 같은 C 코드로 돌려 PyTorch 결과와 일치 확인 → SDK 프로젝트에 포함
- Cortex-A9에서 추론 시간 측정 (목표 50 ms 이하)

### 4단계 진행 상황 (2026-11-23) — 🔧 PC 학습 완료, 보드 검증 남음
- 폴더: [`stage4_cnn/`](stage4_cnn/) (`train.py`, 3클래스용 `sdk/cnn.c`·`cnn.h`, 결과 `out/`)
- 데이터셋 v1(phone, powerbank, scissors, wallet)을 팀원에게 전달 → 팀원 1차 모델: 4클래스, 테스트 52/67 = **77.6%** (지갑 5/9로 약함)
- 지갑은 사진이 부족해서 **이번 버전에서 제외 → 3클래스 (phone, power_bank, scissors)**. 다음에 더 찍어서 다시 넣기
- 개선 시도(증강, 클래스 가중치, Dropout, GAP 머리, 밝기 정규화, train+val 재학습)는 **오히려 나빠짐**: 81.0% / 66.7%. 휴대폰과 보조배터리를 서로 헷갈림 (색·밝기 단서가 지워진 것으로 추정)
- 최종: 증강 없이 200에폭, 검증 최고 시점 저장, 시드 3개 중 검증 최고 선택 → 테스트 **39/42 = 92.9%** (틀린 3장은 powerbank_0090~0092 연속 사진 한 장면), C 코드와 PyTorch 42장 전부 일치
- 주의: 시드에 따라 테스트 54.8% ~ 92.9%로 크게 흔들리고 최고 시점이 6에폭 → 데이터 부족. 사진을 더 다양하게 찍는 게 가장 큰 개선책
- 남은 일: 보드에서 테스트 벡터로 결과 일치 확인, 추론 시간 측정(목표 50 ms, -O2 빌드), 실시간 캡처 → 추론 연결

### 4단계 보드 검증 (2026-11-30) — ✅
- 폴더: [`stage4_cnn/board/`](stage4_cnn/board/). 3단계 비트스트림 그대로, ARM 프로그램만 새로 (`cnn_app.elf`, -O2)
- 테스트 사진 42장을 UART로 보내 보드에서 추론 → **PC(PyTorch)와 argmax 42/42 일치**, logits 최대 오차 1.5e-7
- 추론 시간: 32×32 줄이기 0.35 ms + CNN 9.6 ms = **약 10 ms** (목표 50 ms)
- 실시간: 카메라 캡처 → 판정이 한 줄씩 출력됨 (`cnn_board.py live`)
- 지갑 재촬영(101장) 후 4클래스 학습은 70.2% (보조배터리를 지갑으로 판정, 촬영 순서 분할 때문) → **팀원이 개선 담당, 우리는 3클래스로 진행**. 4클래스 결과는 저장소 밖 `C:\workspace_SoC\stage4_cnn_4class_20261130\`에 보관
- 캡처 도구 버그 수정: 사진을 지운 뒤 다시 찍으면 새 번호가 "파일 개수"부터 시작해서 기존 사진을 덮어쓸 수 있었음 → "가장 큰 번호 + 1"부터 저장

### 팀원 모델 개선 기록 (2026-11-30)
| 버전 | 폴더 | 입력 | 테스트 | 보드 vs PC | 보드 추론 시간 |
|---|---|---|---|---|---|
| 우리 3클래스 | `stage4_cnn/out` | 32×32 | 39/42 (92.9%) | 42/42 | 약 10 ms |
| 팀원 v2 (4클래스, conv 12/20/28) | `stage4_cnn/teammate_v2` | 32×32 | 50/57 (87.7%) | 57/57 | 약 15.9 ms |
| **팀원 v3 128_five_conv** (DDR 필요, 작업 메모리 514KB) | `stage4_cnn/teammate_v3_ddr/128_five_conv` | 128×128 | **58/80 (72.5%), 가위 18/20** | **80/80** | **약 381 ms** (추정 289 ms) |

- v3는 데이터를 **10장 묶음 단위**로 학습/검증/테스트에 나눔 (v2까지는 촬영 순서 앞뒤로 나눠서, 한 자세가 테스트에만 몰리는 문제가 있었음). 그래서 v2와 v3의 테스트 점수는 서로 다른 테스트 세트라 직접 비교 불가
- v3 비교(같은 80장): 32×32 50/80, 64×64 54/80, **128×128 5층 58/80**, 128×128 GAP 53/80
- 판정 주기: 캡처 49 ms + 추론 381 ms ≈ 0.43초 (초당 약 2.3번). 시연 기준 0.3초는 넘지만 2초 경보 기준에는 충분. 더 줄이려면 -O3/NEON, 반복문 정리
- 실시간 판정이 엉뚱할 때 먼저 볼 것: 카메라가 학습 때와 같은 장면(흰 종이, 같은 조명)을 보는지. 한 번은 카메라가 어두운 책상(평균 밝기 약 50)을 보고 있었음 (학습 사진은 150~190)
- 지갑 재촬영(2026-11-30, 101장, 지갑 여러 종류) 후 우리 4클래스 학습은 70.2% — 보조배터리 세로 사진이 테스트에만 몰려 지갑으로 판정 (촬영 순서 분할 문제). 이후 팀원이 10장 묶음 분할로 해결
- 새 데이터셋: `stage3_capture/captures_2/` (GitHub 제외). 폴더 이름 `phone`, `powerbank`, `scissors`, `wallet`, 클래스당 최소 60장(팀원 `train.py` 조건)

### DDR3 켜기 (2026-11-30) — ✅ [`stage4_cnn/ddr_check/`](stage4_cnn/ddr_check/) (검증용, 실제 설계는 stage5_scanner)
- 수업 실습과 1~4단계는 DDR이 꺼져 있었음(OCM 약 256KB). 더 큰 입력/모델을 위해 DDR3 1GB를 켬
- 설정값은 **강의 PDF `RPS_Zynq_Rev_2_5.pdf` 174쪽** 그대로: DDR3, MT41J256M16 RE-125, 32bit, Internal Vref, Training 3개 켬, DQS 지연 0.171/0.172/0.168/0.118, Board 지연 0.333/0.334/0.346/0.358
- DDR 테스트(1GB 전체 주소/반전 패턴, 데이터 버스): **오류 0, PASS**. 캐시 복사 약 262 MB/s
- CNN을 DDR에서 실행해도 PC와 57/57 일치, 15.9 ms
- DDR은 PS 쪽이라 `ps7_init`이 설정 → 3단계 비트스트림이 올라가 있어도 전원 재투입 없이 테스트 가능

### 4단계 Q&A
**Q. CNN 추론이 노트북에서 돌아가는 건가, 보드에서 돌아가는 건가?**
A. **보드 안(ARM Cortex-A9)에서 돌아간다.** 노트북은 학습(가중치 찾기)할 때만 쓴다. 학습된 모델은 숫자 배열 약 1만 개이고, 그게 C 헤더 파일로 ELF에 같이 들어가므로 시연 중에는 노트북이 없어도 된다.

**Q. 논문(MDPI, Zynq-7020 소형 CNN 날씨 인식)의 학습된 모델을 그대로 올릴 수 있나?**
A. 아니다. 그 모델은 날씨 클래스를 배운 것이고 FPGA 로직으로 합성된 형태라 재사용이 불가능하다. 같은 크기의 CNN을 우리 물건으로 직접 학습해서 올린다. 논문은 "이 정도 CNN이 7020에서 실시간으로 돈다"는 근거로 발표에 인용.

**Q. AI 없이 되나?**
A. 가능. 색 히스토그램 + k-NN(또는 작은 MLP)으로 후퇴 가능. capture IP와 덤프 경로는 그대로 쓰이므로 손해가 없다.

---

## 5단계. 물체 감지 인터럽트 + 출력 장치 통합

### 5-A. objdet IP (AXI4-Lite + 인터럽트)
- 프레임마다 "현재 프레임 vs 기준(빈 트레이) 프레임"의 밝기 차이 누적 (또는 32x32 다운샘플 결과의 차이 합)
- 누적값이 임계값(PS가 레지스터로 설정) 초과 → `intr` 출력 1클럭 → PS Fabric Interrupt(Core0_nIRQ)
- 레지스터: 0x00 차이 누적값(읽기), 0x04 임계값(쓰기), 0x08 인터럽트 상태/클리어, 0x0C 기준 프레임 갱신 요청
- PS 설정: Interrupt 실습(ch10/Interrupt 강의)과 동일하게 ZYNQ PS → Fabric Interrupts → Core0_nIRQ 체크, GIC에 `XScuGic_Connect`/`XScuGic_Enable`

### 5-A2. TFT 2D 박스 표시 (물체를 사각형으로 감싸기)
흰 트레이 + 고정 카메라 환경이라 **CNN 없이 FPGA만으로 물체 위치**를 찾을 수 있다.
1. **위치 계산 (PL)**: 빈 트레이 기준 화면 대비 색이 많이 다른 픽셀들의 x 최소/최대, y 최소/최대 → 박스 좌표. 5-A 물체 감지 로직을 확장.
2. **박스 그리기 (PL)**: `RAM_to_TFTLCD` 출력 직전에, 현재 TFT 좌표가 박스 테두리면 박스 색으로 덮어쓴다.
3. **색 지정 (PS)**: CNN 결과가 위험물이면 빨강, 안전하면 초록을 AXI 레지스터로 설정.
4. (선택) 박스 위에 클래스 이름 글자: 교육자료 `ch14_pl_ascii`의 문자 생성 ROM 활용.
- 3D 박스(깊이까지)는 카메라 한 대로는 불가능에 가까워 하지 않는다.

### 5-A 진행 상황 (2026-11-23) — 🔧 진행 중
- 폴더: `stage5_scanner/` (3단계 + objdet IP + TFT 박스 오버레이). 실행: `xsct run_scanner.tcl` (당시 쓰던 `tools\scanner_term.py`는 지금 보드 프로그램에 objdet 명령이 없어서 12/07 정리 때 삭제)
- objdet IP 시뮬레이션: 80x80 사각형에 대해 박스 x 96~183, y 56~143 정확히 일치, 빌드/타이밍 OK, BRAM 73.5/140
- **보드 결과: 박스는 그려지지만 가위가 아니라 화면 전체 테두리에 쳐짐** (거의 모든 블록이 "바뀜"으로 판정)
- 다음 주 확인할 원인 후보 (순서대로)
  1. **카메라 자동 노출(AEC)/자동 화이트밸런스(AWB)**: 물건을 올리면 카메라가 화면 전체 밝기/색을 바꿔서 배경 전체가 기준과 달라짐 → `camera_i2c_rom.vhd`에서 AEC/AWB 끄기 (OV5640 0x3503, 0x3406 레지스터)
  2. **임계값(60)이 노이즈보다 낮음**: 터미널 `s`로 blocks 수 확인, `+`로 올려보기 (물건 없을 때 blocks가 0이어야 정상)
  3. 학습 시점에 손/물건이 화면에 있었음 → 비운 상태에서 `b`
  4. 화면 가장자리 블록 노이즈 → 가장자리 1~2블록 무시
  5. 판정 기준 개선: 밝기만 비교, 또는 배경을 천천히 따라가는(running average) 방식

### 5-A 측정 (2026-11-30) — 이때 추측(화이트밸런스)은 틀렸음, 실제 원인은 아래 5-A 완료 1번
보드가 돌고 있는 상태에서 JTAG로 objdet 레지스터를 직접 읽고 썼다 (TFT 박스 표시는 끈 채로).
- **가만히 있는 장면을 학습한 직후 바뀐 블록 0개** (임계값 60/100/150/250/400 모두 0). → 블록 평균 계산·프레임 위치 맞추기는 정상, IP 버그 아님. 처리 속도 약 32 프레임/초
- 빈 화면 학습 → 가위 올림 → 치움 (30초 기록):
  - 물건이 있는 동안 바뀐 블록 **300~800개** (가위가 실제로 덮는 건 30~80블록), 박스 거의 화면 전체
  - 물건을 치우면 **바로 0~5개**로 복귀 → 배경이 서서히 변하는 문제가 아님
  - 화면 귀퉁이의 전체 밝기는 물건 유무와 관계없이 200~245로 비슷 → 자동 노출(AEC)은 주원인이 아님
- 남은 가장 유력한 원인: **자동 화이트밸런스(AWB)**. 밝기 합은 그대로인데 R/B 비율만 바뀌면 |dR|+|dG|+|dB|가 임계값을 넘는다.
- 다음: 귀퉁이를 R/G/B 따로 기록해서 확인 → 맞으면 OV5640 AWB 끄기(0x3406)

### 5-A 완료 (2026-12-07) — ✅ 휴대폰·가위·지갑 모두 TFT 박스가 물건에 맞게 쳐짐
지금 방식 한 줄 요약: **FPGA가 8x8 블록마다 "배경보다 어두워졌나(진함)"와 "무늬가 생겼나(옅음)"를 지도로 만들고, ARM이 진한 블록에서 시작해 붙어 있는 무늬 블록까지 넓힌 가장 큰 덩어리 하나를 박스로 그린다.** 박스 색은 CNN 결과로 정한다(가위 빨강, 나머지 초록).

#### 문제 → 원인 → 해결 순서
| # | 보드에서 본 문제 | 원인 | 해결 |
|---|---|---|---|
| 1 | 박스가 화면 전체 테두리에 쳐짐 (11/23~11/30, 바뀐 블록 300~800개) | 화이트밸런스가 아니라 **카메라를 손으로 들고 있었음** → 화면 전체가 조금씩 움직여 모든 블록이 "바뀜" | 카메라 고정. 빈 트레이 바뀐 블록 0개 |
| 2 | 기준값 하나로 안 됨 | 그림자 차이 최대 167, 은색 가위 날은 그보다 옅음. 200이면 날을 놓치고 120이면 그림자 때문에 박스가 커졌다 작아졌다 반복 | **v2**: 진한 블록(200)과 옅은 블록을 따로 표시한 블록 지도를 ARM이 읽어, 진한 블록에 붙은 옅은 블록까지만 박스에 포함 |
| 3 | 옅은 블록 기준(밝기)이 그림자까지 포함 | 물건에 붙은 그림자도 "약간 어두워짐"이라 구분 불가 | **v3**: 옅음 = **무늬(초록 분산)가 배경보다 늘어난 블록**. 부드러운 그림자는 무늬가 없어서 무시, 얇은 가위 날은 테두리 무늬로 잡힘 |
| 4 | 휴대폰·가위 박스가 화면 대부분을 덮음 ([사진 1](stage5_scanner/docs/box/1_v3_phone_paper_red.png), [사진 2](stage5_scanner/docs/box/2_v3_scissors_paper_red.png)) | 진한 블록이 물건이 아니라 **주변 흰 종이에 큰 덩어리로** 깔림. 배경 학습 때 종이에 그늘이 있었고 지금은 **더 밝아져서** 차이가 200을 넘음 | **v4 (FPGA)**: 차이 = (배경 R+G+B) − (지금 R+G+B), **밝아지면 0**. 흰 트레이 위 물건은 항상 종이보다 어둡다. **ARM**: 덩어리를 전부 합치지 않고 진한 블록이 가장 많은 덩어리 하나만 박스 |
| 5 | v4에서 가위 박스가 아예 안 쳐짐 ([사진 3](stage5_scanner/docs/box/3_v4_scissors_no_strong.png): 무늬는 다 잡혔는데 진한 블록 0) | 기억된 배경이 지금보다 어두워서 손잡이가 "충분히 어두워진" 걸로 안 보임 (지금 종이 기준으로 재면 손잡이 최대 313, 200 넘는 블록 14개). 자동 재학습은 "바뀐 블록이 있을 때만" 해서, 밝아진 종이(0으로 셈)로는 재학습이 안 일어남 | **ARM**: CNN이 `empty`를 3번 연속(약 1.3초) 판정할 때마다 **조건 없이 배경 재학습** → 물건을 올리기 직전 밝기가 항상 기준 |
| 6 | 잘 되다가 가위만 가끔 박스가 다시 안 쳐짐 (진한 블록 0, 지금 종이 기준으론 200 넘게 어두운 블록 17개) | 가위를 올리려 **손을 뻗는 순간**(손 그림자, 노출 변화)에도 CNN은 아직 `empty` → 그 어두운 순간이 배경으로 학습됨. 물건이 올라간 뒤엔 재학습이 없어 계속 박스 없음 (추정) | **ARM**: ① `empty` 3장의 평균 R+G+B 차이가 9 이하일 때만 재학습, 아니면 `BG skip (scene moving ...)` ② 안전장치: 판정이 물건인데 진한 덩어리가 없으면 **무늬 덩어리(25블록 이상) 중 가장 큰 것**으로 박스 (PRED `box 2`) |

결과: [휴대폰](stage5_scanner/docs/box/4_final_phone.png), [가위](stage5_scanner/docs/box/5_final_scissors.png). 가위는 손잡이(진함)에서 날 끝(무늬)까지 감싼다. 지갑은 v3부터 잘 됐음.
6번까지 넣은 뒤 보드에서 휴대폰·가위·지갑을 여러 번 올렸다 치워도 박스가 잘 쳐짐 (2026-12-07 확인).

**판정 다수결 (같은 날 추가)**: 최근 3번 판정 중 2번 이상 나온 클래스를 Text LCD·박스 색·PRED 줄(→ 노트북 경보)에 쓴다. 과반이 없으면 이전 결과 유지 → 손이 지나가거나 반사로 한 번 튀는 판정은 무시. 새 물건은 판정 2번(약 0.9초) 뒤 표시. PRED 줄 끝 `raw` = 그 프레임 혼자 판정. 배경 재학습은 다수결 전(raw) `empty` 기준.

사진 보는 법(`stage5_scanner/test/box_view.py`가 그림): 빨강 = 진한 블록, 노랑 = 무늬 블록, 초록 사각형 = ARM이 계산한 박스, 위 글자 = 블록 수와 설정값.

#### 지금 설정 (`stage5_scanner/sdk_src/main.c`)
| 값 | 기본 | 뜻 | UART 키 |
|---|---|---|---|
| THRESH | 200 | 진함: 배경보다 R+G+B가 이만큼 이상 어두워짐 | |
| TEX | 100 | 옅음: 블록 무늬(분산/16)가 배경보다 이만큼 이상 늘어남 | `[` `]` (±20) |
| GROW | 12 | 진한 블록에서 무늬 블록을 따라 넓히는 최대 거리(블록) | `,` `.` (±2) |
| MIN_STRONG | 4 | 박스가 되려면 덩어리 안 진한 블록 최소 개수 | |
| EMPTY_RELEARN_N | 3 | `empty` 연속 판정 횟수 → 배경 재학습 | `b` = 지금 바로 재학습 |
| STABLE_TOL | 9 | 재학습할 `empty` 3장의 평균 R+G+B 차이 허용치 (넘으면 건너뜀) | |
| WEAK_MIN_BLOCKS | 25 | 무늬 안전장치 박스의 최소 블록 수 | |
| VOTE_N / VOTE_NEED | 3 / 2 | 판정 다수결 | |
| BOX_MARGIN | 4 | 박스를 물건보다 사방으로 넓히는 픽셀 | |

`m` 키 = 블록 지도 출력 (box_view.py가 사용).

#### 주의할 점과 남은 약점
- **프로그램 시작 순간 트레이가 비어 있어야** 한다(시작할 때 배경을 학습). 손·몸 그림자도 없게. 이후에는 빈 트레이일 때 자동으로 다시 학습.
- 카메라는 반드시 고정. 들고 있으면 화면 전체가 "바뀜"이 된다.
- 가위는 진한 블록이 10~26개 정도로 많지 않다(최소 4개 필요). 진한 덩어리를 놓쳐도 무늬 안전장치(`box 2`)가 박스를 그리지만, 무늬만으로 그린 박스는 조금 덜 정확할 수 있다.
- 휴대폰 아래쪽 가장자리가 박스 밖으로 조금 나오는 프레임이 가끔 있음 (큰 문제 아님).

#### 디버깅에 쓴 방법
1. `stage5_scanner/test/od_test.tcl`: JTAG로 objdet 레지스터를 0.5초마다 읽어 바뀐 블록 수 기록 (카메라를 들고 있던 문제, 그림자 차이 167을 여기서 찾음)
2. `stage5_scanner/test/box_view.py --port COM23 --name phone`: 보드에서 사진(`c`)과 블록 지도(`m`)를 받아 겹쳐 그려 `test/views/`에 저장 (4번·5번 원인을 여기서 찾음)
3. 시뮬레이션 `stage5_scanner/sim/tb_objdet.v`: 물건·얇은 선·부드러운 그림자·**그림자 낀 채로 학습 후 그림자 제거** 경우를 넣어 v4 확인 (밝아진 자리 0블록, 물건 박스 x 96~183 / y 56~143 정확)

| 버전 | ID | 바뀐 점 | 타이밍 여유 (cam_pclk / clk_fpga_0) |
|---|---|---|---|
| v1 | 0x0BDE0001 | 블록 평균 R,G,B 차이 절댓값 합 > 기준 → 하드웨어 박스 | |
| v2 | 0x0BDE0002 | 블록 지도(진함/옅음) 0x400~, ARM 박스(OVR_X/Y) | 4.164 / 2.580 ns |
| v3 | 0x0BDE0003 | 블록 무늬(초록 분산) 저장·비교, TEX 레지스터 | 1.938 / 3.186 ns |
| v4 | 0x0BDE0004 | 어두워진 것만 진함 | 1.533 / 2.756 ns |
| v5 | 0x0BDE0005 | 이름표 글자 레지스터 0x38~0x44 → `box_label` (TFT 꾸미기) | 1.600 / 2.071 ns |

### 5-A3. TFT 박스 꾸미기 (2026-12-07) — ✅ 이름표 + 부드러운 움직임
직사각형 테두리만 있던 박스에 **클래스 이름표**를 붙이고, 판정마다 툭툭 튀던 박스가 **미끄러지듯** 따라가게 했다.

| 항목 | 방법 | 어디서 |
|---|---|---|
| 이름표 | 박스 위에 박스 색 띠 + `SCISSORS DANGER` / `PHONE SAFE` / `WALLET SAFE` (등급은 Text LCD와 같은 기준). 빨강 띠는 흰 글자, 초록 띠는 검은 글자 (밝은 초록 위 흰 글자는 안 보여서) | ARM이 objdet **v5** LABEL 레지스터(0x38~0x44, 16글자)에 씀 → 박스와 같이 `box_label[127:0]`로 TFT 로직까지 |
| 글자 모양 | 강의자료 **ch14_pl_ascii의 8x8 글자 ROM**에서 20h~5Fh(대문자·숫자·기호)만 뽑아 [`src/label_font_pkg.vhd`](stage5_scanner/src/label_font_pkg.vhd)로 만듦, 2배(글자당 16x16) | `RAM_to_TFTLCD.vhd` |
| 부드러운 움직임 | TFT가 화면을 그릴 때마다(약 60번/초) 표시 박스를 새 박스 쪽으로 **남은 거리의 1/4씩**(최소 1픽셀) 이동. 박스가 없다가 나타날 때는 바로 그 자리 | `RAM_to_TFTLCD.vhd` |
| 여백·두께 | 물건보다 사방 4픽셀 넓게, 테두리 3픽셀 | ARM (`BOX_MARGIN`) / TFT 로직 |

**TFT 패널은 화면을 180도 돌려서 보여준다.** 래스터 (0,0)이 유리의 오른쪽 아래다. 박스는 카메라 영상과 같은 좌표라 원래 물건 위에 맞게 나왔지만, 처음 넣은 이름표는 박스 아래에 거꾸로 나왔다 → 위아래를 뒤집었더니 이번엔 좌우가 거울처럼 나옴 → 둘 다 뒤집어서 해결.
- 패널에서 "박스 위" = 래스터 y1 다음 줄들, 글자 줄 순서 반전
- 패널에서 "박스 왼쪽 끝" = 래스터 x1, 띠는 래스터 x=0 쪽으로 자람, 글자 순서와 모양 좌우 반전
- 박스가 화면 위 끝이면 띠를 박스 안쪽에, 오른쪽 끝이면 화면 안으로 밀어 넣음

시뮬레이션: [`sim/tb_tft_label.vhd`](stage5_scanner/sim/tb_tft_label.vhd)가 TFT 한 화면을 통째로 파일로 쓰고 [`sim/render_tft.py`](stage5_scanner/sim/render_tft.py)가 **패널에서 보이는 방향(180도)** 으로 PNG를 그린다. 빨강/초록 이름표, 모서리 위치, 박스가 x 100 → 200으로 바뀔 때 125 → 143 → 157 → … → 197로 미끄러지는 것을 빌드 전에 확인했다.
```
xvhdl -2008 ../src/label_font_pkg.vhd ../src/RAM_to_TFTLCD.vhd tb_tft_label.vhd
xelab tb_tft_label -s tbtft & xsim tbtft -R
py -3 render_tft.py . png
```
- 문구는 ARM(`od_set_label`)만 고치면 바뀐다(FPGA 다시 빌드 불필요). 미끄러지는 속도·글자 크기는 FPGA 수정
- 빌드 중 겪은 것: `package_ip.tcl`이 `Failed to load feature 'ipservices'`로 IP를 못 묶은 채 넘어가서 블록 디자인이 새 포트(`box_label`)를 못 찾고 빌드 실패 → `package_ip.tcl`만 다시 실행하니 정상 (일시적인 Vivado 오류, 이전에도 한 번 있었음)

### 5-B. textlcd IP (기존 ip_repo 재사용)
- 1행: 클래스와 신뢰도 `SCISSORS   94%`
- 2행: `!! DANGER !!` / `SAFE` / `Ready` / `UNKNOWN`

### 5-B 완료 (2026-11-30) — ✅ CNN 결과를 Text LCD에 표시
- `stage5_scanner`를 통합 설계로 확장: **DDR3 1GB**(강의 PDF p.174 값) + **textlcd IP**(10/19 실습 IP, `0x43C3_0000`)
- 핀은 10/19 실습과 동일: RS F19, RW H20, EN G19, DATA A22·D22·C22·E21·D21·B21·B22·H19, LCD 리셋 = PUSH_G0(Y18, 누르면 초기화), lcdclk = 25MHz(M19)
- ARM 프로그램이 노트북 없이 혼자 반복: 캡처 → CNN → LCD. UART에는 `PRED ...` 줄도 계속 출력
  ```
  SCISSORS  DANGER        (1줄: 클래스 + 등급. 가위 DANGER, 보조배터리 CHECK, 휴대폰·지갑 SAFE)
  SCORE 4.12 16MS         (2줄: 가장 큰 logit + 추론 시간)
  ```
- UART 키: `a` 자동 켜기/끄기, `l` 자동 켜기, `p` 1회 판정, `c` 사진 전송, `t` 테스트 벡터, `i` 상태
- 빌드할 때 모델 선택: `xsct build_sw.tcl [모델 폴더]` (기본 = `stage4_cnn/teammate_v2`, 지금 올린 것 = `teammate_v3_ddr/128_five_conv`)
- 트러블슈팅
  - 블록 디자인에서 `IP definition not found for VLNV: user.org:user:textlcd:1.0` → 수업 때 만든 IP는 vendor가 **`xilinx.com`** (`xilinx.com:user:textlcd:1.0`). `component.xml`의 vendor를 확인할 것
  - 128×128 모델을 처음 올렸을 때 1~2초 만에 멈춤(ARM이 예외 벡터 0x10000c에서 반복, IFSR=5). 그 전에 JTAG로 objdet/capture 레지스터를 계속 건드리던 상태였음. **전원 재투입 후 같은 파일은 정상**(10초 23회 판정, MMU 테이블 정상). 다시 생기면 그 즉시 abt 레지스터/IFSR/MMU 테이블을 읽을 것
  - 디버깅할 때 건 **하드웨어 중단점은 `rst -processor`나 hw_server 재시작으로 안 지워짐** → 전원 재투입 필요. 디버거로 중단점 걸 때는 같은 세션에서 `bpremove -all` 하고 끝낼 것
  - 보드가 자동 판정 중일 때 `t`(테스트 벡터 49,152바이트 수신)를 보내면 판정 도중이라 UART 수신 FIFO(64바이트)가 넘친다 → 먼저 `a`로 자동을 끄고 테스트

### 5단계 캡처 줄무늬 → 카메라 클럭 타이밍 제약 (2026-11-30) — ✅
- 증상: 5단계 비트스트림으로 찍은 128×128 사진 오른쪽 열 112~127(카메라 x 336~367)에 자홍/빨강/초록 가로 줄무늬, 가운데에 점. **3단계로 찍은 사진은 0/381장, 5단계는 75/100장**
- 처음엔 카메라 선이 빠진 줄 알았지만(실제로 몇 가닥 빠져 있었음), 선을 다시 꽂아도 같은 위치에 계속 생김 → 위치가 고정된 건 회로 문제
- 원인: XDC에 **camera_PCLK와 보드 25 MHz 클럭의 create_clock이 없어서** 카메라 쪽 플립플롭 9,727개가 타이밍 검사 밖이었음 ("All user specified timing constraints are met"는 ARM 100 MHz만 본 결과). 설계가 커진 5단계에서 배치가 바뀌며 깨짐
- 해결: `top.xdc`에 `create_clock` (PCLK 50 MHz로 여유 있게, 보드 25 MHz) + 클럭 그룹 비동기 → cam_pclk 경로 25,743개 검사, 여유 3.04 ns 통과. 보드에서 20장 캡처 **줄무늬 0장**
- 이 문제는 실시간 CNN 입력에도 똑같이 들어가고 있었음 (그동안 실시간 판정이 흔들린 원인 중 하나였을 수 있음)
- 새 데이터셋을 찍을 때는 `py -3 -c "..."`로 `a`를 보내 자동 판정을 끄면 한 장당 약 1.1초로 빨라짐

### 새 데이터셋으로 학습 (2026-11-30) — `stage4_cnn/train_128/`
- `stage3_capture/captures_2` (GitHub 제외): phone 71, scissors 83, wallet 111 (손 나온 사진·이상한 사진 지움). 보조배터리 없음
- 팀원 v3 방식 그대로(128×128 5층, 10장 묶음 분할) + `--cap 100` → 테스트 **49/51**, 검증 60/60. 보드 vs PC 51/51 일치, 381 ms
- 실행: `py -3 stage4_cnn\train_128\train_128.py --cap 100` → `out/128_five_conv/sdk/`가 보드용 C 파일, `stage5_scanner/build_sw.tcl` 기본 모델

### 최종 CNN을 만든 과정 (2026-11-30 ~ 12-01) — 모델 구조는 그대로, 데이터와 학습 방법만 바꿈
모델은 팀원 v3의 128×128 5층 CNN(conv 12/20/28/32/32 + FC) 그대로. 바꾼 것은 데이터와 학습 방법이다.

| 순서 | 문제 (실시간에서 본 증상) | 원인 (확인 방법) | 해결 |
|---|---|---|---|
| 1 | 5단계로 찍은 사진 오른쪽에 줄무늬 | 카메라 클럭 타이밍 제약 없음 (3단계 사진 0/381, 5단계 75/100) | `top.xdc`에 `create_clock` → 줄무늬 0, 사진 다시 촬영 |
| 2 | 빈 종이·물건 옮기는 중에 `SCISSORS` | 휴대폰을 지운 빈 종이를 모델이 가위로 판정 (가위 사진 대부분이 흰 종이) | **`empty` 클래스** 94장 추가 → LCD `READY - NO ITEM` |
| 3 | 실시간 검은 휴대폰을 `WALLET` | 그 휴대폰 사진이 학습에 **10장**뿐 (10장 묶음 분할로 나머지가 검증/테스트로 빠짐). 가장 닮은 학습 사진 9장이 전부 검은 카드지갑 | 검은 휴대폰 **43장 추가** 촬영 |
| 4 | 클래스마다 촬영 시간대 밝기가 다름 (휴대폰 147, 지갑 158, 가위 172, 실시간 169) | 모델이 밝기를 단서로 쓸 수 있음 | **`--bright 0.3`** 밝기·대비 증강 |
| 5 | 찍지 않은 자세(세로 휴대폰 등)를 틀림 | 같은 자세를 연달아 찍어서 그 묶음이 테스트에만 들어감 | **`--geo`** 90도 회전·뒤집기·±12px 이동 증강 (위에서 내려다보는 구도라 돌려도 같은 물건) |
| 6 | 흰 휴대폰을 가위/빈 종이로 혼동 | 흰 종이 위 흰 휴대폰은 윤곽이 거의 안 보임 | 시연은 검은 휴대폰만 → 흰 휴대폰 24장 제외 (`captures_2_excluded/`) |

- 비교는 **5폴드 교차 검증**(`--cv 5`, 10장 묶음을 돌아가며 테스트, 사진 전부가 한 번씩 테스트됨)으로 했다. 테스트 묶음 하나로 비교하면 어떤 자세가 걸리느냐에 따라 점수가 크게 흔들렸다 (70/71 ↔ 72/80).

| 방법 | 5폴드 평균 | 휴대폰 | 가위 | 실시간 휴대폰 |
|---|---|---|---|---|
| 밝기 증강만 | 81.5% | 72/112 | 59/83 | 20/20 |
| + 회전·뒤집기·이동 | 89.0% | 77/112 | 82/83 | 16/20 |
| + 흰 휴대폰 제외 | **95.5%** | 80/88 | 79/83 | **20/20** |

- **최종 모델 (`--final`)**: 위 방법으로 사진 376장 전부(검증/테스트 없이) 40에폭 학습 → `stage4_cnn/train_128/final/` (학습 사진 371/376, 실시간 휴대폰 4/4). `MODEL_INFO.txt`에 클래스·사진 수·학습 방식 기록
- `stage5_scanner/build_sw.tcl`의 기본 모델이 `train_128/final`이고, 없으면 빌드가 멈춘다 (예전 모델이 실수로 올라가는 것 방지). 빌드할 때 `MODEL_INFO` 출력, `bitstream/MODEL_INFO.txt`에 기록
- 남은 약점: 검은 휴대폰 ↔ 검은 지갑 (둘 다 SAFE라 경보에는 영향 없음), 빈 화면에서 가위 점수가 가끔 2~3점까지 오름
- **보드 확인 (2026-12-07)**: 최종 모델 빌드 → 보드 vs PC **38/38 일치**, 추론 381 ms, 줄무늬 0/10, 실시간으로 빈 종이/휴대폰/지갑/가위 판정과 LCD 표시, 가위 경보음 정상

### 경보음 (2026-11-30) — ✅ 노트북 스피커로
- **보드에는 부저가 없다** (보드 매뉴얼 사양 목록: LED 8, 7-Segment, Text LCD, TFT, 오디오 단자, GPIO 14핀). 그래서 노트북 스피커로 울림
- `py -3 stage4_cnn\board\tools\cnn_board.py --port COM23 live --alarm`
  - 판정이 흔들리므로(휴대폰 → 보조배터리 → 가위) **가위가 2초 동안 끊기지 않고 판정될 때만** 울림. 다른 클래스가 한 번 끼면 처음부터 다시 셈
  - 한 번 감지에 한 번 울림, 가위를 치우고 1초 지나면 다시 대기. 옵션 `--hold 2.0 --rearm 1.0 --danger scissors`
  - 경보음: BigSoundBank Detector #3/#2 (CC0, 무료, 출처 표기 의무 없음) → `stage4_cnn/board/tools/sounds/alarm.wav`, `alarm_short.wav`
- 시연할 때 노트북이 보드에 USB로 연결돼 있어야 소리가 난다

### 5-C. alert IP (LED 8개 + 부저)
- 레지스터: 0x00 LED 패턴, 0x04 부저 on/off + 분주값(톤)
- 부저는 14핀 GPIO 커넥터의 GPIO4(E15) 이상 사용 (GPIO0~3은 카메라 I2C와 공유되므로 금지)

### 5-D. pushbutton IP (Interrupt 실습 재사용)
- PB0: 수동 촬영(objdet 백업), PB1: 기준 프레임 갱신, PB2: 경보 해제, PB3: 모드 전환

### 5-E. ISR 흐름
```
objdet 인터럽트
 → capture IP에서 32x32 읽기
 → CNN 추론
 → 신뢰도 < 임계값이면 UNKNOWN
 → Text LCD 표시
 → 위험 클래스면 alert IP: LED 점멸 + 부저
 → UART 로그 (시각, 클래스, 신뢰도)
 → objdet 인터럽트 클리어
```

### 5단계 완료 기준
- 물건을 올리면 1초 안에 Text LCD에 결과가 뜨고 위험물이면 경보
- 물건을 치우면 `Ready`로 복귀

---

## 6단계. 환경 고정, 재학습, 리허설, 발표 자료

1. 최종 촬영 환경(거치대, 조명, 트레이)에서 데이터 재수집 → 재학습
2. 연속 20회 시연 중 18회 이상 정답 확인
3. 발표 자료
   - 블록 다이어그램(PS/PL 분담), AXI IP 레지스터 맵
   - 데이터셋 예시 이미지, 학습 곡선, 검증 정확도, 혼동 행렬
   - 추론 시간 측정값, 시연 영상
   - 참고문헌: Digilent Pcam 5C 데모, WashU Zynq-7020 OV5640 보고서, MDPI Electronics 14(9):1740

---

## 부록 A. 보드 핀 메모 (RPS-Z7020-TK)

| 항목 | 핀 |
|---|---|
| 25 MHz clk | M19 |
| PB0 / PB1 / PB2 / PB3 | Y18 / AA18 / Y19 / AA19 (active low) |
| DIP SW1-1 (카메라 선택) | Y20 |
| LED[7:0] | T16, T17, R19, T19, R18, T18, P16, R16 |
| Text LCD rs/rw/en | F19 / H20 / G19 |
| Text LCD data[7:0] | A22, D22, C22, E21, D21, B21, B22, H19 |
| 카메라 (CAMERA1) | PCLK W16, HSYNC W17, VSYNC W18, MCLK Y16, SCL F16, SDA E16, RESETn V4, PWDN V5, DATA[7:0] = AB16, AA16, AB17, AA17, V17, U17, U16, U15 |
| TFT-LCD | TCLK L17, Hsync N17, Vsync M17, DE U22, Tpower W22, D[15:0] = T22, U21, T21, K20, K19, L22, L21, K21, J20, J22, J21, K18, J18, M16, M15, N18 |
| 14핀 GPIO (부저) | GPIO4 E15, GPIO5 D15, GPIO6 P20, GPIO7 P21 |
| RTC (선택) | PS MIO50/51, I2C 주소 0x51 |

## 부록 B. 재사용 자료 위치
- `관련 자료\Education\1_End\ch13_pl_cis` : 카메라 → RAM → TFT (VHDL), top.xdc
- `C:\workspace_SoC\ip_repo\textlcd_1.0` : Text LCD AXI IP
- `관련 자료\Interrupt (SoC Programming).pdf`, `Education\1_End\ch10_ps_interrupt` : 버튼 IP, GIC 코드
- `관련 자료\TFT-LCD_Code (SoC Programming)` : TFT-LCD AXI IP 버전 (오버레이 확장 시)
- `관련 자료\Education\0_Start\ch14_pl_ascii` : 문자 생성 ROM (TFT 글자 오버레이 시)

## 부록 C. 외부 참고
- Digilent Zybo Z7 Pcam 5C Demo: https://digilent.com/reference/programmable-logic/zybo-z7/demos/pcam-5c (OV5640.h 레지스터 테이블만 참고, 영상 경로는 MIPI라 다름)
- WashU Zynq-7020 + OV5640 실시간 색 처리: https://ese.washu.edu/documents/report-sp26-fpga-real-time-vision-processing.pdf
- MDPI Electronics 14(9):1740 (Zynq-7020 소형 CNN): https://mdpi.com/2079-9292/14/9/1740
- tcp_cam (XC7Z020 + OV5640): https://github.com/xinzwang/tcp_cam
