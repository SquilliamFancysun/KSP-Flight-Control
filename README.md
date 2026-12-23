# KSP Flight Control

A sandbox for guidance, navigation and control experiments, using Kerbal Space
Program as the simulator. Python talks to the game through the
[kRPC](https://krpc.github.io/krpc) mod.

The project began as MATLAB/Simulink controllers behind a Python bridge. That
version is kept at the `matlab-bridge` tag; `main` is Python only.

## Status

Telemetry out of the game: a live terminal readout and a CSV log per run. Next
is a live plot window, then closing the loop with control commands.

## Setup (macOS)

Needs [uv](https://docs.astral.sh/uv/) and KSP 1.12.5 (Steam).

```sh
uv sync                                # Python environment and dependencies
uv run scripts/install_krpc_mod.py     # put the kRPC mod into KSP's GameData
```

The kRPC mod and the `krpc` Python package must be the **same version**; the
wire protocol changes between releases. The version is pinned in
`pyproject.toml` and the install script reads it from there. To upgrade, change
the pin, `uv sync`, then run the install script with `--force`.

## Use

Start KSP, load a save and put a vessel on the pad. kRPC starts its server
with the game (TCP/IP, port 50000).

```sh
uv run scripts/hello_krpc.py           # connection check: prints the vessel's state
uv run scripts/log_telemetry.py        # live readout + logs/telemetry_<time>.csv, Ctrl-C to stop
uv run scripts/plot_log.py             # plot the newest log
```

Without KSP running, `--fake` produces a synthetic ascent through the same
pipeline:

```sh
uv run scripts/log_telemetry.py --fake --duration 60
```

## Layout

```
src/kspgnc/
  connection.py   connect to kRPC and find the active vessel
  telemetry.py    Frame (one sample), TelemetrySource (kRPC), FakeSource
  sinks.py        CsvSink, TerminalSink
scripts/          the commands above
tests/            offline tests; none need KSP
```

A source samples on a background thread and hands each `Frame` to its sinks.
A new consumer of telemetry, such as a plot, is one more sink.

### Telemetry notes

- `ut` (KSP universal time) is the time base to use for control. `wall_time`
  is this machine's clock and drifts from game time whenever the game lags.
- One frame is taken per kRPC stream update, at most `--rate` frames per second
  of game time. No frames are produced while the game is paused.
- Surface speeds are relative to the rotating body, orbital speed to the
  non-rotating body. Attitude is logged as quaternions `(x, y, z, w)` in the
  vessel's surface and orbital frames and in the body's inertial frame;
  angular velocity is in inertial axes, rad/s.
- Column names and units are `FIELDS` and `UNITS` in `telemetry.py`.

## Tests

```sh
uv run pytest
```
