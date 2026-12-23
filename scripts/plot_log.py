"""Plot a telemetry CSV written by log_telemetry.py.

    uv run scripts/plot_log.py                       # newest file in logs/
    uv run scripts/plot_log.py logs/telemetry_X.csv
    uv run scripts/plot_log.py --save ascent.png     # write an image, no window
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np


def newest_log(directory: str = "logs") -> Path | None:
    logs = sorted(Path(directory).glob("telemetry_*.csv"))
    return logs[-1] if logs else None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("csv", nargs="?", help="log to plot (default: newest in logs/)")
    parser.add_argument("--save", help="write the figure to this file and do not open a window")
    args = parser.parse_args()

    path = Path(args.csv) if args.csv else newest_log()
    if path is None or not path.exists():
        print(f"No log found: {args.csv or 'logs/telemetry_*.csv'}", file=sys.stderr)
        return 1

    data = np.genfromtxt(path, delimiter=",", names=True)
    if data.size < 2:
        print(f"{path} has fewer than two frames", file=sys.stderr)
        return 1

    import matplotlib

    if args.save:
        matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    t = data["met"]
    fig, axes = plt.subplots(4, 1, sharex=True, figsize=(10, 10), constrained_layout=True)
    fig.suptitle(f"{path.name}: {data.size} frames")

    ax = axes[0]
    ax.plot(t, data["mean_altitude"] / 1e3, label="altitude")
    ax.plot(t, data["apoapsis_altitude"] / 1e3, label="apoapsis", linestyle="--")
    ax.set_ylabel("km")

    ax = axes[1]
    ax.plot(t, data["surface_speed"], label="surface speed")
    ax.plot(t, data["vertical_speed"], label="vertical speed")
    ax.plot(t, data["orbital_speed"], label="orbital speed", linestyle="--")
    ax.set_ylabel("m/s")

    ax = axes[2]
    ax.plot(t, data["pitch"], label="pitch")
    ax.plot(t, data["roll"], label="roll")
    ax.plot(t, data["heading"], label="heading", linestyle="--")
    ax.set_ylabel("deg")

    ax = axes[3]
    for axis in "xyz":
        ax.plot(t, data[f"omega_inertial_{axis}"], label=f"ω {axis}")
    ax.set_ylabel("rad/s (inertial axes)")
    ax.set_xlabel("mission elapsed time, s")

    for ax in axes:
        ax.grid(True, alpha=0.3)
        ax.legend(loc="best", fontsize="small")

    if args.save:
        fig.savefig(args.save, dpi=130)
        print(f"Wrote {args.save}")
    else:
        plt.show()
    return 0


if __name__ == "__main__":
    sys.exit(main())
