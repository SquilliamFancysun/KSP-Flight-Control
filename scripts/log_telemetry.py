"""Live terminal readout plus a CSV log of the active vessel's telemetry.

    uv run scripts/log_telemetry.py            # from KSP, until Ctrl-C
    uv run scripts/log_telemetry.py --fake     # synthetic ascent, no KSP needed
"""

from __future__ import annotations

import argparse
import sys
import time

from kspgnc import (
    CsvSink,
    FakeSource,
    KspError,
    Source,
    TelemetrySource,
    TerminalSink,
    active_vessel,
    connect,
    default_log_path,
)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--rate", type=float, default=50.0, help="frames per second of game time (default 50)")
    parser.add_argument("--out", help="CSV path (default logs/telemetry_<timestamp>.csv)")
    parser.add_argument("--no-csv", action="store_true", help="terminal readout only")
    parser.add_argument("--duration", type=float, help="stop after this many seconds")
    parser.add_argument("--fake", action="store_true", help="synthetic telemetry instead of KSP")
    parser.add_argument("--address", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=50000)
    args = parser.parse_args()
    if args.rate <= 0:
        parser.error("--rate must be positive")

    conn = None
    csv_sink = None
    try:
        if args.fake:
            source: Source = FakeSource(rate_hz=args.rate)
            print("Synthetic telemetry (no KSP). Ctrl-C to stop.")
        else:
            conn = connect(name="log_telemetry", address=args.address, port=args.port)
            vessel = active_vessel(conn)
            print(f"Logging {vessel.name}. Ctrl-C to stop.")
            source = TelemetrySource(conn, vessel, rate_hz=args.rate)
        if not args.no_csv:
            csv_sink = CsvSink(args.out or default_log_path())
            source.add_sink(csv_sink)
        source.add_sink(TerminalSink())

        # Sampling runs on the source's thread. The main thread only waits here,
        # which is the place a plot window's event loop will take over.
        source.start()
        deadline = None if args.duration is None else time.monotonic() + args.duration
        try:
            while source.is_alive():
                if deadline is not None and time.monotonic() >= deadline:
                    break
                source.join(0.1)
        except KeyboardInterrupt:
            pass
        source.stop()
        source.join(2.0)
    except KspError as exc:
        print(exc, file=sys.stderr)
        return 1
    finally:
        if conn is not None:
            conn.close()

    stats = source.stats
    print(
        f"{stats.frames} frames over {stats.wall_seconds:.1f} s "
        f"({stats.game_seconds:.1f} s of game time), {stats.rate_hz:.1f} Hz"
    )
    if csv_sink is not None:
        print(f"Log: {csv_sink.path}")
    if source.error is not None:
        print(
            f"Stopped by an error: {type(source.error).__name__}: {source.error}\n"
            "(The vessel was lost, the scene changed, or the connection ended.)",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
