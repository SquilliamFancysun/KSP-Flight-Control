"""
Hello kRPC - Simple Connection Test
This is the simplest possible kRPC script to verify your setup is working
"""

import krpc


def main():
    """Connect to KSP and display basic vessel information"""
    
    print("=" * 50)
    print("KSP Flight Control - Connection Test")
    print("=" * 50)
    
    # Attempt to connect
    print("\nAttempting to connect to kRPC server...")
    
    try:
        conn = krpc.connect(name='Hello kRPC')
        print("✓ Connection successful!")
        
        # Get basic info
        space_center = conn.space_center
        
        # Check if there's an active vessel
        try:
            vessel = space_center.active_vessel
            if vessel is None:
                raise ValueError("No active vessel")
        except Exception:
            print("\n✗ No active vessel found!")
            print("\nYou need to:")
            print("  1. Load a saved game (or start a new one)")
            print("  2. Have a vessel on the launchpad or in flight")
            print("  3. Be actively controlling the vessel")
            print("\nTip: Go to the VAB, build a simple rocket, and launch it to the pad.")
            conn.close()
            return 1
        
        print(f"\n✓ Active Vessel: {vessel.name}")
        print(f"✓ Situation: {vessel.situation}")
        print(f"✓ Body: {vessel.orbit.body.name}")
        print(f"✓ Crew Count: {len(vessel.crew)}")
        
        # Get current altitude
        altitude = vessel.flight().mean_altitude
        print(f"✓ Current Altitude: {altitude:.2f} m")
        
        print("\n" + "=" * 50)
        print("All systems operational! Ready for flight control.")
        print("=" * 50)
        
        conn.close()
        
    except Exception as e:
        print(f"\n✗ Connection failed: {e}")
        print("\nTroubleshooting:")
        print("  1. Make sure Kerbal Space Program is running")
        print("  2. Ensure kRPC mod is installed")
        print("  3. Start the kRPC server in-game")
        print("  4. Check that the server is on localhost:50000")
        return 1
    
    return 0


if __name__ == "__main__":
    exit(main())
