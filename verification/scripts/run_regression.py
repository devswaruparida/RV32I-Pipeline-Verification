import csv
import glob
import subprocess
import shutil
from pathlib import Path

choice = input("Choose 1 for normal or 2 for deliberate error: ").strip()
if choice == "1":
    mode = "normal"
    tb = "verification/tb/rv32i_pipeline_tb.sv"
elif choice == "2":
    mode = "negative"
    tb = "verification/tb/rv32i_pipeline_negative_tb.sv"
else:
    raise SystemExit("Enter 1 or 2")

build = f"verification/obj_{mode}"
reports = Path("verification/reports") / mode  # keep the two runs separate
reports.mkdir(parents=True, exist_ok=True)

command = [
    "verilator-cli", "--binary", "--trace", "--timing",
    "-j", "4", "-Wno-fatal", "--top-module", "tb_top",
    "--Mdir", build, tb
]
command += sorted(glob.glob("rtl/*.v"))  # add the processor files

print("Compiling...")
compile_run = subprocess.run(command, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, text=True)
(reports / "compile.log").write_text(compile_run.stdout)
if compile_run.returncode != 0:
    raise SystemExit("Build failed. Check " + str(reports / "compile.log"))

print("Running simulation...")
wave = Path("hex/layered.vcd")
wave.unlink(missing_ok=True)  # clear the previous temporary waveform
run = subprocess.run(["../" + build + "/Vtb_top"], cwd="hex",
                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
(reports / "simulation.log").write_text(run.stdout)
if wave.exists():
    shutil.move(str(wave), str(reports / "layered.vcd"))

tests = ["RAW Hazard", "Load Use Hazard", "Branch Hazard",
         "Forwarding Priority", "Zero Register"]
status = ["NOT RUN"] * 5  # a test stays here until it starts
errors = []

for line in run.stdout.splitlines():
    if line.startswith("START test "):
        number = int(line.split()[2])
        status[number - 1] = "INCOMPLETE"  # lists start at zero
    elif line.startswith("PASS test "):
        number = int(line.split()[2].rstrip(":"))
        status[number - 1] = "PASS"
    elif "%Fatal" in line or "%Error" in line:
        errors.append(line)
        if "INCOMPLETE" in status:
            status[status.index("INCOMPLETE")] = "FAIL"  # only the active test failed

(reports / "errors.txt").write_text("\n".join(errors))
with open(reports / "results.csv", "w", newline="") as file:
    writer = csv.writer(file)
    writer.writerow(["Test ID", "Test Name", "Status"])
    for i in range(5):
        writer.writerow([i + 1, tests[i], status[i]])
        print(tests[i], "-", status[i])

for result in ["PASS", "FAIL", "NOT RUN", "INCOMPLETE"]:
    print(result, status.count(result))

if run.returncode != 0 or errors or status.count("PASS") != 5 or "ALL 5 TESTS PASSED" not in run.stdout:
    raise SystemExit("REGRESSION FAILED")

print("ALL TESTS PASSED")
