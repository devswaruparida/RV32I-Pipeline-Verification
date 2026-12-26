# RV32I Pipeline Verification

A class-based SystemVerilog testbench for directed verification of a five-stage RV32I pipelined processor. The testbench checks selected forwarding, load-use, branch, and x0 behaviours. A Python script builds and runs the normal and negative-test versions.

## Design under test

The processor RTL used here was created by [Sreeram Ramesh](https://github.com/Sreeram-Ramesh/riscv-five-stage-pipelined-core). It is the design under test (DUT). This repository focuses on the verification environment and regression script. The processor RTL is not my design. The upstream repository lists an MIT license. Keep its original LICENSE file and attribution when redistributing the RTL.

## Verification environment

The testbench follows a simple class-based structure with a transaction, generator, driver, monitor, scoreboard, agent, environment, and test. It uses directed instruction sequences so each scenario is reproducible.

| Scenario | What is checked |
| --- | --- |
| RAW forwarding | Operands are forwarded from later pipeline stages |
| Load-use hazard | The dependent instruction waits and a bubble is inserted |
| Taken branch | Wrong-path instructions are flushed and execution reaches the target |
| Forwarding priority | The newest available result is forwarded |
| x0 behaviour | Reads from x0 produce zero |

The negative-test file changes the expected x2 result in the forwarding-priority scenario from 36 to 40. The DUT produces 36, so the scoreboard reports a mismatch and the final test is marked NOT RUN. This intentionally checks failure reporting. It does not indicate a processor bug.

## Run the regression

Run from the repository root. Verilator and Python 3 are required. The commands below use the virtual environment and Verilator CLI used during development.

```bash
source ~/verilator-env/bin/activate
python3 verification/scripts/run_regression.py
```

Enter `1` for the normal testbench or `2` for the deliberate failure testbench.

The script writes compile and simulation logs, a CSV result table, an error log, and a VCD waveform under `verification/reports/normal/` or `verification/reports/negative/`.

To view the normal waveform:

```bash
gtkwave verification/reports/normal/layered.vcd
```

## Results

| Scenario | Normal run | Negative run |
| --- | --- | --- |
| RAW forwarding | PASS | PASS |
| Load-use hazard | PASS | PASS |
| Taken branch | PASS | PASS |
| Forwarding priority | PASS | FAIL, expected result changed deliberately |
| x0 behaviour | PASS | NOT RUN after the deliberate failure |

All five directed scenarios pass in the normal run. The negative run confirms that the scoreboard detects an incorrect expected value and that the Python report marks the remaining scenario as NOT RUN.

## Waveforms

### Full regression

![Full regression waveform](verification/images/overview.png)

### RAW forwarding

![RAW forwarding waveform](verification/images/raw_forwarding.png)

### Load-use stall

![Load-use stall waveform](verification/images/load_use_stall.png)

### Branch flush

![Branch flush waveform](verification/images/branch_flush.png)

## Project files

```text
verification/
├── images/
├── reports/
├── scripts/
│   └── run_regression.py
└── tb/
    ├── rv32i_pipeline_tb.sv
    └── rv32i_pipeline_negative_tb.sv
```

This is a directed functional verification exercise. It is not a complete RV32I compliance test suite, and it does not use the UVM library.
