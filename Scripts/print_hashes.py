import hashlib
import os

base_dir = r"D:\Quant Modle\Include"
py_files = sorted([f for f in os.listdir(base_dir) if f.endswith(".py")])

print("=" * 96)
print(f"{'FROZEN FILE NAME':<32} | {'SHA-256 CHECKSUM'}")
print("=" * 96)
for f in py_files:
    full_path = os.path.join(base_dir, f)
    with open(full_path, "rb") as fp:
        digest = hashlib.sha256(fp.read()).hexdigest()
    print(f"{f:<32} | {digest}")
print("=" * 96)
print(f"Total frozen files verified: {len(py_files)}")
