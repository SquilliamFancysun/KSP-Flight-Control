"""Connection smoke test: connect to KSP and describe the active vessel.

    uv run scripts/hello_krpc.py
"""

from __future__ import annotations

import argparse
import sys

from kspgnc import KspError, active_vessel, connect


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--address", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=50000)
    args = parser.parse_args()

    try:
        conn = connect(name="hello_krpc", address=args.address, port=args.port)
    except KspError as exc:
        print(exc, file=sys.stderr)
        return 1

    with conn:
        print(f"Connected to kRPC server {conn.krpc.get_status().version}")
        try:
            vessel = active_vessel(conn)
        except KspError as exc:
            print(exc, file=sys.stderr)
            return 1
        flight = vessel.flight(vessel.orbit.body.reference_frame)
        print(f"Vessel:    {vessel.name}")
        print(f"Situation: {vessel.situation.name}")
        print(f"Body:      {vessel.orbit.body.name}")
        print(f"Crew:      {vessel.crew_count}")
        print(f"Mass:      {vessel.mass:,.0f} kg")
        print(f"Altitude:  {flight.mean_altitude:,.1f} m")
        print(f"UT / MET:  {conn.space_center.ut:,.1f} s / {vessel.met:,.1f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
