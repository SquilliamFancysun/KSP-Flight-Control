"""Connecting to KSP, with errors that say what to do about them."""

from __future__ import annotations

from typing import Any

import krpc
import krpc.error


class KspError(RuntimeError):
    """A problem reaching KSP or its active vessel, worded for the person at the keyboard."""


def connect(
    name: str = "kspgnc",
    address: str = "127.0.0.1",
    port: int = 50000,
    timeout: float = 5.0,
) -> Any:
    """Open a kRPC connection, or raise KspError explaining why not."""
    try:
        return krpc.connect(name=name, address=address, port=port, timeout=timeout)
    except (krpc.error.ConnectionError, OSError) as exc:
        raise KspError(
            f"Could not connect to kRPC at {address}:{port}: {exc}\n"
            "  1. Is Kerbal Space Program running, with a save loaded?\n"
            "  2. Is the kRPC mod installed (GameData/kRPC)?\n"
            "  3. Does the kRPC window in the game show a TCP/IP server running on this port?\n"
            f"  4. Does the mod's version match this client's ({krpc.__version__})? They must be equal."
        ) from exc


def active_vessel(conn: Any) -> Any:
    """The vessel being flown, or raise KspError if there is none."""
    try:
        vessel = conn.space_center.active_vessel
    except Exception as exc:
        # Outside the flight scene the server refuses the call
        raise KspError(f"No active vessel: {exc}\n{_NO_VESSEL_HELP}") from exc
    if vessel is None:
        raise KspError(f"No active vessel.\n{_NO_VESSEL_HELP}")
    return vessel


_NO_VESSEL_HELP = (
    "  Put a vessel on the launchpad or runway (or switch to one in flight)\n"
    "  so that you are controlling it, then run this again."
)
