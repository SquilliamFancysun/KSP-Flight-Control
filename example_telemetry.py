"""
KSP Flight Control - Example Script
This script demonstrates basic connection and telemetry reading from KSP via kRPC
"""

import krpc
import time


def main():
    """Connect to KSP and display basic telemetry"""
    
    # Connect to the kRPC server
    print("Connecting to KSP...")
    try:
        conn = krpc.connect(name='KSP Flight Control')
        print("Connected successfully!")
    except Exception as e:
        print(f"Failed to connect: {e}")
        print("Make sure KSP is running with the kRPC mod installed and server started.")
        return
    
    # Get the active vessel
    vessel = conn.space_center.active_vessel
    print(f"\nActive Vessel: {vessel.name}")
    
    # Get reference frames
    ref_frame = vessel.orbit.body.reference_frame
    
    # Create telemetry streams for efficient data retrieval
    altitude = conn.add_stream(getattr, vessel.flight(), 'mean_altitude')
    apoapsis = conn.add_stream(getattr, vessel.orbit, 'apoapsis_altitude')
    periapsis = conn.add_stream(getattr, vessel.orbit, 'periapsis_altitude')
    
    # Display telemetry for 30 seconds
    print("\nTelemetry (updating for 30 seconds):")
    print("-" * 50)
    
    start_time = time.time()
    while time.time() - start_time < 30:
        print(f"\rAltitude: {altitude():.2f} m | "
              f"Apoapsis: {apoapsis():.2f} m | "
              f"Periapsis: {periapsis():.2f} m", end='')
        time.sleep(0.1)
    
    print("\n\nDisconnecting...")
    conn.close()


if __name__ == "__main__":
    main()
