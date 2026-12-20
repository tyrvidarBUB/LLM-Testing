import sys, time, glob, os
out, pci = sys.argv[1], sys.argv[2]
hw = glob.glob(f"/sys/bus/pci/devices/{pci}/hwmon/hwmon*")[0]
def rd(p):
    try: return int(open(p).read().strip())
    except Exception: return 0
jt = None
for t in sorted(glob.glob(hw + "/temp*_input")):
    try:
        if open(t[:-6] + "_label").read().strip() == "junction": jt = t
    except Exception: pass
with open(out, "w") as fh:
    fh.write("epoch,junction_c,power_w,vram_used_bytes\n")
    while True:
        p = rd(hw + "/power1_average") or rd(hw + "/power1_input")
        fh.write(f"{time.time():.0f},{rd(jt)//1000 if jt else ''},{p//1000},"
                 f"{rd(f'/sys/bus/pci/devices/{pci}/mem_info_vram_used')}\n")
        fh.flush()
        time.sleep(5)
