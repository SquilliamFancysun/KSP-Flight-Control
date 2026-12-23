"""Sinks: where telemetry frames go. Each implements telemetry.Sink.

write() and close() are called from the source's thread, never the main one.
"""

from __future__ import annotations

import csv
import shutil
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import TextIO

from .telemetry import FIELDS, Frame


def default_log_path(directory: str | Path = "logs") -> Path:
    """logs/telemetry_YYYYmmdd_HHMMSS.csv under the current directory."""
    return Path(directory) / f"telemetry_{datetime.now():%Y%m%d_%H%M%S}.csv"


class CsvSink:
    """Writes every frame as one CSV row, with FIELDS as the header.

    Flushed about once a second, so a crash loses at most that much.
    """

    _FLUSH_S = 1.0

    def __init__(self, path: str | Path) -> None:
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._file: TextIO | None = self.path.open("w", newline="")
        self._writer = csv.writer(self._file)
        self._writer.writerow(FIELDS)
        self._last_flush = time.monotonic()

    def write(self, frame: Frame) -> None:
        if self._file is None:
            raise ValueError("CsvSink is closed")
        # repr keeps every digit of a float, so the log round-trips exactly
        self._writer.writerow([repr(getattr(frame, name)) for name in FIELDS])
        now = time.monotonic()
        if now - self._last_flush >= self._FLUSH_S:
            self._file.flush()
            self._last_flush = now

    def close(self) -> None:
        if self._file is not None:
            self._file.close()
            self._file = None


def _km(metres: float) -> str:
    return f"{metres / 1000.0:7.1f}km"


def format_line(frame: Frame) -> str:
    """The one-line readout TerminalSink shows."""
    met = max(frame.met, 0.0)
    minutes, seconds = divmod(met, 60.0)
    hours, minutes = divmod(int(minutes), 60)
    return (
        f"T+{hours:02d}:{minutes:02d}:{seconds:04.1f}"
        f"  alt {_km(frame.mean_altitude)}"
        f"  spd {frame.surface_speed:6.1f}m/s"
        f"  vs {frame.vertical_speed:+7.1f}"
        f"  Ap {_km(frame.apoapsis_altitude)}"
        f"  Pe {_km(frame.periapsis_altitude)}"
        f"  hdg {frame.heading:5.1f}"
        f" pit {frame.pitch:+5.1f}"
        f" rol {frame.roll:+6.1f}"
    )


class TerminalSink:
    """A single line, redrawn in place, at most rate_hz times a second."""

    def __init__(self, out: TextIO | None = None, rate_hz: float = 10.0) -> None:
        self._out = out if out is not None else sys.stdout
        self._period = 1.0 / rate_hz
        self._last = -float("inf")
        self._drawn = False

    def write(self, frame: Frame) -> None:
        now = time.monotonic()
        if now - self._last < self._period:
            return
        self._last = now
        # Clip to the window: a wrapped line cannot be redrawn in place
        width = shutil.get_terminal_size((120, 24)).columns
        self._out.write("\r" + format_line(frame)[: max(width - 1, 20)] + "\x1b[K")
        self._out.flush()
        self._drawn = True

    def close(self) -> None:
        if self._drawn:
            self._out.write("\n")
            self._out.flush()
            self._drawn = False
