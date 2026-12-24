"""Bound the Actions archive. Only regular, unlinked Bazel cache entries qualify."""
import os
import stat
from pathlib import Path


def trim(root, budget):
    entries = []
    total = 0
    if root.is_symlink() or budget < 0:
        raise ValueError("Invalid cache root or budget")
    for folder, _, names in os.walk(root, followlinks=False):
        for name in names:
            path = Path(folder) / name
            info = path.lstat()
            if stat.S_ISREG(info.st_mode):
                total += info.st_size
                entries.append((info.st_mtime_ns, path, info.st_size))
    for _, path, size in sorted(entries):
        if total <= budget:
            break
        path.unlink()
        total -= size
    return total


if __name__ == "__main__":
    print("Bazel cache bytes", trim(Path.home() / "xerogram-bazel-cache", 8 * 1024**3))
