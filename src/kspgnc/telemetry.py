"""Telemetry frames and the sources that produce them.

A source runs on a background thread and hands every Frame to its sinks (see
sinks.py). The main thread stays free, which is where a plot window's event
loop has to run on macOS.
"""

from __future__ import annotations

import math
import threading
import time
from collections.abc import Iterable, Iterator
from dataclasses import dataclass, fields
from typing import Any, Protocol


@dataclass(frozen=True, slots=True)
class Frame:
    """One telemetry sample. Field order here is the CSV column order."""

    seq: int
    wall_time: float  # s, Unix time on this machine when the frame was read
    ut: float  # s, KSP universal time: the time base to use for GNC
    met: float  # s, mission elapsed time

    mean_altitude: float  # m above sea level
    surface_altitude: float  # m above terrain or sea, whichever is closer
    latitude: float  # deg
    longitude: float  # deg

    # Velocity relative to the rotating body (what the navball shows in Surface mode)
    surface_speed: float  # m/s
    vertical_speed: float  # m/s
    horizontal_speed: float  # m/s

    orbital_speed: float  # m/s, relative to the non-rotating body
    apoapsis_altitude: float  # m above sea level
    periapsis_altitude: float  # m above sea level
    time_to_apoapsis: float  # s

    # Navball Euler angles. Heading and roll are ill-conditioned near vertical;
    # use the quaternions for control.
    heading: float  # deg, 0..360
    pitch: float  # deg, -90..90
    roll: float  # deg, -180..180

    # Attitude quaternions (x, y, z, w) of the vessel in three reference frames
    q_surface_x: float  # vessel.surface_reference_frame (up / north / east)
    q_surface_y: float
    q_surface_z: float
    q_surface_w: float
    q_orbital_x: float  # vessel.orbital_reference_frame (anti-radial / prograde / normal)
    q_orbital_y: float
    q_orbital_z: float
    q_orbital_w: float
    q_inertial_x: float  # body.non_rotating_reference_frame
    q_inertial_y: float
    q_inertial_z: float
    q_inertial_w: float

    # Angular velocity, rad/s, expressed in the axes of body.non_rotating_reference_frame
    omega_inertial_x: float
    omega_inertial_y: float
    omega_inertial_z: float


FIELDS: tuple[str, ...] = tuple(f.name for f in fields(Frame))

# Fields a source fills in; seq and wall_time are added when the frame is built.
_SAMPLED: tuple[str, ...] = FIELDS[2:]

UNITS: dict[str, str] = {
    "seq": "",
    "wall_time": "s",
    "ut": "s",
    "met": "s",
    "mean_altitude": "m",
    "surface_altitude": "m",
    "latitude": "deg",
    "longitude": "deg",
    "surface_speed": "m/s",
    "vertical_speed": "m/s",
    "horizontal_speed": "m/s",
    "orbital_speed": "m/s",
    "apoapsis_altitude": "m",
    "periapsis_altitude": "m",
    "time_to_apoapsis": "s",
    "heading": "deg",
    "pitch": "deg",
    "roll": "deg",
    **{f: "" for f in FIELDS if f.startswith("q_")},
    **{f: "rad/s" for f in FIELDS if f.startswith("omega_")},
}


class Sink(Protocol):
    """Anything that consumes frames. Called from the source's thread."""

    def write(self, frame: Frame) -> None: ...

    def close(self) -> None: ...


@dataclass
class Stats:
    frames: int = 0
    first_wall: float | None = None
    last_wall: float | None = None
    first_ut: float | None = None
    last_ut: float | None = None

    @property
    def wall_seconds(self) -> float:
        if self.first_wall is None or self.last_wall is None:
            return 0.0
        return self.last_wall - self.first_wall

    @property
    def game_seconds(self) -> float:
        if self.first_ut is None or self.last_ut is None:
            return 0.0
        return self.last_ut - self.first_ut

    @property
    def rate_hz(self) -> float:
        """Mean frames per second of wall time."""
        if self.frames < 2 or self.wall_seconds <= 0:
            return 0.0
        return (self.frames - 1) / self.wall_seconds


class Source:
    """Base for telemetry sources: owns the thread, the sinks and the bookkeeping.

    Subclasses implement _samples(), yielding one dict of the sampled fields
    per frame until self._stop is set.
    """

    def __init__(self, sinks: Iterable[Sink] = ()) -> None:
        self._sinks: list[Sink] = list(sinks)
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self.stats = Stats()
        self.error: Exception | None = None

    def add_sink(self, sink: Sink) -> None:
        if self._thread is not None:
            raise RuntimeError("Add sinks before starting the source")
        self._sinks.append(sink)

    def start(self) -> None:
        if self._thread is not None:
            raise RuntimeError("Source already started")
        self._thread = threading.Thread(target=self.run, name="telemetry", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def join(self, timeout: float | None = None) -> None:
        if self._thread is not None:
            self._thread.join(timeout)

    def is_alive(self) -> bool:
        return self._thread is not None and self._thread.is_alive()

    def run(self) -> None:
        """Sample until stopped, exhausted or failed. Blocks; start() runs this on a thread.

        A failure ends the run and is left in self.error. Sinks are always closed.
        """
        try:
            for sample in self._samples():
                now = time.time()
                frame = Frame(seq=self.stats.frames, wall_time=now, **sample)
                for sink in self._sinks:
                    sink.write(frame)
                if self.stats.frames == 0:
                    self.stats.first_wall = now
                    self.stats.first_ut = frame.ut
                self.stats.last_wall = now
                self.stats.last_ut = frame.ut
                self.stats.frames += 1
        except Exception as exc:
            self.error = exc
        finally:
            for sink in self._sinks:
                try:
                    sink.close()
                except Exception as exc:
                    if self.error is None:
                        self.error = exc

    def _samples(self) -> Iterator[dict[str, float]]:
        raise NotImplementedError


class TelemetrySource(Source):
    """Samples the active vessel over kRPC streams.

    One frame is taken per server stream update, so values in a frame belong
    to the same game tick. Frames are spaced at least 1/rate_hz of *game* time
    apart, and none are produced while the game clock is not advancing
    (paused, or between updates).

    The reference frames are those of the body the vessel orbits when the
    source is created; a change of sphere of influence needs a new source.
    """

    #: How long to wait for a stream update before re-checking for stop()
    _WAIT_S = 0.25

    def __init__(
        self,
        conn: Any,
        vessel: Any,
        sinks: Iterable[Sink] = (),
        rate_hz: float = 50.0,
    ) -> None:
        super().__init__(sinks)
        if rate_hz <= 0:
            raise ValueError("rate_hz must be positive")
        self._conn = conn
        self._period = 1.0 / rate_hz
        self._ut, self._readers = self._open_streams(conn, vessel)

    @staticmethod
    def _open_streams(conn: Any, vessel: Any) -> tuple[Any, list[tuple[tuple[str, ...], Any]]]:
        """Open every stream once. Returns the ut stream and (fields, stream) pairs,
        where a vector stream fills several fields."""
        body = vessel.orbit.body
        orbit = vessel.orbit

        # Speeds must come from a frame fixed to the body. In the vessel's own
        # surface frame (the Flight default) the vessel is at rest by definition.
        fl_body = vessel.flight(body.reference_frame)
        fl_surface = vessel.flight(vessel.surface_reference_frame)
        fl_orbital = vessel.flight(vessel.orbital_reference_frame)
        fl_inertial = vessel.flight(body.non_rotating_reference_frame)

        def attr(obj: Any, name: str) -> Any:
            return conn.add_stream(getattr, obj, name)

        def quat(prefix: str) -> tuple[str, ...]:
            return tuple(f"{prefix}_{axis}" for axis in "xyzw")

        ut = attr(conn.space_center, "ut")
        readers: list[tuple[tuple[str, ...], Any]] = [
            (("met",), attr(vessel, "met")),
            (("mean_altitude",), attr(fl_body, "mean_altitude")),
            (("surface_altitude",), attr(fl_body, "surface_altitude")),
            (("latitude",), attr(fl_body, "latitude")),
            (("longitude",), attr(fl_body, "longitude")),
            (("surface_speed",), attr(fl_body, "speed")),
            (("vertical_speed",), attr(fl_body, "vertical_speed")),
            (("horizontal_speed",), attr(fl_body, "horizontal_speed")),
            (("orbital_speed",), attr(orbit, "speed")),
            (("apoapsis_altitude",), attr(orbit, "apoapsis_altitude")),
            (("periapsis_altitude",), attr(orbit, "periapsis_altitude")),
            (("time_to_apoapsis",), attr(orbit, "time_to_apoapsis")),
            (("heading",), attr(fl_surface, "heading")),
            (("pitch",), attr(fl_surface, "pitch")),
            (("roll",), attr(fl_surface, "roll")),
            (quat("q_surface"), attr(fl_surface, "rotation")),
            (quat("q_orbital"), attr(fl_orbital, "rotation")),
            (quat("q_inertial"), attr(fl_inertial, "rotation")),
            (
                tuple(f"omega_inertial_{axis}" for axis in "xyz"),
                conn.add_stream(vessel.angular_velocity, body.non_rotating_reference_frame),
            ),
        ]
        return ut, readers

    def _snapshot(self) -> dict[str, float]:
        """Read every stream. Re-reads if the game clock ticked part-way through,
        so that a frame never mixes two ticks."""
        for _ in range(3):
            ut = self._ut()
            sample: dict[str, float] = {"ut": ut}
            for names, stream in self._readers:
                value = stream()
                if len(names) == 1:
                    sample[names[0]] = value
                else:
                    sample.update(zip(names, value, strict=True))
            if self._ut() == ut:
                break
        return sample

    def _samples(self) -> Iterator[dict[str, float]]:
        condition = self._conn.stream_update_condition
        last_ut = -math.inf
        while not self._stop.is_set():
            with condition:
                self._conn.wait_for_stream_update(timeout=self._WAIT_S)
            sample = self._snapshot()
            # 1 ms of slack so that a 50 Hz request keeps every 20 ms physics tick
            if sample["ut"] - last_ut < self._period - 1e-3:
                continue
            last_ut = sample["ut"]
            yield sample


class FakeSource(Source):
    """Synthetic ascent, for developing sinks and plots without KSP running.

    With realtime=False the frames are produced as fast as possible, which is
    what tests want; n_frames ends the run by itself.
    """

    def __init__(
        self,
        sinks: Iterable[Sink] = (),
        rate_hz: float = 50.0,
        n_frames: int | None = None,
        realtime: bool = True,
    ) -> None:
        super().__init__(sinks)
        if rate_hz <= 0:
            raise ValueError("rate_hz must be positive")
        self._dt = 1.0 / rate_hz
        self._n_frames = n_frames
        self._realtime = realtime

    @staticmethod
    def sample_at(t: float) -> dict[str, float]:
        """The synthetic state t seconds after liftoff. Roughly rocket-shaped, not physics."""
        accel = 9.0  # m/s^2 along the flight path
        pitch = max(90.0 - 0.9 * max(t - 8.0, 0.0), 5.0)  # pitch-over starts at T+8
        speed = accel * t
        vertical = speed * math.sin(math.radians(pitch))
        horizontal = speed * math.cos(math.radians(pitch))
        # Integrate the vertical speed coarsely; exactness does not matter here
        steps = max(int(t / 0.5), 1)
        altitude = 75.0
        for i in range(steps):
            ti = (i + 0.5) * t / steps
            pi = max(90.0 - 0.9 * max(ti - 8.0, 0.0), 5.0)
            altitude += accel * ti * math.sin(math.radians(pi)) * t / steps
        wobble = 0.02 * math.sin(2.0 * math.pi * 0.5 * t)
        half = math.radians(90.0 - pitch) / 2.0
        quat = (0.0, 0.0, math.sin(half), math.cos(half))
        sample = {
            "ut": 1000.0 + t,
            "met": t,
            "mean_altitude": altitude,
            "surface_altitude": altitude - 70.0,
            "latitude": -0.0972,
            "longitude": -74.5577 + horizontal * t / 2.0 / 600_000.0 * 57.3,
            "surface_speed": speed,
            "vertical_speed": vertical,
            "horizontal_speed": horizontal,
            "orbital_speed": math.hypot(174.9 + horizontal, vertical),
            "apoapsis_altitude": altitude + vertical**2 / (2.0 * 9.81),
            "periapsis_altitude": -598_000.0 + 40.0 * horizontal,
            "time_to_apoapsis": vertical / 9.81,
            "heading": 90.0,
            "pitch": pitch,
            "roll": math.degrees(wobble),
            "omega_inertial_x": wobble,
            "omega_inertial_y": 0.0,
            "omega_inertial_z": math.radians(-0.9) if 8.0 < t < 102.0 else 0.0,
        }
        for prefix in ("q_surface", "q_orbital", "q_inertial"):
            sample.update(zip((f"{prefix}_{axis}" for axis in "xyzw"), quat, strict=True))
        return sample

    def _samples(self) -> Iterator[dict[str, float]]:
        i = 0
        start = time.monotonic()
        while not self._stop.is_set():
            if self._n_frames is not None and i >= self._n_frames:
                return
            yield self.sample_at(i * self._dt)
            i += 1
            if self._realtime:
                # Pace against the start time so that the rate does not drift
                delay = start + i * self._dt - time.monotonic()
                if delay > 0:
                    self._stop.wait(delay)


assert set(FakeSource.sample_at(0.0)) == set(_SAMPLED), "FakeSource is out of step with Frame"
assert set(UNITS) == set(FIELDS), "UNITS is out of step with Frame"
