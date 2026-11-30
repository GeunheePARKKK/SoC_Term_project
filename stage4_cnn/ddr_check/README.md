# stage4_cnn/ddr_check: DDR3 1GB 켜기 (검증용)

3단계(capture)와 PL 로직은 같고, Zynq PS의 **DDR3 1GB를 켠** 버전이다.
수업 실습 프로젝트(9/28, 10/19, 11/2)와 1~4단계는 모두 DDR이 꺼져 있었다(OCM 약 256KB만 사용).
DDR을 켜면 더 큰 입력(예: 64×64)이나 더 큰 CNN을 올릴 수 있다.

## DDR 설정 (출처: 강의 PDF `RPS_Zynq_Rev_2_5.pdf` 174쪽)

| 항목 | 값 |
|---|---|
| Memory Type | DDR3 |
| Memory Part | MT41J256M16 RE-125 (512MB × 2 = 1GB) |
| Bus Width | 32 Bit |
| 속도 | 533.333 MHz |
| Internal Vref | 켬 |
| DRAM Training | Write leveling, Read gate, Read data eye 모두 켬 |
| DQS to Clock Delay (ns) | 0.171 / 0.172 / 0.168 / 0.118 |
| Board Delay (ns) | 0.333 / 0.334 / 0.346 / 0.358 |

`create_project.tcl`이 Vivado가 실제로 적용한 값을 `DDRCFG ...` 줄로 출력한다. 17개 모두 위 표와 일치함을 확인했다.

## 빌드와 실행

```bat
cd C:\workspace_SoC\SoC_Term_project\stage4_cnn\ddr_check
C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source package_ip.tcl
C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source create_project.tcl
C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source build.tcl
C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl ../teammate_v2   & rem 인자 없으면 우리 3클래스 모델
C:\Xilinx\SDK\2019.1\bin\xsct.bat run_app.tcl ddr_test    & rem DDR 테스트 (UART 460800으로 결과)
C:\Xilinx\SDK\2019.1\bin\xsct.bat run_app.tcl cnn_ddr     & rem DDR에서 CNN 실행
```

| 프로그램 | 메모리 배치 | 내용 |
|---|---|---|
| `ddr_test.elf` | OCM (0x0) | DDR 1GB 전체 쓰기/읽기 검사. DDR이 고장 나도 테스트 프로그램은 멀쩡하도록 OCM에 둠 |
| `cnn_ddr.elf` | DDR (0x100000) | 4단계 CNN 프로그램(`stage4_cnn/board/sdk_src/main.c`)을 DDR에서 실행 |

- DDR 컨트롤러는 PS 쪽이라 **비트스트림이 아니라 `ps7_init`이 설정**한다. 그래서 3단계 비트스트림이 이미 올라가 있어도 전원을 껐다 켜지 않고 테스트할 수 있다 (PL 로직이 3단계와 같으므로).

## 결과 (2026-11-30)

| 테스트 | 결과 |
|---|---|
| 데이터 버스 (32개 DQ 선, walking 1s) | 오류 0 |
| 주소 패턴, 1GB 전체 (0x0010_0000 ~ 0x3FFF_FFFF) | 오류 0 (35.8초) |
| 반전 주소 패턴, 1GB 전체 | 오류 0 (35.8초) |
| 캐시 켠 16MB 복사 | 61 ms (약 262 MB/s) |
| **종합** | **DDR TEST PASS** |
| DDR에서 CNN 실행 (팀원 4클래스, 테스트 57장) | PC와 argmax 57/57 일치, 추론 15.9 ms (OCM과 같음) |
