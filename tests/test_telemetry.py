"""Offline tests of the telemetry pipeline. None of these need KSP."""

from __future__ import annotations

import csv
import io
import threading
import time
from dataclasses import fields

import numpy as np
import pytest

from kspgnc import FIELDS, UNITS, CsvSink, FakeSource, Frame, TelemetrySource, TerminalSink
from kspgnc.sinks import format_line


class ListSink:
    def __init__(self) -> None:
        self.frames: list[Frame] = []
        self.closed = 0

    def write(self, frame: Frame) -> None:
        self.frames.append(frame)

    def close(self) -> None:
        self.closed += 1


class FailingSink(ListSink):
    def __init__(self, fail_at: int) -> None:
        super().__init__()
        self._fail_at = fail_at

    def write(self, frame: Frame) -> None:
        if frame.seq == self._fail_at:
            raise OSError("disk full")
        super().write(frame)


# --- Frame and FIELDS ---------------------------------------------------------


def test_fields_match_frame_and_units():
    assert FIELDS == tuple(f.name for f in fields(Frame))
    assert FIELDS[:4] == ("seq", "wall_time", "ut", "met")
    assert len(set(FIELDS)) == len(FIELDS)
    assert set(UNITS) == set(FIELDS)


# --- FakeSource through the sinks ---------------------------------------------


def test_csv_round_trip(tmp_path):
    path = tmp_path / "sub" / "run.csv"
    keep = ListSink()
    source = FakeSource(sinks=[CsvSink(path), keep], rate_hz=50, n_frames=200, realtime=False)
    source.run()

    assert source.error is None
    assert source.stats.frames == 200
    with path.open(newline="") as f:
        rows = list(csv.reader(f))
    assert tuple(rows[0]) == FIELDS
    assert len(rows) == 201

    data = np.genfromtxt(path, delimiter=",", names=True)
    assert data.dtype.names == FIELDS
    assert list(data["seq"]) == list(range(200))
    assert np.all(np.diff(data["ut"]) > 0)
    # repr() round-trips floats exactly
    for name in FIELDS:
        assert list(data[name]) == [getattr(fr, name) for fr in keep.frames]


def test_every_sink_gets_every_frame_and_is_closed_once():
    a, b = ListSink(), ListSink()
    source = FakeSource(sinks=[a], n_frames=30, realtime=False)
    source.add_sink(b)
    source.run()
    assert a.frames == b.frames
    assert len(a.frames) == 30
    assert (a.closed, b.closed) == (1, 1)


def test_stop_ends_a_realtime_run_and_leaves_a_complete_csv(tmp_path):
    path = tmp_path / "run.csv"
    source = FakeSource(sinks=[CsvSink(path)], rate_hz=200)
    source.start()
    time.sleep(0.15)
    source.stop()
    source.join(2.0)

    assert not source.is_alive()
    assert source.error is None
    data = np.genfromtxt(path, delimiter=",", names=True)
    assert data.size == source.stats.frames > 5
    assert source.stats.rate_hz > 20


def test_failing_sink_stops_the_run_and_other_sinks_are_closed():
    good, bad = ListSink(), FailingSink(fail_at=5)
    source = FakeSource(sinks=[bad, good], n_frames=50, realtime=False)
    source.run()
    assert isinstance(source.error, OSError)
    assert source.stats.frames == 5
    assert (good.closed, bad.closed) == (1, 1)


def test_cannot_add_sink_after_start():
    source = FakeSource(n_frames=1, realtime=False)
    source.start()
    source.join(2.0)
    with pytest.raises(RuntimeError):
        source.add_sink(ListSink())


def test_csv_sink_rejects_writes_after_close(tmp_path):
    sink = CsvSink(tmp_path / "x.csv")
    sink.close()
    sink.close()  # closing twice is harmless
    frame = Frame(seq=0, wall_time=0.0, **FakeSource.sample_at(0.0))
    with pytest.raises(ValueError):
        sink.write(frame)


def test_terminal_sink_throttles_and_redraws_in_place():
    out = io.StringIO()
    sink = TerminalSink(out=out, rate_hz=10)
    source = FakeSource(sinks=[sink], n_frames=500, realtime=False)
    source.run()
    text = out.getvalue()
    # 500 frames arrive within a few milliseconds, so only the first is drawn
    assert 1 <= text.count("\r") < 10
    assert "alt" in text and "Ap" in text
    assert text.endswith("\n")


def test_format_line_values():
    frame = Frame(seq=0, wall_time=0.0, **FakeSource.sample_at(0.0))
    line = format_line(
        Frame(
            **{
                **{name: getattr(frame, name) for name in FIELDS},
                "met": 3725.5,
                "mean_altitude": 12_345.0,
                "surface_speed": 456.7,
                "pitch": 45.0,
            }
        )
    )
    assert line.startswith("T+01:02:05.5")
    assert "12.3km" in line
    assert "456.7m/s" in line
    assert "+45.0" in line
    assert len(line) < 120  # fits the fallback terminal width unclipped


# --- TelemetrySource against a stand-in for the kRPC connection -----------------


class StubStream:
    def __init__(self, read):
        self._read = read

    def __call__(self):
        return self._read()


class StubFlight:
    """Flight values that depend on which reference frame it was made for."""

    def __init__(self, world, frame: str) -> None:
        self._world = world
        self._frame = frame

    def __getattr__(self, name: str):
        world = self._world
        world.on_read(name)
        if world.fail:
            raise RuntimeError("vessel no longer exists")
        if name == "rotation":
            return {"surface": (0.1, 0.2, 0.3, 0.4), "orbital": (0.5, 0.6, 0.7, 0.8), "inertial": (0.9, 1.0, 1.1, 1.2)}[
                self._frame
            ]
        if name == "speed":
            # Zero in the vessel's own frames, as in KSP: only the body frame is right
            return 123.0 if self._frame == "body" else 0.0
        return {
            "mean_altitude": 1000.0 + world.ut,
            "surface_altitude": 900.0,
            "latitude": -0.1,
            "longitude": -74.5,
            "vertical_speed": 12.0,
            "horizontal_speed": 5.0,
            "heading": 90.0,
            "pitch": 80.0,
            "roll": -3.0,
        }[name]


class StubWorld:
    """Stands in for space_center, the vessel, its orbit and its body all at once."""

    def __init__(self) -> None:
        self.condition = threading.Condition()
        self.ut = 5000.0
        self.fail = False
        self.tick_on_read: str | None = None
        self.name = "Stub"
        # Orbit members
        self.speed = 2200.0
        self.apoapsis_altitude = 80_000.0
        self.periapsis_altitude = -500_000.0
        self.time_to_apoapsis = 42.0
        # Reference frames
        self.reference_frame = "body"
        self.non_rotating_reference_frame = "inertial"
        self.surface_reference_frame = "surface"
        self.orbital_reference_frame = "orbital"

    @property
    def orbit(self):
        return self

    @property
    def body(self):
        return self

    @property
    def met(self) -> float:
        self.on_read("met")
        return self.ut - 5000.0

    def flight(self, frame: str) -> StubFlight:
        return StubFlight(self, frame)

    def angular_velocity(self, frame: str):
        assert frame == "inertial"
        return (0.01, 0.02, 0.03)

    def on_read(self, name: str) -> None:
        """Advance the clock in the middle of a snapshot, once, if asked to."""
        if self.tick_on_read == name:
            self.tick_on_read = None
            self.ut += 0.02

    def tick(self, dt: float = 0.02) -> None:
        with self.condition:
            self.ut += dt
            self.condition.notify_all()


class StubConn:
    def __init__(self, world: StubWorld) -> None:
        self.space_center = world
        self.stream_update_condition = world.condition

    def add_stream(self, func, *args):
        if func is getattr:
            obj, name = args
            return StubStream(lambda: getattr(obj, name))
        return StubStream(lambda: func(*args))

    def wait_for_stream_update(self, timeout=None):
        self.stream_update_condition.wait(timeout)


def make_source(world: StubWorld, sink: ListSink, rate_hz: float = 50.0) -> TelemetrySource:
    source = TelemetrySource(StubConn(world), world, sinks=[sink], rate_hz=rate_hz)
    source._WAIT_S = 0.005
    return source


def wait_for(predicate, timeout: float = 2.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return True
        time.sleep(0.001)
    return predicate()


def run_ticks(world: StubWorld, sink: ListSink, source: TelemetrySource, n: int) -> None:
    """Tick the clock n times, letting the source take each tick before the next."""
    for _ in range(n):
        before = len(sink.frames)
        world.tick()
        wait_for(lambda: len(sink.frames) > before, timeout=0.05)


def test_krpc_fields_come_from_the_right_streams():
    world, sink = StubWorld(), ListSink()
    source = make_source(world, sink)
    source.start()
    assert wait_for(lambda: len(sink.frames) >= 1)
    source.stop()
    source.join(2.0)

    frame = sink.frames[0]
    assert frame.ut == 5000.0 and frame.met == 0.0
    assert frame.surface_speed == 123.0  # body-fixed frame, not the vessel's own
    assert frame.orbital_speed == 2200.0
    assert frame.mean_altitude == 6000.0
    assert (frame.vertical_speed, frame.horizontal_speed) == (12.0, 5.0)
    assert (frame.heading, frame.pitch, frame.roll) == (90.0, 80.0, -3.0)
    assert (frame.q_surface_x, frame.q_surface_y, frame.q_surface_z, frame.q_surface_w) == (0.1, 0.2, 0.3, 0.4)
    assert (frame.q_orbital_x, frame.q_orbital_w) == (0.5, 0.8)
    assert (frame.q_inertial_x, frame.q_inertial_w) == (0.9, 1.2)
    assert (frame.omega_inertial_x, frame.omega_inertial_y, frame.omega_inertial_z) == (0.01, 0.02, 0.03)
    assert (frame.apoapsis_altitude, frame.periapsis_altitude, frame.time_to_apoapsis) == (80_000.0, -500_000.0, 42.0)


def test_krpc_one_frame_per_tick_and_none_while_paused():
    world, sink = StubWorld(), ListSink()
    source = make_source(world, sink)
    source.start()
    assert wait_for(lambda: len(sink.frames) >= 1)
    run_ticks(world, sink, source, 40)

    count = len(sink.frames)
    assert count == 41
    uts = [f.ut for f in sink.frames]
    assert all(b > a for a, b in zip(uts, uts[1:]))

    # Clock stopped: the source keeps waking on its timeout but emits nothing
    time.sleep(0.05)
    assert len(sink.frames) == count

    source.stop()
    source.join(2.0)
    assert not source.is_alive()
    assert source.error is None
    assert sink.closed == 1
    assert source.stats.frames == count
    assert source.stats.game_seconds == pytest.approx(0.8)


def test_krpc_rate_limits_by_game_time():
    world, sink = StubWorld(), ListSink()
    source = make_source(world, sink, rate_hz=10.0)
    source.start()
    assert wait_for(lambda: len(sink.frames) >= 1)
    for _ in range(100):
        world.tick()
        time.sleep(0.002)
    source.stop()
    source.join(2.0)

    gaps = np.diff([f.ut for f in sink.frames])
    assert len(gaps) >= 10
    assert np.all(gaps >= 0.1 - 1e-3)


def test_krpc_frame_never_mixes_two_ticks():
    world, sink = StubWorld(), ListSink()
    source = make_source(world, sink)
    # The clock ticks while the first snapshot is half read
    world.tick_on_read = "pitch"
    source.start()
    assert wait_for(lambda: len(sink.frames) >= 1)
    source.stop()
    source.join(2.0)

    frame = sink.frames[0]
    assert frame.ut == pytest.approx(5000.02)
    assert frame.met == pytest.approx(frame.ut - 5000.0)
    assert frame.mean_altitude == pytest.approx(1000.0 + frame.ut)


def test_krpc_stream_failure_ends_the_run_cleanly():
    world, sink = StubWorld(), ListSink()
    source = make_source(world, sink)
    source.start()
    assert wait_for(lambda: len(sink.frames) >= 1)
    world.fail = True
    world.tick()
    assert wait_for(lambda: not source.is_alive())

    assert isinstance(source.error, RuntimeError)
    assert "no longer exists" in str(source.error)
    assert sink.closed == 1


def test_rate_must_be_positive():
    with pytest.raises(ValueError):
        FakeSource(rate_hz=0)
    with pytest.raises(ValueError):
        TelemetrySource(StubConn(StubWorld()), StubWorld(), rate_hz=-1)
